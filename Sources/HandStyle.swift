import AppKit
import UniformTypeIdentifiers

enum SecondHandInAmbient: String, Codable, CaseIterable {
    case fixed, ticking

    var title: String { self == .fixed ? "Fixe" : "Par seconde" }
}

enum HandPart: Int, CaseIterable {
    case hour, minute, second

    var field: Field {
        switch self {
        case .hour: .hourHand
        case .minute: .minuteHand
        case .second: .secondHand
        }
    }

    func width(for size: Int) -> Int {
        switch self {
        case .hour: max(5, size / 19)
        case .minute: max(4, size / 26)
        case .second: max(2, size / 105)
        }
    }
}

struct HandStyle: Codable, Equatable {
    enum Shape: String, Codable, CaseIterable {
        case baton = "Bâton", square = "Carrée", open = "Ajourée", dauphine = "Dauphine", arrow = "Flèche"
    }

    var shape: Shape
    var length: Double
    var thickness: Int?
    var ink: Int?
    var png: Data?
    var pivotX = 0.5
    var pivotY = 0.86
    var function: Field?
    var needleSweep: NeedleSweep?

    var valid: Bool {
        guard (0.15...1).contains(length), (1...42).contains(thickness ?? 1),
              (0...0xFFFFFF).contains(ink ?? 0), (0...1).contains(pivotX), (0...1).contains(pivotY),
              function?.isHand != false, needleSweep.map({ function?.isGaugeHand == true && $0.valid }) != false
        else { return false }
        guard let png else { return true }
        return png.count <= 1_500_000 && Self.image(png) != nil
    }

    static func image(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, (1...512).contains(w),
              let h = info[kCGImagePropertyPixelHeight] as? Int, (1...512).contains(h)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    @MainActor static func chooseImage() throws -> CGImage? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png]
        panel.message = "Choisissez une aiguille dirigée vers midi, sur fond transparent."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512
              ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }

    func sprite(_ part: HandPart, on element: Element, accent: Int, brightness: Double) -> Sprite {
        let field = function ?? part.field
        let diameter = element.size, radius = diameter / 2
        let height = max(1, Int((Double(radius) * length).rounded(.down)))
        let width = thickness ?? part.width(for: diameter)
        let rgb = ink ?? (part == .second ? accent : element.color)
        if let png, let source = Self.image(png) {
            let w = min(width, radius)
            let px = min(w - 1, Int((pivotX * Double(w)).rounded()))
            let py = min(height - 1, Int((pivotY * Double(height)).rounded()))
            let image = Renderer.image(w, height) { c in
                let rect = CGRect(x: 0, y: 0, width: w, height: height)
                c.interpolationQuality = .high
                Renderer.draw(source, at: rect, in: c)
                if ink != nil {
                    c.setBlendMode(.sourceIn)
                    c.setFillColor(rgb.rgb(brightness))
                    c.fill(rect)
                } else if brightness < 1 {
                    c.setBlendMode(.sourceAtop)
                    c.setFillColor(gray: 0, alpha: 1 - brightness)
                    c.fill(rect)
                }
            }
            return Sprite(field: field, x: element.x - px, y: element.y - py,
                          images: [image], pivot: CGPoint(x: px, y: py), needleSweep: needleSweep)
        }

        let tail = part == .second ? diameter / 7 : diameter / (part == .hour ? 18 : 16)
        let hub = max(4, diameter / 32)
        let half = max(hub, (width + 1) / 2)
        let image = Renderer.image(2 * half, height + max(tail, hub) + 1) { c in
            c.translateBy(x: CGFloat(half), y: 0)
            let r = CGFloat(width) / 2, end = CGFloat(height + tail)
            let bar = CGRect(x: -r, y: 0, width: CGFloat(width), height: end)
            c.setFillColor(rgb.rgb(brightness))
            switch shape {
            case .dauphine:
                c.move(to: .zero)
                c.addLine(to: CGPoint(x: r, y: CGFloat(height) * 0.76))
                c.addLine(to: CGPoint(x: 0, y: end))
                c.addLine(to: CGPoint(x: -r, y: CGFloat(height) * 0.76))
                c.fillPath()
            case .arrow:
                let head = min(CGFloat(height) * 0.45, max(r * 2.4, 9))
                c.move(to: .zero)
                c.addLine(to: CGPoint(x: r, y: head))
                c.addLine(to: CGPoint(x: -r, y: head))
                c.fillPath()
                c.fill(CGRect(x: -r * 0.4, y: head - 1, width: r * 0.8, height: end - head + 1))
            case .baton, .square, .open:
                let corner = shape == .square ? 0 : min(r, end / 2)
                c.addPath(CGPath(roundedRect: bar, cornerWidth: corner, cornerHeight: corner, transform: nil))
                c.fillPath()
                if shape == .open {
                    c.clear(bar.insetBy(dx: bar.width * 0.28, dy: bar.height * 0.20))
                }
            }
            c.fillEllipse(in: CGRect(x: -hub, y: height - hub, width: 2 * hub, height: 2 * hub))
        }
        return Sprite(field: field, x: element.x - half, y: element.y - height,
                      images: [image], pivot: CGPoint(x: half, y: height), needleSweep: needleSweep)
    }
}

extension Element {
    var resolvedHands: [HandStyle] {
        if let handStyles, handStyles.count == 3 { return handStyles }
        let shape = HandStyle.Shape(rawValue: handShape) ?? .baton
        return [HandStyle(shape: shape, length: 0.61), HandStyle(shape: shape, length: 0.87),
                HandStyle(shape: shape == .open ? .baton : shape, length: 1 - 3 / Double(size / 2))]
    }

    var validHands: Bool {
        guard let handStyles else { return true }
        return kind == .hands && handStyles.count == 3 && handStyles.allSatisfy(\.valid)
    }
}
