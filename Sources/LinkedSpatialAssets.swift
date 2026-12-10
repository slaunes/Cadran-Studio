import CoreGraphics
import Foundation

extension WatchExport.Field {
    var canFollowBackdrop: Bool {
        switch self {
        case .image, .day, .temperature, .heart, .batteryHand, .hourHand, .minuteHand, .secondHand: true
        default: false
        }
    }

    var spatialClockPart: String? {
        switch self {
        case .hourHand: "hour"
        case .minuteHand: "minute"
        case .secondHand: "second"
        default: nil
        }
    }
}

struct LinkedSpatialAssets {
    private struct InvalidLayer: LocalizedError {
        var errorDescription: String? { "Ce calque ne peut pas suivre le fond sur la montre." }
    }
    private(set) var files: [WatchExport.SpatialFile] = []
    private(set) var config = ""

    init(_ layers: [Sprite], margin: Int) throws {
        var entries: [String] = []
        var hands: [String] = []
        var clockInterval = 1000

        func flushHands() {
            guard !hands.isEmpty else { return }
            entries.append("{clock={hands={\(hands.joined(separator: ","))},interval=\(clockInterval)}}")
            hands.removeAll()
            clockInterval = 1000
        }

        for layer in layers {
            guard let first = layer.images.first, layer.field.canFollowBackdrop else { throw InvalidLayer() }
            let position = "x=\(layer.x + margin),y=\(layer.y + margin)"
            let name = try addImageStrip(layer.images)

            if let part = layer.field.spatialClockPart, let pivot = layer.pivot {
                hands.append("{\(position),image=\"\(name)\",pivotX=\(Int(pivot.x)),pivotY=\(Int(pivot.y)),part=\"\(part)\"}")
                clockInterval = min(clockInterval, layer.intervalMS)
                continue
            }
            flushHands()

            let strip = "\(position),strip=\"\(name)\""
            switch layer.field {
            case .image:
                if let animation = layer.animation {
                    entries.append("{pulse={\(strip),width=\(first.width),height=\(first.height),count=\(layer.images.count),delay=\(animation.frameDelayMS)}}")
                } else {
                    entries.append("{image=\"\(name)\",\(position)}")
                }
            case .batteryHand:
                guard let pivot = layer.pivot else { throw InvalidLayer() }
                let sweep = layer.needleSweep ?? NeedleSweep()
                let needle = "{\(position),image=\"\(name)\",pivotX=\(Int(pivot.x)),pivotY=\(Int(pivot.y))}"
                entries.append("{battery={start=\(sweep.start),travel=\(sweep.travel),needles={\(needle)}}}")
            case .temperature, .heart, .day:
                let columns = layer.field.columns(forFrameCount: layer.images.count)
                let field = layer.field == .day ? "date" : layer.field.rawValue
                let digits = "digitWidth=\(first.width),digitHeight=\(first.height),columns=\(columns)"
                entries.append("{\(field)={\(strip),\(digits),hasMinus=\(layer.images.count == 11)}}")
            default:
                throw InvalidLayer()
            }
        }
        flushHands()
        config = "{" + entries.joined(separator: ",\n") + "}"
    }

    private mutating func addImageStrip(_ images: [CGImage]) throws -> String {
        guard let first = images.first else { throw InvalidLayer() }
        let name = "attached-\(files.count).bin"
        let strip = images.count == 1 ? first : Renderer.image(first.width * images.count, first.height) { context in
            context.interpolationQuality = .none
            for (index, image) in images.enumerated() {
                let rect = CGRect(x: index * first.width, y: 0, width: first.width, height: first.height)
                Renderer.draw(image, at: rect, in: context)
            }
        }
        files.append(WatchExport.SpatialFile(name: "_lua/" + name, data: try SpatialBitmap.encode(strip)))
        return name
    }
}
