import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

extension WatchExport.Layer {
    func withHeartPulse() -> Self {
        guard field == .image, animation == nil, images.count == 1, let original = images.first else { return self }
        let scales: [CGFloat] = [0.88, 0.92, 1, 0.94, 0.89, 0.94, 0.97, 0.92, 0.88, 0.88, 0.88, 0.88]
        let bounds = CGRect(x: 0, y: 0, width: original.width, height: original.height)
        var frames: [CGFloat: CGImage] = [1: original]
        let images = scales.map { scale in
            if let frame = frames[scale] { return frame }
            let rect = bounds.insetBy(dx: bounds.width * (1 - scale) / 2, dy: bounds.height * (1 - scale) / 2)
            let frame = Renderer.image(original.width, original.height) { context in
                context.interpolationQuality = .high
                Renderer.draw(original, at: rect, in: context)
            }
            frames[scale] = frame
            return frame
        }
        var result = Self(field: field, x: x, y: y, images: images)
        result.animation = WatchExport.Animation(frameDelayMS: 75, repeatCount: 0)
        return result
    }
}

extension Face {
    @discardableResult
    mutating func separateTagHeartForPulse() -> Bool {
        guard style == .tagHeuer, layers.count < 128,
              let index = layers.firstIndex(where: { TagCardioArtwork.isStock($0.asset) }),
              let asset = layers[index].asset,
              let artwork = TagCardioArtwork.separate(asset.pngs[0]) else { return false }
        var backing = layers[index]
        let bounds = backing.rect
        let x = Int((bounds.minX + TagCardioArtwork.crop.minX * bounds.width / CGFloat(asset.width)).rounded())
        let y = Int((bounds.minY + TagCardioArtwork.crop.minY * bounds.height / CGFloat(asset.height)).rounded())
        var heart = Element(sprite: Sprite(field: .image, x: x, y: y, images: [artwork.heart]), ambient: backing.onlyAmbient)
        heart.assetScale = backing.assetScale
        heart.assetScaleY = backing.assetScaleY
        heart.assetAspectUnlocked = backing.assetAspectUnlocked
        heart.x = x + heart.width / 2
        heart.y = y + heart.height / 2
        heart.visible = backing.visible
        heart.ambient = backing.ambient
        heart.assetTint = backing.assetTint
        heart.layerName = "Cœur"
        heart.pulseHeart = true
        guard heart.validAsset && heart.validAssetTransform && heart.validPosition else { return false }

        backing.asset = ImportedAsset(field: .image, width: asset.width, height: asset.height,
                                      pngs: [Renderer.png(artwork.backing)], pivot: nil)
        backing.pulseHeart = nil
        layers[index] = backing
        layers.insert(heart, at: index + 1)
        return true
    }
}

private enum TagCardioArtwork {
    static let side = 130
    static let crop = CGRect(x: 43, y: 76, width: 44, height: 42)

    static func isStock(_ asset: ImportedAsset?) -> Bool {
        guard let asset, asset.field == .image, asset.width == side, asset.height == side,
              asset.pngs.count == 1, let png = asset.pngs.first else { return false }
        let digest = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        return digest == "3101562c753f904cc2bcf659db348a144cd40164e316603c1cbb1b2bbd2d7d7b"
    }

    static func separate(_ png: Data) -> (backing: CGImage, heart: CGImage)? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let original = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        var backing = [UInt8](repeating: 0, count: side * side * 4)
        let drew = backing.withUnsafeMutableBytes { pixels -> Bool in
            guard let context = CGContext(data: pixels.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: space, bitmapInfo: format) else { return false }
            context.draw(original, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drew else { return nil }
        let width = Int(crop.width), height = Int(crop.height)
        let originX = Int(crop.minX), originY = Int(crop.minY)
        let flat: [UInt8] = [4, 5, 6, 255]
        var heart = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let source = ((originY + y) * side + originX + x) * 4
                let destination = (y * width + x) * 4
                // Remove the flat backing color from the baked antialiased edge.
                let coverage = Double(max(0, Int(backing[source]) - Int(flat[0]))) / Double(255 - flat[0])
                let alpha = UInt8((coverage * 255).rounded())
                for channel in 0..<3 {
                    let foreground = Double(backing[source + channel]) - Double(flat[channel]) * (1 - coverage)
                    heart[destination + channel] = min(alpha, UInt8(clamping: Int(foreground.rounded())))
                    backing[source + channel] = flat[channel]
                }
                heart[destination + 3] = alpha
                backing[source + 3] = flat[3]
            }
        }
        func image(_ bytes: [UInt8], width: Int, height: Int) -> CGImage? {
            guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: format),
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        guard let cleaned = image(backing, width: side, height: side),
              let separated = image(heart, width: width, height: height) else { return nil }
        return (cleaned, separated)
    }
}
