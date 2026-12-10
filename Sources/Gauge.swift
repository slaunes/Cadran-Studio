import CoreGraphics

enum GaugeSource: String, Codable, CaseIterable {
    case battery, temperature, stepGoal, calorieGoal, heart, humidity

    var title: String { field.title }

    var field: Field {
        switch self {
        case .battery: .battery
        case .temperature: .temperature
        case .stepGoal: .stepPercent
        case .calorieGoal: .caloriePercent
        case .heart: .heart
        case .humidity: .humidity
        }
    }

    var range: ClosedRange<Int> {
        switch self {
        case .temperature: -20...50
        case .heart: 40...200
        default: 0...100
        }
    }
}

struct Gauge: Codable, Equatable {
    enum Shape: String, Codable, CaseIterable {
        case circle, arc, rectangle, roundedRectangle

        var title: String {
            switch self {
            case .circle: "Cercle"
            case .arc: "Arc"
            case .rectangle: "Rectangle"
            case .roundedRectangle: "Rectangle arrondi"
            }
        }

        var isRectangular: Bool { self == .rectangle || self == .roundedRectangle }

        // Angles are in tenths of a degree, clockwise from the top.
        var startAngle: Int { self == .arc ? 2250 : 0 }
        var sweepAngle: Int { self == .arc ? 2700 : 3600 }
    }

    enum Fill: String, Codable, CaseIterable {
        case solid, outline

        var title: String { self == .solid ? "Plein" : "Contour" }
    }

    static let heightRange = 6...160
    static let strokeRange = 1...96

    var source: GaugeSource = .battery
    var shape: Shape = .circle
    var fill: Fill = .outline
    var height = 32
    var stroke = 8
    var track: Int? = 0x30353D

    var valid: Bool {
        Self.heightRange.contains(height) && Self.strokeRange.contains(stroke)
            && (0...0xFFFFFF).contains(track ?? 0)
    }

    func height(for width: Int) -> Int { shape.isRectangular ? height : width }

    func effectiveStroke(for width: Int) -> CGFloat {
        guard fill == .outline else { return 0 }
        // Keep a visible opening even when the requested stroke is very thick.
        return min(CGFloat(stroke), CGFloat(min(width, height(for: width)) - 1) / 2)
    }

    func artwork(width: Int, progress: Double, ink: Int, brightness: Double, drawTrack: Bool = true) -> CGImage {
        let height = height(for: width)
        let fraction = progress.isNaN ? 0 : min(1, max(0, progress))
        let line = effectiveStroke(for: width)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let pathBounds = bounds.insetBy(dx: line / 2, dy: line / 2)

        return Renderer.image(width, height) { context in
            func draw(_ color: CGColor, at fraction: CGFloat) {
                guard fraction > 0 else { return }
                context.saveGState()
                if shape.isRectangular {
                    if fraction < 1 {
                        context.clip(to: CGRect(x: 0, y: 0, width: bounds.width * fraction, height: bounds.height))
                    }
                    if shape == .roundedRectangle {
                        let radius = max(0, min(bounds.width, bounds.height) / 4 - line / 2)
                        context.addPath(CGPath(roundedRect: pathBounds, cornerWidth: radius, cornerHeight: radius,
                                               transform: nil))
                    } else {
                        context.addRect(pathBounds)
                    }
                } else if shape == .circle && fraction == 1 {
                    context.addEllipse(in: pathBounds)
                } else {
                    let center = CGPoint(x: pathBounds.midX, y: pathBounds.midY)
                    let start = CGFloat(shape.startAngle) * .pi / 1800 - .pi / 2
                    let end = start + CGFloat(shape.sweepAngle) * .pi / 1800 * fraction
                    if line == 0 { context.move(to: center) }
                    context.addArc(center: center, radius: pathBounds.width / 2, startAngle: start,
                                   endAngle: end, clockwise: false)
                    if line == 0 { context.closePath() }
                }
                if line > 0 {
                    context.setStrokeColor(color)
                    context.setLineWidth(line)
                    context.strokePath()
                } else {
                    context.setFillColor(color)
                    context.fillPath()
                }
                context.restoreGState()
            }

            if drawTrack && fraction < 1, let track { draw(track.rgb(brightness), at: 1) }
            draw(ink.rgb(brightness), at: fraction)
        }
    }
}
