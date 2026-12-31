import Foundation
import CryptoKit

/// 「手机号 + OpenID + SM2 加密版」自动获取:换 token → 送公钥握手 → 拉门禁列表 → 本地按需 SM2 解。
/// 服务器按 RSA payload 是否带 xx 字段决定返明文还是密文,两种都兼容:
/// 明文直接用,密文才走 SM2 解密。
/// 解密算法由外部通过 `Sm2DecryptHook.decrypt` 注入,本模块本身不实现 SM2。
enum Activation {

    enum Failure: LocalizedError {
        case invalidPublicKey
        case invalidPrivateKey
        case keyPairMismatch
        case localSM2SelfTestFailed
        case allDecryptionFailed(localSM2SelfTestPassed: Bool, handshakeCode: String, ciphertextHexLengths: [Int], publicKeyFingerprint: String)
        case openidCiphertextDecryptFailed(ciphertextHexLength: Int, publicKeyFingerprint: String)
        case openidCiphertextNeedsLocalKey
        case noUsableGuards

        var errorDescription: String? {
            switch self {
            case .invalidPublicKey:    return "SM2 公钥格式不对（应为 130 字符 hex,04 开头）"
            case .invalidPrivateKey:   return "SM2 私钥格式不对（应为 64 字符 hex）"
            case .keyPairMismatch:     return "SM2 公钥与私钥不匹配，请重新生成密钥对"
            case .localSM2SelfTestFailed:
                return "本机 SM2 标准向量自检失败：当前解密实现未通过标准 C1C3C2 测试，暂不请求服务器"
            case let .allDecryptionFailed(localSM2SelfTestPassed, handshakeCode, ciphertextHexLengths, publicKeyFingerprint):
                let code = handshakeCode.isEmpty ? "未返回" : handshakeCode
                let lengths = ciphertextHexLengths.map(String.init).joined(separator: ",")
                if localSM2SelfTestPassed {
                    return "SM2 解密校验失败（本机标准向量自检通过；公钥登记响应码：\(code)；本次发送公钥指纹：\(publicKeyFingerprint)；密文 HEX 长度：\(lengths)）。指纹仅用于核对本机不同测试是否使用同一公钥，不代表服务器已保存该公钥。当前请求 RSA 明文仅包含 phone；需进一步确认服务端实际绑定的公钥及加密分支。"
                }
                return "SM2 解密校验失败：本机标准向量自检未通过，需先修复本机 SM2 实现"
            case let .openidCiphertextDecryptFailed(length, fingerprint):
                return "普通 OpenID 通道返回了 SM2 密文（HEX 长度：\(length)），本机公钥指纹：\(fingerprint)，但解密校验未通过。未修改或覆盖现有密钥。"
            case .openidCiphertextNeedsLocalKey:
                return "服务器返回的 productKey 不是明文门禁 Key，而是 SM2 密文；本机没有可用的匹配密钥对，暂不导入，避免保存错误 Key。"
            case .noUsableGuards:      return "获取失败,服务器未返回任何可用门禁"
            }
        }
    }

    /// 判断服务器返回的 productKey 是明文(可直接用)还是密文(需要 SM2 解)。
    private static func isPlainKey(_ hex: String) -> Bool {
        let clean = hex.filter { $0.isHexDigit }
        return clean.count >= 16 && clean.count <= 32 && clean.count % 2 == 0
    }

    /// SHA-256 fingerprint of the normalized public key; never expose the key itself.
    private static func publicKeyFingerprint(_ publicKey: String) -> String {
        let digest = SHA256.hash(data: Data(publicKey.utf8))
        return digest.prefix(6).map { String(format: "%02X", $0) }.joined()
    }

    /// Resolve normal OpenID results without registering or replacing any key.
    /// Plain 16-32 HEX values are door Keys; 224-HEX values are SM2 ciphertext.
    static func decryptOpenIDResultsIfNeeded(
        _ entrances: [BaiyunAPI.Entrance],
        smPublicKey: String,
        smPrivateKey: String
    ) async throws -> [BaiyunAPI.Entrance] {
        guard entrances.contains(where: { !isPlainKey($0.key) }) else { return entrances }

        let pub = smPublicKey.trimmingCharacters(in: .whitespaces).uppercased()
        let priv = smPrivateKey.trimmingCharacters(in: .whitespaces).lowercased()
            .filter { $0.isHexDigit }
        guard pub.count == 130, pub.hasPrefix("04"),
              pub.allSatisfy({ $0.isHexDigit }),
              priv.count == 64, priv.allSatisfy({ $0.isHexDigit }) else {
            throw Failure.openidCiphertextNeedsLocalKey
        }
        let pairIsValid = await Task.detached(priority: .userInitiated) {
            SM2.interoperabilitySelfTestPassed
                && SM2.getPublicKeyFromPrivateKey(priv).uppercased() == pub
        }.value
        guard pairIsValid, let decrypt = Sm2DecryptHook.decrypt else {
            throw Failure.openidCiphertextNeedsLocalKey
        }

        return try entrances.map { item in
            if isPlainKey(item.key) { return item }
            let cipher = item.key.uppercased().filter { $0.isHexDigit }
            guard cipher.count == 224 else {
                throw Failure.openidCiphertextDecryptFailed(
                    ciphertextHexLength: cipher.count,
                    publicKeyFingerprint: publicKeyFingerprint(pub)
                )
            }
            do {
                let plaintext = try decrypt(cipher, priv).uppercased().filter { $0.isHexDigit }
                guard Hex.isValidKey(plaintext) else {
                    throw Failure.openidCiphertextDecryptFailed(
                        ciphertextHexLength: cipher.count,
                        publicKeyFingerprint: publicKeyFingerprint(pub)
                    )
                }
                return BaiyunAPI.Entrance(
                    name: item.name, mac: item.mac, key: plaintext,
                    bluetoothName: item.bluetoothName
                )
            } catch let error as Failure {
                throw error
            } catch {
                throw Failure.openidCiphertextDecryptFailed(
                    ciphertextHexLength: cipher.count,
                    publicKeyFingerprint: publicKeyFingerprint(pub)
                )
            }
        }
    }

    /// Register the locally generated public key with the official service.
    /// The private key is never sent to the server.
    static func registerPublicKey(openId: String, smPublicKey: String) async throws -> (accessToken: String, handshakeCode: String) {
        let pub = smPublicKey.trimmingCharacters(in: .whitespaces).uppercased()
        guard pub.count == 130, pub.hasPrefix("04"),
              pub.allSatisfy({ $0.isHexDigit }) else {
            throw Failure.invalidPublicKey
        }

        let accessToken = try await BaiyunAPI.checkState(openId: openId)
        let registration = try await BaiyunAPI.goHomeServiceLogin(
            openId: openId,
            loginToken: "",
            smPublicKey: pub,
            accessToken: accessToken
        )
        return (accessToken, registration.responseCode)
    }

    /// Register the local public key, fetch the encrypted list, then decrypt locally.
    static func fetchDecryptedGuards(
        phone: String,
        openId: String,
        smPublicKey: String,
        smPrivateKey: String
    ) async throws -> [BaiyunAPI.Entrance] {
        let pub  = smPublicKey.trimmingCharacters(in: .whitespaces)
        let priv = smPrivateKey.trimmingCharacters(in: .whitespaces)
            .lowercased()
            .filter { $0.isHexDigit }
        guard pub.count == 130, pub.hasPrefix("04"), pub.allSatisfy({ $0.isHexDigit }) else {
            throw Failure.invalidPublicKey
        }
        guard priv.count == 64, priv.allSatisfy({ $0.isHexDigit }) else {
            throw Failure.invalidPrivateKey
        }
        let selfTestPassed = await Task.detached(priority: .userInitiated) {
            SM2.interoperabilitySelfTestPassed
        }.value
        guard selfTestPassed else { throw Failure.localSM2SelfTestFailed }

        let derivedPublic = SM2.getPublicKeyFromPrivateKey(priv).uppercased()
        guard derivedPublic == pub.uppercased() else {
            throw Failure.keyPairMismatch
        }

        let registration = try await registerPublicKey(openId: openId, smPublicKey: pub)

        let encrypted = try await BaiyunAPI.encryptedEntranceGuards(
            phone: phone, accessToken: registration.accessToken
        )

        var results: [BaiyunAPI.Entrance] = []
        var encryptedCount = 0
        for item in encrypted {
            // 明文:直接当门禁 key 用,SM2 用不上
            if isPlainKey(item.encryptedKey) {
                let key = item.encryptedKey.uppercased().filter { $0.isHexDigit }
                results.append(BaiyunAPI.Entrance(
                    name: item.name, mac: item.mac,
                    key: key, bluetoothName: item.bluetoothName
                ))
                continue
            }
            // 密文:走 SM2 解密
            guard let decrypt = Sm2DecryptHook.decrypt else { continue }
            encryptedCount += 1
            do {
                let plaintextHex = try decrypt(item.encryptedKey, priv)
                let key = plaintextHex.uppercased().filter { $0.isHexDigit }
                // A successful decrypt is not sufficient: only a valid door Key may be stored.
                guard Hex.isValidKey(key) else { continue }
                results.append(BaiyunAPI.Entrance(
                    name: item.name, mac: item.mac,
                    key: key, bluetoothName: item.bluetoothName
                ))
            } catch {
                continue
            }
        }

        if !encrypted.isEmpty, results.isEmpty {
            let lengths = Array(Set(encrypted.map { $0.encryptedKey.count })).sorted()
            throw encryptedCount > 0
                ? Failure.allDecryptionFailed(
                    localSM2SelfTestPassed: selfTestPassed,
                    handshakeCode: registration.handshakeCode,
                    ciphertextHexLengths: lengths,
                    publicKeyFingerprint: publicKeyFingerprint(pub)
                )
                : Failure.noUsableGuards
        }
        return results
    }
}

/// SM2 解密函数的注入点。签名 `(cipherHex, privateKeyHex) throws -> plaintextHex`.
/// App 启动时赋值 `Sm2DecryptHook.decrypt = ...`;没赋值时若服务器返密文,该条会被跳过。
enum Sm2DecryptHook {
    static var decrypt: ((_ cipherHex: String, _ privateKeyHex: String) throws -> String)?
}
