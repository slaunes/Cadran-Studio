import CoreGraphics
import Foundation
import ImageIO

extension Element {
    var canConvertSubdialHand: Bool {
        guard kind == .bitmap, let asset else { return false }
        return asset.field == .smallSeconds && asset.width == SubdialHandArtwork.side
            && asset.height == SubdialHandArtwork.side && asset.pngs.count == 60
            && asset.pivot == nil && asset.progress == nil
    }

    func convertedSubdialHand(to field: Field) -> Element? {
        guard canConvertSubdialHand, field.isHand, let asset,
              SubdialHandArtwork.matches(asset.pngs), validAsset, validAssetTransform else { return nil }
        var result = self
        let sweep = field.isGaugeHand ? NeedleSweep(start: -1350, travel: 2700) : nil
        result.asset = ImportedAsset(field: field, width: asset.width, height: asset.height,
                                     pngs: [asset.pngs[0]], pivot: SubdialHandArtwork.pivot, needleSweep: sweep)
        return result.validAsset && result.validAssetTransform ? result : nil
    }
}

private enum SubdialHandArtwork {
    static let side = 130
    static let pivot = CGPoint(x: 65, y: 65)

    static func matches(_ frames: [Data]) -> Bool {
        // The stock TAG Heuer needle has a pale center pin and an orange marker
        // that travels clockwise. Each frame has a transparent background.
        let upright = CGRect(x: 60, y: 18, width: 10, height: 60)
        let right = CGRect(x: 52, y: 60, width: 60, height: 10)
        let down = CGRect(x: 60, y: 52, width: 10, height: 60)
        let left = CGRect(x: 18, y: 60, width: 60, height: 10)
        return matches(frames[0], shaft: upright, marker: (64, 27))
            && matches(frames[15], shaft: right, marker: (101, 64))
            && matches(frames[30], shaft: down, marker: (64, 101))
            && matches(frames[45], shaft: left, marker: (27, 64))
    }

    private static func matches(_ data: Data, shaft: CGRect, marker: (x: Int, y: Int)) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == side && image.height == side else { return false }
        let rowBytes = side * 4
        var buffer = [UInt8](repeating: 0, count: side * rowBytes)
        return buffer.withUnsafeMutableBufferPointer { pixels in
            guard let context = CGContext(data: pixels.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: rowBytes,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            let pin = Int(pivot.y) * rowBytes + Int(pivot.x) * 4
            let dot = marker.y * rowBytes + marker.x * 4
            guard pixels[pin] > 170, pixels[pin + 1] > 170, pixels[pin + 2] > 170,
                  pixels[dot] > 175, (40...150).contains(pixels[dot + 1]), pixels[dot + 2] < 40 else { return false }

            var measured = CGRect.null
            let allowance = shaft.insetBy(dx: -4, dy: -4)
            for y in 0..<side {
                for x in 0..<side {
                    let alpha = pixels[y * rowBytes + x * 4 + 3]
                    guard alpha > 8 else { continue }
                    guard allowance.contains(CGPoint(x: x, y: y)) else { return false }
                    if alpha >= 128 { measured = measured.union(CGRect(x: x, y: y, width: 1, height: 1)) }
                }
            }
            return !measured.isEmpty && shaft.insetBy(dx: -2, dy: -2).contains(measured)
                && measured.insetBy(dx: -2, dy: -2).contains(shaft)
        }
    }
}
