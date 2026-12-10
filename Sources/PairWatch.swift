import SwiftUI
import IOBluetooth

struct PairWatch: View {
    let address: String
    @Binding var inProgress: Bool
    let onPaired: () -> Void
    @StateObject private var pairing = WatchPairing()
    @State private var pin = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch pairing.step {
            case .idle:
                Button("Jumeler avec ce Mac") {
                    pin = ""
                    pairing.start(address: address, onPaired: onPaired)
                }
                if let error = pairing.error {
                    Text(error).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .waiting:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("En attente de la montre…")
                    Spacer()
                    cancelButton
                }
            case .compare(let code):
                Text("Le même code s’affiche-t-il sur la montre et le Mac ?")
                Text(code).font(.title2.monospacedDigit().bold())
                HStack {
                    Button("Les codes correspondent") { pairing.confirm() }
                    Button("Codes différents") { pairing.cancel() }
                }
            case .passkey(let code):
                Text("Saisis ce code sur la montre.")
                Text(code).font(.title2.monospacedDigit().bold())
                cancelButton
            case .pin:
                HStack {
                    SecureField("Code PIN de la montre", text: $pin)
                    Button("Valider") {
                        pairing.reply(pin: pin)
                        pin = ""
                    }
                    .disabled(!(1...16).contains(pin.utf8.count))
                    cancelButton
                }
            }
        }
        .onChange(of: address) { _, _ in
            pairing.cancel()
            pin = ""
        }
        .onChange(of: pairing.isActive) { _, active in inProgress = active }
        .onDisappear {
            pairing.cancel()
            pin = ""
            inProgress = false
        }
    }

    private var cancelButton: some View {
        Button("Annuler") {
            pairing.cancel()
            pin = ""
        }
    }
}

private final class WatchPairing: NSObject, ObservableObject, IOBluetoothDevicePairDelegate {
    enum Step { case idle, waiting, compare(String), passkey(String), pin }
    @Published private(set) var step = Step.idle
    @Published private(set) var error: String?
    private var request: IOBluetoothDevicePair?
    private var timeout: Timer?
    private var completion: (() -> Void)?

    var isActive: Bool { request != nil }

    func start(address: String, onPaired: @escaping () -> Void) {
        guard request == nil else { return }
        error = nil
        let digits = address.filter { !":- ".contains($0) }
        guard digits.utf8.count == 12, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            error = "Adresse Bluetooth invalide. Vérifie la fiche de la montre."
            return
        }
        let formatted = stride(from: 0, to: 12, by: 2).map {
            String(digits.dropFirst($0).prefix(2))
        }.joined(separator: "-")
        guard let device = IOBluetoothDevice(addressString: formatted) else {
            error = "Le Mac ne reconnaît pas cette adresse Bluetooth."
            return
        }
        if device.isPaired() {
            onPaired()
            return
        }
        guard let pair = IOBluetoothDevicePair(device: device) else {
            error = "Jumelage indisponible. Vérifie le Bluetooth du Mac."
            return
        }
        request = pair
        completion = onPaired
        pair.delegate = self
        step = .waiting
        timeout = Timer.scheduledTimer(timeInterval: 60, target: self, selector: #selector(timedOut),
                                       userInfo: nil, repeats: false)
        let result = pair.start()
        if result != kIOReturnSuccess { fail(result) }
    }

    func confirm() {
        guard case .compare = step else { return }
        step = .waiting
        request?.replyUserConfirmation(true)
    }

    func reply(pin: String) {
        guard case .pin = step, (1...16).contains(pin.utf8.count) else { return }
        var code = BluetoothPINCode()
        withUnsafeMutableBytes(of: &code) { $0.copyBytes(from: pin.utf8) }
        step = .waiting
        request?.replyPINCode(pin.utf8.count, pinCode: &code)
    }

    func cancel() {
        let active = request
        active?.delegate = nil
        if case .compare = step { active?.replyUserConfirmation(false) }
        active?.stop()
        clear()
        error = nil
    }

    private func clear() {
        timeout?.invalidate()
        timeout = nil
        request?.delegate = nil
        request = nil
        completion = nil
        step = .idle
    }

    @objc private func timedOut() {
        cancel()
        error = "La montre ne répond pas. Rapproche-la du Mac et relance le jumelage."
    }

    private func fail(_ result: IOReturn) {
        let code = String(format: "0x%08X", UInt32(bitPattern: result))
        cancel()
        error = "Échec du jumelage (\(code)). Vérifie que la montre est disponible et que le Bluetooth du Mac est activé."
    }

    func devicePairingUserConfirmationRequest(_ sender: Any!, numericValue: BluetoothNumericValue) {
        guard let request, sender as? IOBluetoothDevicePair === request else { return }
        step = .compare(String(format: "%06u", numericValue))
    }

    func devicePairingUserPasskeyNotification(_ sender: Any!, passkey: BluetoothPasskey) {
        guard let request, sender as? IOBluetoothDevicePair === request else { return }
        step = .passkey(String(format: "%06u", passkey))
    }

    func devicePairingPINCodeRequest(_ sender: Any!) {
        guard let request, sender as? IOBluetoothDevicePair === request else { return }
        step = .pin
    }

    func devicePairingFinished(_ sender: Any!, error result: IOReturn) {
        guard let request, sender as? IOBluetoothDevicePair === request else { return }
        guard result == kIOReturnSuccess else { return fail(result) }
        let onPaired = completion
        clear()
        onPaired?()
    }
}
