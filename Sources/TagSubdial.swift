import AppKit
import CryptoKit

extension Face {
    mutating func configureTagSubdial() {
        if let smallSeconds = layers.first(where: { $0.asset?.field == .smallSeconds }) {
            convertSubdialToBattery(smallSeconds.id)
        }
        if let index = layers.firstIndex(where: { $0.kind == .hands }) {
            layers[index].ambientSecondHand = .fixed
        }
    }

    @discardableResult
    mutating func convertSubdialToBattery(_ id: UUID) -> Bool {
        guard let index = layers.firstIndex(where: { $0.id == id }),
              var hand = layers[index].convertedSubdialHand(to: .batteryHand) else { return false }
        let stockBacking = layers.indices.prefix(index).reversed().first { i in
            guard let asset = layers[i].asset, asset.field == .image, asset.width == 130, asset.height == 130,
                  let png = asset.pngs.first, layers[i].onlyAmbient == hand.onlyAmbient else { return false }
            return SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined() == Self.secondsBackingHash
        }
        if let stockBacking, let asset = layers[stockBacking].asset,
           let background = Self.batteryGraduations(on: asset.pngs[0]) {
            layers[stockBacking].asset = ImportedAsset(field: .image, width: 130, height: 130, pngs: [background], pivot: nil)
            layers[stockBacking].layerName = "Graduations de batterie"
        }
        if hand.layerName == nil || hand.layerName == "Petite seconde" { hand.layerName = "Aiguille de batterie" }
        layers[index] = hand
        return true
    }

    private static let secondsBackingHash = "f51ad4a4e7ab8815fe242ad2cb8feb358bfa1f2e7fe8412b9f164354a5d4b227"

    private static func batteryGraduations(on png: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let sweep = NeedleSweep(start: -1350, travel: 2700)
        let size = CGRect(x: 0, y: 0, width: 130, height: 130)
        let image = Renderer.image(130, 130) { context in
            Renderer.draw(original, at: size, in: context)
            let markings = CGMutablePath()
            markings.addEllipse(in: size.insetBy(dx: 6, dy: 6))
            markings.addEllipse(in: size.insetBy(dx: 25, dy: 25))
            context.addPath(markings)
            context.setFillColor(0x030405.rgb())
            context.fillPath(using: .evenOdd)

            func position(_ distance: Double, _ ratio: Double) -> CGPoint {
                let angle = (Double(sweep.start) + Double(sweep.travel) * ratio) * .pi / 1800
                return CGPoint(x: 65 + distance * sin(angle), y: 65 - distance * cos(angle))
            }
            context.setLineCap(.round)
            for step in 0...8 {
                let major = step.isMultiple(of: 2), ratio = Double(step) / 8
                context.setStrokeColor((major ? 0xDCE2E7 : 0x626871).rgb())
                context.setLineWidth(major ? 1.5 : 1)
                context.move(to: position(major ? 54 : 56, ratio))
                context.addLine(to: position(58, ratio))
                context.strokePath()
                if major {
                    let label = String(step * 100 / 8)
                    let width = label.count * 7
                    let mark = Renderer.label(label, width, 9, 0xECF0F2.rgb(), .light)
                    let center = position(46, ratio)
                    Renderer.draw(mark, at: CGRect(x: center.x - CGFloat(width) / 2, y: center.y - 4.5,
                                                    width: CGFloat(width), height: 9), in: context)
                }
            }
            Renderer.draw(Renderer.label("%", 10, 8, 0x9FA8B2.rgb(), .light),
                          at: CGRect(x: 60, y: 108, width: 10, height: 8), in: context)
        }
        return Renderer.png(image)
    }
}

extension Studio {
    func convertSelectedSubdialToBattery() {
        guard let selection else { return }
        var updated = face
        guard updated.convertSubdialToBattery(selection) else {
            error = "Cette animation ne contient pas une aiguille isolée avec un pivot reconnu."
            return
        }
        change { $0 = updated }
        message("Aiguille de batterie créée")
    }
}
