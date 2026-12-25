import AppKit
import CoreBluetooth
import ReceiptCore

struct DiscoveredThermalDevice: Equatable, Sendable {
    let identifier: UUID
    let name: String
    let rssi: Int
    let score: Int

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L10n.text("未命名设备", "Unnamed device") : trimmed
    }

    var matchLabel: String {
        if score >= 95 { return L10n.text("X6 / Cat 系列推荐", "X6 / Cat match") }
        if score >= 60 { return L10n.text("蓝牙打印机", "Bluetooth printer") }
        return L10n.text("其他蓝牙设备", "Other Bluetooth device")
    }
}

private enum ThermalPrintError: LocalizedError {
    case bluetoothUnavailable(CBManagerState)
    case printerNotFound
    case connectionTimedOut
    case disconnected
    case serviceNotFound
    case characteristicNotFound
    case notificationFailed
    case bufferTimeout
    case writeTimeout
    case bluetoothError(String)

    var errorDescription: String? {
        switch self {
        case .bluetoothUnavailable(let state):
            switch state {
            case .unauthorized:
                return L10n.text(
                    "未获得蓝牙权限，请在系统设置 → 隐私与安全性 → 蓝牙中允许。",
                    "Bluetooth access denied. Allow it in System Settings → Privacy & Security → Bluetooth.")
            case .poweredOff:
                return L10n.text("请先打开 Mac 蓝牙。", "Turn on Bluetooth on this Mac.")
            case .unsupported:
                return L10n.text("当前 Mac 不支持低功耗蓝牙。", "Bluetooth LE is unsupported on this Mac.")
            default:
                return L10n.text("蓝牙尚未就绪，请稍后重试。", "Bluetooth is not ready. Try again shortly.")
            }
        case .printerNotFound:
            return L10n.text(
                "未找到已保存的热敏打印机，请确认已开机并在附近。",
                "Saved thermal printer not found. Make sure it is powered on and nearby.")
        case .connectionTimedOut:
            return L10n.text("连接热敏打印机超时。", "Timed out connecting to the thermal printer.")
        case .disconnected:
            return L10n.text("蓝牙连接已断开。", "Bluetooth connection lost.")
        case .serviceNotFound:
            return L10n.text(
                "未找到 X6 打印服务 (AE30)，请确认设备兼容性。", "Print service (AE30) not found on this device.")
        case .characteristicNotFound:
            return L10n.text(
                "未找到打印写入/流控特征 (AE01/AE02)。", "Print characteristics (AE01/AE02) not found.")
        case .notificationFailed:
            return L10n.text(
                "无法开启打印机流控通知 (AE02)。", "Failed to enable printer flow-control notifications (AE02).")
        case .bufferTimeout:
            return L10n.text("打印机缓存长时间已满，已中止打印。", "Printer buffer stayed full too long. Job aborted.")
        case .writeTimeout:
            return L10n.text("蓝牙写入超时，请重试。", "Bluetooth write timed out. Try again.")
        case .bluetoothError(let detail):
            return detail
        }
    }
}

private enum TransportEvent: Sendable {
    case devices([DiscoveredThermalDevice])
    case scanState(Bool, String?)
    case status(String, Double?, Bool)
    case resolvedDevice(UUID, String)
    case finished(Result<Void, Error>, cancelled: Bool, isTestFeed: Bool)
}

private final class BLETransport: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate,
    @unchecked Sendable
{
    private let queue = DispatchQueue(label: "local.tokenreceipt.thermal-ble")
    private let onEvent: @Sendable (TransportEvent) -> Void
    private var central: CBCentralManager?
    private var discovered = [UUID: DiscoveredThermalDevice]()
    private var discoveredPeripherals = [UUID: CBPeripheral]()
    private var activeScan = false
    private var scanWorkItem: DispatchWorkItem?
    private var powerWaitWorkItem: DispatchWorkItem?
    private var pendingPowerAction: (() -> Void)?

    private enum JobPhase {
        case idle
        case finding
        case connecting
        case discoveringServices
        case discoveringCharacteristics
        case enablingNotify
        case sendingSetup
        case sendingScanlines
        case sendingFinish
        case settling
    }

    private struct ActiveJob {
        let id: UInt64
        let job: X6PrintJob
        let isTestFeed: Bool
        let targetID: UUID?
        let targetName: String?
        var phase: JobPhase = .finding
        var peripheral: CBPeripheral?
        var writeChar: CBCharacteristic?
        var notifyChar: CBCharacteristic?
        var setupIndex = 0
        var scanlineIndex = 0
        var finishIndex = 0
        var chunkQueue = [Data]()
        var chunkDelayMs = 0
        var userPaused = false
        var bufferPaused = false
        var waitingWriteReady = false
        var postChunkAction: (() -> Void)?
        var timeoutItem: DispatchWorkItem?
        var bufferTimeoutItem: DispatchWorkItem?
        var writeReadyTimeoutItem: DispatchWorkItem?
        var paceItem: DispatchWorkItem?
        var settleItem: DispatchWorkItem?
    }

    private var currentJobID: UInt64 = 0
    private var activeJob: ActiveJob?
    private var disconnectItem: DispatchWorkItem?
    private var activePeripheral: CBPeripheral?

    private let serviceUUID = CBUUID(string: X6Protocol.serviceUUID)
    private let advertisedUUIDs = X6Protocol.advertisedServiceUUIDs.map(CBUUID.init(string:))
    private let writeUUID = CBUUID(string: X6Protocol.writeCharacteristicUUID)
    private let notifyUUID = CBUUID(string: X6Protocol.notifyCharacteristicUUID)

    init(onEvent: @escaping @Sendable (TransportEvent) -> Void) {
        self.onEvent = onEvent
        super.init()
    }

    private func ensureCentral() -> CBCentralManager {
        if let central { return central }
        let manager = CBCentralManager(
            delegate: self, queue: queue, options: [CBCentralManagerOptionShowPowerAlertKey: true])
        central = manager
        return manager
    }

    private func schedule(afterMs ms: Int, _ body: @escaping () -> Void) -> DispatchWorkItem {
        let item = DispatchWorkItem(block: body)
        queue.asyncAfter(deadline: .now() + .milliseconds(max(1, ms)), execute: item)
        return item
    }

    private func emit(_ event: TransportEvent) {
        onEvent(event)
    }

    func startScan(timeoutSeconds: Int = 15) {
        queue.async { [weak self] in
            self?.beginScan(timeoutSeconds: timeoutSeconds)
        }
    }

    func stopScan() {
        queue.async { [weak self] in
            self?.haltScan(notify: false)
        }
    }

    func runJob(
        _ job: X6PrintJob,
        isTestFeed: Bool,
        targetID: UUID?,
        targetName: String?
    ) {
        queue.async { [weak self] in
            self?.beginJob(job, isTestFeed: isTestFeed, targetID: targetID, targetName: targetName)
        }
    }

    func setPaused(_ paused: Bool) {
        queue.async { [weak self] in
            guard let self, var state = self.activeJob else { return }
            guard state.userPaused != paused else { return }
            state.userPaused = paused
            self.activeJob = state
            if paused {
                state.paceItem?.cancel()
                self.activeJob?.paceItem = nil
                let progress = self.progressFraction(state)
                self.emit(.status(L10n.text("已暂停", "Paused"), progress, true))
            } else {
                let progress = self.progressFraction(state)
                self.emit(.status(L10n.text("正在打印…", "Printing…"), progress, false))
                self.pumpSending(jobID: state.id)
            }
        }
    }

    func cancelActiveJob() {
        queue.async { [weak self] in
            self?.performCancel(notifyCancelled: true)
        }
    }

    func shutdown() {
        queue.async { [weak self] in
            guard let self else { return }
            self.haltScan(notify: false)
            self.powerWaitWorkItem?.cancel()
            self.powerWaitWorkItem = nil
            self.pendingPowerAction = nil
            self.disconnectItem?.cancel()
            self.disconnectItem = nil
            self.performCancel(notifyCancelled: false)
        }
    }

    private func waitForPowerOn(_ action: @escaping () -> Void, onError: @escaping (Error) -> Void) {
        let manager = ensureCentral()
        powerWaitWorkItem?.cancel()
        powerWaitWorkItem = nil
        pendingPowerAction = nil
        switch manager.state {
        case .poweredOn:
            action()
        case .unauthorized, .unsupported, .poweredOff:
            onError(ThermalPrintError.bluetoothUnavailable(manager.state))
        case .unknown, .resetting:
            pendingPowerAction = action
            powerWaitWorkItem = schedule(afterMs: 6000) { [weak self] in
                guard let self else { return }
                self.pendingPowerAction = nil
                let state = self.central?.state ?? .unknown
                onError(ThermalPrintError.bluetoothUnavailable(state))
            }
        @unknown default:
            onError(ThermalPrintError.bluetoothUnavailable(manager.state))
        }
    }

    private func beginScan(timeoutSeconds: Int) {
        discovered.removeAll()
        discoveredPeripherals.removeAll()
        emit(.devices([]))
        emit(.scanState(true, nil))
        waitForPowerOn { [weak self] in
            guard let self, let manager = self.central else { return }
            self.haltScan(notify: false)
            let connected = manager.retrieveConnectedPeripherals(withServices: self.advertisedUUIDs)
            for peripheral in connected {
                self.recordDevice(
                    peripheral, advertisedName: nil, serviceUUIDs: [X6Protocol.serviceUUID], rssi: -50)
            }
            self.activeScan = true
            manager.scanForPeripherals(
                withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            self.emit(.scanState(true, nil))
            self.scanWorkItem = self.schedule(afterMs: timeoutSeconds * 1000) { [weak self] in
                self?.haltScan(notify: true)
            }
        } onError: { [weak self] error in
            self?.emit(.scanState(false, error.localizedDescription))
        }
    }

    private func haltScan(notify: Bool) {
        scanWorkItem?.cancel()
        scanWorkItem = nil
        if activeScan {
            activeScan = false
            if let manager = central, manager.state == .poweredOn, manager.isScanning {
                manager.stopScan()
            }
        }
        if notify { emit(.scanState(false, nil)) }
    }

    private func recordDevice(
        _ peripheral: CBPeripheral,
        advertisedName: String?,
        serviceUUIDs: [String],
        rssi: Int
    ) {
        let name = advertisedName ?? peripheral.name ?? discovered[peripheral.identifier]?.name ?? ""
        let existing = discovered[peripheral.identifier]
        let clampedRSSI = (rssi == 127 || rssi == 0) ? (existing?.rssi ?? -100) : rssi
        let score = max(
            existing?.score ?? 0,
            X6Protocol.matchScore(name: name, serviceUUIDs: serviceUUIDs))
        let device = DiscoveredThermalDevice(
            identifier: peripheral.identifier,
            name: name.isEmpty ? (existing?.name ?? "") : name,
            rssi: clampedRSSI,
            score: score)
        discoveredPeripherals[peripheral.identifier] = peripheral
        if existing != device {
            discovered[peripheral.identifier] = device
            emit(.devices(sortedDevices()))
        }
    }

    private func sortedDevices() -> [DiscoveredThermalDevice] {
        discovered.values.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.rssi != rhs.rssi { return lhs.rssi > rhs.rssi }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    private func beginJob(
        _ job: X6PrintJob,
        isTestFeed: Bool,
        targetID: UUID?,
        targetName: String?
    ) {
        disconnectItem?.cancel()
        disconnectItem = nil
        haltScan(notify: false)
        if let old = activeJob {
            clearJobTimers(old)
            activeJob = nil
        }
        currentJobID &+= 1
        let jobID = currentJobID
        activeJob = ActiveJob(
            id: jobID, job: job, isTestFeed: isTestFeed, targetID: targetID, targetName: targetName)
        emit(
            .status(
                L10n.text("正在连接打印机…", "Connecting to printer…"),
                isTestFeed ? nil : 0,
                false))

        waitForPowerOn { [weak self] in
            guard let self, self.activeJob?.id == jobID, let manager = self.central else { return }
            self.locateAndConnect(jobID: jobID, manager: manager, targetID: targetID, targetName: targetName)
        } onError: { [weak self] error in
            self?.failJob(jobID: jobID, error: error)
        }
    }

    private func locateAndConnect(
        jobID: UInt64,
        manager: CBCentralManager,
        targetID: UUID?,
        targetName: String?
    ) {
        guard activeJob?.id == jobID else { return }
        if let active = activePeripheral, active.state == .connected,
            matchesTarget(active, name: active.name, targetID: targetID, targetName: targetName)
        {
            connect(peripheral: active, jobID: jobID, manager: manager)
            return
        }
        let connected = manager.retrieveConnectedPeripherals(withServices: advertisedUUIDs)
        if let reuse = connected.first(where: {
            matchesTarget($0, name: $0.name, targetID: targetID, targetName: targetName)
        }) {
            connect(peripheral: reuse, jobID: jobID, manager: manager)
            return
        }
        if let targetID, let known = manager.retrievePeripherals(withIdentifiers: [targetID]).first {
            connect(peripheral: known, jobID: jobID, manager: manager)
            return
        }
        // Fallback: scan and match by UUID or saved device name.
        activeJob?.phase = .finding
        activeScan = true
        manager.scanForPeripherals(
            withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        activeJob?.timeoutItem = schedule(afterMs: 10000) { [weak self] in
            self?.failJob(jobID: jobID, error: ThermalPrintError.printerNotFound)
        }
    }

    private func matchesTarget(
        _ peripheral: CBPeripheral,
        name: String?,
        targetID: UUID?,
        targetName: String?
    ) -> Bool {
        if let targetID, peripheral.identifier == targetID { return true }
        if let targetName, !targetName.isEmpty {
            let trimmedTarget = targetName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let candidate = (name ?? peripheral.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if !candidate.isEmpty && candidate == trimmedTarget { return true }
        }
        return false
    }

    private func connect(peripheral: CBPeripheral, jobID: UInt64, manager: CBCentralManager) {
        guard activeJob?.id == jobID else { return }
        haltScan(notify: false)
        activeJob?.timeoutItem?.cancel()
        activeJob?.phase = .connecting
        activeJob?.peripheral = peripheral
        activePeripheral = peripheral
        peripheral.delegate = self

        let resolvedName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !resolvedName.isEmpty {
            emit(.resolvedDevice(peripheral.identifier, resolvedName))
        }

        if peripheral.state == .connected {
            beginServiceDiscovery(peripheral: peripheral, jobID: jobID)
            return
        }
        activeJob?.timeoutItem = schedule(afterMs: 12000) { [weak self] in
            self?.failJob(jobID: jobID, error: ThermalPrintError.connectionTimedOut)
        }
        manager.connect(peripheral, options: nil)
    }

    private func beginServiceDiscovery(peripheral: CBPeripheral, jobID: UInt64) {
        guard activeJob?.id == jobID else { return }
        activeJob?.timeoutItem?.cancel()
        activeJob?.phase = .discoveringServices
        activeJob?.timeoutItem = schedule(afterMs: 8000) { [weak self] in
            self?.failJob(jobID: jobID, error: ThermalPrintError.serviceNotFound)
        }
        peripheral.discoverServices([serviceUUID])
    }

    private func clearJobTimers(_ state: ActiveJob) {
        state.timeoutItem?.cancel()
        state.bufferTimeoutItem?.cancel()
        state.writeReadyTimeoutItem?.cancel()
        state.paceItem?.cancel()
        state.settleItem?.cancel()
    }

    private func progressFraction(_ state: ActiveJob) -> Double? {
        guard !state.isTestFeed else { return nil }
        let total = max(1, state.job.totalScanlines)
        return min(1, max(0, Double(state.scanlineIndex) / Double(total)))
    }

    private func advancePhase(jobID: UInt64) {
        guard var state = activeJob, state.id == jobID else { return }
        state.timeoutItem?.cancel()
        state.timeoutItem = nil
        switch state.phase {
        case .enablingNotify:
            state.phase = .sendingSetup
            state.setupIndex = 0
            state.scanlineIndex = 0
            state.finishIndex = 0
            activeJob = state
            emit(
                .status(
                    state.isTestFeed
                        ? L10n.text("正在走纸…", "Feeding paper…")
                        : L10n.text("正在打印…", "Printing…"),
                    progressFraction(state),
                    false))
            pumpSending(jobID: jobID)
        default:
            activeJob = state
        }
    }

    private func pumpSending(jobID: UInt64) {
        guard var state = activeJob, state.id == jobID else { return }
        guard !state.userPaused, !state.bufferPaused, !state.waitingWriteReady else { return }
        guard let peripheral = state.peripheral, let writeChar = state.writeChar else {
            failJob(jobID: jobID, error: ThermalPrintError.disconnected)
            return
        }
        if !state.chunkQueue.isEmpty {
            guard peripheral.canSendWriteWithoutResponse else {
                state.waitingWriteReady = true
                state.writeReadyTimeoutItem?.cancel()
                state.writeReadyTimeoutItem = schedule(afterMs: 6000) { [weak self] in
                    self?.failJob(jobID: jobID, error: ThermalPrintError.writeTimeout)
                }
                activeJob = state
                return
            }
            let chunk = state.chunkQueue.removeFirst()
            peripheral.writeValue(chunk, for: writeChar, type: .withoutResponse)
            let isLastChunk = state.chunkQueue.isEmpty
            let nextAction = isLastChunk ? state.postChunkAction : nil
            if isLastChunk { state.postChunkAction = nil }
            let delay = isLastChunk ? state.chunkDelayMs : 4
            activeJob = state
            if let nextAction { nextAction() }
            if delay > 0 {
                activeJob?.paceItem?.cancel()
                activeJob?.paceItem = schedule(afterMs: delay) { [weak self] in
                    self?.pumpSending(jobID: jobID)
                }
            } else {
                pumpSending(jobID: jobID)
            }
            return
        }

        let maxLen = peripheral.maximumWriteValueLength(for: .withoutResponse)
        switch state.phase {
        case .sendingSetup:
            if state.setupIndex < state.job.setupFrames.count {
                let frame = state.job.setupFrames[state.setupIndex]
                state.setupIndex += 1
                state.chunkQueue = X6Protocol.splitChunks(frame, maxWriteLength: maxLen)
                state.chunkDelayMs = 25
                state.postChunkAction = nil
                activeJob = state
                pumpSending(jobID: jobID)
            } else {
                state.phase = state.job.scanlineFrames.isEmpty ? .sendingFinish : .sendingScanlines
                activeJob = state
                pumpSending(jobID: jobID)
            }
        case .sendingScanlines:
            if state.scanlineIndex < state.job.scanlineFrames.count {
                let frame = state.job.scanlineFrames[state.scanlineIndex]
                state.scanlineIndex += 1
                state.chunkQueue = X6Protocol.splitChunks(frame, maxWriteLength: maxLen)
                state.chunkDelayMs = state.job.scanlineDelayMs
                let progress = progressFraction(state)
                state.postChunkAction = { [weak self] in
                    guard let self, self.activeJob?.id == jobID else { return }
                    self.emit(.status(L10n.text("正在打印…", "Printing…"), progress, false))
                }
                activeJob = state
                pumpSending(jobID: jobID)
            } else {
                state.phase = .sendingFinish
                activeJob = state
                pumpSending(jobID: jobID)
            }
        case .sendingFinish:
            if state.finishIndex < state.job.finishFrames.count {
                let frame = state.job.finishFrames[state.finishIndex]
                state.finishIndex += 1
                state.chunkQueue = X6Protocol.splitChunks(frame, maxWriteLength: maxLen)
                state.chunkDelayMs = 30
                state.postChunkAction = nil
                activeJob = state
                pumpSending(jobID: jobID)
            } else {
                state.phase = .settling
                state.settleItem?.cancel()
                let settleMs = state.job.settleDelayMs
                state.settleItem = schedule(afterMs: settleMs) { [weak self] in
                    self?.completeJob(jobID: jobID)
                }
                activeJob = state
                emit(
                    .status(
                        state.isTestFeed
                            ? L10n.text("正在完成走纸…", "Finishing feed…")
                            : L10n.text("正在等待出纸完成…", "Finishing print…"),
                        state.isTestFeed ? nil : 1,
                        false))
            }
        default:
            break
        }
    }

    private func completeJob(jobID: UInt64) {
        guard let state = activeJob, state.id == jobID else { return }
        clearJobTimers(state)
        let isTestFeed = state.isTestFeed
        let peripheral = state.peripheral
        activeJob = nil
        disconnectItem?.cancel()
        if let peripheral, let manager = central, manager.state == .poweredOn,
            peripheral.state == .connected || peripheral.state == .connecting
        {
            manager.cancelPeripheralConnection(peripheral)
        }
        activePeripheral = nil
        emit(.finished(.success(()), cancelled: false, isTestFeed: isTestFeed))
    }

    private func failJob(jobID: UInt64, error: Error) {
        guard let state = activeJob, state.id == jobID else { return }
        haltScan(notify: false)
        clearJobTimers(state)
        let isTestFeed = state.isTestFeed
        let peripheral = state.peripheral
        activeJob = nil
        if let peripheral, let manager = central, manager.state == .poweredOn,
            peripheral.state == .connected || peripheral.state == .connecting
        {
            manager.cancelPeripheralConnection(peripheral)
        }
        if activePeripheral?.identifier == peripheral?.identifier { activePeripheral = nil }
        emit(.finished(.failure(error), cancelled: false, isTestFeed: isTestFeed))
    }

    private func performCancel(notifyCancelled: Bool) {
        haltScan(notify: false)
        disconnectItem?.cancel()
        disconnectItem = nil
        let previous = activeJob
        if let previous { clearJobTimers(previous) }
        activeJob = nil
        currentJobID &+= 1
        let cancelToken = currentJobID

        let peripheral = previous?.peripheral ?? activePeripheral
        if let peripheral, let writeChar = previous?.writeChar, peripheral.state == .connected {
            let maxLen = peripheral.maximumWriteValueLength(for: .withoutResponse)
            for chunk in X6Protocol.splitChunks(X6Protocol.endLattice(), maxWriteLength: maxLen) {
                peripheral.writeValue(chunk, for: writeChar, type: .withoutResponse)
            }
            disconnectItem = schedule(afterMs: X6Protocol.cancelDisconnectDelayMs) { [weak self] in
                guard let self, self.currentJobID == cancelToken else { return }
                self.disconnectItem = nil
                if let manager = self.central, manager.state == .poweredOn,
                    peripheral.state == .connected || peripheral.state == .connecting
                {
                    manager.cancelPeripheralConnection(peripheral)
                }
                if self.activePeripheral?.identifier == peripheral.identifier {
                    self.activePeripheral = nil
                }
            }
        } else if let peripheral, let manager = central, manager.state == .poweredOn,
            peripheral.state == .connected || peripheral.state == .connecting
        {
            manager.cancelPeripheralConnection(peripheral)
            if activePeripheral?.identifier == peripheral.identifier { activePeripheral = nil }
        }
        if notifyCancelled, let previous {
            emit(.finished(.success(()), cancelled: true, isTestFeed: previous.isTestFeed))
        }
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            powerWaitWorkItem?.cancel()
            powerWaitWorkItem = nil
            if let action = pendingPowerAction {
                pendingPowerAction = nil
                action()
            }
        case .unauthorized, .unsupported, .poweredOff:
            powerWaitWorkItem?.cancel()
            powerWaitWorkItem = nil
            pendingPowerAction = nil
            let err = ThermalPrintError.bluetoothUnavailable(central.state)
            if activeScan {
                activeScan = false
                scanWorkItem?.cancel()
                scanWorkItem = nil
                emit(.scanState(false, err.localizedDescription))
            }
            if let jobID = activeJob?.id {
                failJob(jobID: jobID, error: err)
            }
        default:
            break
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi rssiValue: NSNumber
    ) {
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let uuids =
            (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map(\.uuidString) ?? []
        if activeScan && activeJob == nil {
            recordDevice(peripheral, advertisedName: advName, serviceUUIDs: uuids, rssi: rssiValue.intValue)
        }
        if let state = activeJob, state.phase == .finding,
            matchesTarget(
                peripheral, name: advName ?? peripheral.name,
                targetID: state.targetID, targetName: state.targetName)
        {
            connect(peripheral: peripheral, jobID: state.id, manager: central)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard let state = activeJob, state.peripheral?.identifier == peripheral.identifier else { return }
        beginServiceDiscovery(peripheral: peripheral, jobID: state.id)
    }

    func centralManager(
        _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?
    ) {
        guard let state = activeJob, state.peripheral?.identifier == peripheral.identifier else { return }
        let err =
            error.map { ThermalPrintError.bluetoothError($0.localizedDescription) }
            ?? ThermalPrintError.connectionTimedOut
        failJob(jobID: state.id, error: err)
    }

    func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
    ) {
        if activePeripheral?.identifier == peripheral.identifier { activePeripheral = nil }
        guard let state = activeJob, state.peripheral?.identifier == peripheral.identifier else { return }
        if state.phase == .settling && error == nil {
            completeJob(jobID: state.id)
            return
        }
        // Wake paused jobs immediately so the UI never hangs on a lost connection.
        failJob(jobID: state.id, error: ThermalPrintError.disconnected)
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let state = activeJob, state.peripheral?.identifier == peripheral.identifier,
            state.phase == .discoveringServices
        else { return }
        if let error {
            failJob(jobID: state.id, error: ThermalPrintError.bluetoothError(error.localizedDescription))
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
            failJob(jobID: state.id, error: ThermalPrintError.serviceNotFound)
            return
        }
        activeJob?.timeoutItem?.cancel()
        activeJob?.phase = .discoveringCharacteristics
        activeJob?.timeoutItem = schedule(afterMs: 8000) { [weak self] in
            self?.failJob(jobID: state.id, error: ThermalPrintError.characteristicNotFound)
        }
        peripheral.discoverCharacteristics([writeUUID, notifyUUID], for: service)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
    ) {
        guard let state = activeJob, state.peripheral?.identifier == peripheral.identifier,
            state.phase == .discoveringCharacteristics
        else { return }
        if let error {
            failJob(jobID: state.id, error: ThermalPrintError.bluetoothError(error.localizedDescription))
            return
        }
        let chars = service.characteristics ?? []
        guard let writer = chars.first(where: { $0.uuid == writeUUID }),
            let notifier = chars.first(where: { $0.uuid == notifyUUID })
        else {
            failJob(jobID: state.id, error: ThermalPrintError.characteristicNotFound)
            return
        }
        activeJob?.timeoutItem?.cancel()
        activeJob?.writeChar = writer
        activeJob?.notifyChar = notifier
        activeJob?.phase = .enablingNotify
        activeJob?.timeoutItem = schedule(afterMs: 6000) { [weak self] in
            self?.failJob(jobID: state.id, error: ThermalPrintError.notificationFailed)
        }
        peripheral.setNotifyValue(true, for: notifier)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard let state = activeJob, state.peripheral?.identifier == peripheral.identifier,
            state.phase == .enablingNotify, characteristic.uuid == notifyUUID
        else { return }
        if let error {
            failJob(jobID: state.id, error: ThermalPrintError.bluetoothError(error.localizedDescription))
            return
        }
        guard characteristic.isNotifying else {
            failJob(jobID: state.id, error: ThermalPrintError.notificationFailed)
            return
        }
        advancePhase(jobID: state.id)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?
    ) {
        guard error == nil, characteristic.uuid == notifyUUID, let data = characteristic.value,
            let notification = X6Protocol.parseNotification(data),
            var state = activeJob, state.peripheral?.identifier == peripheral.identifier
        else { return }
        switch notification {
        case .bufferFull:
            state.bufferPaused = true
            state.paceItem?.cancel()
            state.paceItem = nil
            state.bufferTimeoutItem?.cancel()
            state.bufferTimeoutItem = schedule(afterMs: 12000) { [weak self] in
                self?.failJob(jobID: state.id, error: ThermalPrintError.bufferTimeout)
            }
            activeJob = state
        case .ready:
            let wasPaused = state.bufferPaused
            state.bufferPaused = false
            state.bufferTimeoutItem?.cancel()
            state.bufferTimeoutItem = nil
            activeJob = state
            if wasPaused && !state.userPaused {
                pumpSending(jobID: state.id)
            }
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard var state = activeJob, state.peripheral?.identifier == peripheral.identifier,
            state.waitingWriteReady
        else { return }
        state.waitingWriteReady = false
        state.writeReadyTimeoutItem?.cancel()
        state.writeReadyTimeoutItem = nil
        activeJob = state
        if !state.userPaused && !state.bufferPaused {
            pumpSending(jobID: state.id)
        }
    }
}

@MainActor final class ThermalPrinterController {
    unowned let machine: Machine
    private(set) var isBusy = false
    private(set) var isPaused = false
    private(set) var progress = 0.0
    private var transport: BLETransport?
    private var hud: ThermalProgressHUD?
    private var activePicker: ThermalPrinterPicker?

    var selectedDeviceID: UUID? { machine.prefs.thermalPrinterID.flatMap(UUID.init(uuidString:)) }
    var selectedDeviceName: String? { machine.prefs.thermalPrinterName }
    var hasSavedPrinter: Bool { selectedDeviceID != nil || !(selectedDeviceName ?? "").isEmpty }
    var density: X6Protocol.Density {
        get { machine.prefs.thermalDensity }
        set { machine.prefs.thermalDensity = newValue }
    }
    var printOnTear: Bool {
        get { machine.prefs.thermalPrintOnTear }
        set { machine.prefs.thermalPrintOnTear = newValue }
    }
    var displayName: String {
        if let name = selectedDeviceName, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        return hasSavedPrinter
            ? L10n.text("已保存的打印机", "Saved printer")
            : L10n.text("未连接", "Not connected")
    }

    init(_ machine: Machine) {
        self.machine = machine
    }

    private func ensureTransport() -> BLETransport {
        if let transport { return transport }
        let driver = BLETransport { [weak self] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.handle(event)
                }
            }
        }
        transport = driver
        return driver
    }

    private func ensureHUD() -> ThermalProgressHUD {
        if let hud { return hud }
        let panel = ThermalProgressHUD(
            onPauseToggle: { [weak self] in self?.togglePause() },
            onCancel: { [weak self] in self?.cancel() })
        hud = panel
        return panel
    }

    private func handle(_ event: TransportEvent) {
        switch event {
        case .devices(let list):
            activePicker?.updateDevices(list)
        case .scanState(let scanning, let message):
            activePicker?.updateScanState(scanning: scanning, message: message)
        case .status(let text, let fraction, let paused):
            isPaused = paused
            if let fraction { progress = fraction }
            ensureHUD().showProgress(
                title: displayName, message: text, progress: fraction, paused: paused)
            machine.settingsWindow?.refresh()
        case .resolvedDevice(let uuid, let name):
            if machine.prefs.thermalPrinterID != uuid.uuidString
                || machine.prefs.thermalPrinterName != name
            {
                machine.prefs.thermalPrinterID = uuid.uuidString
                machine.prefs.thermalPrinterName = name
            }
        case .finished(let result, let cancelled, let isTestFeed):
            isBusy = false
            isPaused = false
            machine.settingsWindow?.refresh()
            if cancelled {
                ensureHUD().showTransient(
                    title: displayName,
                    message: L10n.text("已取消打印", "Print cancelled"),
                    isError: false)
            } else {
                switch result {
                case .success:
                    progress = 1
                    ensureHUD().showTransient(
                        title: displayName,
                        message: isTestFeed
                            ? L10n.text("测试走纸完成", "Test feed complete")
                            : L10n.text("打印完成", "Print complete"),
                        isError: false)
                case .failure(let error):
                    ensureHUD().showTransient(
                        title: displayName,
                        message: error.localizedDescription,
                        isError: true)
                }
            }
        }
    }

    func printCurrentReceipt() {
        guard !isBusy, let paper = machine.printablePaperForThermal else { return }
        printPaper(paper)
    }

    func printPaper(_ paper: Paper) {
        guard !isBusy else { return }
        if !hasSavedPrinter {
            openPicker { [weak self] selected in
                guard selected else { return }
                self?.startPrint(paper.thermalBitmap())
            }
            return
        }
        startPrint(paper.thermalBitmap())
    }

    func printBitmap(_ bitmap: ThermalBitmap) {
        guard !isBusy, hasSavedPrinter else { return }
        startPrint(bitmap)
    }

    private func startPrint(_ bitmap: ThermalBitmap) {
        guard !isBusy, !bitmap.rows.isEmpty else { return }
        isBusy = true
        isPaused = false
        progress = 0
        machine.settingsWindow?.refresh()
        ensureHUD().showProgress(
            title: displayName,
            message: L10n.text("正在连接打印机…", "Connecting to printer…"),
            progress: 0,
            paused: false)
        let job = X6PrintJob.printBitmap(bitmap, density: density)
        ensureTransport().runJob(
            job, isTestFeed: false, targetID: selectedDeviceID, targetName: selectedDeviceName)
    }

    func testFeed() {
        guard !isBusy else { return }
        if !hasSavedPrinter {
            openPicker { [weak self] selected in
                guard selected else { return }
                self?.startTestFeed()
            }
            return
        }
        startTestFeed()
    }

    private func startTestFeed() {
        guard !isBusy else { return }
        isBusy = true
        isPaused = false
        progress = 0
        machine.settingsWindow?.refresh()
        ensureHUD().showProgress(
            title: displayName,
            message: L10n.text("正在连接打印机…", "Connecting to printer…"),
            progress: nil,
            paused: false)
        let job = X6PrintJob.testFeed(density: density)
        ensureTransport().runJob(
            job, isTestFeed: true, targetID: selectedDeviceID, targetName: selectedDeviceName)
    }

    func openPicker(onSelect: ((Bool) -> Void)? = nil) {
        guard !isBusy else { return }
        let driver = ensureTransport()
        let picker = ThermalPrinterPicker(
            currentID: selectedDeviceID,
            onRescan: { driver.startScan() },
            onStopScan: { driver.stopScan() })
        activePicker = picker
        let chosen: DiscoveredThermalDevice? = machine.withModal {
            driver.startScan()
            return picker.runModal()
        }
        driver.stopScan()
        activePicker = nil
        if let chosen {
            machine.prefs.thermalPrinterID = chosen.identifier.uuidString
            machine.prefs.thermalPrinterName = chosen.displayName
            machine.settingsWindow?.refresh()
            onSelect?(true)
        } else {
            onSelect?(false)
        }
    }

    func togglePause() {
        guard isBusy else { return }
        let next = !isPaused
        isPaused = next
        transport?.setPaused(next)
        machine.settingsWindow?.refresh()
    }

    func cancel() {
        guard isBusy else { return }
        transport?.cancelActiveJob()
    }

    func forgetPrinter() {
        guard !isBusy else { return }
        machine.prefs.thermalPrinterID = nil
        machine.prefs.thermalPrinterName = nil
        machine.settingsWindow?.refresh()
    }

    func shutdown() {
        hud?.dismissImmediately()
        transport?.shutdown()
        isBusy = false
        isPaused = false
    }
}

@MainActor
private final class ThermalPrinterPicker: NSObject, NSTableViewDataSource,
    NSTableViewDelegate
{
    private let panel: NSPanel
    private let tableView = NSTableView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let showAllCheckbox = NSButton(
        checkboxWithTitle: L10n.text("显示全部蓝牙设备", "Show all Bluetooth devices"),
        target: nil,
        action: nil)
    private let rescanButton = NSButton(title: L10n.text("重新扫描", "Rescan"), target: nil, action: nil)
    private let selectButton = NSButton(title: L10n.text("连接并保存", "Select"), target: nil, action: nil)
    private let cancelButton = NSButton(title: L10n.text("取消", "Cancel"), target: nil, action: nil)

    private var allDevices = [DiscoveredThermalDevice]()
    private var visibleDevices = [DiscoveredThermalDevice]()
    private var selectedDevice: DiscoveredThermalDevice?
    private let currentID: UUID?
    private let onRescan: () -> Void
    private let onStopScan: () -> Void

    init(currentID: UUID?, onRescan: @escaping () -> Void, onStopScan: @escaping () -> Void) {
        self.currentID = currentID
        self.onRescan = onRescan
        self.onStopScan = onStopScan
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        super.init()
        configureUI()
    }

    private func configureUI() {
        panel.title = L10n.text("选择热敏打印机 (X6)", "Choose Thermal Printer (X6)")
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.center()

        guard let content = panel.contentView else { return }
        let titleLabel = NSTextField(
            labelWithString: L10n.text(
                "搜索附近的 X6 / X6h / Cat 系列蓝牙热敏打印机",
                "Searching for nearby X6 / X6h / Cat Bluetooth thermal printers"))
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.title = L10n.text("设备名称", "Device")
        nameCol.width = 190
        let matchCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("match"))
        matchCol.title = L10n.text("匹配度", "Match")
        matchCol.width = 145
        let rssiCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("rssi"))
        rssiCol.title = L10n.text("信号", "Signal")
        rssiCol.width = 75
        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(matchCol)
        tableView.addTableColumn(rssiCol)
        tableView.rowHeight = 26
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(confirmSelection)

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.documentView = tableView
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        showAllCheckbox.target = self
        showAllCheckbox.action = #selector(toggleShowAll)
        showAllCheckbox.translatesAutoresizingMaskIntoConstraints = false

        rescanButton.target = self
        rescanButton.action = #selector(rescan)
        rescanButton.translatesAutoresizingMaskIntoConstraints = false

        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        selectButton.target = self
        selectButton.action = #selector(confirmSelection)
        selectButton.keyEquivalent = "\r"
        selectButton.isEnabled = false
        selectButton.translatesAutoresizingMaskIntoConstraints = false

        let headerRow = NSStackView(views: [titleLabel, spinner])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let footerRow = NSStackView(views: [rescanButton, NSView(), cancelButton, selectButton])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 8
        footerRow.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(headerRow)
        content.addSubview(statusLabel)
        content.addSubview(scrollView)
        content.addSubview(showAllCheckbox)
        content.addSubview(footerRow)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            headerRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            headerRow.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -16),

            statusLabel.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 4),
            statusLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),

            scrollView.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scrollView.bottomAnchor.constraint(equalTo: showAllCheckbox.topAnchor, constant: -10),

            showAllCheckbox.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            showAllCheckbox.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -12),

            footerRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            footerRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            footerRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
        ])
    }

    func runModal() -> DiscoveredThermalDevice? {
        panel.makeKeyAndOrderFront(nil)
        _ = NSApp.runModal(for: panel)
        panel.orderOut(nil)
        return selectedDevice
    }

    func updateDevices(_ devices: [DiscoveredThermalDevice]) {
        allDevices = devices
        reloadVisible()
    }

    func updateScanState(scanning: Bool, message: String?) {
        if scanning {
            spinner.startAnimation(nil)
            statusLabel.stringValue =
                message ?? L10n.text("正在扫描附近的蓝牙设备…", "Scanning nearby Bluetooth devices…")
        } else {
            spinner.stopAnimation(nil)
            if let message {
                statusLabel.stringValue = message
            } else if visibleDevices.isEmpty {
                statusLabel.stringValue = L10n.text(
                    "未发现匹配设备，可勾选「显示全部蓝牙设备」或重试。",
                    "No matching printers found. Try showing all devices or rescanning.")
            } else {
                statusLabel.stringValue = L10n.text(
                    "已发现 \(visibleDevices.count) 台设备，双击即可选择。",
                    "Found \(visibleDevices.count) device(s). Double-click to select.")
            }
        }
    }

    private func reloadVisible() {
        let prevID =
            tableView.selectedRow >= 0 && tableView.selectedRow < visibleDevices.count
            ? visibleDevices[tableView.selectedRow].identifier : currentID
        let showAll = showAllCheckbox.state == .on
        visibleDevices = showAll ? allDevices : allDevices.filter { $0.score > 0 }
        tableView.reloadData()
        if let prevID, let index = visibleDevices.firstIndex(where: { $0.identifier == prevID }) {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else if !visibleDevices.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        selectButton.isEnabled = tableView.selectedRow >= 0 && tableView.selectedRow < visibleDevices.count
    }

    @objc private func toggleShowAll() {
        reloadVisible()
    }

    @objc private func rescan() {
        onStopScan()
        onRescan()
    }

    @objc private func confirmSelection() {
        let row = tableView.selectedRow
        guard row >= 0 && row < visibleDevices.count else { return }
        selectedDevice = visibleDevices[row]
        NSApp.stopModal(withCode: .OK)
    }

    @objc private func cancel() {
        selectedDevice = nil
        NSApp.stopModal(withCode: .cancel)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visibleDevices.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < visibleDevices.count else { return nil }
        let device = visibleDevices[row]
        let cell = NSTextField(labelWithString: "")
        cell.lineBreakMode = .byTruncatingTail
        cell.font = .systemFont(ofSize: 12)
        switch tableColumn?.identifier.rawValue {
        case "name":
            cell.stringValue = device.displayName
            if device.identifier == currentID { cell.font = .systemFont(ofSize: 12, weight: .semibold) }
        case "match":
            cell.stringValue = device.matchLabel
            cell.textColor = device.score >= 95 ? .systemGreen : .secondaryLabelColor
        case "rssi":
            cell.stringValue = "\(device.rssi) dBm"
            cell.alignment = .right
            cell.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            cell.textColor = .secondaryLabelColor
        default:
            break
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        selectButton.isEnabled = tableView.selectedRow >= 0 && tableView.selectedRow < visibleDevices.count
    }
}

@MainActor private final class ThermalProgressHUD {
    private let panel: NSPanel
    private let titleLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let progressBar = NSProgressIndicator()
    private let pauseButton: NSButton
    private let cancelButton: NSButton
    private let onPauseToggle: () -> Void
    private let onCancel: () -> Void
    private var hideWorkItem: DispatchWorkItem?

    init(onPauseToggle: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.onPauseToggle = onPauseToggle
        self.onCancel = onCancel
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 96),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        pauseButton = NSButton(title: L10n.text("暂停", "Pause"), target: nil, action: nil)
        cancelButton = NSButton(title: L10n.text("取消", "Cancel"), target: nil, action: nil)
        configureUI()
    }

    private func configureUI() {
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        let visual = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 300, height: 96))
        visual.material = .hudWindow
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = 12
        visual.layer?.masksToBounds = true
        visual.autoresizingMask = [.width, .height]

        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.maximumNumberOfLines = 2
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        progressBar.style = .bar
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.translatesAutoresizingMaskIntoConstraints = false

        pauseButton.bezelStyle = .rounded
        pauseButton.controlSize = .small
        pauseButton.target = self
        pauseButton.action = #selector(pauseTapped)
        pauseButton.translatesAutoresizingMaskIntoConstraints = false

        cancelButton.bezelStyle = .rounded
        cancelButton.controlSize = .small
        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        let buttonRow = NSStackView(views: [NSView(), pauseButton, cancelButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 6
        buttonRow.translatesAutoresizingMaskIntoConstraints = false

        visual.addSubview(titleLabel)
        visual.addSubview(statusLabel)
        visual.addSubview(progressBar)
        visual.addSubview(buttonRow)
        panel.contentView = visual

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: visual.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: visual.leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(equalTo: visual.trailingAnchor, constant: -14),

            statusLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            statusLabel.leadingAnchor.constraint(equalTo: visual.leadingAnchor, constant: 14),
            statusLabel.trailingAnchor.constraint(equalTo: visual.trailingAnchor, constant: -14),

            progressBar.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 8),
            progressBar.leadingAnchor.constraint(equalTo: visual.leadingAnchor, constant: 14),
            progressBar.trailingAnchor.constraint(equalTo: visual.trailingAnchor, constant: -14),

            buttonRow.topAnchor.constraint(equalTo: progressBar.bottomAnchor, constant: 8),
            buttonRow.leadingAnchor.constraint(equalTo: visual.leadingAnchor, constant: 14),
            buttonRow.trailingAnchor.constraint(equalTo: visual.trailingAnchor, constant: -14),
            buttonRow.bottomAnchor.constraint(equalTo: visual.bottomAnchor, constant: -10),
        ])
    }

    private func positionTopRight() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let area = screen?.visibleFrame else { return }
        let width = panel.frame.width
        let height = panel.frame.height
        panel.setFrameOrigin(NSPoint(x: area.maxX - width - 16, y: area.maxY - height - 16))
    }

    func showProgress(title: String, message: String, progress: Double?, paused: Bool) {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        titleLabel.stringValue = title
        statusLabel.stringValue = message
        statusLabel.textColor = .secondaryLabelColor
        if let progress {
            progressBar.isIndeterminate = false
            progressBar.doubleValue = progress
            progressBar.stopAnimation(nil)
        } else {
            progressBar.isIndeterminate = true
            progressBar.startAnimation(nil)
        }
        pauseButton.isHidden = false
        cancelButton.isHidden = false
        pauseButton.title = paused ? L10n.text("继续", "Resume") : L10n.text("暂停", "Pause")
        cancelButton.title = L10n.text("取消", "Cancel")
        if !panel.isVisible { positionTopRight() }
        panel.orderFrontRegardless()
    }

    func showTransient(title: String, message: String, isError: Bool) {
        hideWorkItem?.cancel()
        titleLabel.stringValue = title
        statusLabel.stringValue = message
        statusLabel.textColor = isError ? .systemRed : .secondaryLabelColor
        progressBar.isIndeterminate = false
        progressBar.stopAnimation(nil)
        progressBar.doubleValue = isError ? 0 : 1
        pauseButton.isHidden = true
        cancelButton.isHidden = true
        if !panel.isVisible { positionTopRight() }
        panel.orderFrontRegardless()

        let delay: TimeInterval = isError ? 4.0 : 2.2
        let work = DispatchWorkItem { [weak self] in
            self?.panel.orderOut(nil)
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func dismissImmediately() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        panel.orderOut(nil)
    }

    @objc private func pauseTapped() {
        onPauseToggle()
    }

    @objc private func cancelTapped() {
        onCancel()
    }
}
