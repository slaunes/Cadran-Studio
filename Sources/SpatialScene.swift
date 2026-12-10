import AppKit

enum SpatialPlane: String, Codable, CaseIterable {
    case fixed, back, front

    var title: String {
        switch self {
        case .fixed: "Fixe"
        case .back: "Arrière-plan"
        case .front: "Premier plan"
        }
    }
}

extension Element {
    var canUseSpatialPlane: Bool {
        isStaticImage && !onlyAmbient && !isShortcutRegion && pulseHeart != true && bluetoothAppearance == nil && shortcut == nil
    }

    var movingPlane: SpatialPlane {
        if spatialPlane == .back && canFollowBackdrop { return .back }
        return canUseSpatialPlane ? spatialPlane ?? .fixed : .fixed
    }

    var canFollowBackdrop: Bool {
        guard !onlyAmbient, !isShortcutRegion, bluetoothAppearance == nil, gauge == nil, asset?.progress == nil else { return false }
        if isStaticImage { return true }
        if kind == .hands && asset == nil {
            return HandPart.allCases.allSatisfy { part in
                (resolvedHands[part.rawValue].function ?? part.field).canFollowBackdrop
            }
        }
        return (asset?.field ?? source ?? kind.field).canFollowBackdrop
    }
}

struct SpatialScene {
    let strength: Int
    let base: CGImage
    let back: CGImage?
    let front: CGImage?
    let layers: [Sprite]
    let backLayers: [Sprite]
    let overscan: Int

    func render(at date: Date, viewpoint: CGPoint = .zero, weather: WeatherSample = .init(),
                bluetoothConnected: Bool = true) -> CGImage {
        let travel = CGFloat(strength) / 70
        let x = min(1, max(-1, viewpoint.x)) * travel
        let y = min(1, max(-1, viewpoint.y)) * travel
        let shift = CGPoint(x: (-x * 9.68).rounded(), y: (-y * 9.68).rounded())
        var composite = Renderer.image(432, 514) { context in
            Renderer.draw(base, at: Renderer.screen, in: context)
            if let back {
                let rect = CGRect(x: -CGFloat(overscan) + shift.x, y: -CGFloat(overscan) + shift.y,
                                  width: CGFloat(back.width), height: CGFloat(back.height))
                Renderer.draw(back, at: rect, in: context)
            }
        }
        if !backLayers.isEmpty {
            composite = Renderer.render(backLayers, on: composite, date: date, weather: weather,
                                        bluetoothConnected: bluetoothConnected, layerOffset: shift)
        }
        if let front {
            let background = composite
            composite = Renderer.image(432, 514) { context in
                Renderer.draw(background, at: Renderer.screen, in: context)
                Renderer.draw(front, at: Renderer.screen.offsetBy(dx: x * 7.48, dy: y * 7.48), in: context)
            }
        }
        return Renderer.render(layers, on: composite, date: date, weather: weather, bluetoothConnected: bluetoothConnected)
    }

    func exportFiles() throws -> [WatchExport.SpatialFile] {
        let script = try Self.luaSource("SpatialMotion.lua")
        var options = "local depthStrength = \(strength)\nlocal depthMargin = \(overscan)\n"
            + "local hasBack = \(back != nil)\nlocal hasFront = \(front != nil)\nlocal linked\n"
        var files: [WatchExport.SpatialFile] = []
        if !backLayers.isEmpty {
            let assets = try LinkedSpatialAssets(backLayers, margin: overscan)
            options += "local LiveSubdials = (function()\n" + (try Self.luaSource("LiveSubdials.lua")) + "\nend)()\n"
            options += "linked = \(assets.config)\n"
            files += assets.files
        }
        files.insert(WatchExport.SpatialFile(name: "_lua/main.lua", data: Data((options + script).utf8)), at: 0)
        if let back {
            files.append(WatchExport.SpatialFile(name: "_lua/back.bin", data: try SpatialBitmap.encode(back)))
        }
        if let front {
            files.append(WatchExport.SpatialFile(name: "_lua/front.bin", data: try SpatialBitmap.encode(front)))
        }
        return files
    }

    private static func luaSource(_ name: String) throws -> String {
        let bundle = Bundle.main.bundleURL
        let sources = bundle.pathExtension == "app"
            ? bundle.appendingPathComponent("Contents/Resources/CadranStudio/Sources")
            : URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        return try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8)
    }
}

extension Renderer {
    static func spatialScene(_ face: Face) -> SpatialScene? {
        guard let strength = face.spatialStrength, (1...100).contains(strength) else { return nil }
        let movesBackdrop = face.spatialBackdrop == .back
        guard movesBackdrop || face.layers.contains(where: { $0.visible && $0.movingPlane != .fixed }) else { return nil }

        let actualBackdrop = background(face)
        let transparent = image(432, 514) { _ in }
        func plane(_ plane: SpatialPlane, base: CGImage?) -> CGImage? {
            var group = face
            group.layers = face.layers.filter { $0.visible && $0.movingPlane == plane }
            group.depthForeground = nil
            guard base != nil || !group.layers.isEmpty else { return nil }
            return render(sprites(group), on: base ?? transparent, date: demo)
        }
        var attached = face
        attached.layers = face.layers.filter { $0.visible && $0.movingPlane == .back }
        let usesLiveLayers = attached.layers.contains { !$0.canUseSpatialPlane }
        let backLayers = usesLiveLayers ? sprites(attached, includeDepthForeground: false).filter { $0.shortcut == nil } : []
        let back = usesLiveLayers ? (movesBackdrop ? actualBackdrop : nil) : plane(.back, base: movesBackdrop ? actualBackdrop : nil)
        let front = plane(.front, base: nil)
        var fixed = face
        fixed.layers = face.layers.filter { $0.movingPlane == .fixed }
        let base = movesBackdrop ? image(432, 514) { context in
            context.setFillColor(face.base.rgb())
            context.fill(screen)
        } : actualBackdrop
        let margin = movesBackdrop ? 16 : 0
        return SpatialScene(strength: strength, base: base,
                            back: back.map { margin == 0 ? $0 : extendEdges($0, by: margin) }, front: front,
                            layers: sprites(fixed).filter { $0.shortcut == nil } + shortcutSprites(face),
                            backLayers: backLayers, overscan: margin)
    }

    private static func extendEdges(_ image: CGImage, by margin: Int) -> CGImage {
        let width = image.width, height = image.height
        let columns = [(0, 1, 0, margin), (0, width, margin, width), (width - 1, 1, width + margin, margin)]
        let rows = [(0, 1, 0, margin), (0, height, margin, height), (height - 1, 1, height + margin, margin)]
        return Renderer.image(width + margin * 2, height + margin * 2) { context in
            context.interpolationQuality = .none
            for (sx, sw, dx, dw) in columns {
                for (sy, sh, dy, dh) in rows {
                    if let pixels = image.cropping(to: CGRect(x: sx, y: sy, width: sw, height: sh)) {
                        draw(pixels, at: CGRect(x: dx, y: dy, width: dw, height: dh), in: context)
                    }
                }
            }
        }
    }
}
