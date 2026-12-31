import SwiftUI

/// 持续扫描附近广播，按 RSSI 从强到弱稳定显示；不参与连接或开锁流程。
struct BluetoothScanSheet: View {
    let fallbackStatus: String

    @Environment(\.dismiss) private var dismiss
    @StateObject private var scanner = BluetoothScanner()
    @State private var scanWaitElapsed = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                statusRow

                if let issue = scanner.issue {
                    Text(issue)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.danger)
                        .padding(.vertical, 4)
                } else if scanner.discoveries.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(scanner.discoveries) { d in
                                row(d)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .transaction { transaction in
                        transaction.animation = nil
                        transaction.disablesAnimations = true
                    }

                    Text("RSSI 越接近 0 越近；低于 -80 dBm 信号较弱；失联表示 10 秒未收到广播。")
                        .frame(maxWidth: .infinity)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }

                if scanner.discoveries.isEmpty || scanner.issue != nil {
                    Spacer(minLength: 0)
                }
            }
            .frame(maxHeight: .infinity)
            .padding(20)
            .navigationTitle("蓝牙扫描")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onAppear {
            scanWaitElapsed = false
            scanner.start()
        }
        .task {
            do {
                try await Task.sleep(nanoseconds: 8_000_000_000)
            } catch {
                return
            }
            guard scanner.discoveries.isEmpty, scanner.issue == nil else { return }
            scanWaitElapsed = true
        }
        .onDisappear {
            scanner.stop()
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        HStack(spacing: 8) {
            Image(systemName: scanner.isScanning ? "dot.radiowaves.left.and.right" : "wave.3.right")
                .foregroundStyle(scanner.isScanning ? Theme.brand : Theme.textSecondary)
            Text(
                scanner.isScanning
                ? "扫描中…在线 \(scanner.onlineCount) 台 / 共 \(scanner.discoveries.count) 台"
                : fallbackStatus
            )
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            if scanner.isScanning && !scanWaitElapsed {
                ProgressView()
                Text("正在扫描附近蓝牙设备…")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            } else if scanner.isScanning {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.textSecondary)
                Text("暂未发现设备")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("请靠近门锁，并确认门锁已唤醒。扫描仍在继续。")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            } else {
                ProgressView()
                Text("正在等待蓝牙就绪…")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    private func row(_ d: BluetoothScanner.Discovery) -> some View {
        HStack(spacing: 12) {
            signalIcon(rssi: d.rssi, isStale: d.isStale)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 3) {
                Text(d.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(d.id.uuidString)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            Spacer(minLength: 8)

            Text(d.isStale ? "失联 · \(d.rssi) dBm" : "\(d.rssi) dBm")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(d.isStale ? Theme.textTertiary : rssiColor(d.rssi))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(12)
        .background(Theme.surfaceAlt, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// 4 格信号：>= -55 → 4 格；-70..-55 → 3 格；-85..-70 → 2 格；否则 1 格。
    private func signalIcon(rssi: Int, isStale: Bool) -> some View {
        let level: Int
        if rssi >= -55 {
            level = 4
        } else if rssi >= -70 {
            level = 3
        } else if rssi >= -85 {
            level = 2
        } else {
            level = 1
        }

        let color = isStale ? Theme.textTertiary : rssiColor(rssi)
        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(i <= level ? color : Theme.textTertiary.opacity(0.3))
                    .frame(width: 4, height: CGFloat(4 + i * 3))
            }
        }
    }

    private func rssiColor(_ rssi: Int) -> Color {
        if rssi >= -55 { return Theme.brand }
        if rssi >= -75 { return Theme.info }
        if rssi >= -90 { return Theme.warn }
        return Theme.danger
    }
}
