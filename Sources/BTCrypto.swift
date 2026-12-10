// SPDX-License-Identifier: AGPL-3.0-only
// Xiaomi SPP protocol adapted from calinhoria/watchface-installer (Android)
// and Gadgetbridge's XiaomiAuthService. Uses CryptoKit and CommonCrypto.
import Foundation
import CryptoKit
import CommonCrypto

struct BTKeys {
    private enum Failure: LocalizedError {
        case authentication, packet, encryption

        var errorDescription: String? {
            switch self {
            case .authentication: "La montre n’a pas pu être authentifiée. Vérifiez la clé Xiaomi."
            case .packet: "La trame Bluetooth est incomplète ou sa signature est incorrecte."
            case .encryption: "Impossible de chiffrer la communication avec la montre."
            }
        }
    }

    private let sendKey: [UInt8]
    private let receiveKey: [UInt8]
    private let sendPrefix: [UInt8]
    private let receivePrefix: [UInt8]
    let confirmation: [UInt8]

    init(secret: [UInt8], phone: [UInt8], watch: [UInt8], signature: [UInt8]) throws {
        guard secret.count == 16, phone.count == 16, watch.count == 16, signature.count == 32
        else { throw Failure.authentication }
        let material = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret),
                                               salt: phone + watch, info: Array("miwear-auth".utf8),
                                               outputByteCount: 40)
        let bytes = material.withUnsafeBytes { Array($0) }
        receiveKey = Array(bytes[0..<16])
        sendKey = Array(bytes[16..<32])
        receivePrefix = Array(bytes[32..<36])
        sendPrefix = Array(bytes[36..<40])
        guard HMAC<SHA256>.isValidAuthenticationCode(signature, authenticating: watch + phone,
                                                     using: SymmetricKey(data: receiveKey))
        else { throw Failure.authentication }
        confirmation = Array(HMAC<SHA256>.authenticationCode(for: phone + watch,
                                                              using: SymmetricKey(data: sendKey)))
    }

    func encrypt(_ plaintext: [UInt8], counter: Int) throws -> [UInt8] {
        guard let number = UInt32(exactly: counter) else { throw Failure.packet }
        let nonce = sendPrefix + [0, 0, 0, 0] + withUnsafeBytes(of: number.littleEndian) { Array($0) }
        return try ccm(plaintext, key: sendKey, nonce: nonce, receivedTag: nil)
    }

    func decrypt(_ ciphertext: [UInt8]) throws -> [UInt8] {
        guard ciphertext.count >= 4 else { throw Failure.packet }
        return try ccm(Array(ciphertext.dropLast(4)), key: receiveKey,
                       nonce: receivePrefix + Array(repeating: 0, count: 8),
                       receivedTag: Array(ciphertext.suffix(4)))
    }

    func ctr(_ bytes: [UInt8], outgoing: Bool) throws -> [UInt8] {
        // Xiaomi SPP V2 specifies the session key as its own initial counter.
        let key = outgoing ? sendKey : receiveKey
        return try aes(bytes, key: key, mode: CCMode(kCCModeCTR), iv: key)
    }

    // CCM profile used by SPP V1 (RFC 3610): 12-byte nonce, 4-byte tag, no associated data.
    private func ccm(_ bytes: [UInt8], key: [UInt8], nonce: [UInt8], receivedTag: [UInt8]?) throws -> [UInt8] {
        guard bytes.count < 1 << 24 else { throw Failure.packet }
        let zeroBlock = [UInt8](repeating: 0, count: 16)
        let stream = try aes(zeroBlock + bytes, key: key, mode: CCMode(kCCModeCTR),
                             iv: [0x02] + nonce + [0, 0, 0])
        let result = Array(stream.dropFirst(16))
        let plain = receivedTag == nil ? bytes : result
        let size = withUnsafeBytes(of: UInt32(plain.count).bigEndian) { Array($0.suffix(3)) }
        let padded = plain + zeroBlock.prefix((16 - plain.count % 16) % 16)
        let mac = try aes([0x0a] + nonce + size + padded, key: key, mode: CCMode(kCCModeCBC), iv: zeroBlock)
        let tag = zip(mac.suffix(16).prefix(4), stream.prefix(4)).map(^)
        if let receivedTag {
            let mismatch = zip(tag, receivedTag).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) }
            guard mismatch == 0 else { throw Failure.packet }
            return result
        }
        return result + tag
    }

    private func aes(_ bytes: [UInt8], key: [UInt8], mode: CCMode, iv: [UInt8]) throws -> [UInt8] {
        if bytes.isEmpty { return [] }
        var cryptor: CCCryptorRef?
        let status = CCCryptorCreateWithMode(CCOperation(kCCEncrypt), mode, CCAlgorithm(kCCAlgorithmAES),
                                             CCPadding(ccNoPadding), iv, key, key.count, nil, 0, 0,
                                             CCModeOptions(0), &cryptor)
        guard status == kCCSuccess, let cryptor else { throw Failure.encryption }
        defer { CCCryptorRelease(cryptor) }
        var result = [UInt8](repeating: 0, count: bytes.count)
        var written = 0
        guard CCCryptorUpdate(cryptor, bytes, bytes.count, &result, bytes.count, &written) == kCCSuccess,
              written == bytes.count else { throw Failure.encryption }
        return result
    }
}
