import CoreBluetooth
import Foundation

enum CrossScreenBLEConstants {
    static let serviceUUID = CBUUID(string: "7D9A1B3E-4D2C-4F61-A8B0-51C3A6D7E209")
}

/// Mode A only pulses one shared service UUID and scans for the same UUID.
/// It never reads input content or stores discovered peripheral identifiers.
final class CrossScreenBLEKeepAlive: NSObject, CBCentralManagerDelegate, CBPeripheralManagerDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.quintbar.crossscreen.ble", qos: .utility)
    private let queueKey = DispatchSpecificKey<UInt8>()
    private var central: CBCentralManager?
    private var peripheral: CBPeripheralManager?
    private var pulseTimer: DispatchSourceTimer?
    private var generation: UInt64 = 0
    private var scanRequested = false
    private var snapshot = CrossScreenBluetoothSnapshot()
    private let pulseInterval: TimeInterval
    private let pulseDuration: TimeInterval
    var onChange: ((CrossScreenBluetoothSnapshot) -> Void)?

    init(pulseInterval: TimeInterval = CrossScreenProtocolConstants.defaultBLEPulseInterval,
         pulseDuration: TimeInterval = CrossScreenProtocolConstants.defaultBLEPulseDuration) {
        self.pulseInterval = max(1, pulseInterval)
        self.pulseDuration = max(0.05, min(pulseDuration, self.pulseInterval - 0.1))
        super.init()
        queue.setSpecific(key: queueKey, value: 1)
    }

    func start() {
        queue.async { [weak self] in
            guard let self, self.central == nil, self.peripheral == nil else { return }
            self.generation &+= 1
            self.snapshot.pulseInterval = self.pulseInterval
            self.snapshot.pulseDuration = self.pulseDuration
            self.snapshot.authorization = Self.authorization()
            self.snapshot.stateText = "正在启动蓝牙保活"
            let central = CBCentralManager(delegate: self, queue: self.queue,
                                           options: [CBCentralManagerOptionShowPowerAlertKey: false])
            let peripheral = CBPeripheralManager(delegate: self, queue: self.queue,
                                                  options: [CBPeripheralManagerOptionShowPowerAlertKey: false])
            self.central = central
            self.peripheral = peripheral
            self.publish()
        }
    }

    func stop() {
        let work = { [weak self] in
            guard let self else { return }
            self.generation &+= 1
            self.scanRequested = false
            self.pulseTimer?.cancel()
            self.pulseTimer = nil
            self.central?.stopScan()
            self.peripheral?.stopAdvertising()
            self.peripheral?.removeAllServices()
            self.central?.delegate = nil
            self.peripheral?.delegate = nil
            self.central = nil
            self.peripheral = nil
            self.snapshot.scanning = false
            self.snapshot.advertising = false
            self.snapshot.poweredOn = false
            self.snapshot.stateText = "已停止"
            self.publish()
        }
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            work()
        } else {
            queue.sync(execute: work)
        }
    }

    func snapshotNow() -> CrossScreenBluetoothSnapshot {
        if DispatchQueue.getSpecific(key: queueKey) != nil { return snapshot }
        return queue.sync { snapshot }
    }

    private static func authorization() -> CrossScreenBluetoothAuthorization {
        switch CBManager.authorization {
        case .allowedAlways: return .allowed
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .unknown
        }
    }

    private func publish() {
        snapshot.authorization = Self.authorization()
        let next = snapshot
        if Thread.isMainThread {
            onChange?(next)
        } else {
            DispatchQueue.main.async { [weak self] in self?.onChange?(next) }
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        snapshot.authorization = Self.authorization()
        switch central.state {
        case .poweredOn:
            snapshot.poweredOn = true
            startPulseIfNeeded()
            updateStateText()
        case .poweredOff:
            snapshot.poweredOn = false
            snapshot.scanning = false
            snapshot.stateText = "蓝牙已关闭"
        case .unauthorized:
            snapshot.poweredOn = false
            snapshot.scanning = false
            snapshot.authorization = .denied
            snapshot.stateText = "蓝牙权限未授权，请到系统设置允许 QuintBar 使用蓝牙"
        case .unsupported:
            snapshot.stateText = "这台 Mac 不支持低功耗蓝牙"
        case .resetting:
            snapshot.stateText = "蓝牙正在重置"
        case .unknown:
            snapshot.stateText = "正在等待蓝牙状态"
        @unknown default:
            snapshot.stateText = "蓝牙状态不可用"
        }
        publish()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central else { return }
        let advertised = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard advertised.contains(CrossScreenBLEConstants.serviceUUID) else { return }
        snapshot.lastPeerAdvertisement = Date()
        publish()
    }

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral === self.peripheral else { return }
        if peripheral.state == .poweredOn {
            snapshot.poweredOn = snapshot.poweredOn || central?.state == .poweredOn
            startPulseIfNeeded()
        } else if peripheral.state == .unauthorized {
            snapshot.advertising = false
            snapshot.authorization = .denied
            snapshot.stateText = "蓝牙权限未授权，请到系统设置允许 QuintBar 使用蓝牙"
        } else if peripheral.state == .poweredOff {
            snapshot.advertising = false
        }
        updateStateText()
        publish()
    }

    private func startPulseIfNeeded() {
        guard let central, central.state == .poweredOn, let peripheral, peripheral.state == .poweredOn else { return }
        if !scanRequested {
            scanRequested = true
            central.scanForPeripherals(withServices: [CrossScreenBLEConstants.serviceUUID],
                                       options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            snapshot.scanning = true
        }
        guard pulseTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: pulseInterval, leeway: .milliseconds(50))
        let expected = generation
        timer.setEventHandler { [weak self] in
            guard let self, self.generation == expected else { return }
            self.pulseAdvertising()
        }
        pulseTimer = timer
        timer.resume()
        updateStateText()
    }

    private func pulseAdvertising() {
        guard let peripheral, peripheral.state == .poweredOn, !snapshot.advertising else { return }
        snapshot.advertising = true
        snapshot.lastPulseAt = Date()
        peripheral.startAdvertising([
            CBAdvertisementDataServiceUUIDsKey: [CrossScreenBLEConstants.serviceUUID],
            CBAdvertisementDataLocalNameKey: "QuintBar"
        ])
        let expected = generation
        queue.asyncAfter(deadline: .now() + pulseDuration) { [weak self] in
            guard let self, self.generation == expected else { return }
            self.peripheral?.stopAdvertising()
            self.snapshot.advertising = false
            self.updateStateText()
            self.publish()
        }
        updateStateText()
        publish()
    }

    private func updateStateText() {
        if snapshot.scanning || snapshot.advertising {
            snapshot.stateText = "\(snapshot.scanning ? "正在持续扫描" : "扫描未启动") · \(snapshot.advertising ? "正在广播脉冲" : "等待下一次广播脉冲")"
        } else if snapshot.poweredOn {
            snapshot.stateText = "蓝牙已就绪"
        }
        if snapshot.scanning && snapshot.advertising { snapshot.stateText = "双端保活运行中" }
    }
}
