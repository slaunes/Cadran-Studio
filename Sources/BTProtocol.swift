// SPDX-License-Identifier: AGPL-3.0-only
// Swift adaptation of the Xiaomi protocol in calinhoria/watchface-installer and
// Gadgetbridge by the Gadgetbridge contributors. See COPYING and NOTICE.
import Foundation
import CryptoKit
import zlib

struct BTFailure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
    static let invalid = BTFailure("Réponse Bluetooth incomplète ou incorrecte.")
}

private func little16(_ n: Int) -> [UInt8] {
    [UInt8(truncatingIfNeeded: n), UInt8(truncatingIfNeeded: n >> 8)]
}

private func little32(_ n: Int) -> [UInt8] {
    little16(n) + little16(n >> 16)
}

private extension Array where Element == UInt8 {
    func u16(_ i: Int) -> Int { Int(self[i]) | (Int(self[i + 1]) << 8) }
    func u32(_ i: Int) -> Int { u16(i) | (u16(i + 2) << 16) }
}

/// Only varints and length-delimited fields are needed for Xiaomi commands.
struct BTMessage {
    var numbers: [Int: Int] = [:]
    var blocks: [Int: [[UInt8]]] = [:]

    init(_ bytes: [UInt8]) throws {
        var index = 0
        func number() throws -> Int {
            var result = 0
            for shift in stride(from: 0, to: 63, by: 7) {
                guard index < bytes.count else { throw BTFailure.invalid }
                let byte = bytes[index]
                index += 1
                result |= Int(byte & 0x7f) << shift
                if byte & 0x80 == 0 { return result }
            }
            throw BTFailure.invalid
        }
        while index < bytes.count {
            let tag = try number()
            let field = tag >> 3
            guard field > 0 else { throw BTFailure.invalid }
            switch tag & 7 {
            case 0:
                numbers[field] = try number()
            case 1, 5:
                index += tag & 7 == 1 ? 8 : 4
                guard index <= bytes.count else { throw BTFailure.invalid }
            case 2:
                let length = try number()
                guard length <= bytes.count - index else { throw BTFailure.invalid }
                blocks[field, default: []].append(Array(bytes[index..<(index + length)]))
                index += length
            default:
                throw BTFailure.invalid
            }
        }
    }

    func child(_ field: Int) throws -> BTMessage {
        guard let data = blocks[field]?.first else { throw BTFailure.invalid }
        return try BTMessage(data)
    }

    private static func varint(_ n: Int) -> [UInt8] {
        var value = n
        var bytes = [UInt8]()
        while value >= 128 {
            bytes.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        bytes.append(UInt8(value))
        return bytes
    }

    static func field(_ tag: Int, _ value: Int) -> [UInt8] {
        varint(tag << 3) + varint(value)
    }

    static func field(_ tag: Int, _ data: [UInt8]) -> [UInt8] {
        varint((tag << 3) | 2) + varint(data.count) + data
    }

    static func command(_ type: Int, _ subtype: Int, _ body: [UInt8] = []) -> [UInt8] {
        field(1, type) + field(2, subtype) + body
    }
}

enum BTFrame {
    static func crc16(_ data: [UInt8]) -> Int {
        var crc = 0
        for byte in data {
            crc ^= Int(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xa001 : 0) }
        }
        return crc
    }

    static func v2(_ type: UInt8, _ sequence: UInt8, _ data: [UInt8]) -> [UInt8] {
        [0xa5, 0xa5, type, sequence] + little16(data.count) + little16(crc16(data)) + data
    }

    static func v1(_ channel: UInt8, _ sequence: UInt8, _ mode: UInt8, _ data: [UInt8]) -> [UInt8] {
        let header: [UInt8] = [0xba, 0xdc, 0xfe, channel, 0x80] + little16(3 + data.count)
        return header + [2, sequence, mode] + data + [0xef]
    }
}

/// One in-flight file fragment at a time. V2 waits for an ACK, V1 is paced by the sender.
final class BTTransfer {
    typealias Bytes = [UInt8]
    private typealias P = BTMessage
    private enum Stage { case session, challenge, confirmation, checkingVersion, install, upload, sending, installResult, activating, verifying, done }
    private var stage = Stage.session
    private var face: Bytes
    private let identifier: Bytes
    private var digest: Bytes
    private var secret: Bytes
    private let phone = (0..<16).map { _ in UInt8.random(in: .min ... .max) }
    private var keys: BTKeys?
    private var modern = false
    private var bleWriteLength: Int?
    private var bleRetryInterval: TimeInterval = 0
    private var nextInbound: UInt8 = 0
    private var sequence: UInt8 = 0
    private var counter = 1
    private var buffer = Bytes()
    private var lastInbound: UInt8?
    private var upload = Bytes()
    private var partSize = 0
    private var installSliceLength: Int?
    private var expectedInstalledVersion: Int?
    private var part = 0
    private var count = 0
    private var retries = 0
    private var pending: Bytes?
    private var due = Date.distantFuture
    private var limit = Date.distantFuture
    private let send: (Bytes) throws -> Void
    private let progress: (String, Double?) -> Void
    private let finish: (String, Bool) -> Void

    static func parseKey(_ text: String) -> Bytes? {
        var clean = text.filter { !$0.isWhitespace }
        if clean.lowercased().hasPrefix("0x") { clean.removeFirst(2) }
        guard clean.utf8.count == 32, clean.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        var result = Bytes()
        while !clean.isEmpty {
            guard let byte = UInt8(clean.prefix(2), radix: 16) else { return nil }
            result.append(byte)
            clean.removeFirst(2)
        }
        return result
    }

    init(face: Data?, key: Bytes, send: @escaping (Bytes) throws -> Void,
         progress: @escaping (String, Double?) -> Void, finish: @escaping (String, Bool) -> Void) throws {
        guard key.count == 16 else { throw BTFailure("Clé Xiaomi incorrecte.") }
        if let face {
            let bytes = Bytes(face)
            guard bytes.count >= 256, bytes.count <= 32 * 1024 * 1024,
                  bytes.u32(0) == 0x1234a55a else { throw BTFailure("Fichier de cadran incorrect.") }
            let preview = bytes.u32(0x20)
            let id = Array(bytes[0x28..<0x68].prefix { $0 != 0 })
            guard preview >= 256, preview <= bytes.count - 12,
                  bytes.u16(preview + 4) == 432, bytes.u16(preview + 6) == 514,
                  bytes.u32(preview + 8) <= bytes.count - preview - 12,
                  !id.isEmpty, id.count < 64, id.allSatisfy({ (48...57).contains($0) })
            else { throw BTFailure("Ce cadran ne correspond pas à la Redmi Watch 6.") }
            self.face = bytes
            self.identifier = id
            self.digest = Bytes(Insecure.MD5.hash(data: face))
        } else {
            self.face = []
            self.identifier = []
            self.digest = []
        }
        self.secret = key
        self.send = send
        self.progress = progress
        self.finish = finish
    }

    func start(version: UInt8) throws {
        guard version > 0 else { throw BTFailure("Protocole Xiaomi v\(version) incompatible.") }
        // The SPP discovery version is distinct from the frame version. Xiaomi
        // uses the V2 session and frames for reported SPP versions 2 and later.
        modern = version >= 2
        if modern {
            advance(.session, "Négociation Bluetooth…")
            try send(BTFrame.v2(2, 0, [1, 1, 3, 0, 1, 0, 0, 2, 2, 0, 0, 252, 3, 2, 0, 32, 0, 4, 2, 0, 16, 39]))
        } else {
            try challenge()
        }
    }

    func startBLE(maxWriteLength: Int) throws {
        guard maxWriteLength > 0 else { throw BTFailure("Canal Bluetooth LE indisponible.") }
        modern = true
        bleWriteLength = maxWriteLength
        // The companion protocol derives its receive window from the GATT write length.
        // The Apple BLE profile uses 182 for window selection if the reported length is >= 518.
        let profileLength = maxWriteLength >= 518 ? 182 : maxWriteLength
        let window: Int
        switch profileLength {
        case ...200: window = 4
        case 201...300: window = 8
        case 301...400: window = 12
        default: window = 16
        }
        bleRetryInterval = floor(Double(window * 2 / 3) * 1.2 + 3)
        var payload: Bytes = [1, 1, 3, 0, 1, 0, 0, 2, 2, 0, 0, 252, 3, 2, 0]
        payload += little16(window)
        payload += [4, 2, 0]
        payload += little16(Int(bleRetryInterval * 1000))
        advance(.session, "Négociation Bluetooth LE…")
        try sendBLE(BTFrame.v2(2, 0, payload), reliable: true)
    }

    /// The BLE transport writes each callback value as one GATT packet.
    private func sendBLE(_ frame: Bytes, reliable: Bool = false) throws {
        guard let writeLength = bleWriteLength else { throw BTFailure.invalid }
        if reliable {
            pending = frame
            retries = 0
            due = Date().addingTimeInterval(bleRetryInterval)
        }
        for offset in stride(from: 0, to: frame.count, by: writeLength) {
            try send(Array(frame[offset..<min(offset + writeLength, frame.count)]))
        }
    }

    private func clearBLEPending() {
        guard bleWriteLength != nil else { return }
        pending = nil
        due = .distantFuture
    }

    private func advance(_ next: Stage, _ text: String) {
        stage = next
        limit = Date().addingTimeInterval(20)
        due = .distantFuture
        progress(text, nil)
    }

    private func challenge() throws {
        advance(.challenge, "Authentification de la montre…")
        try transmit(P.command(1, 26, P.field(3, P.field(30, P.field(1, phone)))), auth: true)
    }

    private func transmit(_ bytes: Bytes, auth: Bool = false, bulk: Bool = false) throws {
        let serial = sequence
        sequence &+= 1
        var body = bytes
        if !auth {
            guard let keys else { throw BTFailure.invalid }
            if modern {
                if !bulk { body = try keys.ctr(bytes, outgoing: true) }
            } else {
                body = try keys.encrypt(bytes, counter: bulk ? 0 : counter)
                if !bulk {
                    body = little16(counter) + body
                    counter += 1
                }
            }
        }
        if modern {
            let head: Bytes = [bulk ? 2 : 1, auth || bulk ? 1 : 2]
            let frame = BTFrame.v2(3, serial, head + body)
            if bleWriteLength != nil {
                try sendBLE(frame, reliable: true)
            } else {
                if bulk { pending = frame }
                try send(frame)
            }
        } else {
            try send(BTFrame.v1(bulk ? 5 : 2, serial, auth ? 2 : 1, body))
        }
    }

    func receive(_ data: Bytes) throws {
        guard data.count <= 131072 - buffer.count else { throw BTFailure.invalid }
        buffer += data
        while buffer.count >= 8 && stage != .done {
            if modern {
                guard buffer.starts(with: [0xa5, 0xa5]) else { throw BTFailure.invalid }
                let end = 8 + buffer.u16(4)
                guard buffer.count >= end else { return }
                let payload = Array(buffer[8..<end])
                guard BTFrame.crc16(payload) == buffer.u16(6) else { throw BTFailure("Trame Bluetooth corrompue. Réessaie l’envoi.") }
                let flags = buffer[2], serial = buffer[3]
                buffer.removeFirst(end)
                if bleWriteLength != nil {
                    try handleBLE(flags, serial, payload)
                } else {
                    try handleV2(flags & 15, serial, payload)
                }
            } else {
                guard buffer.starts(with: [0xba, 0xdc, 0xfe]) else { throw BTFailure.invalid }
                let end = 8 + buffer.u16(5)
                guard end >= 11 else { throw BTFailure.invalid }
                guard buffer.count >= end else { return }
                guard buffer[end - 1] == 0xef else { throw BTFailure.invalid }
                let channel = buffer[3] & 15, mode = buffer[9]
                var body = Array(buffer[10..<(end - 1)])
                buffer.removeFirst(end)
                guard channel == 1 || channel == 2 else { continue }
                if mode == 1 {
                    guard let keys else { throw BTFailure.invalid }
                    body = try keys.decrypt(body)
                } else if stage != .challenge && stage != .confirmation { continue }
                try command(BTMessage(body))
            }
        }
    }

    private func handleV2(_ type: UInt8, _ serial: UInt8, _ payload: Bytes) throws {
        switch type {
        case 0:
            guard stage == .sending, let pending, pending[3] == serial else {
                throw BTFailure("La montre a refusé la trame Bluetooth. Relance l’envoi.")
            }
            try retry(pending)
        case 1:
            if stage == .sending, pending?[3] == serial {
                pending = nil
                try acknowledge()
            }
        case 2:
            if stage == .session, !payload.isEmpty { try challenge() }
        case 3:
            try send(BTFrame.v2(1, serial, []))
            guard lastInbound != serial else { return }
            lastInbound = serial
            guard payload.count >= 2, payload[0] & 15 == 1 else { return }
            var body = Array(payload.dropFirst(2))
            if payload[1] == 2 {
                guard let keys else { throw BTFailure.invalid }
                body = try keys.ctr(body, outgoing: false)
            } else if payload[1] != 1 || (stage != .challenge && stage != .confirmation) { return }
            try command(BTMessage(body))
        default: break
        }
    }

    private func handleBLE(_ flags: UInt8, _ serial: UInt8, _ payload: Bytes) throws {
        switch flags & 15 {
        case 0:
            if let pending, pending[2] == 3, pending[3] == serial { try retry(pending) }
        case 1:
            if let pending, pending[2] == 3, pending[3] == serial {
                clearBLEPending()
                if stage == .sending { try acknowledge() }
                if stage == .activating { due = Date().addingTimeInterval(1) }
            }
        case 2:
            if stage == .session, payload.first == 2 {
                clearBLEPending()
                try challenge()
            } else if stage != .session, payload.first == 1 || payload.first == 3 {
                throw BTFailure("La montre a réinitialisé la session Bluetooth LE. Relance la connexion.")
            }
        case 3:
            guard stage != .session else { return }
            if flags & 0x10 == 0 {
                if serial != nextInbound {
                    if serial &- nextInbound < 128 {
                        try sendBLE(BTFrame.v2(0, nextInbound, []))
                    } else {
                        try sendBLE(BTFrame.v2(1, nextInbound &- 1, []))
                    }
                    return
                }
                nextInbound &+= 1
                try sendBLE(BTFrame.v2(1, serial, []))
            }
            guard payload.count >= 2, payload[0] == 1 else { return }
            let body = Array(payload.dropFirst(2))
            if payload[1] == 2, let keys, stage != .challenge {
                try command(BTMessage(keys.ctr(body, outgoing: false)))
            } else if payload[1] == 1, stage == .challenge || stage == .confirmation {
                try command(BTMessage(body))
            }
        default: throw BTFailure.invalid
        }
    }

    private func command(_ message: BTMessage) throws {
        let type = message.numbers[1], subtype = message.numbers[2]
        let status = message.numbers[100] ?? 0
        if stage == .checkingVersion, type == 4, subtype == 0 || subtype == nil {
            let version = status == 0 ? try nextInstalledVersion(message) : nil
            try startInstall(version: version)
            return
        }
        // A slow inventory response may arrive after continuing with an ordinary install.
        if stage == .install, modern, face.u32(4) > 0, type == 4, subtype == 0 { return }
        if status != 0 && (type == 1 || type == 4 || type == 22) {
            throw BTFailure("Requête refusée par la montre (code \(status)).")
        }
        let isBLE = bleWriteLength != nil
        if isBLE, type == 1, let account = try? message.child(3),
           let error = account.numbers[3], error != 0 {
            throw BTFailure("Authentification Xiaomi refusée par la montre (code \(error)).")
        }
        if isBLE, type == 4, subtype == 5,
           stage == .installResult || (stage == .sending && part + 1 == count) {
            let report = try message.child(6).child(7)
            guard report.blocks[1]?.first == identifier, let result = report.numbers[2] else { return }
            guard result == 2 || result == 3 else {
                throw BTFailure("Le cadran a été refusé par la montre après l’envoi (code \(result)).")
            }
            clearBLEPending()
            if result == 3 {
                try verifyBLEInstallation()
            } else {
                advance(.activating, "Activation du cadran…")
                try transmit(P.command(4, 1, P.field(6, P.field(2, identifier))))
            }
            return
        }
        switch stage {
        case .challenge where type == 1:
            if isBLE, subtype != 26 { return }
            let proof = try message.child(3).child(31)
            guard let watch = proof.blocks[1]?.first, watch.count == 16,
                  let signature = proof.blocks[2]?.first, signature.count == 32 else { throw BTFailure.invalid }
            let session = try BTKeys(secret: secret, phone: phone, watch: watch, signature: signature)
            clearBLEPending()
            secret.removeAll()
            keys = session
            var info: Bytes
            if isBLE {
                // Xiaomi's Apple BLE companion profile, with the actual client name.
                info = P.field(1, 1) + P.field(3, Bytes("Cadran Studio".utf8)) + P.field(4, Int(UInt32.max))
            } else {
                info = P.field(1, 0) + [21] + little32(Int(Float(34).bitPattern))
                info += P.field(3, Bytes("Mac".utf8)) + P.field(4, 224)
                info += P.field(5, Bytes((Locale.current.region?.identifier ?? "FR").utf8))
            }
            let encrypted = try session.encrypt(info, counter: 0)
            let confirm = P.field(1, session.confirmation) + P.field(2, encrypted)
            advance(.confirmation, "Validation de la clé Xiaomi…")
            try transmit(P.command(1, 27, P.field(3, P.field(32, confirm))), auth: true)
        case .confirmation where type == 1:
            let auth = try message.blocks[3]?.first.map { try BTMessage($0) }
            let accepted: Bool
            if isBLE {
                guard subtype == 27, let auth, auth.blocks[33] != nil else { return }
                accepted = try auth.child(33).numbers[1] == 1
            } else {
                accepted = (auth?.numbers[8] ?? (subtype == 27 ? 1 : 0)) == 1
            }
            guard accepted else {
                throw BTFailure("La montre a refusé l’authentification. Vérifie la clé Xiaomi.")
            }
            clearBLEPending()
            if face.isEmpty {
                stage = .done
                finish("Authentification Xiaomi réussie.", true)
                return
            }
            if modern, face.u32(4) > 0 {
                advance(.checkingVersion, "Lecture des cadrans installés…")
                try transmit(P.command(4, 0))
                due = Date().addingTimeInterval(4)
            } else {
                try startInstall()
            }
        case .install where type == 4:
            if isBLE, subtype != 4 { return }
            let watchface = try message.child(6)
            var status = watchface.numbers[5]
            if isBLE, watchface.blocks[9] != nil {
                let reply = try watchface.child(9)
                guard reply.blocks[1]?.first == identifier else { return }
                status = reply.numbers[2]
                installSliceLength = reply.numbers[4]
            }
            guard let result = status else { return }
            guard result == 0 else {
                throw BTFailure("Installation refusée (code \(result)). Vérifie l’espace libre et les cadrans déjà installés.")
            }
            clearBLEPending()
            advance(.upload, "Préparation de l’envoi…")
            let request = P.field(1, 16) + P.field(2, digest) + P.field(3, face.count)
            try transmit(P.command(22, 0, P.field(24, P.field(1, request))))
        case .upload where type == 22:
            if isBLE, subtype != 0 { return }
            let ack = try message.child(24).child(2)
            if isBLE, let acknowledgedDigest = ack.blocks[1]?.first, acknowledgedDigest != digest { return }
            let error = ack.numbers[2] ?? 0
            guard error == 0 else { throw BTFailure("Transfert refusé par la montre (code \(error)).") }
            clearBLEPending()
            let offset = ack.numbers[4] ?? 0
            if isBLE {
                let preferred = ack.numbers[5] ?? 0
                let hint = installSliceLength ?? 0
                let size = preferred > 0 ? preferred : (hint > 0 ? hint : 4096)
                // In BLE, expected_slice_length includes the two L2 header bytes.
                guard (7...64512).contains(size), offset <= face.count else { throw BTFailure.invalid }
                partSize = size - 6
                upload = [0, 16] + digest + little32(face.count - offset)
            } else {
                let size = ack.numbers[5] ?? 2048
                guard offset <= face.count, (5...65520).contains(size) else { throw BTFailure.invalid }
                partSize = size - 4
                upload = [0, 16] + digest + little32(face.count)
            }
            upload.append(contentsOf: face.dropFirst(offset))
            upload += little32(Int(crc32(0, upload, UInt32(upload.count))))
            count = (upload.count + partSize - 1) / partSize
            guard count <= 65535 else { throw BTFailure("Le cadran est trop volumineux pour cette montre.") }
            advance(.sending, "Envoi du cadran…")
            try sendPart()
        case .activating where isBLE && type == 4 && subtype == 1:
            try verifyBLEInstallation()
        case .verifying where type == 4:
            if isBLE, subtype != 0 { return }
            guard let watch = try? message.child(6), let list = try? watch.child(1) else { return }
            for item in list.blocks[1] ?? [] {
                let info = try BTMessage(item)
                if info.blocks[1]?.first == identifier {
                    if let expectedInstalledVersion, let reported = info.numbers[5],
                       reported > 0, reported != expectedInstalledVersion {
                        throw BTFailure("La montre indique encore une autre version de ce cadran.")
                    }
                    stage = .done
                    let active = info.numbers[3] == 1
                    finish(active ? "Cadran installé et activé." : "Cadran installé. Sélectionne-le sur la montre pour l’activer.", true)
                    return
                }
            }
            throw BTFailure("La montre n’a pas confirmé l’installation. Vérifie les cadrans sur la montre.")
        default: break
        }
    }

    private func nextInstalledVersion(_ message: BTMessage) throws -> Int? {
        guard let list = try? message.child(6).child(1) else { return nil }
        for item in list.blocks[1] ?? [] {
            guard let installed = try? BTMessage(item), installed.blocks[1]?.first == identifier else { continue }
            let requested = face.u32(4)
            guard let current = installed.numbers[5], current > 0 else { return requested }
            guard current < Int(UInt32.max) else {
                throw BTFailure("La montre indique que ce cadran a atteint sa version maximale.")
            }
            return max(requested, current + 1)
        }
        return nil
    }

    private func startInstall(version: Int? = nil) throws {
        clearBLEPending()
        expectedInstalledVersion = version
        if let version, version != face.u32(4) {
            face.replaceSubrange(4..<8, with: little32(version))
            digest = Bytes(Insecure.MD5.hash(data: face))
        }
        advance(.install, "Préparation du cadran sur la montre…")
        var start = P.field(1, identifier) + P.field(2, face.count)
        let advertisedVersion = version ?? (bleWriteLength == nil ? 0 : face.u32(4))
        if advertisedVersion > 0 { start += P.field(3, advertisedVersion) }
        try transmit(P.command(4, 4, P.field(6, P.field(6, start))))
    }

    private func verifyBLEInstallation() throws {
        clearBLEPending()
        advance(.verifying, "Vérification sur la montre…")
        try transmit(P.command(4, 0))
    }

    private func sendPart() throws {
        let start = part * partSize
        let slice = upload[start..<min(start + partSize, upload.count)]
        retries = 0
        due = Date().addingTimeInterval(modern ? 6 : 0.008)
        limit = Date().addingTimeInterval(25)
        try transmit(little16(count) + little16(part + 1) + Array(slice), bulk: true)
    }

    private func retry(_ frame: Bytes) throws {
        guard retries < 2 else {
            if bleWriteLength != nil {
                throw BTFailure("La montre n’a pas confirmé la réception de la trame Bluetooth LE.")
            }
            throw BTFailure("La montre n’a pas confirmé la réception du bloc \(part + 1).")
        }
        retries += 1
        if bleWriteLength != nil {
            due = Date().addingTimeInterval(bleRetryInterval)
            try sendBLE(frame)
        } else {
            due = Date().addingTimeInterval(6)
            try send(frame)
        }
    }

    private func acknowledge() throws {
        part += 1
        progress("Envoi du cadran…", Double(part) / Double(count))
        if part < count { try sendPart(); return }
        if bleWriteLength != nil {
            advance(.installResult, "Vérification de l’installation…")
            return
        }
        advance(.activating, "Activation du cadran…")
        due = Date().addingTimeInterval(1.5)
    }

    func tick(now: Date = Date()) throws {
        guard stage != .done else { return }
        guard now < limit else {
            if stage == .verifying || stage == .installResult {
                throw BTFailure("Envoi terminé. La montre n’a pas confirmé l’activation. Vérifie son écran.")
            }
            throw BTFailure("La montre ne répond plus. Vérifie la connexion et réessaie.")
        }
        guard now >= due else { return }
        if stage == .checkingVersion {
            try startInstall()
            return
        }
        if bleWriteLength != nil, let pending {
            try retry(pending)
            return
        }
        switch stage {
        case .sending:
            if let pending { try retry(pending) } else { try acknowledge() }
        case .activating:
            if bleWriteLength != nil {
                try verifyBLEInstallation()
            } else {
                advance(.verifying, "Vérification sur la montre…")
                due = Date().addingTimeInterval(1)
                try transmit(P.command(4, 1, P.field(6, P.field(2, identifier))))
            }
        case .verifying:
            due = .distantFuture
            try transmit(P.command(4, 0))
        default: break
        }
    }
}
