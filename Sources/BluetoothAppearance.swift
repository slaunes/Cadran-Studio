import AppKit
import UniformTypeIdentifiers

struct BluetoothAppearance: Codable, Equatable {
    enum State: CaseIterable {
        case disconnected, connected

        var title: String { isConnected ? "Connectée" : "Déconnectée" }
        var isConnected: Bool { self == .connected }
    }

    struct Variant: Codable, Equatable {
        var tint: Int?
        var image: Data?

        var valid: Bool {
            guard (0...0xFFFFFF).contains(tint ?? 0) else { return false }
            guard let image else { return true }
            return image.count <= 1_500_000 && Renderer.photoImage(image) != nil
        }
    }

    var disconnected = Variant()
    var connected = Variant()

    subscript(state: State) -> Variant {
        get { state.isConnected ? connected : disconnected }
        set {
            if state.isConnected { connected = newValue }
            else { disconnected = newValue }
        }
    }

    var valid: Bool { disconnected.valid && connected.valid }
}

extension Element {
    var supportsBluetoothAppearance: Bool {
        kind == .bluetooth || kind == .text || asset?.field == .bluetooth
            || (isStaticImage && !isShortcutRegion && pulseHeart != true)
    }
}

extension Renderer {
    static func bluetoothSprite(_ element: Element, brightness: Double) -> Sprite? {
        let rect = element.rect
        let bounds = screen.intersection(rect)
        guard !bounds.isEmpty else { return nil }
        let style = element.bluetoothAppearance ?? BluetoothAppearance()
        let frames = BluetoothAppearance.State.allCases.compactMap { state -> CGImage? in
            let variant = style[state]
            let bitmap: CGImage
            var destination = rect
            if let data = variant.image, let custom = photoImage(data) {
                bitmap = custom
                let fit = min(rect.width / CGFloat(custom.width), rect.height / CGFloat(custom.height))
                let width = CGFloat(custom.width) * fit, height = CGFloat(custom.height) * fit
                destination = CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
            } else if let asset = element.asset {
                let index = asset.field == .bluetooth && state.isConnected ? 1 : 0
                guard asset.pngs.indices.contains(index), let original = photoImage(asset.pngs[index]) else { return nil }
                bitmap = original
            } else if element.kind == .text {
                bitmap = label(element.text, element.width, element.height, element.color.rgb(), element.font)
            } else {
                bitmap = symbol(element.symbol, size: element.height, color: (state.isConnected ? element.color : 0x555555).rgb())
            }
            return image(Int(bounds.width), Int(bounds.height)) { context in
                context.interpolationQuality = .high
                draw(bitmap, at: destination.offsetBy(dx: -bounds.minX, dy: -bounds.minY), in: context)
                let area = CGRect(origin: .zero, size: bounds.size)
                if let tint = variant.tint ?? element.assetTint {
                    context.setBlendMode(.sourceIn)
                    context.setFillColor(tint.rgb(brightness))
                    context.fill(area)
                } else if brightness < 1 {
                    context.setBlendMode(.sourceAtop)
                    context.setFillColor(gray: 0, alpha: 1 - brightness)
                    context.fill(area)
                }
            }
        }
        guard frames.count == BluetoothAppearance.State.allCases.count else { return nil }
        return Sprite(field: .bluetooth, x: Int(bounds.minX), y: Int(bounds.minY), images: frames)
    }
}

extension Studio {
    func chooseBluetoothImage(for id: UUID, state: BluetoothAppearance.State) {
        guard face.layers.first(where: { $0.id == id })?.supportsBluetoothAppearance == true else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.title = "Choisir une image pour cet état Bluetooth"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let image = Renderer.photoImage(try Data(contentsOf: url, options: .mappedIfSafe)) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let scale = min(1, 432 / Double(image.width), 514 / Double(image.height))
            let width = max(1, Int((Double(image.width) * scale).rounded()))
            let height = max(1, Int((Double(image.height) * scale).rounded()))
            let bitmap = Renderer.image(width, height) { context in
                context.interpolationQuality = .high
                Renderer.draw(image, at: CGRect(x: 0, y: 0, width: width, height: height), in: context)
            }
            edit(id) { layer in
                var style = layer.bluetoothAppearance ?? BluetoothAppearance()
                style[state].image = Renderer.png(bitmap)
                layer.bluetoothAppearance = style
            }
        } catch { self.error = "Impossible de lire cette image. \(error.localizedDescription)" }
    }
}
