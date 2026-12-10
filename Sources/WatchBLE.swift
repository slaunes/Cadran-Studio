// SPDX-License-Identifier: AGPL-3.0-only
import Combine
import CoreBluetooth
import Foundation

@MainActor
final class WatchBLE: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate,
                      @preconcurrency CBPeripheralDelegate {
    @Published private(set) var devices: [CBPeripheral] = []
    @Published private(set) var isSearching = false
    @Published private(set) var status: String?

    private static let service = CBUUID(string: "FE95")
    private static let beaconServices = [service, CBUUID(string: "FDAB")]
    private static let notifyUUID = CBUUID(string: "005E")
    private static let writeUUID = CBUUID(string: "005F")

    private var manager: CBCentralManager?
    private var profileAddress: Data?
    private var sawNonconnectableWatch = false
    private var peripheral: CBPeripheral?
    private var cancelling: Set<UUID> = []
    private var notifyCharacteristic: CBCharacteristic?
    private var writeCharacteristic: CBCharacteristic?
    private var maximumWriteLength = 0
    private var writes: [Data] = []
    private var setupTimer: Timer?
    private var writeTimer: Timer?
    private var writeDeadline: TimeInterval = 0
    private var readyHandler: ((Int) -> Void)?
    private var receiveHandler: ((Data) -> Void)?
    private var failureHandler: ((String) -> Void)?

    private struct WriteError: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    func search(profileAddress: String? = nil) {
        guard peripheral == nil else { return }
        stopSearch()
        self.profileAddress = profileAddress.flatMap(Self.addressBytes)
        devices = []
        sawNonconnectableWatch = false
        if profileAddress != nil, self.profileAddress == nil {
            status = "L’adresse Bluetooth de la fiche de la montre est invalide."
            return
        }
        isSearching = true
        status = "Recherche de la Redmi Watch 6 en Bluetooth…"
        startSetupTimer(after: 12)
        if let manager {
            centralManagerDidUpdateState(manager)
        } else {
            manager = CBCentralManager(delegate: self, queue: nil,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
    }

    func connect(to selected: CBPeripheral, ready: @escaping (Int) -> Void,
                 received: @escaping (Data) -> Void, failure: @escaping (String) -> Void) {
        guard let candidate = devices.first(where: { $0.identifier == selected.identifier }),
              let manager, manager.state == .poweredOn else {
            failure("La montre n’est plus disponible. Relance la recherche Bluetooth.")
            return
        }
        cancel()
        peripheral = candidate
        readyHandler = ready
        receiveHandler = received
        failureHandler = failure
        status = "Ouverture de la connexion Bluetooth…"
        startSetupTimer(after: 20)
        if !cancelling.contains(candidate.identifier) {
            manager.connect(candidate)
        }
    }

    func send(_ bytes: [UInt8]) throws {
        guard peripheral?.state == .connected, maximumWriteLength > 0 else {
            throw WriteError("La connexion Bluetooth à la montre est interrompue.")
        }
        guard bytes.count <= maximumWriteLength else {
            throw WriteError("Ce paquet dépasse la limite Bluetooth de \(maximumWriteLength) octets.")
        }
        guard !bytes.isEmpty else { return }
        guard writes.count < 256 else {
            throw WriteError("La file d’envoi Bluetooth est pleine.")
        }
        writes.append(Data(bytes))
        flushWrites()
    }

    func cancel() {
        stopSearch()
        stopSetupTimer()
        writeTimer?.invalidate()
        writeTimer = nil
        readyHandler = nil
        receiveHandler = nil
        failureHandler = nil
        writes.removeAll()
        maximumWriteLength = 0
        notifyCharacteristic = nil
        writeCharacteristic = nil
        status = nil

        let peer = peripheral
        peripheral = nil
        peer?.delegate = nil
        if let peer, let manager, manager.state == .poweredOn,
           peer.state != .disconnected, cancelling.insert(peer.identifier).inserted {
            manager.cancelPeripheralConnection(peer)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            guard isSearching, !central.isScanning else { return }
            if profileAddress == nil {
                for connected in central.retrieveConnectedPeripherals(withServices: [Self.service])
                    where Self.supportsName(connected.name ?? "") {
                    add(connected)
                }
            }
            // The name and the service data can arrive in separate advertisements.
            central.scanForPeripherals(withServices: nil,
                                       options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            return
        case .unknown, .resetting:
            cancelling.removeAll()
            if peripheral == nil { return }
        default:
            break
        }
        cancelling.removeAll()
        let message: String
        switch central.state {
        case .poweredOff: message = "Active le Bluetooth du Mac pour rechercher la montre."
        case .unauthorized: message = "Autorise Cadran Studio dans Réglages Système › Confidentialité et sécurité › Bluetooth."
        case .unsupported: message = "Le Bluetooth basse consommation est indisponible sur ce Mac."
        default: message = "La connexion Bluetooth du Mac est indisponible. Réessaie dans un instant."
        }
        devices = []
        if peripheral != nil {
            fail(message)
        } else {
            stopSearch()
            status = message
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard isSearching else { return }
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let names = [localName, peripheral.name].compactMap { $0 }
        if names.contains(where: Self.isExcludedName) {
            devices.removeAll { $0.identifier == peripheral.identifier }
            return
        }
        if let profileAddress {
            guard Self.advertisement(advertisementData, matches: profileAddress) else { return }
        } else {
            guard names.contains(where: Self.supportsName) else { return }
        }
        if (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue == false {
            sawNonconnectableWatch = true
            return
        }
        add(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral, !cancelling.contains(peripheral.identifier) else { return }
        status = "Recherche du service Xiaomi FE95…"
        peripheral.delegate = self
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if resumeAfterCancellation(central, peripheral: peripheral) { return }
        guard peripheral === self.peripheral else { return }
        fail("Impossible d’ouvrir la connexion Bluetooth à la montre.", error: error)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if resumeAfterCancellation(central, peripheral: peripheral) { return }
        guard peripheral === self.peripheral else { return }
        let message = maximumWriteLength > 0 ? "La montre a fermé la connexion Bluetooth."
            : "La montre a fermé la connexion pendant sa préparation. \(status ?? "")"
        fail(message, error: error)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        if let error { return fail("Impossible de lire les services de la montre.", error: error) }
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
            return fail("La montre est connectée mais le service Xiaomi FE95 est absent.")
        }
        status = "Recherche des canaux du service Xiaomi…"
        peripheral.discoverCharacteristics([Self.notifyUUID, Self.writeUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === self.peripheral, service.uuid == Self.service else { return }
        if let error { return fail("Impossible de lire les canaux du service Xiaomi.", error: error) }
        guard let notify = service.characteristics?.first(where: { $0.uuid == Self.notifyUUID }),
              !notify.properties.intersection([.notify, .indicate, .notifyEncryptionRequired, .indicateEncryptionRequired]).isEmpty,
              let write = service.characteristics?.first(where: { $0.uuid == Self.writeUUID }),
              write.properties.contains(.writeWithoutResponse) else {
            return fail("Le service Xiaomi ne propose pas les canaux de réception et d’envoi attendus.")
        }
        notifyCharacteristic = notify
        writeCharacteristic = write
        status = "Activation des notifications de la montre…"
        peripheral.setNotifyValue(true, for: notify)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral === self.peripheral, characteristic === notifyCharacteristic else { return }
        if let error { return fail("Impossible d’activer les notifications de la montre.", error: error) }
        guard characteristic.isNotifying else { return fail("Les notifications de la montre sont désactivées.") }
        let limit = peripheral.maximumWriteValueLength(for: .withoutResponse)
        guard limit > 0 else { return fail("La montre ne permet pas l’envoi de données Bluetooth.") }
        stopSetupTimer()
        maximumWriteLength = limit
        let ready = readyHandler
        readyHandler = nil
        status = nil
        ready?(limit)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic === notifyCharacteristic, maximumWriteLength > 0 else { return }
        if let error { return fail("Erreur pendant la réception Bluetooth.", error: error) }
        if let data = characteristic.value, !data.isEmpty { receiveHandler?(data) }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        flushWrites()
    }

    private func add(_ candidate: CBPeripheral) {
        guard !devices.contains(where: { $0.identifier == candidate.identifier }) else { return }
        devices.append(candidate)
    }

    private func resumeAfterCancellation(_ central: CBCentralManager, peripheral: CBPeripheral) -> Bool {
        guard cancelling.remove(peripheral.identifier) != nil else { return false }
        if let pending = self.peripheral, peripheral.identifier == pending.identifier {
            central.connect(pending)
        }
        return true
    }

    private func flushWrites() {
        guard let peripheral, peripheral.state == .connected, let writeCharacteristic else { return }
        let startingCount = writes.count
        while !writes.isEmpty, peripheral.canSendWriteWithoutResponse {
            peripheral.writeValue(writes.removeFirst(), for: writeCharacteristic, type: .withoutResponse)
        }
        if writes.isEmpty {
            writeTimer?.invalidate()
            writeTimer = nil
        } else if writeTimer == nil {
            writeDeadline = ProcessInfo.processInfo.systemUptime + 8
            let timer = Timer(timeInterval: 0.4, target: self, selector: #selector(checkWrites(_:)),
                              userInfo: nil, repeats: true)
            writeTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else if writes.count < startingCount {
            writeDeadline = ProcessInfo.processInfo.systemUptime + 8
        }
    }

    @objc private func checkWrites(_ timer: Timer) {
        guard writeTimer === timer else { return }
        // CoreBluetooth may restore its write allowance without delivering a new callback.
        flushWrites()
        if writeTimer != nil, ProcessInfo.processInfo.systemUptime >= writeDeadline {
            fail("La montre n’accepte plus les écritures Bluetooth. Réessaie la connexion.")
        }
    }

    private func startSetupTimer(after seconds: TimeInterval) {
        let timer = Timer(timeInterval: seconds, target: self, selector: #selector(setupTimedOut(_:)),
                          userInfo: nil, repeats: false)
        setupTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopSetupTimer() {
        setupTimer?.invalidate()
        setupTimer = nil
    }

    @objc private func setupTimedOut(_ timer: Timer) {
        guard setupTimer === timer else { return }
        if isSearching {
            stopSearch()
            if !devices.isEmpty {
                status = nil
            } else if sawNonconnectableWatch {
                status = "La montre a été repérée, mais elle n’accepte pas de connexion Bluetooth pour le moment."
            } else if manager?.state != .poweredOn {
                status = "Le Bluetooth du Mac n’a pas démarré dans le délai."
            } else {
                status = "Aucune Redmi Watch 6 repérée en Bluetooth. Rapproche-la du Mac et relance la recherche."
            }
        } else if peripheral != nil {
            fail("La montre n’a pas répondu dans le délai. \(status ?? "")")
        }
    }

    private func stopSearch() {
        guard isSearching else { return }
        if let manager, manager.state == .poweredOn, manager.isScanning { manager.stopScan() }
        isSearching = false
        stopSetupTimer()
    }

    private func fail(_ message: String, error: Error? = nil) {
        let failure = failureHandler
        cancel()
        let detail = error.map { "\(message) \($0.localizedDescription)" } ?? message
        status = detail
        failure?(detail)
    }

    nonisolated private static func supportsName(_ name: String) -> Bool {
        name.range(of: #"(?i)^\s*redmi\s+watch\s+6(?:\s+nfc)?(?:[\s_-]+[0-9a-f]{4})?\s*$"#,
                   options: .regularExpression) != nil
    }

    nonisolated private static func isExcludedName(_ name: String) -> Bool {
        name.range(of: #"(?i)\bredmi[\s_-]+watch[\s_-]+6[\s_-]+(?:active|lite)\b"#,
                   options: .regularExpression) != nil
    }

    nonisolated static func addressBytes(_ string: String) -> Data? {
        let digits = string.filter { !":- ".contains($0) }
        guard digits.utf8.count == 12, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        let bytes = stride(from: 0, to: 12, by: 2).compactMap {
            UInt8(digits.dropFirst($0).prefix(2), radix: 16)
        }
        return Data(bytes)
    }

    static func advertisement(_ advertisement: [String: Any], matches address: Data?) -> Bool {
        guard let address else { return false }
        let reversed = Data(address.reversed())
        let data = advertisement[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] ?? [:]
        func containsAddress(_ bytes: Data) -> Bool {
            bytes.range(of: address) != nil || bytes.range(of: reversed) != nil
        }
        let advertisedServices = advertisement[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let hasBeacon = beaconServices.contains { advertisedServices.contains($0) || data[$0] != nil }
        if hasBeacon, data.values.contains(where: { containsAddress($0) }) { return true }
        guard let manufacturer = advertisement[CBAdvertisementDataManufacturerDataKey] as? Data,
              manufacturer.count >= 8 else { return false }
        let isXiaomi = manufacturer.prefix(2).elementsEqual([0x8f, 0x03])
        return (hasBeacon || isXiaomi) && containsAddress(manufacturer.dropFirst(2))
    }
}
