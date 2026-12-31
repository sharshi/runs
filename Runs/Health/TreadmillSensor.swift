#if TREADMILE
import CoreBluetooth
import Foundation
import Observation

/// Talks to the sensor on the treadmill over Bluetooth. The sensor keeps count by itself,
/// so the phone only has to be nearby when you calibrate or save a run.
@MainActor @Observable
final class TreadmillSensor: NSObject {
    enum Link: Equatable { case off, searching, connected, unavailable(String) }
    struct Problem: LocalizedError { var errorDescription: String? }

    private(set) var link = Link.off
    private(set) var status: TreadmillStatus?
    /// When `status` arrived, which dates the run.
    private(set) var statusAt = Date.now
    /// Which unit to look for, by its Bluetooth name. The Watch only ever wants the treadmill's.
    private(set) var machine = MachineProfile(rawValue: UserDefaults.standard.integer(forKey: "treadmileMachine")) ?? .treadmill

    /// Travel per pulse in meters. The unit keeps its own, so one machine's figure can't end up on another.
    var circumference: Double { status?.circumference ?? 0.16 }

    /// Called for every status, about once a second. The Watch counts distance from it.
    @ObservationIgnored var onStatus: (@MainActor (TreadmillStatus) -> Void)?
    /// A made-up run is playing instead of a sensor.
    private(set) var demo = false
    @ObservationIgnored private var feed: Task<Void, Never>?
    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var control: CBCharacteristic?
    @ObservationIgnored private var wanted = false
    @ObservationIgnored private var chunk: CheckedContinuation<TreadmillLogChunk?, Never>?

    private static let service = CBUUID(string: "7A1E0001-5C1D-4B8E-9F2A-3D6C2B9A7E10")
    private static let statusID = CBUUID(string: "7A1E0002-5C1D-4B8E-9F2A-3D6C2B9A7E10")
    private static let controlID = CBUUID(string: "7A1E0003-5C1D-4B8E-9F2A-3D6C2B9A7E10")
    private static let logID = CBUUID(string: "7A1E0004-5C1D-4B8E-9F2A-3D6C2B9A7E10")

    /// Asks for Bluetooth the first time, so it's only called once you open the treadmill screen.
    func start() {
        guard !demo else { return }
        wanted = true
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) } else { scan() }
    }

    func stop() {
        feed?.cancel()
        demo = false
        wanted = false
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        forget()
        link = .off
    }

    /// Stands in for a sensor, sending a status a second just as one would.
    func startDemo() {
        stop()
        demo = true
        link = .connected
        let began = Date.now
        feed = Task {
            while !Task.isCancelled {
                let new = TreadmillDemo.status(at: Date.now.timeIntervalSince(began))
                status = new; statusAt = .now; onStatus?(new)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func endDemo() {
        stop()
        start()
    }

    private func scan() {
        guard wanted, peripheral == nil, central?.state == .poweredOn else { return }
        link = .searching
        central?.scanForPeripherals(withServices: [Self.service])
    }

    private func forget() {
        peripheral = nil
        drop()
    }

    private func drop() {
        control = nil; status = nil
        chunk?.resume(returning: nil); chunk = nil
    }

    func send(_ command: TreadmillCommand) {
        // Clearing the run is how a demo ends. Nothing else means anything without a sensor.
        if demo { if case .reset = command { endDemo() }; return }
        guard let peripheral, let control else { return }
        peripheral.writeValue(command.data, for: control, type: .withResponse)
    }

    func calibrate(_ meters: Double) { send(.circumference(meters: meters)) }

    /// Drops the unit in hand and looks for the one on another machine.
    func look(for new: MachineProfile) {
        guard new != machine else { return }
        remember(new)
        let wasWanted = wanted
        stop()
        if wasWanted { start() }
    }

    /// Tells the connected unit it's now on another machine. It takes that name, and that machine's settings.
    func move(to new: MachineProfile) {
        remember(new)
        send(.profile(new))
    }

    private func remember(_ new: MachineProfile) {
        machine = new
        UserDefaults.standard.set(new.rawValue, forKey: "treadmileMachine")
    }

    /// The sensor's 10 second counts for the current run, fetched a few at a time.
    func counts() async throws -> [Int] {
        if demo { return TreadmillDemo.counts(at: status?.elapsed ?? 0) }
        var out: [Int] = []
        while true {
            let from = out.count
            guard let next = await request(from: from), next.from == from else { throw Problem(errorDescription: "The sensor stopped answering. Try again.") }
            out += next.counts
            if out.count >= next.total || next.counts.isEmpty { return out }
        }
    }

    private func request(from: Int) async -> TreadmillLogChunk? {
        guard control != nil, chunk == nil else { return nil }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            chunk?.resume(returning: nil); chunk = nil
        }
        defer { timeout.cancel() }
        return await withCheckedContinuation { chunk = $0; send(.log(from: from)) }
    }
}

// The manager runs on the main queue, so every callback is already on the main actor.
extension TreadmillSensor: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            guard !demo else { return }
            switch central.state {
            case .poweredOn: scan()
            case .poweredOff: forget(); link = .unavailable("Bluetooth is off.")
            case .unauthorized: link = .unavailable("Allow Bluetooth for this app in Settings.")
            case .unsupported: link = .unavailable("This device has no Bluetooth.")
            default: break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover found: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        MainActor.assumeIsolated {
            guard advertisementData[CBAdvertisementDataLocalNameKey] as? String == machine.advertisedName else { return }
            central.stopScan()
            peripheral = found
            found.delegate = self
            central.connect(found)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        MainActor.assumeIsolated { p.discoverServices([Self.service]) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { forget(); scan() }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard wanted, p == peripheral else { return }
            // A pending connection waits as long as it takes, and works better than scanning when the screen is off.
            drop(); link = .searching
            central.connect(p)
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            for service in p.services ?? [] { p.discoverCharacteristics([Self.statusID, Self.controlID, Self.logID], for: service) }
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            for c in service.characteristics ?? [] {
                if c.uuid == Self.controlID { control = c } else { p.setNotifyValue(true, for: c) }
            }
            if control != nil { link = .connected }
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard let data = c.value else { return }
            if c.uuid == Self.statusID, let new = TreadmillStatus(data) { status = new; statusAt = .now; onStatus?(new) }
            if c.uuid == Self.logID, let new = TreadmillLogChunk(data) { chunk?.resume(returning: new); chunk = nil }
        }
    }
}
#endif
