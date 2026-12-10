
// SPDX-License-Identifier: AGPL-3.0-only
extension BTKeys {
    func deviceEncrypt(_ message: [UInt8]) throws -> [UInt8] {
        let nonce = receivePrefix + Array(repeating: 0, count: 8)
        return try ccm(message, key: receiveKey, nonce: nonce, receivedTag: nil)
    }

    func deviceDecrypt(_ message: [UInt8]) throws -> [UInt8] {
        let nonce = sendPrefix + Array(repeating: 0, count: 8)
        return try ccm(Array(message.dropLast(4)), key: sendKey, nonce: nonce, receivedTag: Array(message.suffix(4)))
    }
}
