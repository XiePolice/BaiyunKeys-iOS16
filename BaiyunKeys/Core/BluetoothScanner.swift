import Combine
import CoreBluetooth
import Foundation

/// 只负责扫描和展示附近蓝牙设备，不参与连接、授权和开锁流程。
final class BluetoothScanner: NSObject, ObservableObject {
    struct Discovery: Identifiable, Equatable {
        let id: UUID
        var name: String
        var rssi: Int
        var lastSeen: Date

        /// 10 秒未收到广播即标记为失联。
        var isStale: Bool {
            Date().timeIntervalSince(lastSeen) >= 10
        }
    }

    @Published private(set) var discoveries: [Discovery] = []
    @Published private(set) var isScanning = false
    @Published private(set) var issue: String?

    var onlineCount: Int {
        discoveries.filter { !$0.isStale }.count
    }

    private var central: CBCentralManager?
    private var wantsScanning = false
    private var latestByID: [UUID: Discovery] = [:]
    private var displayOrder: [UUID] = []
    private var refreshTimer: Timer?
    private var lastSortEvaluation = Date.distantPast

    private let refreshInterval: TimeInterval = 1
    private let sortInterval: TimeInterval = 5
    private let reorderThreshold = 6
    private let staleInterval: TimeInterval = 10

    func start() {
        wantsScanning = true
        latestByID.removeAll()
        displayOrder.removeAll()
        discoveries.removeAll()
        lastSortEvaluation = Date()
        startRefreshTimer()

        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        } else {
            beginScanIfPossible()
        }
    }

    func stop() {
        wantsScanning = false
        central?.stopScan()
        isScanning = false
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    /// 每秒发布一次显示快照；蓝牙广播仍然持续接收。
    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: refreshInterval, repeats: true) { [weak self] _ in
            self?.refreshVisibleSnapshot()
        }
        refreshTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func refreshVisibleSnapshot() {
        let now = Date()
        if now.timeIntervalSince(lastSortEvaluation) >= sortInterval {
            reorderDisplayOrder(now: now)
            lastSortEvaluation = now
        }
        discoveries = displayOrder.compactMap { latestByID[$0] }
    }

    /// 在线设备优先；相邻设备至少相差 6 dBm 才交换，减少轻微波动造成的换位。
    private func reorderDisplayOrder(now: Date) {
        guard displayOrder.count > 1 else { return }
        var didSwap = true
        while didSwap {
            didSwap = false
            for index in 0..<(displayOrder.count - 1) {
                let leftID = displayOrder[index]
                let rightID = displayOrder[index + 1]
                guard let left = latestByID[leftID],
                      let right = latestByID[rightID] else { continue }

                let leftStale = now.timeIntervalSince(left.lastSeen) >= staleInterval
                let rightStale = now.timeIntervalSince(right.lastSeen) >= staleInterval
                let shouldSwap: Bool

                if leftStale != rightStale {
                    shouldSwap = leftStale && !rightStale
                } else if leftStale {
                    shouldSwap = false
                } else {
                    shouldSwap = right.rssi - left.rssi >= reorderThreshold
                }

                if shouldSwap {
                    displayOrder.swapAt(index, index + 1)
                    didSwap = true
                }
            }
        }
    }

    private func beginScanIfPossible() {
        guard let central,
              central.state == .poweredOn,
              wantsScanning else { return }
        issue = nil
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        isScanning = true
    }
}

extension BluetoothScanner: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            issue = nil
            beginScanIfPossible()
        case .poweredOff:
            issue = "蓝牙已关闭，请在控制中心或设置中打开蓝牙"
            isScanning = false
        case .unauthorized:
            issue = "未授权使用蓝牙，请到「设置 → 隐私与安全性 → 蓝牙」允许"
            isScanning = false
        case .unsupported:
            issue = "当前设备不支持蓝牙低功耗"
            isScanning = false
        case .resetting:
            issue = "蓝牙正在重置，请稍候"
            isScanning = false
        default:
            break
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? "(未命名)"
        let id = peripheral.identifier
        let entry = Discovery(
            id: id,
            name: name,
            rssi: RSSI.intValue,
            lastSeen: Date()
        )
        latestByID[id] = entry
        if !displayOrder.contains(id) {
            displayOrder.append(id)
        }
    }
}
