import Combine
import CoreBluetooth
import Foundation
import IOBluetooth

@MainActor
final class WatchDiscovery: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate,
                            @preconcurrency IOBluetoothDeviceInquiryDelegate {
    @Published private(set) var authorization = CBManager.authorization
    @Published private(set) var radio: CBManagerState = .unknown
    @Published private(set) var isSearching = false
    @Published private(set) var status: String?
    @Published private(set) var devices: [IOBluetoothDevice] = []

    private var manager: CBCentralManager?
    private var inquiry: IOBluetoothDeviceInquiry?
    private var deadline: Timer?

    var canUseClassic: Bool { authorization == .allowedAlways && radio == .poweredOn }

    func activate() {
        guard manager == nil else { return }
        authorization = CBManager.authorization
        manager = CBCentralManager(delegate: self, queue: nil,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        authorization = CBManager.authorization
        radio = central.state
        if !canUseClassic {
            endSearch(stop: true)
            devices = []
            status = nil
        }
    }

    func search() {
        guard canUseClassic, inquiry == nil else { return }
        guard let request = IOBluetoothDeviceInquiry(delegate: self) else {
            status = "Impossible de lancer la recherche Bluetooth."
            return
        }
        request.updateNewDeviceNames = true
        inquiry = request
        isSearching = true
        status = "Recherche des appareils Bluetooth à proximité…"
        let timer = Timer(timeInterval: 25, target: self, selector: #selector(searchTimedOut(_:)),
                          userInfo: nil, repeats: false)
        deadline = timer
        RunLoop.main.add(timer, forMode: .common)
        let result = request.start()
        if result != kIOReturnSuccess, inquiry === request {
            endSearch(stop: false)
            status = searchError(result)
        }
    }

    func deviceInquiryComplete(_ sender: IOBluetoothDeviceInquiry!, error: IOReturn, aborted: Bool) {
        guard let sender, inquiry === sender else { return }
        if error == kIOReturnSuccess, !aborted {
            devices = sender.foundDevices() as? [IOBluetoothDevice] ?? []
            status = devices.isEmpty ? "Aucun appareil Bluetooth classique détecté." : nil
        } else {
            status = aborted ? "Recherche Bluetooth interrompue." : searchError(error)
        }
        endSearch(stop: false)
    }

    func cancel() {
        endSearch(stop: true)
        manager?.delegate = nil
        manager = nil
        radio = .unknown
        status = nil
        devices = []
    }

    @objc private func searchTimedOut(_ timer: Timer) {
        guard deadline === timer else { return }
        endSearch(stop: true)
        status = "La recherche Bluetooth a dépassé le délai. Réessaie près de la montre."
    }

    private func endSearch(stop: Bool) {
        deadline?.invalidate()
        deadline = nil
        let request = inquiry
        inquiry = nil
        request?.delegate = nil
        if stop { request?.stop() }
        isSearching = false
    }

    private func searchError(_ result: IOReturn) -> String {
        let code = String(format: "0x%08X", UInt32(bitPattern: result))
        return "La recherche Bluetooth a échoué (\(code))."
    }
}
