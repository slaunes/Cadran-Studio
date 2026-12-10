// SPDX-License-Identifier: AGPL-3.0-only
// In-memory watch peer. No Bluetooth API, account access or real key is used.
import Foundation
import CryptoKit
import zlib

typealias Bytes = [UInt8]
typealias P = BTMessage
let key: Bytes = Array(0...15)
let input = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
guard input.count >= 256 else {
    fputs("Fichier de cadran trop court.\n", stderr)
    exit(65)
}
let id = Bytes(input[0x28..<0x68].prefix { $0 != 0 })
let watch = Bytes(42...57)
precondition(BTTransfer.parseKey("0x 000102030405060708090a0b0c0d0e0f") == key)
precondition(BTTransfer.parseKey("clé incorrecte") == nil)
precondition(BTFrame.crc16(Bytes("123456789".utf8)) == 0xbb3d)
precondition((try? P([0x0a, 0xff, 0xff, 0xff])) == nil)

func checkRejections() throws {
    let session = try BTTransfer(face: input, key: key, send: { _ in },
                                 progress: { _, _ in }, finish: { _, _ in preconditionFailure() })
    try session.start(version: 2)
    var damaged = BTFrame.v2(2, 0, [2, 1, 3, 0, 1, 0, 0])
    damaged[6] ^= 1
    do {
        try session.receive(damaged)
        preconditionFailure("La trame corrompue a été acceptée.")
    } catch is BTFailure {}
    do {
        try session.tick(now: Date().addingTimeInterval(60))
        preconditionFailure("Le délai de réponse a été dépassé.")
    } catch is BTFailure {}
    let forged = Bytes(repeating: 0, count: 32)
    precondition((try? BTKeys(secret: key, phone: key, watch: watch, signature: forged)) == nil)
}

func simulate(_ version: UInt8, resume: Int, installedVersion: Int? = nil,
              inventoryUnsupported: Bool = false, reportOldVersion: Bool = false) throws {
    let v2 = version >= 2
    var file = input
    let versioned = installedVersion != nil || inventoryUnsupported
    file.replaceSubrange(4..<8, with: [versioned ? 1 : 0, 0, versioned ? 1 : 0, 0])
    var expected = file
    if let installedVersion {
        expected.replaceSubrange(4..<8, with: withUnsafeBytes(of: UInt32(installedVersion + 1).littleEndian) { Bytes($0) })
    }
    var outbound = [Bytes]()
    var success = false
    var fractions = [Double]()
    let session = try BTTransfer(face: file, key: key, send: { frame in
        if !v2 || frame[2] != 1 { outbound.append(frame) }
    }, progress: { _, pct in
        if let pct { fractions.append(pct) }
    }, finish: { message, done in
        success = done
        print("Simulation •", message)
    })
    try session.start(version: version)
    if v2 {
        let start = outbound.removeFirst()
        precondition(start[2] == 2)
        try session.receive(BTFrame.v2(2, 0, [2, 1, 3, 0, 1, 0, 0]))
    }
    let handshake = outbound.removeFirst()
    let hello = try P(Bytes(handshake[10..<(handshake.count - (v2 ? 0 : 1))]))
    let phone = try hello.child(3).child(30).blocks[1]!.first!
    let derived = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key),
                                         salt: phone + watch, info: Bytes("miwear-auth".utf8), outputByteCount: 40)
    let rx = SymmetricKey(data: derived.withUnsafeBytes { Bytes($0.prefix(16)) })
    let signature = Bytes(HMAC<SHA256>.authenticationCode(for: watch + phone, using: rx))
    let peer = try BTKeys(secret: key, phone: phone, watch: watch, signature: signature)
    var sequence: UInt8 = 0
    func reply(_ msg: Bytes, plain: Bool = false) throws {
        defer { sequence &+= 1 }
        let frame: Bytes
        if v2 {
            let payload: Bytes = plain ? [1, 1] + msg : [1, 2] + (try peer.ctr(msg, outgoing: false))
            frame = BTFrame.v2(3, sequence, payload)
        } else {
            frame = BTFrame.v1(1, sequence, plain ? 2 : 1, plain ? msg : try peer.deviceEncrypt(msg))
        }
        try session.receive(Bytes(frame.prefix(5)))
        try session.receive(Bytes(frame.dropFirst(5)))
    }
    let challenge = P.field(31, P.field(1, watch) + P.field(2, signature))
    try reply(P.command(1, 26, P.field(3, challenge)), plain: true)
    let proof = outbound.removeFirst()
    precondition(proof[10] == 8)
    try reply(P.command(1, 27, P.field(3, P.field(8, 1))), plain: true)
    if versioned {
        let query = try P(peer.ctr(Bytes(outbound.removeFirst().dropFirst(10)), outgoing: true))
        guard query.numbers[1] == 4, query.numbers[2] == 0 else {
            throw BTFailure("La mise à jour doit d’abord lire la version installée.")
        }
        if let installedVersion {
            let installed = P.field(1, id) + P.field(3, 1) + P.field(5, installedVersion)
            try reply(P.command(4, 0, P.field(6, P.field(1, P.field(1, installed)))))
        } else {
            try reply(P.command(4, 0, P.field(100, 91)))
        }
    }
    let install = outbound.removeFirst()
    precondition(install[9] == (v2 ? 2 : 1))
    if v2 {
        let installCommand = try P(peer.ctr(Bytes(install.dropFirst(10)), outgoing: true))
        let start = try installCommand.child(6).child(6)
        precondition(start.numbers[3] == installedVersion.map { $0 + 1 })
    }
    try reply(P.command(4, 4, P.field(6, P.field(5, 0))))
    _ = outbound.removeFirst()
    let chunk = max(85, min(2048, input.count / 350 + 4))
    let ack = P.field(2, 0) + P.field(4, resume) + P.field(5, chunk)
    try reply(P.command(22, 0, P.field(24, P.field(2, ack))))
    var actual = Bytes()
    var i = 0
    repeat {
        let packet = outbound.removeFirst()
        let bytes = v2 ? Bytes(packet.dropFirst(10)) : try peer.deviceDecrypt(Bytes(packet.dropFirst(10).dropLast()))
        i += 1
        precondition(Int(bytes[2]) + Int(bytes[3]) * 256 == i)
        actual += bytes.dropFirst(4)
        if v2 {
            if i == 2 {
                try session.receive(BTFrame.v2(0, packet[3], []))
                precondition(outbound.removeFirst() == packet)
            }
            try session.receive(BTFrame.v2(1, packet[3], []))
        } else {
            try session.tick(now: Date().addingTimeInterval(0.1))
        }
    } while fractions.last != 1
    precondition(Data(actual.dropFirst(22).dropLast(4)) == expected.dropFirst(resume))
    precondition(Bytes(actual[2..<18]) == Bytes(Insecure.MD5.hash(data: expected)))
    let sum = crc32(0, actual, UInt32(actual.count - 4))
    precondition(Bytes(actual.suffix(4)) == withUnsafeBytes(of: UInt32(sum).littleEndian) { Bytes($0) })
    try session.tick(now: Date().addingTimeInterval(2))
    try session.tick(now: Date().addingTimeInterval(2))
    precondition(outbound.count == 2)
    var match = P.field(1, id) + P.field(3, 1)
    if let installedVersion { match += P.field(5, installedVersion + (reportOldVersion ? 0 : 1)) }
    let inventory = P.command(4, 0, P.field(6, P.field(1, P.field(1, match))))
    if reportOldVersion {
        do { try reply(inventory) }
        catch is BTFailure {
            precondition(!success)
            print("Simulation • L'activation de l'ancienne version ne valide pas la mise à jour.")
            return
        }
        throw BTFailure("La mise à jour a été validée malgré l’ancienne version encore active.")
    }
    try reply(inventory)
    precondition(success)
    print("SPP \(version) • \(i) blocs • reprise à \(resume) • contenu, MD5 et CRC32 vérifiés")
}

do {
    try checkRejections()
    try simulate(1, resume: 0)
    try simulate(2, resume: 0)
    try simulate(2, resume: input.count / 2)
    try simulate(3, resume: 0)
    try simulate(3, resume: 0, installedVersion: 0x0001_0008)
    try simulate(3, resume: 0, inventoryUnsupported: true)
    try simulate(3, resume: 0, installedVersion: 0x0001_0008, reportOldVersion: true)
} catch {
    fputs(error.localizedDescription + "\n", stderr)
    exit(1)
}
