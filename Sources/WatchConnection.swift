// SPDX-License-Identifier: AGPL-3.0-only
// Bluetooth transport for Xiaomi watches. See NOTICE and COPYING.
import SwiftUI
import Security
import CoreBluetooth
import IOBluetooth

/// Owns one RFCOMM channel for a diagnostic or an authenticated transfer.
final class WatchProbe: NSObject, IOBluetoothRFCOMMChannelDelegate {
    private static let redmiSerialChannel: BluetoothRFCOMMChannelID = 5
    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var transfer: BTTransfer?
    private var started = false
    private var requestedVersion = false
    private var received: [UInt8] = []
    private var deadline: Timer?
    private var canRecoverChannel = false
    private var reconnecting: (() -> Void)?
    private var completion: ((String, Bool) -> Void)?
    private var failure = "La montre ne répond pas. Rapproche-la du Mac et réessaie."

    static func supports(_ name: String) -> Bool {
        let pattern = #"(?i)\bredmi\s+watch\s+6\b(?!\s+(?:active|lite)\b)"#
        return name.range(of: pattern, options: .regularExpression) != nil
    }

    // SPP V1 is used for discovery even on watches that subsequently negotiate V2.
    // Wire format documented by Gadgetbridge and github.com/calinhoria/watchface-installer.
    static func version(in bytes: [UInt8]) -> UInt8? {
        guard bytes.count >= 12 else { return nil }
        for i in 0...(bytes.count - 12) where bytes[i] == 0xba {
            guard bytes[i + 1] == 0xdc, bytes[i + 2] == 0xfe, bytes[i + 3] & 15 == 0 else { continue }
            let length = Int(bytes[i + 5]) + Int(bytes[i + 6]) * 256
            let end = i + 7 + length
            guard length >= 4, end < bytes.count, bytes[end] == 0xef, bytes[i + 10] > 0 else { continue }
            return bytes[i + 10]
        }
        return nil
    }

    func prepare(face: Data?, key: [UInt8], progress: @escaping (String, Double?) -> Void) throws {
        transfer = try BTTransfer(face: face, key: key, send: { [weak self] frame in
            guard let self, let channel = self.channel, self.completion != nil else {
                throw BTFailure("Connexion interrompue.")
            }
            let mtu = Int(channel.getMTU())
            guard mtu > 0 else { throw BTFailure("Canal Bluetooth indisponible.") }
            for start in stride(from: 0, to: frame.count, by: mtu) {
                var chunk = Array(frame[start..<min(start + mtu, frame.count)])
                let result = chunk.withUnsafeMutableBytes { raw in
                    channel.writeSync(raw.baseAddress!, length: UInt16(raw.count))
                }
                guard result == kIOReturnSuccess else { throw BTFailure("Échec de l’écriture Bluetooth (\(result)).") }
            }
        }, progress: progress, finish: { [weak self] text, success in
            self?.finish(text, success: success)
        })
    }

    @objc private func tick() {
        do { try transfer?.tick() }
        catch { finish(error.localizedDescription) }
    }

    func start(on device: IOBluetoothDevice, redmiWatch6: Bool = false,
               reconnecting: (() -> Void)? = nil,
               completion: @escaping (String, Bool) -> Void) {
        self.completion = completion
        self.device = device
        self.reconnecting = reconnecting
        canRecoverChannel = redmiWatch6
        waitForChannel()
        if redmiWatch6 {
            // This model exposes its Xiaomi serial transport on RFCOMM channel 5.
            // Its SDP lookup can time out even when the channel opens directly.
            open(on: device, id: Self.redmiSerialChannel)
            return
        }
        let status = device.performSDPQuery(self)
        if status != kIOReturnSuccess { fail("Recherche de services impossible", status) }
    }

    @objc private func timedOut() {
        if !recoverChannel() { finish(failure) }
    }

    private func waitForChannel() {
        deadline?.invalidate()
        deadline = Timer.scheduledTimer(timeInterval: 20, target: self, selector: #selector(timedOut),
                                        userInfo: nil, repeats: false)
    }

    private func recoverChannel() -> Bool {
        guard canRecoverChannel, !requestedVersion, let device,
              device.isPaired(), device.isConnected() else { return false }
        canRecoverChannel = false
        closeChannel()
        // A failed RFCOMM open can leave the ACL up with a stale serial channel.
        // Let this watch's link settle before trying its original channel once more.
        guard device.closeConnection() == kIOReturnSuccess else { return false }
        reconnecting?()
        deadline?.invalidate()
        deadline = Timer.scheduledTimer(timeInterval: 10, target: self, selector: #selector(reopenChannel),
                                        userInfo: nil, repeats: false)
        return true
    }

    @objc private func reopenChannel() {
        guard completion != nil, let device else { return }
        waitForChannel()
        open(on: device, id: Self.redmiSerialChannel)
    }

    @objc(sdpQueryComplete:status:)
    func sdpQueryComplete(_ device: IOBluetoothDevice, status: IOReturn) {
        guard completion != nil, device === self.device else { return }
        guard status == kIOReturnSuccess else { return fail("Montre inaccessible", status) }
        var id: BluetoothRFCOMMChannelID = 0
        guard let service = device.getServiceRecord(for: IOBluetoothSDPUUID(uuid16: 0x1101)),
              service.getRFCOMMChannelID(&id) == kIOReturnSuccess, id > 0 else {
            return finish("La montre ne propose pas de service série Bluetooth (SPP) au Mac.")
        }
        open(on: device, id: id)
    }

    private func open(on device: IOBluetoothDevice, id: BluetoothRFCOMMChannelID) {
        failure = "La montre n’a pas ouvert le canal série. Affiche son écran de jumelage et confirme tout code correspondant."
        var opened: IOBluetoothRFCOMMChannel?
        let result = device.openRFCOMMChannelAsync(&opened, withChannelID: id, delegate: self)
        channel = opened
        guard result == kIOReturnSuccess else { return failChannelOpen("Ouverture du canal impossible", result) }
        if let opened, opened.isOpen() { channelOpened(opened, status: kIOReturnSuccess) }
    }

    func rfcommChannelOpenComplete(_ sender: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        guard let sender else { return }
        // macOS may call the delegate before it returns the channel reference.
        DispatchQueue.main.async { [weak self] in self?.channelOpened(sender, status: status) }
    }

    private func channelOpened(_ sender: IOBluetoothRFCOMMChannel, status: IOReturn) {
        guard completion != nil, sender === channel, !requestedVersion else { return }
        guard status == kIOReturnSuccess else { return failChannelOpen("Canal Bluetooth refusé", status) }
        requestedVersion = true
        failure = "Canal RFCOMM ouvert. La montre n’a pas indiqué sa version du protocole Xiaomi."
        var query: [UInt8] = [0xba, 0xdc, 0xfe, 0, 0xc0, 3, 0, 0, 0, 0, 0xef]
        let result = query.withUnsafeMutableBytes { raw in
            sender.writeSync(raw.baseAddress!, length: UInt16(raw.count))
        }
        if result != kIOReturnSuccess { fail("Lecture de la version impossible", result) }
    }

    func rfcommChannelData(_ sender: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length: Int) {
        guard completion != nil, let sender, sender === channel, let pointer, length > 0 else { return }
        let data = Array(UnsafeRawBufferPointer(start: pointer, count: length))
        do {
            if started {
                try transfer?.receive(data)
                return
            }
            guard length <= 4096 - received.count else { return finish(failure) }
            received += data
            guard let version = Self.version(in: received) else { return }
            guard let transfer else {
                return finish("La montre a répondu sur le canal RFCOMM \(sender.getID()). Protocole Xiaomi SPP v\(version).", success: true)
            }
            started = true
            deadline?.invalidate()
            deadline = Timer.scheduledTimer(timeInterval: 0.015, target: self, selector: #selector(tick),
                                            userInfo: nil, repeats: true)
            try transfer.start(version: version)
        } catch { finish(error.localizedDescription) }
    }

    func rfcommChannelClosed(_ sender: IOBluetoothRFCOMMChannel!) {
        guard let sender, sender === channel else { return }
        finish("La montre a fermé la connexion avant la fin de l’opération.")
    }

    private func fail(_ reason: String, _ status: IOReturn) {
        let code = String(format: "0x%08X", UInt32(bitPattern: status))
        finish("\(reason) (\(code)). Vérifie que la montre est à proximité et disponible.")
    }

    private func failChannelOpen(_ reason: String, _ status: IOReturn) {
        // RFCOMM DLCI already exists.
        if status != 0x38f || !recoverChannel() { fail(reason, status) }
    }

    private func finish(_ message: String, success: Bool = false) {
        guard let callback = completion else { return }
        cancel()
        callback(message, success)
    }

    func cancel() {
        completion = nil
        deadline?.invalidate()
        deadline = nil
        reconnecting = nil
        canRecoverChannel = false
        closeChannel()
        device = nil
        transfer = nil
    }

    private func closeChannel() {
        let previousChannel = channel
        channel = nil
        previousChannel?.setDelegate(nil)
        previousChannel?.close()
    }
}

private enum WatchKeychain {
    static func query(_ address: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Cadran Studio — Xiaomi AuthKey",
         kSecAttrAccount as String: address]
    }

    static func load(_ address: String) -> String? {
        var request = query(address)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ value: String, for address: String) -> Bool {
        let request = query(address)
        let fields = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(request as CFDictionary, fields as CFDictionary)
        if status != errSecItemNotFound { return status == errSecSuccess }
        var insert = request
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        insert[kSecValueData as String] = Data(value.utf8)
        return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
    }
}

struct WatchConnectionView: View {
    enum Transport: String, CaseIterable {
        case ble = "Bluetooth Low Energy"
        case classic = "Bluetooth classique"
    }

    let makeFace: () throws -> Data
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ble = WatchBLE()
    @StateObject private var discovery = WatchDiscovery()
    @State private var transport = Transport.classic
    @State private var profiles: [FitnessImport] = []
    @State private var profileAddress = ""
    @State private var classicDevices: [IOBluetoothDevice] = []
    @State private var classicSelection = ""
    @State private var bleSelection: UUID?
    @State private var key = ""
    @State private var remember = false
    @State private var progress: Double?
    @State private var activity = ""
    @State private var installing = false
    @State private var message = ""
    @State private var success = false
    @State private var pairing = false
    @State private var probe: WatchProbe?
    @State private var bleSession: UUID?
    @State private var bleTransfer: BTTransfer?
    @State private var bleTimer: Timer?

    private var profile: FitnessImport? { profiles.first { $0.address == profileAddress } }
    private var selectedBLE: CBPeripheral? { ble.devices.first { $0.identifier == bleSelection } }
    private var selectedClassic: IOBluetoothDevice? {
        classicDevices.first { $0.addressString == classicSelection }
    }
    private var classicPairingAddress: String? {
        guard transport == .classic, discovery.canUseClassic, !searching else { return nil }
        if let selectedClassic { return selectedClassic.isPaired() ? nil : selectedClassic.addressString }
        return profile?.address
    }
    private var keyAccount: String? {
        if transport == .ble { return bleSelection?.uuidString }
        return (selectedClassic?.addressString ?? profile?.address).map(FitnessImport.canonical)
    }
    private var ready: Bool {
        guard !pairing else { return false }
        if transport == .ble { return selectedBLE != nil }
        return discovery.canUseClassic && (profile != nil || selectedClassic?.isPaired() == true)
    }
    private var searching: Bool { transport == .ble ? ble.isSearching : discovery.isSearching }
    private var busy: Bool { probe != nil || bleSession != nil }
    private var permissionDenied: Bool { [.denied, .restricted].contains(CBManager.authorization) }
    private var status: String? {
        if !message.isEmpty { return message }
        if transport == .ble { return ble.status }
        if let status = discovery.status { return status }
        if permissionDenied { return "Autorise Cadran Studio dans Confidentialité et sécurité → Bluetooth." }
        if discovery.radio == .poweredOff { return "Active le Bluetooth du Mac." }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Envoyer à la montre", systemImage: "applewatch.radiowaves.left.and.right")
                .font(.title2.bold())
            Text("Importe la fiche Mi Fitness pour envoyer un cadran à ta Redmi Watch 6. Si le Mac doit être jumelé, ouvre Connecter un nouveau téléphone sur la montre.")
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button("Importer depuis Mi Fitness…", systemImage: "folder") { chooseFolder() }
                    Spacer()
                    if profile != nil {
                        Button("Retirer la fiche") {
                            profiles = []
                            profileAddress = ""
                        }
                    }
                }
                .disabled(pairing)
                if let profile {
                    if profiles.count > 1 {
                        Picker("Fiche", selection: $profileAddress) {
                            ForEach(profiles, id: \.address) { item in
                                Text(item.name + " · " + item.address.suffix(5)).tag(item.address)
                            }
                        }
                        .disabled(pairing)
                    }
                    Label(profile.name + " · " + profile.address.suffix(5) + "  —  clé trouvée", systemImage: "key.fill")
                        .foregroundStyle(.green).fontWeight(.medium)
                }
                Picker("Connexion", selection: $transport) {
                    ForEach(Transport.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .disabled(pairing)
                HStack {
                    watchPicker
                    Spacer()
                    Button("Rechercher", systemImage: "magnifyingglass") { search() }
                        .disabled(searching || (transport == .classic && !discovery.canUseClassic))
                }
                .disabled(pairing)
                if let address = classicPairingAddress {
                    PairWatch(address: address, inProgress: $pairing, onPaired: refreshClassic).id(address)
                }
                if ready {
                    SecureField("Clé Xiaomi (32 caractères hexadécimaux)", text: $key)
                        .textFieldStyle(.roundedBorder)
                    if !key.isEmpty && BTTransfer.parseKey(key) == nil {
                        Text("Utilise les 32 caractères de la clé, de 0 à 9 et de A à F.")
                            .foregroundStyle(.orange).font(.caption)
                    }
                    Toggle("Mémoriser dans le trousseau du Mac", isOn: $remember)
                        .toggleStyle(.checkbox)
                }
            }
            .disabled(busy || searching)
            if busy || searching {
                if let progress, busy {
                    ProgressView(value: progress) {
                        Text(activity)
                    } currentValueLabel: {
                        Text(progress, format: .percent.precision(.fractionLength(0)))
                    }
                } else {
                    ProgressView(busy ? (bleSession == nil ? activity : ble.status ?? activity) : "Recherche de la montre…")
                        .controlSize(.small)
                }
            } else if let status {
                Label(status, systemImage: success ? "checkmark.circle.fill" : "info.circle")
                    .foregroundStyle(success ? Color.green : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Divider()
            HStack {
                Button("Réglages Bluetooth") { openBluetoothSettings() }.disabled(busy || pairing)
                Spacer()
                if busy || searching {
                    Button("Annuler") {
                        let wasBusy = busy
                        cancelConnection()
                        if searching { discovery.cancel(); discovery.activate() }
                        message = wasBusy && installing ? "Envoi interrompu." : "Opération interrompue."
                    }.keyboardShortcut(.cancelAction)
                } else {
                    if ready { Button("Tester la connexion") { run(install: false) } }
                    Button("Fermer") { dismiss() }.keyboardShortcut(.cancelAction)
                    if ready {
                        Button("Installer le cadran") { run(install: true) }
                            .keyboardShortcut(.defaultAction)
                            .disabled(BTTransfer.parseKey(key) == nil)
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 570)
        .onChange(of: transport) { _, selected in
            message = ""
            success = false
            if selected == .classic {
                discovery.activate()
            } else {
                discovery.cancel()
                if profile != nil { search() }
            }
            loadKey()
        }
        .onChange(of: ble.devices.map(\.identifier)) { _, identifiers in
            if !identifiers.contains(where: { $0 == bleSelection }) { bleSelection = identifiers.first }
        }
        .onChange(of: bleSelection) { _, _ in selectionChanged() }
        .onChange(of: classicSelection) { _, _ in selectionChanged() }
        .onChange(of: profileAddress) { _, _ in
            selectionChanged()
            if transport == .ble {
                bleSelection = nil
                search()
            } else {
                refreshClassic()
            }
        }
        .onChange(of: discovery.canUseClassic) { _, _ in refreshClassic() }
        .onChange(of: discovery.isSearching) { _, active in
            if !active { refreshClassic() }
        }
        .onAppear {
            if transport == .classic { discovery.activate() }
        }
        .onDisappear {
            cancelConnection()
            discovery.cancel()
        }
    }

    @ViewBuilder private var watchPicker: some View {
        if transport == .ble && !ble.devices.isEmpty {
            Picker("Montre", selection: $bleSelection) {
                ForEach(ble.devices, id: \.identifier) { device in
                    let name = device.name ?? profile?.name ?? "Redmi Watch 6"
                    let label = ble.devices.count > 1 ? name + " · " + device.identifier.uuidString.suffix(4) : name
                    Text(label).tag(Optional(device.identifier))
                }
            }
        } else if transport == .classic && !classicDevices.isEmpty {
            Picker("Montre", selection: $classicSelection) {
                ForEach(classicDevices, id: \.addressString) { device in
                    Text(device.nameOrAddress ?? "Redmi Watch 6").tag(device.addressString ?? "")
                }
            }
        } else {
            Text("Redmi Watch 6").fontWeight(.medium)
        }
    }

    private func openBluetoothSettings() {
        let pane = permissionDenied ? "com.apple.preference.security?Privacy_Bluetooth" : "com.apple.BluetoothSettings"
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choisis le dossier numéroté de Mi Fitness qui contient VirtualDevice_registerList."
        panel.prompt = "Lire la fiche"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            profiles = try FitnessImport.read(url)
            let address = profiles.first?.address ?? ""
            if address == profileAddress { loadKey(); search() } else { profileAddress = address }
        } catch {
            success = false
            message = error.localizedDescription
        }
    }

    private func loadKey() {
        if let profile {
            key = profile.key
            remember = false
        } else if let stored = storedKey() {
            key = stored
            remember = true
        } else {
            key = ""
            remember = false
        }
    }

    private func storedKey() -> String? {
        if let account = keyAccount, let stored = WatchKeychain.load(account) { return stored }
        if transport == .classic, let legacy = selectedClassic?.addressString { return WatchKeychain.load(legacy) }
        return nil
    }

    private func selectionChanged() {
        message = ""
        success = false
        loadKey()
    }

    private func search() {
        message = ""
        success = false
        if transport == .ble {
            ble.search(profileAddress: profile?.address)
        } else {
            discovery.search()
        }
    }

    private func refreshClassic() {
        guard transport == .classic, discovery.canUseClassic else {
            classicDevices = []
            classicSelection = ""
            return
        }
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        var seen = Set<String>()
        classicDevices = (paired + discovery.devices).filter { device in
            guard let raw = device.addressString else { return false }
            let address = FitnessImport.canonical(raw)
            let matches = profile.map { address == $0.address } ?? WatchProbe.supports(device.name ?? "")
            return matches && seen.insert(address).inserted
        }
        if !classicDevices.contains(where: { $0.addressString == classicSelection }) {
            classicSelection = classicDevices.first?.addressString ?? ""
        }
    }

    private func run(install: Bool) {
        guard ready, !busy, !searching else { return }
        let secret = BTTransfer.parseKey(key)
        guard !install || secret != nil else { return }
        success = false
        message = ""
        installing = install
        progress = nil
        activity = "Connexion à la montre…"
        do {
            let face = install ? try makeFace() : nil
            if transport == .ble, let selectedBLE {
                try runBLE(on: selectedBLE, face: face, key: secret)
            } else if transport == .classic {
                let address = profile?.address.replacingOccurrences(of: ":", with: "-")
                guard let device = selectedClassic ?? address.flatMap({ IOBluetoothDevice(addressString: $0) }) else {
                    throw BTFailure("Le Mac n’a pas pu identifier la montre dans la fiche Mi Fitness.")
                }
                try runClassic(on: device, face: face, key: secret)
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func runClassic(on device: IOBluetoothDevice, face: Data?, key: [UInt8]?) throws {
        let check = WatchProbe()
        if let key { try check.prepare(face: face, key: key, progress: updateProgress) }
        probe = check
        check.start(on: device, redmiWatch6: true, reconnecting: {
            updateProgress("Reconnexion à la montre…", nil)
        }) { result, passed in
            probe = nil
            report(result, success: passed)
        }
    }

    private func runBLE(on device: CBPeripheral, face: Data?, key: [UInt8]?) throws {
        let session = UUID()
        let transfer = try key.map { key in
            try BTTransfer(face: face, key: key, send: ble.send, progress: updateProgress) { result, passed in
                finishBLE(session, result, success: passed)
            }
        }
        bleTransfer = transfer
        bleSession = session
        ble.connect(to: device, ready: { writeLength in
            guard bleSession == session else { return }
            guard let transfer = bleTransfer else {
                finishBLE(session, "La connexion Bluetooth Low Energy à la montre est établie.", success: true)
                return
            }
            do {
                try transfer.startBLE(maxWriteLength: writeLength)
                guard bleSession == session else { return }
                let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
                    MainActor.assumeIsolated {
                        guard bleSession == session else { return }
                        do { try bleTransfer?.tick() }
                        catch { finishBLE(session, error.localizedDescription, success: false) }
                    }
                }
                bleTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            } catch { finishBLE(session, error.localizedDescription, success: false) }
        }, received: { data in
            guard bleSession == session else { return }
            do { try bleTransfer?.receive(Array(data)) }
            catch { finishBLE(session, error.localizedDescription, success: false) }
        }, failure: { reason in
            finishBLE(session, reason, success: false)
        })
    }

    private func updateProgress(_ text: String, _ amount: Double?) {
        activity = text
        progress = amount
    }

    private func finishBLE(_ session: UUID, _ result: String, success: Bool) {
        guard bleSession == session else { return }
        cancelConnection()
        report(result, success: success)
    }

    private func report(_ result: String, success passed: Bool) {
        message = result
        success = passed
        if installing, passed, remember, let account = keyAccount, !WatchKeychain.save(key, for: account) {
            message += " Le trousseau n’a pas pu enregistrer la clé."
        }
    }

    private func cancelConnection() {
        probe?.cancel()
        probe = nil
        bleSession = nil
        bleTimer?.invalidate()
        bleTimer = nil
        bleTransfer = nil
        ble.cancel()
    }
}
