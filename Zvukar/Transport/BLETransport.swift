import CoreBluetooth
import Foundation

/// BLE klient pro Pi (GATT podle pi/dsp/PROTOKOL.md).
///
/// Vlákna: CoreBluetooth, skládání paketů, dekódování JSON i zápisová fronta běží na vlastní sériové
/// frontě `bleQueue`. Na hlavní vlákno jdou jen hotové zprávy (po dávkách přes `MessagePump`) a změny stavu.
/// `send` nikdy neblokuje: jen zařadí zprávu a vrátí se.
///
/// Zápis: pakety jdou bez potvrzení (writeWithoutResponse) s řízením toku přes
/// `canSendWriteWithoutResponse` / `peripheralIsReady(toSendWriteWithoutResponse:)`, takže zápis nečeká
/// na dvě spojovací periody za paket. Fronta je jedna a sériová, pakety dvou zpráv se nikdy neprokládají.
final class BLETransport: NSObject, DecodingTransport {
    static let serviceUUID = CBUUID(string: "6A7D0001-3C2B-4E8A-9F11-2B5C0A1D7E01")
    static let commandUUID = CBUUID(string: "6A7D0002-3C2B-4E8A-9F11-2B5C0A1D7E01")
    static let stateUUID = CBUUID(string: "6A7D0003-3C2B-4E8A-9F11-2B5C0A1D7E01")
    private static let savedKey = "zvukar.peripheral"

    // callbacky volá transport vždy na hlavním vlákně
    var onMessage: ((Data) -> Void)?
    var onStatus: ((LinkStatus) -> Void)?
    var onIncoming: ((Incoming) -> Void)?

    let bleQueue = DispatchQueue(label: "com.example.zvukar.ble", qos: .userInitiated)
    private let pump = MessagePump()

    // vše níže jen na bleQueue
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var commandChar: CBCharacteristic?
    private var stateChar: CBCharacteristic?
    private var reassembler = Reassembler()
    private var outbox: [Data] = []
    private var writingWithResponse = false
    private var running = false
    private var status: LinkStatus = .scanning {
        didSet {
            guard oldValue != status else { return }
            let s = status
            DispatchQueue.main.async { [weak self] in self?.onStatus?(s) }
        }
    }

    override init() {
        super.init()
        pump.deliver = { [weak self] batch in self?.dispatch(batch) }
    }

    func start() {
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            self.running = true
            if self.central == nil {
                self.central = CBCentralManager(delegate: self, queue: self.bleQueue)
            } else {
                self.connectOrScan()
            }
        }
    }

    func stop() {
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            self.running = false
            self.central?.stopScan()
            if let p = self.peripheral { self.central?.cancelPeripheralConnection(p) }
        }
    }

    /// Neblokuje: rozdělení na pakety i zápis proběhne na bleQueue.
    func send(_ message: Data) {
        bleQueue.async { [weak self] in
            guard let self = self, let p = self.peripheral, self.commandChar != nil, self.status == .ready else { return }
            let maxPacket = p.maximumWriteValueLength(for: .withoutResponse)
            self.outbox.append(contentsOf: Framing.chunk(message, maxPacket: maxPacket))
            self.pumpWrites()
        }
    }

    /// Zapisuje z fronty, dokud to iOS dovolí. Charakteristika bez podpory write-without-response
    /// (starší Pi) spadne na zápis s potvrzením po jednom paketu.
    private func pumpWrites() {
        guard let p = peripheral, let c = commandChar, p.state == .connected else { return }
        if c.properties.contains(.writeWithoutResponse) {
            while !outbox.isEmpty && p.canSendWriteWithoutResponse {
                p.writeValue(outbox.removeFirst(), for: c, type: .withoutResponse)
            }
        } else if !writingWithResponse, !outbox.isEmpty {
            writingWithResponse = true
            p.writeValue(outbox.removeFirst(), for: c, type: .withResponse)
        }
    }

    private func connectOrScan() {
        guard running, let central = central else { return }
        switch central.state {
        case .poweredOn: break
        case .unauthorized: status = .unauthorized; return
        default: status = .bluetoothOff; return
        }
        if let p = peripheral, p.state == .connected || p.state == .connecting {
            return
        }
        // 1) už připojené na úrovni systému, 2) naposledy použité Pi (čeká na dosah bez časového limitu), 3) sken
        if let p = central.retrieveConnectedPeripherals(withServices: [Self.serviceUUID]).first {
            connect(p)
            return
        }
        if let s = UserDefaults.standard.string(forKey: Self.savedKey), let id = UUID(uuidString: s),
           let p = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(p)
        }
        status = peripheral?.state == .connecting ? .connecting : .scanning
        if !central.isScanning {
            central.scanForPeripherals(withServices: [Self.serviceUUID], options: nil)
        }
    }

    private func connect(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        central?.connect(p, options: nil)
        status = .connecting
    }

    private func resetLink() {
        commandChar = nil
        stateChar = nil
        outbox.removeAll()
        writingWithResponse = false
        reassembler = Reassembler()
        pump.reset()
    }

    private func retryLater() {
        bleQueue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self = self, self.status != .ready else { return }
            if let central = self.central, central.state == .poweredOn, !central.isScanning, self.running {
                central.scanForPeripherals(withServices: [Self.serviceUUID], options: nil)
            }
            self.connectOrScan()
        }
    }
}

extension BLETransport: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn {
            resetLink()
            peripheral = nil
        }
        connectOrScan()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        central.stopScan()
        if let old = self.peripheral, old.identifier != peripheral.identifier, old.state != .disconnected {
            central.cancelPeripheralConnection(old)
        }
        connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        central.stopScan()
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.savedKey)
        resetLink()
        status = .connecting
        peripheral.discoverServices([Self.serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        resetLink()
        self.peripheral = nil
        retryLater()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        resetLink()
        status = .scanning
        // čekající connect nemá časový limit: jakmile je Pi zase v dosahu, iOS se připojí samo
        if running { connect(peripheral) }
        retryLater()
    }
}

extension BLETransport: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) else {
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.discoverCharacteristics([Self.commandUUID, Self.stateUUID], for: s)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            if c.uuid == Self.commandUUID { commandChar = c }
            if c.uuid == Self.stateUUID { stateChar = c }
        }
        guard let s = stateChar, commandChar != nil else {
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        peripheral.setNotifyValue(true, for: s)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.stateUUID else { return }
        if characteristic.isNotifying && error == nil {
            status = .ready
        } else {
            central?.cancelPeripheralConnection(peripheral)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.stateUUID, error == nil, let v = characteristic.value else { return }
        // skládání i dekódování tady na bleQueue, na main jde až hotová dávka
        if let msg = reassembler.feed(v) { pump.push(msg) }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        pumpWrites()
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        writingWithResponse = false
        if error != nil {
            // rozpracovaná zpráva je ztracená; zbytek fronty zahodit od dalšího začátku zprávy
            while let first = outbox.first, first.first.map({ $0 & 0x7F }) != 0 { outbox.removeFirst() }
        }
        pumpWrites()
    }
}
