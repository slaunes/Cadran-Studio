import AppKit
import CoreImage.CIFilterBuiltins
import CoreText
import ImageIO

typealias Field = WatchExport.Field
typealias Sprite = WatchExport.Layer

extension Int {
    func rgb(_ factor: Double = 1) -> CGColor {
        CGColor(srgbRed: Double((self >> 16) & 255) * factor / 255,
                green: Double((self >> 8) & 255) * factor / 255,
                blue: Double(self & 255) * factor / 255, alpha: 1)
    }
}

enum Renderer {
    private static let shadowContext = CIContext()
    static let demo = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 10, minute: 9, second: 34))!
    static let weekdays = ["DIM", "LUN", "MAR", "MER", "JEU", "VEN", "SAM"]
    static func image(_ w: Int, _ h: Int, drawing: (CGContext) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: 1, y: -1)
        drawing(c)
        return c.makeImage()!
    }
    static func draw(_ bitmap: CGImage, at rect: CGRect, in c: CGContext) {
        c.saveGState()
        c.translateBy(x: rect.minX, y: rect.maxY)
        c.scaleBy(x: 1, y: -1)
        c.draw(bitmap, in: CGRect(origin: .zero, size: rect.size))
        c.restoreGState()
    }
    static func png(_ bitmap: CGImage) -> Data {
        NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:])!
    }
    private static let photos: NSCache<NSData, CGImage> = {
        let cache = NSCache<NSData, CGImage>()
        cache.countLimit = 4
        cache.totalCostLimit = 40 * 1024 * 1024
        return cache
    }()

    static func photoImage(_ data: Data) -> CGImage? {
        let key = data as NSData
        if let photo = photos.object(forKey: key) { return photo }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        guard let photo = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ] as CFDictionary) else { return nil }
        photos.setObject(photo, forKey: key, cost: photo.bytesPerRow * photo.height)
        return photo
    }
    static let screen = CGRect(x: 0, y: 0, width: 432, height: 514)

    private static func withBackgroundTransform(_ face: Face, in context: CGContext, drawing: () -> Void) {
        let placement = face.placement
        context.saveGState()
        context.translateBy(x: screen.midX + CGFloat(placement.x), y: screen.midY + CGFloat(placement.y))
        context.rotate(by: placement.rotation * .pi / 180)
        context.scaleBy(x: placement.mirrored ? -face.photoScale : face.photoScale, y: face.photoVerticalScale)
        context.translateBy(x: -screen.midX, y: -screen.midY)
        drawing()
        context.restoreGState()
    }

    static func backgroundPhotoBounds(_ photo: CGImage) -> CGRect {
        let scale = max(screen.width / CGFloat(photo.width), screen.height / CGFloat(photo.height))
        let width = CGFloat(photo.width) * scale, height = CGFloat(photo.height) * scale
        return CGRect(x: screen.midX - width / 2, y: screen.midY - height / 2, width: width, height: height)
    }

    static func drawBackgroundPhoto(_ photo: CGImage, on face: Face, in context: CGContext) {
        let reference = face.photo.flatMap(photoImage) ?? photo
        withBackgroundTransform(face, in: context) {
            draw(photo, at: backgroundPhotoBounds(reference), in: context)
        }
    }

    static func gaussianBlur(_ bitmap: CGImage, radius: Float, clampEdges: Bool = false) -> CGImage? {
        let input = CIImage(cgImage: bitmap)
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = clampEdges ? input.clampedToExtent() : input
        blur.radius = radius
        guard let output = blur.outputImage else { return nil }
        return shadowContext.createCGImage(output, from: input.extent)
    }

    private static func drawReliefBackground(_ photo: CGImage, on face: Face, in context: CGContext) {
        let framed = image(Int(screen.width), Int(screen.height)) { drawBackgroundPhoto(photo, on: face, in: $0) }
        guard let softened = gaussianBlur(framed, radius: 2.6, clampEdges: true) else {
            drawBackgroundPhoto(photo, on: face, in: context)
            return
        }
        // Keep the photo's original coverage, including transparent edges over the dial color.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        draw(framed, at: screen, in: context)
        context.setBlendMode(.sourceAtop)
        draw(softened, at: screen, in: context)
        context.endTransparencyLayer()
    }

    static func background(_ face: Face, aod: Bool = false) -> CGImage {
        image(432,514) { c in
            c.setFillColor((aod ? 0 : face.base).rgb())
            c.fill(screen)
            guard !aod else { return }
            let photo = face.photo.flatMap(photoImage)
            if face.hasDepthRelief, let photo {
                drawReliefBackground(photo, on: face, in: c)
            }
            withBackgroundTransform(face, in: c) {
                if !face.hasDepthRelief, let photo {
                    draw(photo, at: backgroundPhotoBounds(photo), in: c)
                }
                if face.decoration { Decor.draw(face, in: c) }
            }
            if face.photo != nil && face.darkness > 0 {
                c.setFillColor(CGColor(gray: 0, alpha: face.darkness))
                c.fill(screen)
            }
        }
    }

    // Outline measurements keep digits at a fixed advance on the watch.
    static func label(_ text: String, _ w: Int, _ h: Int, _ color: CGColor, _ type: Typeface = .bold) -> CGImage {
        let font: NSFont
        switch type {
        case .bold: font = .monospacedDigitSystemFont(ofSize: 100, weight: h >= 80 ? .black : .bold)
        case .light: font = .monospacedDigitSystemFont(ofSize: 100, weight: .light)
        case .rounded:
            let rounded = NSFont.systemFont(ofSize: 100, weight: .heavy).fontDescriptor.withDesign(.rounded)
            font = rounded.flatMap { NSFont(descriptor: $0, size: 100) } ?? .boldSystemFont(ofSize: 100)
        case .mono: font = .monospacedSystemFont(ofSize: 100, weight: .semibold)
        }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(cgColor: color)!]))
        let box = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
        return image(w,h) { c in
            guard box.width > 0, box.height > 0 else { return }
            var sx = CGFloat(w) * (h >= 80 ? 0.946 : 0.90) / box.width
            let sy = CGFloat(h) * (h >= 80 ? 0.978 : 0.86) / box.height
            if text == "1" { sx = min(sx, sy * 1.10) }
            if text.count > 1 { sx = min(sx, sy * 1.2) }
            c.translateBy(x: CGFloat(w)/2, y: CGFloat(h)/2)
            c.scaleBy(x: sx, y: -sy)
            c.textPosition = CGPoint(x: -box.midX, y: -box.midY)
            CTLineDraw(line, c)
        }
    }
    static func symbol(_ name: String, size: Int, color: CGColor) -> CGImage {
        image(size,size) { c in
            let config = NSImage.SymbolConfiguration(pointSize: CGFloat(size), weight: .semibold)
            guard let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config),
                  let mask = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let scale = CGFloat(size) * 0.98 / CGFloat(max(mask.width, mask.height))
            let w = CGFloat(mask.width)*scale, h = CGFloat(mask.height)*scale
            let rect = CGRect(x: (CGFloat(size)-w)/2, y: (CGFloat(size)-h)/2, width: w, height: h)
            draw(mask, at: rect, in: c)
            c.setBlendMode(.sourceIn)
            c.setFillColor(color)
            c.fill(CGRect(x: 0, y: 0, width: size, height: size))
        }
    }
    static func sprites(_ face: Face, aod: Bool = false, includeDepthForeground: Bool = true) -> [Sprite] {
        let artwork = face.layers.filter {
            !$0.isShortcutRegion && $0.visible && (!aod || $0.ambient) && (aod || !$0.onlyAmbient)
        }.flatMap { element -> [Sprite] in
            let e = element, h = e.size, x = Int(e.rect.minX), y = Int(e.rect.minY)
            let brightness = aod ? face.aodBrightness : 1
            let color = e.color.rgb(brightness), accent = face.accent.rgb(brightness)
            let w = e.width
            func withShadows(_ hands: [Sprite]) -> [Sprite] {
                guard e.handShadow == true, !aod else { return hands }
                return hands.compactMap { handShadow($0, distance: e.handShadowDistance ?? 5) } + hands
            }
            if e.bluetoothAppearance != nil, let sprite = bluetoothSprite(e, brightness: brightness) {
                return [sprite]
            }
            if let asset = e.asset {
                let images = asset.pngs.compactMap { data -> CGImage? in
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                    guard let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
                    return original
                }
                guard images.count == asset.pngs.count else { return [] }
                if e.isStaticImage, let image = images.first {
                    guard let capped = e.clippedImageSprite(image, brightness: brightness) else { return [] }
                    return [e.pulseHeart == true && !aod ? capped.withHeartPulse() : capped]
                }
                if aod && asset.field == .smallSeconds { return [] }
                let result = e.transformedAsset(images, brightness: brightness)
                if aod, asset.animation != nil, let first = result.images.first {
                    return [Sprite(field: .image, x: x, y: y, images: [first])]
                }
                let sprite = Sprite(field: asset.field, x: x, y: y, images: result.images, pivot: result.pivot,
                                    intervalMS: asset.field == .secondHand ? (e.secondIntervalMS ?? 1000) : 1000,
                                    needleSweep: asset.needleSweep, progress: e.scaledProgress, animation: asset.animation)
                if aod && asset.field == .secondHand {
                    return [ambientHand(sprite, mode: e.ambientSecondHand ?? .fixed)]
                }
                return asset.field.isHand ? withShadows([sprite]) : [sprite]
            }
            func numbers(_ field: Field, _ left: Int, _ top: Int, _ cell: Int) -> Sprite {
                var glyphs = (0...9).map { label(String($0), cell, h, color, e.font) }
                if field.isTemperature {
                    glyphs.append(image(cell, h) { c in
                        let thickness = max(2, h / 8)
                        c.setFillColor(color)
                        c.fill(CGRect(x: cell / 8, y: (h - thickness) / 2, width: cell * 3 / 4, height: thickness))
                    })
                }
                return Sprite(field: field, x: left, y: top, images: glyphs)
            }
            func fixed(_ bitmap: CGImage, _ left: Int, _ top: Int) -> Sprite {
                Sprite(field: .image, x: left, y: top, images: [bitmap])
            }
            func temperature(_ field: Field, _ left: Int, _ top: Int, _ width: Int) -> [Sprite] {
                let cell = h * 7 / 10
                let unitWidth = h * 11 / 10
                let digits = cell * field.columns
                let start = left + (width - digits - unitWidth) / 2
                let unit = label("°C", unitWidth, h * 4 / 5, color, e.font)
                return [numbers(field, start, top, cell), fixed(unit, start + digits, top + h / 20)]
            }
            func week(_ width: Int) -> Sprite {
                Sprite(field: .weekday, x: x, y: y, images: weekdays.map { label($0, width, h, color, e.font) })
            }
            switch e.kind {
            case .text: return [fixed(label(e.text, w, h, color, e.font), x, y)]
            case .hour: return [numbers(.hour, x, y, w/2)]
            case .minute: return [numbers(.minute, x, y, w/2)]
            case .second: return aod ? [] : [numbers(.second, x, y, w/2)]
            case .day: return [numbers(.day, x, y, w/2)]
            case .month: return [numbers(.month, x, y, w/2)]
            case .year: return [numbers(.year, x, y, w/4)]
            case .weekday: return [week(w)]
            case .alarm:
                let cell = h * 4 / 5
                return [numbers(.alarmHour,x,y,cell),fixed(label(":",cell,h,accent), x+2*cell,y),
                        numbers(.alarmMinute,x+3*cell,y,cell)]
            case .date:
                let cw = h * 3 / 4
                return [week(3*h), numbers(.day,x+3*h+h/3,y,cw),
                        fixed(label("/",h/2,h,accent),x+5*h,y),
                        numbers(.month,x+w-2*cw,y,cw)]
            case .bluetooth, .charging:
                return [Sprite(field: e.kind == .charging ? .charging : .bluetooth, x: x, y: y,
                               images: [symbol(e.kind.icon,size:h,color:0x555555.rgb(brightness)), symbol(e.kind.icon,size:h,color:color)])]
            case .weather, .weatherIcon:
                let icon = Sprite(field: .weatherIcon, x: x, y: y,
                                  images: WeatherSample.icons(size: e.height, color: e.kind == .weather ? accent : color))
                if e.kind == .weatherIcon { return [icon] }
                return [icon] + temperature(.temperature, x + e.height, e.y - h/2, w - e.height)
            case .gauge:
                guard let gauge = e.gauge else { return [] }
                let geometry: WatchExport.Progress.Geometry
                if gauge.shape.isRectangular {
                    geometry = .linear(startX: 0, startY: e.height / 2, endX: w, endY: e.height / 2, thickness: e.height)
                } else {
                    let thickness = gauge.fill == .solid ? max(1, w / 2) : max(1, Int(gauge.effectiveStroke(for: w).rounded()))
                    let start = gauge.shape.startAngle > 1800 ? gauge.shape.startAngle - 3600 : gauge.shape.startAngle
                    geometry = .circular(pivotX: w / 2, pivotY: w / 2, start: start, travel: gauge.shape.sweepAngle,
                                         radius: (w - thickness) / 2, thickness: thickness)
                }
                let range = gauge.source.range
                let progress = WatchExport.Progress(min: range.lowerBound, max: range.upperBound, geometry: geometry)
                let track = gauge.artwork(width: w, progress: 0, ink: e.color, brightness: brightness)
                let active = gauge.artwork(width: w, progress: 1, ink: e.color, brightness: brightness, drawTrack: false)
                return [Sprite(field: gauge.source.field, x: x, y: y, images: [track, active], progress: progress)]
            case .hands:
                let styles = e.resolvedHands
                let hands = HandPart.allCases.compactMap { part -> Sprite? in
                    let style = styles[part.rawValue]
                    let field = style.function ?? part.field
                    if part == .second && !e.secondsHand { return nil }
                    var sprite = style.sprite(part, on: e, accent: face.accent, brightness: brightness)
                    if field == .secondHand {
                        if aod { return e.ambientSecondHand.map { ambientHand(sprite, mode: $0) } }
                        sprite.intervalMS = e.secondIntervalMS ?? 1000
                    }
                    return sprite
                }
                return withShadows(hands)
            default:
                let field = e.source ?? e.kind.field
                if field.frames == 2 {
                    let icons = field == .amPm ? ["AM","PM"].map { label($0,w,h,color,e.font) }
                        : [symbol(field.symbolName,size:h,color:0x555555.rgb(brightness)),symbol(field.symbolName,size:h,color:color)]
                    return [Sprite(field: field, x: e.x-icons[0].width/2, y: y, images: icons)]
                }
                let cell = w / 5
                let value = field.isTemperature
                    ? temperature(field, x, y + e.height - h, w)
                    : [numbers(field, e.x-cell*field.columns/2, y+e.height-h, cell)]
                guard e.showIcon else { return value }
                let s = Int(Double(h)*1.48)
                let iconName = e.kind == .heart ? "heart.fill" : e.symbol
                let icon = symbol(iconName, size: s, color: accent)
                let artwork = fixed(icon, e.x-s/2, y)
                return [e.kind == .heart && e.pulseHeart == true && !aod ? artwork.withHeartPulse() : artwork] + value
            }
        }
        guard !aod else { return artwork }
        let foreground = includeDepthForeground ? (depthSprite(face).map { [$0] } ?? []) : []
        return artwork + foreground + shortcutSprites(face)
    }

    static func shortcutSprites(_ face: Face) -> [Sprite] {
        face.layers.compactMap { element in
            guard let shortcut = element.shortcut, let bounds = element.shortcutBounds else { return nil }
            let hitArea = image(Int(bounds.width), Int(bounds.height)) { _ in }
            return Sprite(field: .image, x: Int(bounds.minX), y: Int(bounds.minY), images: [hitArea], shortcut: shortcut)
        }
    }

    private static func handShadow(_ hand: Sprite, distance: Int) -> Sprite? {
        guard let pivot = hand.pivot, let source = hand.images.first else { return nil }
        // Move the absolute pivot. Offsetting the pixels inside the original pivot would rotate the light with the hand.
        let x = min(hand.x + Int((Double(distance) * 0.6).rounded()), Int(screen.maxX) - 1 - Int(pivot.x))
        let y = min(hand.y + Int((Double(distance) * 0.8).rounded()), Int(screen.maxY) - 1 - Int(pivot.y))
        let shifted = CGRect(x: x, y: y, width: source.width, height: source.height)
        let padding = 8
        let padded = shifted.insetBy(dx: -CGFloat(padding), dy: -CGFloat(padding))
        let bounds = screen.intersection(padded)
        let axis = CGPoint(x: shifted.minX + pivot.x, y: shifted.minY + pivot.y)
        guard !bounds.isEmpty, bounds.contains(axis) else { return nil }

        let silhouette = image(Int(padded.width), Int(padded.height)) { context in
            let rect = CGRect(x: padding, y: padding, width: source.width, height: source.height)
            draw(source, at: rect, in: context)
            context.setBlendMode(.sourceIn)
            context.setFillColor(gray: 0, alpha: 0.38)
            context.fill(rect)
        }
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = CIImage(cgImage: silhouette)
        blur.radius = 2.4 + Float(max(0, distance - 5)) * 0.06
        let crop = CGRect(x: bounds.minX - padded.minX, y: padded.maxY - bounds.maxY,
                          width: bounds.width, height: bounds.height)
        guard let softShadow = blur.outputImage,
              let bitmap = shadowContext.createCGImage(softShadow, from: crop) else { return nil }
        return Sprite(field: hand.field, x: Int(bounds.minX), y: Int(bounds.minY), images: [bitmap],
                      pivot: CGPoint(x: axis.x - bounds.minX, y: axis.y - bounds.minY),
                      intervalMS: hand.intervalMS, needleSweep: hand.needleSweep)
    }

    private static func ambientHand(_ sprite: Sprite, mode: SecondHandInAmbient) -> Sprite {
        switch mode {
        case .fixed:
            return Sprite(field: .image, x: sprite.x, y: sprite.y, images: sprite.images)
        case .ticking:
            var hand = sprite
            hand.intervalMS = 1000
            return hand
        }
    }

    static func preview(_ face: Face, date: Date, aod: Bool = false, weather: WeatherSample = .init(),
                        bluetoothConnected: Bool = true) -> CGImage {
        if !aod, let scene = spatialScene(face) {
            return scene.render(at: date, weather: weather, bluetoothConnected: bluetoothConnected)
        }
        return render(sprites(face, aod: aod), on: background(face, aod: aod), date: date, weather: weather,
                      bluetoothConnected: bluetoothConnected)
    }

    // Reuse the artwork between frames. The clock comes from the current date
    // so dropped frames and sleep never accumulate a timing error.
    static func render(_ layers: [Sprite], on base: CGImage, date: Date, weather: WeatherSample = .init(),
                       bluetoothConnected: Bool = true,
                       depthPreview: (subject: Sprite, viewpoint: CGPoint)? = nil,
                       layerOffset: CGPoint = .zero) -> CGImage {
        let calendar = Calendar(identifier: .gregorian)
        let time = calendar.dateComponents([.hour,.minute,.second,.day,.month,.year,.weekday,.nanosecond], from: date)
        let values: [Field:Int] = [.hourHigh: time.hour! / 10, .hourLow: time.hour! % 10, .minuteHigh: time.minute! / 10, .minuteLow: time.minute! % 10,
                                  .secondLow: time.second! % 10, .dayLow: time.day! % 10, .monthLow: time.month! % 10, .monthHigh: time.month! / 10,
                                  .hour: time.hour!, .minute: time.minute!, .second: time.second!, .day: time.day!,
                                  .month: time.month!, .year: time.year!, .heart: 78, .battery: 86, .steps: 8426, .calories: 427,
                                  .distance: 6, .temperature: weather.temperature, .weatherCode: weather.code, .spo2: 98, .stress: 31, .sleep: 87, .alarmHour: 7, .alarmMinute: 30]
        return image(432,514) { c in
            let viewpoint = depthPreview?.viewpoint ?? .zero
            let backgroundX = -2.5 * viewpoint.x, backgroundY = -2.5 * viewpoint.y
            let overscan = max(abs(backgroundX) / screen.width, abs(backgroundY) / screen.height)
            let backgroundRect = screen.insetBy(dx: -overscan * screen.width, dy: -overscan * screen.height)
                .offsetBy(dx: backgroundX, dy: backgroundY)
            draw(base, at: backgroundRect, in: c)
            for layer in layers {
                guard layer.shortcut == nil else { continue }
                let f = layer.field
                guard let first = layer.images.first else { continue }
                let w = first.width, h = first.height
                let rect = CGRect(x: CGFloat(layer.x) + layerOffset.x, y: CGFloat(layer.y) + layerOffset.y,
                                  width: CGFloat(w), height: CGFloat(h))
                if let animation = layer.animation {
                    let delay = Double(animation.frameDelayMS) / 1000
                    let elapsed = date.timeIntervalSinceReferenceDate
                    let duration = delay * Double(layer.images.count)
                    let phase = elapsed.truncatingRemainder(dividingBy: duration)
                    let index = min(layer.images.count - 1, Int(max(0, phase) / delay))
                    draw(layer.images[index], at: rect, in: c)
                } else if let progress = layer.progress, layer.images.count == 2 {
                    draw(first, at: rect, in: c)
                    let value = min(progress.max, max(progress.min, values[f] ?? f.example))
                    let fraction = Double(value - progress.min) / Double(progress.max - progress.min)
                    if fraction > 0 {
                        drawProgress(layer.images[1], at: rect, progress: progress, fraction: fraction, in: c)
                    }
                } else if let p = layer.pivot {
                    let fraction: Double
                    switch f {
                    case .hourHand: fraction = (Double(time.hour!) + Double(time.minute!)/60)/12
                    case .minuteHand: fraction = (Double(time.minute!) + Double(time.second!)/60)/60
                    case .batteryHand, .stepGoalHand, .calorieGoalHand:
                        let sweep = layer.needleSweep ?? NeedleSweep()
                        let progress = Double(min(100, max(0, f.example))) / 100
                        fraction = (Double(sweep.start) + Double(sweep.travel) * progress) / 3600
                    default:
                        let subsecond = layer.intervalMS < 1000 ? Double(time.nanosecond!) / 1_000_000_000 : 0
                        fraction = (Double(time.second!) + subsecond) / 60
                    }
                    c.saveGState()
                    c.translateBy(x: rect.minX+p.x, y: rect.minY+p.y)
                    c.rotate(by: .pi*2*fraction)
                    draw(first, at: CGRect(origin: CGPoint(x:-p.x,y:-p.y),size:rect.size), in:c)
                    c.restoreGState()
                } else if f == .smallSeconds || f == .smallMinutes || f == .smallHours {
                    let index = f == .smallSeconds ? time.second! : f == .smallMinutes ? time.minute! : time.hour!
                    draw(layer.images[index % layer.images.count], at: rect, in: c)
                } else if f == .weatherIcon {
                    let codes = WatchExport.weatherCodes
                    let index = codes.firstIndex(of: weather.code) ?? codes.firstIndex(of: 99)!
                    draw(layer.images[index], at: rect, in: c)
                } else if layer.images.count == 10 || f.isTemperature {
                    let number = values[f] ?? f.example
                    let columns = f.columns(forFrameCount: layer.images.count)
                    let string = f.centered ? String(number) : String(format: "%0*d", columns, number)
                    let digits = string.compactMap { char in
                        char == "-" && layer.images.count == 11 ? 10 : char.wholeNumberValue
                    }
                    let offset = (columns-digits.count)*w/2
                    for (n,digit) in digits.enumerated() {
                        draw(layer.images[digit], at: rect.offsetBy(dx: CGFloat(offset+n*w),dy:0), in:c)
                    }
                } else {
                    let index: Int
                    switch f {
                    case .weekday: index = time.weekday! - 1
                    case .amPm: index = time.hour! / 12
                    case .bluetooth: index = bluetoothConnected ? 1 : 0
                    default: index = layer.images.count - 1
                    }
                    draw(layer.images[min(index,layer.images.count-1)], at: rect, in:c)
                }
            }
            if let subject = depthPreview?.subject, let first = subject.images.first {
                let rect = CGRect(x: CGFloat(subject.x) + 4.5 * viewpoint.x, y: CGFloat(subject.y) + 4.5 * viewpoint.y,
                                  width: CGFloat(first.width), height: CGFloat(first.height))
                draw(first, at: rect, in: c)
            }
        }
    }

    private static func drawProgress(_ bitmap: CGImage, at rect: CGRect, progress: WatchExport.Progress,
                                     fraction: Double, in context: CGContext) {
        let reach = CGFloat(hypot(rect.width, rect.height) * 2)
        context.saveGState()
        defer { context.restoreGState() }
        switch progress.geometry {
        case .circular(let x, let y, let start, let travel, _, _):
            if abs(Double(travel) * fraction) < 3600 {
                let center = CGPoint(x: rect.minX + CGFloat(x), y: rect.minY + CGFloat(y))
                let from = CGFloat(start) * .pi / 1800 - .pi / 2
                let to = from + CGFloat(Double(travel) * fraction) * .pi / 1800
                context.move(to: center)
                context.addArc(center: center, radius: reach, startAngle: from, endAngle: to, clockwise: travel < 0)
                context.closePath()
                context.clip()
            }
        case .linear(let x, let y, let endX, let endY, _):
            let dx = Double(endX - x), dy = Double(endY - y)
            let transform = CGAffineTransform(translationX: rect.minX + CGFloat(x), y: rect.minY + CGFloat(y))
                .rotated(by: CGFloat(atan2(dy, dx)))
            context.concatenate(transform)
            context.clip(to: CGRect(x: -reach, y: -reach, width: reach + CGFloat(hypot(dx, dy) * fraction), height: reach * 2))
            context.concatenate(transform.inverted())
        }
        draw(bitmap, at: rect, in: context)
    }

    static func compile(_ face: Face) throws -> Data {
        let ambient = face.aodEnabled ? sprites(face, aod:true) : nil
        try validate(face, ambient)
        if let scene = spatialScene(face) {
            return try WatchExport.compile(name: face.name, background: scene.base, preview: scene.render(at: demo),
                                           layers: scene.layers, projectID: face.id, aod: ambient,
                                           spatialFiles: scene.exportFiles())
        }
        return try WatchExport.compile(name: face.name, background: background(face), preview: preview(face,date:demo),
                                       layers: sprites(face), projectID: face.id, aod: ambient)
    }
    static func validate(_ face: Face, _ ambient: [Sprite]?) throws {
        if ambient?.isEmpty == true { throw ExportError.emptyAOD }
        if face.depthForeground == nil && !face.layers.contains(where: { $0.visible && !$0.onlyAmbient && !$0.isShortcutRegion }) {
            throw ExportError.empty
        }
    }
    enum ExportError: LocalizedError {
        case emptyAOD, empty
        var errorDescription: String? {
            self == .emptyAOD ? "Choisissez au moins un élément en veille ou désactivez l’affichage permanent." : "Ajoutez un élément visible avant d’exporter le cadran."
        }
    }
}
