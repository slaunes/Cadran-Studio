import CoreGraphics
import Foundation

enum Decor {
    static func draw(_ face: Face, in c: CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        switch face.style {
        case .tagHeuer, .speedmaster: break
        case .sprint: sprint(face, c)
        case .orbit: orbit(face, c)
        case .dune: dune(face, c)
        case .polar: polar(face, c)
        }
    }

    private static func color(_ rgb: Int, _ opacity: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: opacity)
    }

    private static func sprint(_ f: Face, _ c: CGContext) {
        c.setLineWidth(6)
        c.setLineCap(.butt)
        for i in 0..<29 {
            let x = 76 + CGFloat(i) * 10
            c.setStrokeColor(i < 19 ? color(f.accent) : color(f.ink, 0.21))
            c.move(to: CGPoint(x: x - 3, y: 476))
            c.addLine(to: CGPoint(x: x + 3, y: 460))
            c.strokePath()
        }
        c.setFillColor(color(f.accent))
        for x in [102, 324] { c.fillEllipse(in: CGRect(x: x, y: 40, width: 6, height: 6)) }
    }

    private static func orbit(_ f: Face, _ c: CGContext) {
        c.translateBy(x: 216, y: 257)
        c.setLineCap(.round)
        for n in 0..<120 {
            if n < 57 || n > 63 {
                let hour = n.isMultiple(of: 10), minute = n.isMultiple(of: 2)
                let length: CGFloat = hour ? 27 : minute ? 11 : 5
                c.setStrokeColor(hour ? color(f.accent) : color(f.ink, minute ? 0.82 : 0.38))
                c.setLineWidth(hour ? 8 : minute ? 3 : 1.5)
                c.move(to: CGPoint(x: 0, y: -193))
                c.addLine(to: CGPoint(x: 0, y: -193 + length))
                c.strokePath()
            }
            c.rotate(by: .pi / 60)
        }
        for r: CGFloat in [151, 155] {
            c.setStrokeColor(color(f.accent, r == 151 ? 0.22 : 0.09))
            c.setLineWidth(1)
            c.strokeEllipse(in: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
        }
        for _ in 0..<12 {
            c.setFillColor(color(f.ink, 0.78))
            c.fillEllipse(in: CGRect(x: -2.5, y: -145.5, width: 5, height: 5))
            c.rotate(by: .pi / 6)
        }
    }

    private static func dune(_ f: Face, _ c: CGContext) {
        func gradient(_ colors: [CGColor], from y: CGFloat, to end: CGFloat) {
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                            colors: colors as CFArray, locations: nil) else { return }
            c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: y), end: CGPoint(x: 0, y: end),
                                 options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        gradient([color(f.base), color(f.base), color(0x9d4655), color(f.accent)], from: 55, to: 347)
        c.saveGState()
        c.setShadow(offset: .zero, blur: 55, color: color(f.accent))
        c.setFillColor(color(0xffdfad))
        c.fillEllipse(in: CGRect(x: 249, y: 269, width: 102, height: 102))
        c.restoreGState()

        func ridge(_ start: CGFloat, _ first: CGPoint, _ second: CGPoint, _ end: CGFloat,
                   _ colors: [CGColor], _ range: ClosedRange<CGFloat>) {
            c.saveGState()
            c.move(to: CGPoint(x: 0, y: start))
            c.addCurve(to: CGPoint(x: 432, y: end), control1: first, control2: second)
            c.addLine(to: CGPoint(x: 432, y: 515))
            c.addLine(to: CGPoint(x: 0, y: 515))
            c.closePath()
            c.clip()
            gradient(colors, from: range.lowerBound, to: range.upperBound)
            c.restoreGState()
        }
        ridge(319, CGPoint(x: 137, y: 251), CGPoint(x: 272, y: 361), 347,
              [color(0xffb68d), color(f.accent)], 292...360)
        ridge(379, CGPoint(x: 179, y: 385), CGPoint(x: 363, y: 288), 305,
              [color(0xc95c58), color(0xffaf7f)], 303...399)
        ridge(304, CGPoint(x: 99, y: 314), CGPoint(x: 190, y: 413), 384,
              [color(0x88405a), color(0xe16e61)], 302...392)
        ridge(434, CGPoint(x: 172, y: 357), CGPoint(x: 303, y: 413), 344,
              [color(0x6f3449), color(f.base)], 349...453)
        ridge(387, CGPoint(x: 207, y: 416), CGPoint(x: 263, y: 521), 487,
              [color(f.base), color(0x21182e)], 387...514)

        if let hour = f.layers.first(where: { $0.visible && $0.kind == .hour }),
           let minute = f.layers.first(where: { $0.visible && $0.kind == .minute }),
           abs(hour.y - minute.y) < 10, minute.rect.minX - hour.rect.maxX >= 16 {
            c.setFillColor(color(hour.color))
            let x = (minute.rect.minX + hour.rect.maxX) / 2
            let y = CGFloat(hour.y + minute.y) / 2
            for offset: CGFloat in [-21, 21] {
                c.fillEllipse(in: CGRect(x: x - 7, y: y + offset - 7, width: 14, height: 14))
            }
        }
    }

    private static func polar(_ f: Face, _ c: CGContext) {
        for _ in 0..<2 {
            for i in 0...40 {
                let t = CGFloat(i) / 40
                let v = t * 285
                c.move(to: CGPoint(x: -130 + v, y: -15))
                c.addCurve(to: CGPoint(x: 13 + v * 0.5, y: 181 + v * 0.22),
                           control1: CGPoint(x: 20 + v, y: 38),
                           control2: CGPoint(x: -86 + v * 0.7, y: 94 + v * 0.10))
                c.addCurve(to: CGPoint(x: 4 + v * 0.43, y: 399 + v * 0.27),
                           control1: CGPoint(x: 112 + v * 0.3, y: 268 + v * 0.34),
                           control2: CGPoint(x: -57 + v * 0.31, y: 355 + v * 0.30))
                c.addCurve(to: CGPoint(x: 155 + v * 0.47, y: 538),
                           control1: CGPoint(x: 65 + v * 0.55, y: 443 + v * 0.24),
                           control2: CGPoint(x: 114 + v * 0.5, y: 407 + v * 0.13))
                let major = i.isMultiple(of: 5)
                c.setStrokeColor(color(f.accent, (major ? 0.58 : 0.32) * (1 - t * t)))
                c.setLineWidth(major ? 1.6 : 1)
                c.strokePath()
            }
            c.translateBy(x: 432, y: 514)
            c.rotate(by: .pi)
        }
    }
}
