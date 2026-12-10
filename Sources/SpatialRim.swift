import CoreGraphics

extension Renderer {
    static func spatialRim(backdrop: CGImage, indices: CGImage) -> CGImage {
        let inset: CGFloat = 20
        let opening = screen.insetBy(dx: inset, dy: inset)
        let openingRadius = 101 - inset
        return image(Int(screen.width), Int(screen.height)) { context in
            context.saveGState()
            context.addRect(screen)
            context.addPath(CGPath(roundedRect: opening, cornerWidth: openingRadius,
                                   cornerHeight: openingRadius, transform: nil))
            context.clip(using: .evenOdd)
            draw(backdrop, at: screen, in: context)
            context.restoreGState()
            draw(indices, at: screen, in: context)
        }
    }
}
