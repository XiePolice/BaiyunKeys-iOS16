import Foundation

/// 「手机号 + OpenID + SM2 加密版」自动获取:换 token → 送公钥握手 → 拉门禁列表 → 本地按需 SM2 解。
/// 服务器按 RSA payload 是否带 xx 字段决定返明文还是密文,两种都兼容:
/// 明文直接用,密文才走 SM2 解密。
/// 解密算法由外部通过 `Sm2DecryptHook.decrypt` 注入,本模块本身不实现 SM2。
enum Activation {

    enum Failure: LocalizedError {
        case invalidPublicKey
        case invalidPrivateKey
        case keyPairMismatch
        case allDecryptionFailed
        case noUsableGuards

        var errorDescription: String? {
            switch self {
            case .invalidPublicKey:    return "SM2 公钥格式不对（应为 130 字符 hex,04 开头）"
            case .invalidPrivateKey:   return "SM2 私钥格式不对（应为 64 字符 hex）"
            case .keyPairMismatch:     return "SM2 公钥与私钥不匹配，请重新生成密钥对"
            case .allDecryptionFailed: return "SM2 解密校验失败：请确认服务器密文格式，以及服务器登记的公钥是否与本机私钥匹配"
            case .noUsableGuards:      return "获取失败,服务器未返回任何可用门禁"
            }
        }
    }

    /// 判断服务器返回的 productKey 是明文(可直接用)还是密文(需要 SM2 解)。
    private static func isPlainKey(_ hex: String) -> Bool {
        let clean = hex.filter { $0.isHexDigit }
        return clean.count >= 16 && clean.count <= 32 && clean.count % 2 == 0
    }

    /// Register the locally generated public key with the official service.
    /// The private key is never sent to the server.
    static func registerPublicKey(openId: String, smPublicKey: String) async throws -> String {
        let pub = smPublicKey.trimmingCharacters(in: .whitespaces).uppercased()
        guard pub.count == 130, pub.hasPrefix("04"),
              pub.allSatisfy({ $0.isHexDigit }) else {
            throw Failure.invalidPublicKey
        }

        let accessToken = try await BaiyunAPI.checkState(openId: openId)
        _ = try await BaiyunAPI.goHomeServiceLogin(
            openId: openId,
            loginToken: "",
            smPublicKey: pub,
            accessToken: accessToken
        )
        return accessToken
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
        let derivedPublic = SM2.getPublicKeyFromPrivateKey(priv).uppercased()
        guard derivedPublic == pub.uppercased() else {
            throw Failure.keyPairMismatch
        }

        let accessToken = try await registerPublicKey(openId: openId, smPublicKey: pub)

        let encrypted = try await BaiyunAPI.encryptedEntranceGuards(
            phone: phone, accessToken: accessToken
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
            throw encryptedCount > 0 ? Failure.allDecryptionFailed : Failure.noUsableGuards
        }
        return results
    }
}

/// SM2 解密函数的注入点。签名 `(cipherHex, privateKeyHex) throws -> plaintextHex`。
/// App 启动时赋值 `Sm2DecryptHook.decrypt = ...`;没赋值时若服务器返密文,该条会被跳过。
enum Sm2DecryptHook {
    static var decrypt: ((_ cipherHex: String, _ privateKeyHex: String) throws -> String)?
}
