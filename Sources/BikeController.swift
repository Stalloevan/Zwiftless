import Foundation
import CoreBluetooth
import Combine

enum TrainerMode: String, CaseIterable, Identifiable {
    case auto, zwift, erg
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Automatic"
        case .zwift: return "Zwift shifting (trainer)"
        case .erg: return "Power target (ERG)"
        }
    }
}

enum ActiveMode {
    case none, zwift, erg
    var label: String {
        switch self {
        case .none: return "Not controlling"
        case .zwift: return "Zwift shifting"
        case .erg: return "Power-target shifting"
        }
    }
}

struct ControllerInfo: Identifiable {
    let id: UUID
    let name: String
    let connected: Bool
    let lockedToZwift: Bool
}

/// One connected Zwift controller (Click puck).
final class ControllerState {
    let peripheral: CBPeripheral
    let kind: ControllerKind
    var syncRx: CBCharacteristic?
    var lastActivity = Date()
    var resetSentAt: Date?
    var pressed = Set<Shift>()

    init(peripheral: CBPeripheral, kind: ControllerKind) {
        self.peripheral = peripheral
        self.kind = kind
    }
}

private struct PendingWrite {
    let data: Data
    let characteristic: CBCharacteristic
    let tag: String?
}

/// Owns Bluetooth: connects the trainer and the controllers and turns button presses into gear changes.
/// All CoreBluetooth callbacks arrive on the main queue.
final class BikeController: NSObject, ObservableObject {
    static let shared = BikeController()

    // MARK: Published state

    @Published private(set) var bluetoothState: CBManagerState = .unknown
    @Published private(set) var trainerName: String?
    @Published private(set) var trainerConnected = false
    @Published private(set) var activeMode: ActiveMode = .none
    @Published private(set) var controllers: [ControllerInfo] = []
    @Published private(set) var power = 0
    @Published private(set) var cadence = 0
    @Published private(set) var isScanning = false
    @Published private(set) var log: [String] = []

    @Published private(set) var gearIndex: Int {
        didSet { defaults.set(gearIndex, forKey: Keys.gear) }
    }
    /// Grade set by hand for a free ride.
    @Published var grade: Double = 0 {
        didSet { if grade != oldValue && routeGrade == nil { applyGrade() } }
    }
    /// Grade a route is asking for (already scaled by hill difficulty); nil on a free ride.
    @Published private(set) var routeGrade: Double?
    var effectiveGrade: Double { routeGrade ?? grade }
    @Published var riderKg: Double {
        didSet { defaults.set(riderKg, forKey: Keys.riderKg); applyPhysical() }
    }
    @Published var mode: TrainerMode {
        didSet { defaults.set(mode.rawValue, forKey: Keys.mode); if mode != oldValue { configureTrainer() } }
    }
    @Published var swapButtons: Bool {
        didSet { defaults.set(swapButtons, forKey: Keys.swap) }
    }
    @Published var useMetric: Bool {
        didSet { defaults.set(useMetric, forKey: Keys.metric) }
    }

    let bikeKg = 9.0
    var gearCount: Int { ZwiftHub.gearRatios.count }
    var gearRatio: Double { Double(ZwiftHub.gearRatios[gearIndex]) / 10000 }

    /// Speed from cadence and the virtual gear (700x25c wheel, 2.105 m); used for power targets.
    private var cadenceSpeed: Double { Double(cadence) / 60 * gearRatio * 2.105 }

    // MARK: Private state

    private enum Keys {
        static let gear = "gearIndex"
        static let riderKg = "riderKg"
        static let mode = "trainerMode"
        static let swap = "swapButtons"
        static let metric = "useMetric"
        static let trainerID = "trainerID"
        static let controllers = "controllers" // [uuid string: kind raw value]
    }

    private let defaults = UserDefaults.standard
    private var central: CBCentralManager!
    private var trainer: CBPeripheral?
    private var controllerStates: [UUID: ControllerState] = [:]
    private var restoredPeripherals: [CBPeripheral] = []
    private var tickTimer: Timer?

    // Trainer characteristics
    private var zwiftSyncRx: CBCharacteristic?
    private var ftmsControlPoint: CBCharacteristic?
    private var hasFTMSData = false
    private var pendingServiceCount = 0

    // Trainer write queue
    private var writeQueue: [PendingWrite] = []
    private var writeInFlight = false
    private var inFlightToken: UUID?

    // ERG
    private var lastErgTarget = -1
    private var lastErgSent = Date.distantPast
    private var lastHubData = Date.distantPast

    private override init() {
        let d = UserDefaults.standard
        let savedGear = d.object(forKey: Keys.gear) as? Int ?? 11
        gearIndex = min(max(savedGear, 0), ZwiftHub.gearRatios.count - 1)
        riderKg = d.object(forKey: Keys.riderKg) as? Double ?? 80
        mode = TrainerMode(rawValue: d.string(forKey: Keys.mode) ?? "") ?? .auto
        swapButtons = d.bool(forKey: Keys.swap)
        useMetric = d.object(forKey: Keys.metric) as? Bool ?? (Locale.current.measurementSystem != .us)
        super.init()
        central = CBCentralManager(
            delegate: self,
            queue: nil,
            options: [
                CBCentralManagerOptionRestoreIdentifierKey: "ZwiftlessCentral",
                CBCentralManagerOptionShowPowerAlertKey: true,
            ]
        )
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    /// Simulator only: pretend a trainer and Click are connected, to check the screens.
    /// Launch arguments: -demo route|free|idle -tab history|settings
    var demoMode: Bool {
        #if targetEnvironment(simulator)
        return defaults.string(forKey: "demo") != nil
        #else
        return false
        #endif
    }

    func startDemo() {
        guard demoMode, let kind = defaults.string(forKey: "demo") else { return }
        bluetoothState = .poweredOn
        trainerName = "KICKR CORE 2"
        trainerConnected = true
        controllers = [
            ControllerInfo(id: UUID(), name: "Zwift Click (right)", connected: true, lockedToZwift: false),
            ControllerInfo(id: UUID(), name: "Zwift Click (left)", connected: true, lockedToZwift: true),
        ]
        power = 1048
        cadence = 104
        if RideStore.shared.rides.isEmpty {
            for daysAgo in [0, 2, 5, 12, 40, 200] {
                let samples = (0..<1800).map { t in
                    RideSample(t: t, p: 170 + Int(50 * sin(Double(t) / 90)), c: 85, s: 8, d: Double(t) * 8,
                               e: 100 + 30 * sin(Double(t) / 200), g: 12)
                }
                RideStore.shared.save(summary: RideSummary(
                    id: UUID(), date: Date().addingTimeInterval(Double(-daysAgo) * 86400 - 60), routeName: "Rolling Hills",
                    duration: 1800, distance: 14400, elevationGain: 180, avgPower: 170, maxPower: 220,
                    avgCadence: 85, energyKJ: 306), samples: samples)
            }
        }
        RideTracker.shared.select(kind == "free" ? nil : BuiltInRoutes.all.first)
        if kind != "idle" { RideTracker.shared.start() }
    }

    // MARK: Public actions

    func shift(_ direction: Shift) {
        let next = min(max(gearIndex + (direction == .up ? 1 : -1), 0), gearCount - 1)
        guard next != gearIndex else { return }
        gearIndex = next
        applyGear()
        StatsDisplays.refresh(urgent: true)
    }

    /// Called by the ride tracker as you move along a route. Pass nil to go back to the hand-set grade.
    func setRouteGrade(_ value: Double?) {
        let rounded = value.map { ($0 * 10).rounded() / 10 }
        guard rounded != routeGrade else { return }
        routeGrade = rounded
        applyGrade()
    }

    func startScan() {
        guard central.state == .poweredOn, !isScanning else { return }
        isScanning = true
        addLog("Searching for trainer and controllers…")
        central.scanForPeripherals(withServices: nil, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            self?.stopScan()
        }
    }

    func stopScan() {
        guard isScanning else { return }
        central.stopScan()
        isScanning = false
    }

    func forgetDevices() {
        stopScan()
        let toDrop = Array(controllerStates.values.map { $0.peripheral }) + [trainer].compactMap { $0 }
        controllerStates.removeAll()
        trainer = nil
        resetTrainerState()
        trainerName = nil
        trainerConnected = false
        defaults.removeObject(forKey: Keys.trainerID)
        defaults.removeObject(forKey: Keys.controllers)
        for p in toDrop { central.cancelPeripheralConnection(p) }
        refreshControllers()
        addLog("Forgot paired devices")
        startScan()
    }

    // MARK: Pairing

    private var savedControllers: [String: Int] {
        get { defaults.dictionary(forKey: Keys.controllers) as? [String: Int] ?? [:] }
        set { defaults.set(newValue, forKey: Keys.controllers) }
    }

    private var savedTrainerID: UUID? {
        get { defaults.string(forKey: Keys.trainerID).flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: Keys.trainerID) }
    }

    private func attachTrainer(_ p: CBPeripheral) {
        guard trainer?.identifier != p.identifier else { return }
        trainer = p
        p.delegate = self
        trainerName = p.name ?? "Trainer"
        savedTrainerID = p.identifier
        addLog("Trainer: \(trainerName ?? "?")")
        connectOrSetUp(p)
    }

    private func attachController(_ p: CBPeripheral, kind: ControllerKind) {
        guard controllerStates[p.identifier] == nil else { return }
        controllerStates[p.identifier] = ControllerState(peripheral: p, kind: kind)
        p.delegate = self
        var saved = savedControllers
        saved[p.identifier.uuidString] = kind.rawValue
        savedControllers = saved
        addLog("Controller: \(kind.name)")
        refreshControllers()
        connectOrSetUp(p)
    }

    private func connectOrSetUp(_ p: CBPeripheral) {
        if p.state == .connected {
            didConnect(p)
        } else {
            central.connect(p, options: nil)
        }
    }

    /// Reconnects to remembered devices. A pending connect never times out, so the phone links up
    /// whenever the trainer or a Click wakes, even with the app in the background.
    private func reconnectKnown() {
        var known = restoredPeripherals
        restoredPeripherals = []
        var ids = savedControllers.keys.compactMap(UUID.init(uuidString:))
        if let t = savedTrainerID { ids.append(t) }
        for p in central.retrievePeripherals(withIdentifiers: ids) where !known.contains(where: { $0.identifier == p.identifier }) {
            known.append(p)
        }
        let kinds = savedControllers
        for p in known {
            if p.identifier == savedTrainerID {
                attachTrainer(p)
            } else if let raw = kinds[p.identifier.uuidString], let kind = ControllerKind(rawValue: raw) {
                attachController(p, kind: kind)
            }
        }
        if trainer == nil || controllerStates.isEmpty {
            startScan()
        }
    }

    private func refreshControllers() {
        controllers = controllerStates.values
            .sorted { $0.kind.rawValue < $1.kind.rawValue }
            .map {
                ControllerInfo(
                    id: $0.peripheral.identifier,
                    name: $0.kind.name,
                    connected: $0.peripheral.state == .connected,
                    lockedToZwift: $0.kind.isLockedToZwift
                )
            }
    }

    // MARK: Trainer control

    private func resetTrainerState() {
        zwiftSyncRx = nil
        ftmsControlPoint = nil
        hasFTMSData = false
        pendingServiceCount = 0
        writeQueue.removeAll()
        writeInFlight = false
        inFlightToken = nil
        activeMode = .none
        lastErgTarget = -1
        power = 0
        cadence = 0
    }

    private func configureTrainer() {
        guard let trainer, trainer.state == .connected, pendingServiceCount == 0 else { return }
        writeQueue.removeAll()
        let wantZwift = mode == .zwift || (mode == .auto && zwiftSyncRx != nil)
        if wantZwift, let rx = zwiftSyncRx {
            activeMode = .zwift
            addLog("Using the trainer's built-in Zwift shifting")
            enqueue(ZwiftHub.rideOn, to: rx)
            enqueue(ZwiftHub.infoRequest, to: rx)
            enqueue(ZwiftHub.fullSimulation(gradePercent: effectiveGrade), to: rx)
            enqueue(ZwiftHub.physical(ratioX10000: ZwiftHub.gearRatios[gearIndex], bikeKg: bikeKg, riderKg: riderKg), to: rx)
            // The trainer ignores gear commands until it has had an incline command.
            enqueue(ZwiftHub.incline(gradePercent: effectiveGrade), to: rx, tag: "incline")
            applyGear()
        } else if let cp = ftmsControlPoint {
            if wantZwift { addLog("Trainer has no Zwift shifting service; using power targets instead") }
            activeMode = .erg
            addLog("Using power-target shifting (ERG)")
            enqueue(FTMS.requestControl, to: cp)
            enqueue(FTMS.startResume, to: cp)
            updateErgTarget(force: true)
        } else {
            activeMode = .none
            addLog("Trainer has no controllable service")
        }
    }

    private func applyGear() {
        switch activeMode {
        case .zwift:
            guard let rx = zwiftSyncRx else { return }
            enqueue(ZwiftHub.gear(ZwiftHub.gearRatios[gearIndex]), to: rx, tag: "gear")
            enqueue(ZwiftHub.gearRequest, to: rx, tag: "gearRequest")
        case .erg:
            updateErgTarget(force: true)
        case .none:
            break
        }
    }

    private func applyGrade() {
        switch activeMode {
        case .zwift:
            enqueue(ZwiftHub.incline(gradePercent: effectiveGrade), to: zwiftSyncRx, tag: "incline")
        case .erg:
            updateErgTarget(force: true)
        case .none:
            break
        }
    }

    private func applyPhysical() {
        guard activeMode == .zwift else {
            if activeMode == .erg { updateErgTarget(force: true) }
            return
        }
        enqueue(
            ZwiftHub.physical(ratioX10000: ZwiftHub.gearRatios[gearIndex], bikeKg: bikeKg, riderKg: riderKg),
            to: zwiftSyncRx,
            tag: "physical"
        )
    }

    /// Power a rider would need at this cadence, virtual gear and grade (used when the trainer can't shift itself).
    private func ergTarget() -> Int {
        guard cadence >= 20 else { return 50 }
        let v = cadenceSpeed
        let mass = riderKg + bikeKg
        let theta = atan(effectiveGrade / 100)
        let climbAndRoll = mass * 9.81 * (sin(theta) + 0.004 * cos(theta))
        let aero = 0.5 * 1.225 * 0.32 * v * v
        let watts = v * (climbAndRoll + aero)
        return Int(min(max(watts, 30), 1200).rounded())
    }

    private func updateErgTarget(force: Bool) {
        guard activeMode == .erg, let cp = ftmsControlPoint else { return }
        let target = ergTarget()
        let stale = Date().timeIntervalSince(lastErgSent) > 2
        guard force || abs(target - lastErgTarget) >= 3 || stale else { return }
        lastErgTarget = target
        lastErgSent = Date()
        enqueue(FTMS.targetPower(target), to: cp, tag: "power")
    }

    // MARK: Write queue

    private func enqueue(_ data: Data, to characteristic: CBCharacteristic?, tag: String? = nil) {
        guard let characteristic else { return }
        if let tag { writeQueue.removeAll { $0.tag == tag } }
        writeQueue.append(PendingWrite(data: data, characteristic: characteristic, tag: tag))
        pumpWrites()
    }

    private func pumpWrites() {
        guard !writeInFlight, let p = trainer, p.state == .connected, !writeQueue.isEmpty else { return }
        let next = writeQueue[0]
        if next.characteristic.properties.contains(.write) {
            writeQueue.removeFirst()
            writeInFlight = true
            let token = UUID()
            inFlightToken = token
            p.writeValue(next.data, for: next.characteristic, type: .withResponse)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.inFlightToken == token else { return }
                self.writeInFlight = false
                self.inFlightToken = nil
                self.pumpWrites()
            }
        } else if p.canSendWriteWithoutResponse {
            writeQueue.removeFirst()
            p.writeValue(next.data, for: next.characteristic, type: .withoutResponse)
            writeInFlight = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.writeInFlight = false
                self?.pumpWrites()
            }
        }
        // Otherwise wait for peripheralIsReady(toSendWriteWithoutResponse:).
    }

    // MARK: Controllers

    private func handleController(_ state: ControllerState, data: Data, fromAsync: Bool) {
        if fromAsync {
            state.lastActivity = Date()
            state.resetSentAt = nil
        }
        guard let pressed = ZwiftControls.pressedShifts(data, kind: state.kind) else { return }
        let newlyPressed = pressed.subtracting(state.pressed)
        state.pressed = pressed
        for direction in newlyPressed {
            shift(swapButtons ? direction.opposite : direction)
        }
    }

    private func writeToController(_ state: ControllerState, _ data: Data) {
        guard let rx = state.syncRx, state.peripheral.state == .connected else { return }
        let type: CBCharacteristicWriteType = rx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        state.peripheral.writeValue(data, for: rx, type: type)
    }

    /// Runs every second in the foreground, and on every trainer update in the background.
    private func tick() {
        let now = Date()
        RideTracker.shared.update(power: power, cadence: cadence, now: now)
        StatsDisplays.refresh(urgent: false)
        for state in controllerStates.values where state.kind.needsKeepAlive && state.peripheral.state == .connected {
            if let sent = state.resetSentAt {
                if now.timeIntervalSince(sent) > 15 {
                    addLog("\(state.kind.name) didn't come back after reset; reconnecting")
                    state.resetSentAt = nil
                    state.lastActivity = now
                    central.cancelPeripheralConnection(state.peripheral)
                }
            } else if now.timeIntervalSince(state.lastActivity) > 55, state.syncRx != nil {
                state.resetSentAt = now
                writeToController(state, ZwiftControls.reset)
            }
        }
    }

    // MARK: Log

    func addLog(_ message: String) {
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        log.append("\(stamp)  \(message)")
        if log.count > 300 { log.removeFirst(log.count - 300) }
    }
}

// MARK: - CBCentralManagerDelegate

extension BikeController: CBCentralManagerDelegate {
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        restoredPeripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if demoMode { return }
        bluetoothState = central.state
        if central.state == .poweredOn {
            reconnectKnown()
        } else {
            isScanning = false
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let manufacturer = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        if let kind = ControllerKind.from(manufacturerData: manufacturer) {
            attachController(peripheral, kind: kind)
        } else if trainer == nil {
            let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
            let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? ""
            if services.contains(FTMSUUID.service) || name.uppercased().contains("KICKR") {
                attachTrainer(peripheral)
            }
        }
        // Click v2 has two pucks, so keep looking a little while after the first controller.
        if trainer != nil && controllerStates.count >= 2 { stopScan() }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        didConnect(peripheral)
    }

    fileprivate func didConnect(_ peripheral: CBPeripheral) {
        if peripheral.identifier == trainer?.identifier {
            trainerConnected = true
            resetTrainerState()
            addLog("Trainer connected")
            StatsDisplays.refresh(urgent: true)
            peripheral.discoverServices([FTMSUUID.service] + ZwiftUUID.services)
        } else if let state = controllerStates[peripheral.identifier] {
            state.lastActivity = Date()
            state.resetSentAt = nil
            state.pressed = []
            addLog("\(state.kind.name) connected")
            refreshControllers()
            peripheral.discoverServices(ZwiftUUID.services)
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        handleDrop(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        handleDrop(peripheral)
    }

    private func handleDrop(_ peripheral: CBPeripheral) {
        if peripheral.identifier == trainer?.identifier {
            trainerConnected = false
            resetTrainerState()
            addLog("Trainer disconnected; will reconnect when it's back")
            StatsDisplays.refresh(urgent: true)
            central.connect(peripheral, options: nil)
        } else if let state = controllerStates[peripheral.identifier] {
            state.syncRx = nil
            state.pressed = []
            refreshControllers()
            addLog("\(state.kind.name) disconnected; will reconnect")
            central.connect(peripheral, options: nil)
        }
    }
}

// MARK: - CBPeripheralDelegate

extension BikeController: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        if peripheral.identifier == trainer?.identifier {
            pendingServiceCount = services.count
            if services.isEmpty { addLog("Trainer exposed no usable services") }
        }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let characteristics = service.characteristics ?? []
        if peripheral.identifier == trainer?.identifier {
            for c in characteristics {
                switch c.uuid {
                case ZwiftUUID.syncRx:
                    zwiftSyncRx = c
                case ZwiftUUID.async, ZwiftUUID.syncTx:
                    peripheral.setNotifyValue(true, for: c)
                case FTMSUUID.controlPoint:
                    ftmsControlPoint = c
                    peripheral.setNotifyValue(true, for: c)
                case FTMSUUID.indoorBikeData:
                    hasFTMSData = true
                    peripheral.setNotifyValue(true, for: c)
                default:
                    break
                }
            }
            pendingServiceCount = max(0, pendingServiceCount - 1)
            if pendingServiceCount == 0 { configureTrainer() }
        } else if let state = controllerStates[peripheral.identifier] {
            for c in characteristics {
                switch c.uuid {
                case ZwiftUUID.syncRx:
                    state.syncRx = c
                case ZwiftUUID.async, ZwiftUUID.syncTx:
                    peripheral.setNotifyValue(true, for: c)
                default:
                    break
                }
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            addLog("Subscribe failed (\(characteristic.uuid)): \(error.localizedDescription)")
            return
        }
        // Say "RideOn" once the controller is listening, which starts the button stream.
        if characteristic.uuid == ZwiftUUID.async, let state = controllerStates[peripheral.identifier] {
            writeToController(state, ZwiftControls.rideOn)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value, !data.isEmpty else { return }
        if let state = controllerStates[peripheral.identifier] {
            handleController(state, data: data, fromAsync: characteristic.uuid == ZwiftUUID.async)
            return
        }
        guard peripheral.identifier == trainer?.identifier else { return }
        switch characteristic.uuid {
        case FTMSUUID.indoorBikeData:
            let parsed = FTMS.parseIndoorBikeData(data)
            if let c = parsed.cadence { cadence = Int(c.rounded()) }
            // Prefer the trainer's own Zwift riding data for power when it is arriving.
            if let p = parsed.power, Date().timeIntervalSince(lastHubData) > 3 { power = p }
            updateErgTarget(force: false)
        case ZwiftUUID.async:
            if let riding = ZwiftHub.parseRidingData(data) {
                lastHubData = Date()
                if let p = riding.power { power = p }
                if let c = riding.cadence, !hasFTMSData { cadence = c }
            }
        case FTMSUUID.controlPoint:
            // Response: 0x80, request opcode, result (1 = success).
            let b = [UInt8](data)
            if b.count >= 3, b[0] == 0x80, b[2] != 0x01 {
                addLog("Trainer rejected command 0x\(String(b[1], radix: 16)) (code \(b[2]))")
            }
        default:
            break
        }
        tick()
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral.identifier == trainer?.identifier else { return }
        if let error { addLog("Trainer write failed: \(error.localizedDescription)") }
        writeInFlight = false
        inFlightToken = nil
        pumpWrites()
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if peripheral.identifier == trainer?.identifier { pumpWrites() }
    }
}
