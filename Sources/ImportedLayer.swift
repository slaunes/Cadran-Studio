import SwiftUI

enum ImportedAssetAxis {
    case width, height
}

private extension ImportedAsset {
    var isStatic: Bool { field == .image && animation == nil }
}

private struct ImportedAssetGeometry {
    typealias Scale = (x: Double, y: Double)

    let columns: Int
    let frameWidth: Int
    let frameHeight: Int
    let maxFrameWidth: Int
    let maxFrameHeight: Int
    let framePixelBudget: Int

    init?(_ asset: ImportedAsset) {
        let columns = asset.columns
        guard columns > 0, (1...432).contains(asset.width), (1...514).contains(asset.height),
              asset.width.isMultiple(of: columns), !asset.pngs.isEmpty else { return nil }
        self.columns = columns
        frameWidth = asset.width / columns
        frameHeight = asset.height
        // Static images are rasterized only where they overlap the dial.
        maxFrameWidth = asset.isStatic ? frameWidth * 64 : 432 / columns
        maxFrameHeight = asset.isStatic ? frameHeight * 64 : 514
        // Keep the original size of older imports that already exceed the sequence budget.
        framePixelBudget = asset.isStatic ? Int.max : max(frameWidth * frameHeight, 1_500_000 / asset.pngs.count)
    }

    private var xRange: ClosedRange<Double> {
        min(0.05, 1 / Double(frameWidth))...Double(maxFrameWidth) / Double(frameWidth)
    }

    private var yRange: ClosedRange<Double> {
        min(0.05, 1 / Double(frameHeight))...Double(maxFrameHeight) / Double(frameHeight)
    }

    func scaledFrameWidth(_ scale: Double) -> Int { max(1, Int((Double(frameWidth) * scale).rounded())) }
    func scaledFrameHeight(_ scale: Double) -> Int { max(1, Int((Double(frameHeight) * scale).rounded())) }

    func accepts(_ scale: Scale) -> Bool {
        xRange.contains(scale.x) && yRange.contains(scale.y)
            && scaledFrameWidth(scale.x) * scaledFrameHeight(scale.y) <= framePixelBudget
    }

    func resized(_ axis: ImportedAssetAxis, to pixels: Int, from scale: Scale, locked: Bool) -> Scale {
        let target: Int
        let factor: Double
        switch axis {
        case .width:
            // A strip of glyphs can only grow or shrink in whole cells.
            let proposed = min(maxFrameWidth * columns, max(1, pixels))
            target = max(1, Int((Double(proposed) / Double(columns)).rounded()))
            let maximum = min(maxFrameWidth, framePixelBudget / scaledFrameHeight(scale.y))
            if !locked { return (Double(min(maximum, target)) / Double(frameWidth), scale.y) }
            factor = Double(target) / Double(frameWidth) / scale.x
        case .height:
            target = min(maxFrameHeight, max(1, pixels))
            let maximum = min(maxFrameHeight, framePixelBudget / scaledFrameWidth(scale.x))
            if !locked { return (scale.x, Double(min(maximum, target)) / Double(frameHeight)) }
            factor = Double(target) / Double(frameHeight) / scale.y
        }
        return scaledTogether(scale, factor: factor)
    }

    func scaledTogether(_ scale: Scale, factor: Double) -> Scale {
        let lowerBound = max(xRange.lowerBound / scale.x, yRange.lowerBound / scale.y)
        let upperBound = min(xRange.upperBound / scale.x, yRange.upperBound / scale.y)
        func at(_ factor: Double) -> Scale {
            (min(xRange.upperBound, max(xRange.lowerBound, scale.x * factor)),
             min(yRange.upperBound, max(yRange.lowerBound, scale.y * factor)))
        }
        let proposed = min(upperBound, max(lowerBound, factor))
        let result = at(proposed)
        if accepts(result) { return result }

        // Search against the rounded pixel dimensions so the last valid size keeps the ratio.
        var lower = 1.0, upper = proposed
        for _ in 0..<32 {
            let middle = (lower + upper) / 2
            if accepts(at(middle)) { lower = middle } else { upper = middle }
        }
        return at(lower)
    }
}

extension Element {
    var isStaticImage: Bool { asset?.isStatic == true }

    var validAssetTransform: Bool {
        guard let asset else {
            return assetScale == nil && assetScaleY == nil && assetAspectUnlocked == nil && assetTint == nil
        }
        return ImportedAssetGeometry(asset)?.accepts(assetScales) == true && (0...0xFFFFFF).contains(assetTint ?? 0)
    }

    private var assetScales: ImportedAssetGeometry.Scale { (assetScale ?? 1, assetScaleY ?? assetScale ?? 1) }

    private var scaledAssetSize: (width: Int, height: Int) {
        guard let asset, let geometry = ImportedAssetGeometry(asset) else { return (size, size) }
        let scale = assetScales
        guard geometry.accepts(scale) else { return (asset.width, asset.height) }
        return (geometry.scaledFrameWidth(scale.x) * geometry.columns, geometry.scaledFrameHeight(scale.y))
    }

    var scaledAssetWidth: Int { scaledAssetSize.width }
    var scaledAssetHeight: Int { scaledAssetSize.height }

    private var scaledPivot: CGPoint? {
        guard let asset, let pivot = asset.pivot else { return nil }
        let width = scaledAssetWidth, height = scaledAssetHeight
        if width == asset.width && height == asset.height { return pivot }
        let x = (pivot.x * CGFloat(width) / CGFloat(asset.width)).rounded()
        let y = (pivot.y * CGFloat(height) / CGFloat(asset.height)).rounded()
        return CGPoint(x: min(CGFloat(width - 1), max(0, x)), y: min(CGFloat(height - 1), max(0, y)))
    }

    var scaledProgress: WatchExport.Progress? {
        guard let asset, var progress = asset.progress else { return nil }
        let width = scaledAssetWidth, height = scaledAssetHeight
        guard width != asset.width || height != asset.height else { return progress }
        let sx = Double(width) / Double(asset.width), sy = Double(height) / Double(asset.height)
        let stretched = assetScales.x != assetScales.y
        let uniform = min(sx, sy)
        func x(_ value: Int) -> Int { Int((Double(value) * sx).rounded()) }
        func y(_ value: Int) -> Int { Int((Double(value) * sy).rounded()) }
        func length(_ value: Double) -> Int { min(max(width, height), max(1, Int(value.rounded()))) }
        switch progress.geometry {
        case .circular(let px, let py, let start, let travel, let radius, let thickness):
            if stretched {
                func angle(_ tenths: Int) -> Double {
                    let theta = Double(tenths) * .pi / 1800
                    return atan2(sx * sin(theta), sy * cos(theta)) * 1800 / .pi
                }
                let from = angle(start)
                let direction = travel.signum()
                let sweep = (Double(direction) * (angle(start + travel) - from) + 3600)
                    .truncatingRemainder(dividingBy: 3600)
                let transformedTravel = abs(travel) == 3600 ? travel : direction * max(1, Int(sweep.rounded()))
                let inner = max(0, Double(radius) - Double(thickness) / 2) * uniform
                let outer = (Double(radius) + Double(thickness) / 2) * max(sx, sy)
                // Native circular progress uses one radius. Cover the stretched artwork with its radial bounds.
                progress.geometry = .circular(pivotX: x(px), pivotY: y(py), start: Int(from.rounded()),
                                              travel: transformedTravel, radius: length((inner + outer) / 2),
                                              thickness: length(outer - inner))
            } else {
                progress.geometry = .circular(pivotX: x(px), pivotY: y(py), start: start, travel: travel,
                                              radius: length(Double(radius) * uniform),
                                              thickness: length(Double(thickness) * uniform))
            }
        case .linear(let x0, let y0, let x1, let y1, let thickness):
            let startX = x(x0), startY = y(y0)
            var endX = x(x1), endY = y(y1)
            if startX == endX && startY == endY {
                if x0 != x1 { endX += endX < width ? 1 : -1 }
                else { endY += endY < height ? 1 : -1 }
            }
            let dx = Double(x1 - x0), dy = Double(y1 - y0)
            let across = stretched ? sx * sy * hypot(dx, dy) / hypot(dx * sx, dy * sy) : uniform
            progress.geometry = .linear(startX: startX, startY: startY, endX: endX, endY: endY,
                                        thickness: length(Double(thickness) * across))
        }
        return progress
    }

    mutating func resizeAsset(_ axis: ImportedAssetAxis, to pixels: Int) {
        guard let asset, let geometry = ImportedAssetGeometry(asset) else { return }
        let scale = assetScales
        let current = axis == .width ? scaledAssetWidth : scaledAssetHeight
        guard pixels != current, geometry.accepts(scale) else { return }
        let resized = geometry.resized(axis, to: pixels, from: scale, locked: assetAspectUnlocked != true)
        if geometry.accepts(resized) { setAssetScales(resized) }
    }

    mutating func resetAssetSize() {
        guard asset != nil else { return }
        setAssetScales((1, 1))
    }

    fileprivate var assetZoomRange: ClosedRange<Double> {
        guard let asset, let geometry = ImportedAssetGeometry(asset) else { return 1...1 }
        let scale = assetScales
        guard geometry.accepts(scale) else { return 1...1 }
        let smallest = geometry.scaledTogether(scale, factor: 0).x
        let largest = geometry.scaledTogether(scale, factor: .infinity).x
        return min(smallest, scale.x)...max(largest, scale.x)
    }

    fileprivate mutating func resizeAssetTogether(to horizontalScale: Double) {
        guard horizontalScale.isFinite, let asset, let geometry = ImportedAssetGeometry(asset) else { return }
        let scale = assetScales
        guard horizontalScale != scale.x, geometry.accepts(scale) else { return }
        let resized = geometry.scaledTogether(scale, factor: horizontalScale / scale.x)
        if geometry.accepts(resized) { setAssetScales(resized) }
    }

    private mutating func setAssetScales(_ scale: ImportedAssetGeometry.Scale) {
        let previous = scaledPivot
        let previousOrigin = rect.origin
        assetScale = scale.x == 1 ? nil : scale.x
        assetScaleY = scale.y == scale.x ? nil : scale.y
        if let previous, let pivot = scaledPivot {
            x += Int((previousOrigin.x + previous.x - rect.minX - pivot.x).rounded())
            y += Int((previousOrigin.y + previous.y - rect.minY - pivot.y).rounded())
        }
    }

    func clippedImageSprite(_ original: CGImage, brightness: Double) -> Sprite? {
        let bounds = rect
        let visible = Renderer.screen.intersection(bounds)
        guard !visible.isEmpty else { return nil }
        let image: CGImage
        if visible == bounds, original.width == Int(bounds.width), original.height == Int(bounds.height),
           assetTint == nil, brightness == 1 {
            image = original
        } else {
            image = Renderer.image(Int(visible.width), Int(visible.height)) { context in
                context.translateBy(x: -visible.minX, y: -visible.minY)
                drawAssetImage(original, at: bounds, in: context, brightness: brightness, tint: assetTint)
            }
        }
        return Sprite(field: .image, x: Int(visible.minX), y: Int(visible.minY), images: [image])
    }

    func transformedAsset(_ originals: [CGImage], brightness: Double) -> (images: [CGImage], pivot: CGPoint?) {
        guard let asset else { return (originals, nil) }
        let width = scaledAssetWidth / asset.columns, height = scaledAssetHeight
        guard width != asset.width / asset.columns || height != asset.height || assetTint != nil || brightness != 1
        else { return (originals, asset.pivot) }

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let images = originals.enumerated().map { index, original in
            Renderer.image(width, height) { context in
                let tint = asset.progress != nil && index == 0 ? nil : assetTint
                drawAssetImage(original, at: bounds, in: context, brightness: brightness, tint: tint)
            }
        }
        return (images, scaledPivot)
    }

    private func drawAssetImage(_ original: CGImage, at bounds: CGRect, in context: CGContext,
                                brightness: Double, tint: Int?) {
        context.interpolationQuality = .high
        Renderer.draw(original, at: bounds, in: context)
        if let tint {
            context.setBlendMode(.sourceIn)
            context.setFillColor(tint.rgb(brightness))
            context.fill(bounds)
        } else if brightness < 1 {
            context.setBlendMode(.sourceAtop)
            context.setFillColor(gray: 0, alpha: 1 - brightness)
            context.fill(bounds)
        }
    }
}

struct ImportedLayerEditor: View {
    @ObservedObject var studio: Studio
    let element: Element

    var body: some View {
        if element.asset != nil {
            HStack(spacing: 9) {
                dimension("Largeur", .width)
                dimension("Hauteur", .height)
            }
            HStack {
                Text("Verrouiller les proportions")
                Spacer()
                Toggle("Verrouiller les proportions", isOn: Binding(
                    get: { element.assetAspectUnlocked != true },
                    set: { locked in studio.edit(element.id) { $0.assetAspectUnlocked = locked ? nil : true } }
                )).labelsHidden().controlSize(.small).toggleStyle(.switch)
            }
            .help("Le verrou conserve le rapport actuel entre la largeur et la hauteur.")
            let zoomRange = element.assetZoomRange
            if zoomRange.lowerBound < zoomRange.upperBound {
                Slider(value: zoom, in: log2(zoomRange.lowerBound)...log2(zoomRange.upperBound)) { active in
                    if active { studio.begin() } else { studio.end() }
                }
                .controlSize(.small)
                .accessibilityLabel("Zoom des deux axes")
                .accessibilityValue("\(element.scaledAssetWidth) × \(element.scaledAssetHeight) px")
                .help("Redimensionne ensemble la largeur et la hauteur.")
            }
            if !element.isShortcutRegion {
                HStack {
                    Text("Teinte")
                    Spacer()
                    if let tint = element.assetTint {
                        Text(String(format: "#%06X", tint)).font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color(white: 0.72))
                        ColorPicker("Choisir la teinte", selection: color, supportsOpacity: false).labelsHidden()
                    }
                    Toggle("Appliquer une teinte", isOn: Binding(get: { element.assetTint != nil }, set: { enabled in
                        let tint = enabled ? studio.face.accent : nil
                        studio.edit(element.id) { $0.assetTint = tint }
                    })).labelsHidden().controlSize(.small).toggleStyle(.switch)
                }
            }
            if element.assetTint != nil || element.assetScale != nil || element.assetScaleY != nil {
                Button {
                    studio.edit(element.id) {
                        $0.resetAssetSize()
                        $0.assetTint = nil
                    }
                } label: {
                    Label(element.isShortcutRegion ? "Taille d’origine" : "Taille et couleurs d’origine",
                          systemImage: "arrow.counterclockwise")
                        .foregroundStyle(Color(white: 0.72))
                }
            }
        }
    }

    private var zoom: Binding<Double> {
        Binding(get: { log2(element.assetScale ?? 1) }, set: { position in
            studio.edit(element.id) { $0.resizeAssetTogether(to: exp2(position)) }
        })
    }

    private func dimension(_ title: String, _ axis: ImportedAssetAxis) -> some View {
        let value = Binding<Int>(get: {
            let current = studio.face.layers.first { $0.id == element.id } ?? element
            return axis == .width ? current.scaledAssetWidth : current.scaledAssetHeight
        }, set: { pixels in
            studio.edit(element.id) { $0.resizeAsset(axis, to: pixels) }
        })
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).foregroundStyle(Color(white: 0.72)).accessibilityHidden(true)
            HStack(spacing: 5) {
                TextField(title, value: value, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("\(title) en pixels")
                Text("px").foregroundStyle(Color(white: 0.72))
            }
        }
    }

    private var color: Binding<Color> {
        Binding(get: { Color(cgColor: (element.assetTint ?? studio.face.accent).rgb()) }, set: { choice in
            guard let c = NSColor(choice).usingColorSpace(.sRGB) else { return }
            func byte(_ value: CGFloat) -> Int { min(255, max(0, Int((value * 255).rounded()))) }
            let tint = byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
            studio.edit(element.id) { $0.assetTint = tint }
        })
    }
}
