import CoreGraphics
import Foundation

enum SpatialBitmap {
    private enum Failure: LocalizedError {
        case dimensions, pixels

        var errorDescription: String? {
            switch self {
            case .dimensions: "Les dimensions du calque spatial dépassent les limites du format de la montre."
            case .pixels: "Impossible de convertir le calque spatial en pixels."
            }
        }
    }

    static func encode(_ source: CGImage) throws -> Data {
        let width = source.width, height = source.height
        guard (1...Int(UInt16.max) / 4).contains(width), (1...Int(UInt16.max)).contains(height),
              width * height * 4 + 12 <= 0xFF_FFFF else { throw Failure.dimensions }
        let stride = width * 4
        var pixels = [UInt32](repeating: 0, count: width * height)
        try pixels.withUnsafeMutableBytes { bytes in
            let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            guard let color = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: stride,
                                          space: color, bitmapInfo: format) else { throw Failure.pixels }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            for base in Swift.stride(from: 0, to: bytes.count, by: 4) {
                let alpha = Int(bytes[base + 3])
                if alpha == 0 || alpha == 255 { continue }
                for channel in base...base + 2 {
                    bytes[channel] = UInt8(clamping: (Int(bytes[channel]) * 255 + alpha / 2) / alpha)
                }
            }
        }

        // LVGL 9 ARGB8888 uses a 12-byte header and straight BGRA pixels in little-endian order.
        var data = Data([0x19, 0x10, 0, 0])
        for value in [UInt16(width), UInt16(height), UInt16(stride), 0] {
            data.append(UInt8(truncatingIfNeeded: value))
            data.append(UInt8(value >> 8))
        }
        pixels.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
