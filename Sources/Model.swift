import SwiftUI
import UniformTypeIdentifiers

enum Style: String, CaseIterable, Codable {
    case tagHeuer = "TAG Heuer", speedmaster = "Omega Speedmaster"
    case sprint = "Sprint", orbit = "Orbite", dune = "Dune", polar = "Polaire"
}

enum Typeface: String, CaseIterable, Codable {
    case bold = "Impact", rounded = "Arrondie", light = "Fine", mono = "Monospace"
}

enum Kind: String, CaseIterable, Codable {
    case hour = "Heures", minute = "Minutes", second = "Secondes", date = "Date"
    case heart = "Fréquence cardiaque", steps = "Pas", battery = "Batterie"
    case hands = "Aiguilles", text = "Texte"
    case gauge = "Jauge"
    case calories = "Calories", distance = "Distance", temperature = "Température"
    case weather = "Météo et température", weatherIcon = "Icône météo"
    case spo2 = "Oxygène sanguin", stress = "Stress", sleep = "Score de sommeil"
    case alarm = "Réveil", charging = "Charge", bluetooth = "Bluetooth"
    case weekday = "Jour de la semaine", day = "Jour", month = "Mois", year = "Année"
    case custom = "Donnée", bitmap = "Image"
    var icon: String {
        switch self {
        case .custom: "number"
        case .bitmap: "photo"
        case .hour: "clock"
        case .minute: "clock.arrow.circlepath"
        case .second: "timer"
        case .date: "calendar"
        case .heart: "heart"
        case .steps: "figure.walk"
        case .battery: "battery.75percent"
        case .hands: "clock.fill"
        case .gauge: "gauge.with.needle"
        case .text: "textformat"
        case .calories: "flame.fill"
        case .distance: "map"
        case .weather, .weatherIcon: "cloud.sun.fill"
        case .temperature: "thermometer.medium"
        case .spo2: "drop.fill"
        case .stress: "waveform.path.ecg"
        case .sleep: "bed.double.fill"
        case .alarm: "alarm"
        case .charging: "bolt.fill"
        case .bluetooth: "antenna.radiowaves.left.and.right"
        case .weekday, .year, .month, .day: "calendar"
        }
    }
}

struct Element: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: Kind
    var x: Int
    var y: Int
    var size: Int
    var color: Int
    var font: Typeface
    var visible = true
    var ambient = false
    var secondsHand = true
    // Older projects have no interval and used one tick per second.
    var secondIntervalMS: Int?
    var ambientSecondHand: SecondHandInAmbient?
    var smoothSeconds: Bool {
        get { (secondIntervalMS ?? 1000) < 1000 }
        set { secondIntervalMS = newValue ? 30 : 1000 }
    }
    var handShape = "Bâton"
    var handStyles: [HandStyle]?
    var gauge: Gauge?
    var showIcon = true
    var text = "Redmi"
    var asset: ImportedAsset?
    var assetScale: Double?
    var assetScaleY: Double?
    var assetAspectUnlocked: Bool?
    var assetTint: Int?
    var source: Field?
    var shortcut: WatchShortcut?
    var shortcutRegionOnly: Bool?
    var pulseHeart: Bool?
    var handShadow: Bool?
    var handShadowDistance: Int?
    var bluetoothAppearance: BluetoothAppearance?
    var spatialPlane: SpatialPlane?
    var onlyAmbient = false
    var layerName: String?
    var isShortcutRegion: Bool { shortcutRegionOnly == true }
    var canPulseHeart: Bool { bluetoothAppearance == nil && ((kind == .heart && showIcon) || (isStaticImage && !isShortcutRegion)) }
    var shortcutBounds: CGRect? {
        guard shortcut != nil, visible, !onlyAmbient else { return nil }
        let bounds = rect.intersection(Renderer.screen)
        return bounds.isEmpty ? nil : bounds
    }
    var title: String {
        if let layerName { return layerName }
        if isShortcutRegion { return shortcut.map { "Raccourci · \($0.title)" } ?? "Zone tactile" }
        if let gauge { return "Jauge · \(gauge.source.title)" }
        if let asset, asset.progress != nil { return "Jauge · \(asset.field.title)" }
        return asset?.field.title ?? source?.title ?? (kind == .text ? text : kind.rawValue)
    }
    var symbol: String {
        if isShortcutRegion { return shortcut?.symbol ?? "hand.tap" }
        return asset?.progress == nil ? (asset?.field.symbolName ?? source?.symbolName ?? kind.icon) : Kind.gauge.icon
    }
    var validGauge: Bool {
        guard let gauge else { return kind != .gauge }
        return kind == .gauge && gauge.valid && (0...0xFFFFFF).contains(color)
    }
    var isMetric: Bool { [.heart,.steps,.battery,.calories,.distance,.temperature,.spo2,.sleep,.stress,.custom].contains(kind) && source?.frames != 2 }
    init(_ kind: Kind, _ x: Int, _ y: Int, _ size: Int, _ color: Int, _ font: Typeface = .bold) {
        self.kind = kind
        if kind == .hands { secondIntervalMS = 30 }
        if kind == .gauge { gauge = Gauge() }
        self.ambient = [.hour, .minute, .hands].contains(kind)
        self.x = x
        self.y = y
        self.size = size
        self.color = color
        self.font = font
    }
    var limits: ClosedRange<Int> {
        switch kind {
        case .date, .alarm: 12...48
        case .weekday, .year, .month, .day, .charging, .bluetooth: 12...100
        case .weather: 14...80
        case .weatherIcon: 16...176
        case .hands: 90...432
        case .gauge: 20...432
        case .custom, .steps, .heart, .battery, .calories, .distance, .temperature, .spo2, .stress, .sleep: 14...70
        case .bitmap: 1...514
        case .text: 10...100
        default: 14...252
        }
    }
    var width: Int {
        switch kind {
        case .hour, .minute, .second: return 2 * Int((Double(size) * 0.756).rounded())
        case .date: return size * 7
        case .alarm: return size * 4
        case .weekday, .year: return size * 3
        case .day, .month: return size * 2
        case .weather: return 5 * size
        case .weatherIcon, .charging, .bluetooth: return size
        case .custom, .steps, .heart, .battery, .calories, .distance, .temperature, .spo2, .stress, .sleep: return 5 * Int((Double(size) * 0.74).rounded())
        case .bitmap: return scaledAssetWidth
        case .hands, .gauge: return size
        case .text: return min(416, max(size, Int(Double(text.count * size) * 0.8)))
        }
    }
    var height: Int {
        switch kind {
        case .custom, .steps, .heart, .battery, .calories, .distance, .temperature, .spo2, .stress, .sleep: showIcon ? size * 3 : size
        case .weather: size * 3 / 2
        case .gauge: gauge?.height(for: size) ?? size
        case .bitmap: scaledAssetHeight
        default: size
        }
    }
    var rect: CGRect {
        CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
    }
    var validPosition: Bool {
        if isStaticImage {
            return (1 - (width + 1) / 2...431 + width / 2).contains(x)
                && (1 - (height + 1) / 2...513 + height / 2).contains(y)
        }
        return (0...432).contains(x) && (0...514).contains(y) && Renderer.screen.contains(rect)
    }
    mutating func constrain() {
        size = min(max(limits.lowerBound, size), limits.upperBound)
        if isStaticImage {
            // An image can extend past the dial while one pixel stays visible.
            x = max(1 - (width + 1) / 2, min(431 + width / 2, x))
            y = max(1 - (height + 1) / 2, min(513 + height / 2, y))
        } else {
            x = max(width / 2, min(432 - (width + 1) / 2, x))
            y = max(height / 2, min(514 - (height + 1) / 2, y))
        }
    }
}

struct BackgroundPlacement: Codable, Equatable {
    static let offsetLimit = 100_000_000
    var x = 0, y = 0
    var rotation = 0.0
    var mirrored = false

    mutating func move(dx: Int, dy: Int) {
        x = Self.offset(Double(x) + Double(dx))
        y = Self.offset(Double(y) + Double(dy))
    }

    static func offset(_ value: Double) -> Int {
        Int(min(Double(offsetLimit), max(-Double(offsetLimit), value)).rounded())
    }
}

struct BackgroundFraming {
    let scale: Double
    let verticalScale: Double
    let placement: BackgroundPlacement
}

struct Face: Codable, Equatable {
    static let backgroundZoomRange = 0.01...128.0
    var id = UUID()
    var name: String
    var style: Style
    var ink: Int
    var accent: Int
    var base: Int
    var layers: [Element]
    var decoration = true
    var aodEnabled = true
    var aodBrightness = 0.50
    var photo: Data?
    var depthForeground: Data?
    var depthRelief: Bool?
    var spatialStrength: Int?
    var spatialBackdrop: SpatialPlane?
    var hasDepthRelief: Bool { depthForeground != nil && depthRelief == true }
    var darkness = 0.35
    var photoScale = 1.0
    private var photoScaleY: Double?
    private var photoAspectUnlocked: Bool?
    var photoX = 0.0
    var photoY = 0.0
    private var transform: BackgroundPlacement?
    var photoVerticalScale: Double { photoScaleY ?? photoScale }
    var photoAspectLocked: Bool {
        get { photoAspectUnlocked != true }
        set { photoAspectUnlocked = newValue ? nil : true }
    }
    var placement: BackgroundPlacement {
        get { transform ?? BackgroundPlacement() }
        set { transform = newValue == BackgroundPlacement() ? nil : newValue }
    }
    var backgroundFraming: BackgroundFraming {
        BackgroundFraming(scale: photoScale, verticalScale: photoVerticalScale, placement: placement)
    }

    mutating func zoomBackground(to proposedScale: Double, around anchor: CGPoint = CGPoint(x: 216, y: 257),
                                 from initial: BackgroundFraming? = nil) {
        guard proposedScale.isFinite else { return }
        let starting = initial ?? backgroundFraming
        let range = Self.backgroundZoomRange
        let minimum = range.lowerBound / min(starting.scale, starting.verticalScale)
        let maximum = range.upperBound / max(starting.scale, starting.verticalScale)
        let ratio = min(maximum, max(minimum, proposedScale / starting.scale))
        let ax = Double(anchor.x), ay = Double(anchor.y)
        var position = starting.placement
        position.x = BackgroundPlacement.offset(ax + (216 + Double(position.x) - ax) * ratio - 216)
        position.y = BackgroundPlacement.offset(ay + (257 + Double(position.y) - ay) * ratio - 257)
        setBackgroundScales(width: starting.scale * ratio, height: starting.verticalScale * ratio)
        placement = position
    }

    mutating func resizeBackground(to proposedScale: Double, vertical: Bool) {
        guard proposedScale.isFinite else { return }
        let range = Self.backgroundZoomRange
        let next = min(range.upperBound, max(range.lowerBound, proposedScale))
        if photoAspectLocked {
            let width = vertical ? photoScale * next / photoVerticalScale : next
            let center = CGPoint(x: 216 + placement.x, y: 257 + placement.y)
            zoomBackground(to: width, around: center)
        } else {
            setBackgroundScales(width: vertical ? photoScale : next, height: vertical ? next : photoVerticalScale)
        }
    }

    private mutating func setBackgroundScales(width: Double, height: Double) {
        let range = Self.backgroundZoomRange
        photoScale = min(range.upperBound, max(range.lowerBound, width))
        let verticalScale = min(range.upperBound, max(range.lowerBound, height))
        photoScaleY = verticalScale == photoScale ? nil : verticalScale
    }

    mutating func resetFraming() {
        photoScale = 1
        photoScaleY = nil
        photoAspectUnlocked = nil
        photoX = 0
        photoY = 0
        transform = nil
    }

    private static let supplied: [Style: Face] = {
        let root = Bundle.main.bundleURL.pathExtension == "app"
            ? Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/CadranStudio")
            : URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var templates = [Style: Face]()
        for style in [Style.tagHeuer, .speedmaster] {
            let url = root.appendingPathComponent("Presets").appendingPathComponent(style.rawValue + ".cadran")
            if let data = try? Data(contentsOf: url), var face = try? decode(data), face.style == style {
                if style == .tagHeuer { face.configureTagSubdial() }
                templates[style] = face
            }
        }
        return templates
    }()

    static var availablePresets: [Style] {
        Style.allCases.filter { style in
            switch style {
            case .tagHeuer, .speedmaster: supplied[style] != nil
            default: true
            }
        }
    }

    static func preset(_ style: Style) -> Face {
        let white = 0xF5F4F0, orange = 0xFF6036, lime = 0xC6FA58, sand = 0xFFE6BA, ice = 0x98DFFF
        switch style {
        case .tagHeuer, .speedmaster:
            guard var face = supplied[style] else {
                return Face(name: style.rawValue, style: style, ink: white, accent: orange, base: 0, layers: [])
            }
            face.id = UUID()
            return face
        case .sprint:
            return Face(name: style.rawValue, style: style, ink: white, accent: orange, base: 0x080809, layers: [
                Element(.hour, 165, 162, 174, white),
                Element(.minute, 165, 346, 174, orange),
                Element(.date, 216, 43, 23, white),
                Element(.heart, 356, 137, 27, white),
                Element(.steps, 356, 254, 27, white),
                Element(.battery, 356, 371, 27, white)
            ])
        case .orbit:
            return Face(name: style.rawValue, style: style, ink: white, accent: lime, base: 0x101412, layers: [
                Element(.date, 216, 50, 24, white),
                Element(.weather, 216, 161, 24, white),
                Element(.heart, 216, 332, 22, white),
                Element(.hands, 216, 257, 370, white),
                Element(.steps, 216, 460, 22, white)
            ])
        case .dune:
            return Face(name: style.rawValue, style: style, ink: sand, accent: 0xF88D63, base: 0x382038, layers: [
                Element(.weather, 216, 46, 24, sand, .rounded),
                Element(.hour, 121, 142, 110, sand, .rounded),
                Element(.minute, 311, 142, 110, sand, .rounded),
                Element(.date, 216, 242, 25, sand),
                Element(.steps, 216, 434, 28, sand)
            ])
        case .polar:
            return Face(name: style.rawValue, style: style, ink: white, accent: ice, base: 0x081525, layers: [
                Element(.hour, 216, 154, 134, white, .light),
                Element(.minute, 216, 303, 134, ice, .light),
                Element(.date, 216, 47, 22, white),
                Element(.battery, 216, 435, 24, white)
            ])
        }
    }

    static func decode(_ data: Data) throws -> Face {
        var f = try JSONDecoder().decode(Face.self, from: data)
        guard (0.15...1).contains(f.aodBrightness), f.layers.count <= 128, Set(f.layers.map(\.id)).count == f.layers.count,
              f.name.count <= 64, (0...1).contains(f.darkness), backgroundZoomRange.contains(f.photoScale),
              (0...100).contains(f.spatialStrength ?? 0), f.spatialBackdrop != .front,
              backgroundZoomRange.contains(f.photoVerticalScale),
              (-180...180).contains(f.placement.rotation),
              (-BackgroundPlacement.offsetLimit...BackgroundPlacement.offsetLimit).contains(f.placement.x),
              (-BackgroundPlacement.offsetLimit...BackgroundPlacement.offsetLimit).contains(f.placement.y),
              abs(f.photoX) <= 1, abs(f.photoY) <= 1,
              f.layers.allSatisfy({ l in
                  (30...1000).contains(l.secondIntervalMS ?? 1000) && l.limits.contains(l.size)
                  && (1...18).contains(l.handShadowDistance ?? 5)
                  && l.validAssetTransform && l.validAsset && l.validHands && l.validGauge
                  && (!l.isShortcutRegion || l.isStaticImage)
                  && (l.bluetoothAppearance.map { $0.valid && l.supportsBluetoothAppearance } ?? true)
                  && (l.layerName?.count ?? 0) <= 64 && l.text.count <= 40 && l.validPosition
              }) else { throw CocoaError(.fileReadCorruptFile) }
        if let subject = f.depthForeground, !DepthEffect.isValidSubject(subject, matching: f.photo) {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let data = f.photo {
            guard let photo = Renderer.photoImage(data) else { throw CocoaError(.fileReadCorruptFile) }
            // Convert the relative crop from projects saved before version 0.4.
            if f.photoX != 0 || f.photoY != 0 {
                let scale = max(432 / Double(photo.width), 514 / Double(photo.height))
                let sx = scale * f.photoScale, sy = scale * f.photoVerticalScale
                f.placement.move(dx: Int(((432 - Double(photo.width) * sx) * f.photoX / 2).rounded()),
                                 dy: Int(((514 - Double(photo.height) * sy) * f.photoY / 2).rounded()))
                f.photoX = 0
                f.photoY = 0
            }
        }
        return f
    }

    mutating func recolor(_ path: WritableKeyPath<Face,Int>, _ value: Int) {
        let old = self[keyPath: path]
        self[keyPath: path] = value
        if path != \Face.base {
            for i in layers.indices where layers[i].color == old { layers[i].color = value }
        }
    }
}

@MainActor final class Studio: ObservableObject {
    @Published private(set) var face = Face.preset(.orbit)
    @Published var framing = false
    @Published var showStore = false
    @Published var selection: UUID? { didSet { if selection != nil { framing = false } } }
    @Published var weatherSample = WeatherSample()
    @Published var bluetoothConnected = true
    @Published var previewing = false { didSet { if previewing { framing = false } } }
    @Published var ambient = false { didSet { if ambient { framing = false } } }
    @Published var grid = false
    @Published var zoom = 1.0
    @Published var showBluetooth = false
    @Published var error: String?
    @Published var feedback: String?
    @Published var generatingDepth = false
    @Published var file: URL?
    private var undoStack = [Face]()
    private var redoStack = [Face]()
    private var start: Face?
    private var saved = Face.preset(.orbit)
    init() { saved = face }
    var dirty: Bool { saved != face }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var selected: Element? { face.layers.first { $0.id == selection } }

    func startFraming() {
        previewing = false
        selection = nil
        ambient = false
        framing = true
    }

    @discardableResult func nudge(dx: Int, dy: Int) -> Bool {
        guard !previewing, !showBluetooth, !showStore else { return false }
        if framing {
            change { $0.placement.move(dx: dx, dy: dy) }
        } else if let element = selected {
            edit(element.id) { $0.x += dx; $0.y += dy }
        } else { return false }
        return true
    }

    func begin() { if start == nil { start = face } }
    func end() {
        guard let original = start else { return }
        start = nil
        if original != face { record(original) }
    }
    private func record(_ original: Face) {
        undoStack.append(original)
        if undoStack.count > 70 { undoStack.removeFirst() }
        redoStack.removeAll()
        objectWillChange.send()
    }
    func change(_ update: (inout Face) -> Void) {
        var next = face
        update(&next)
        guard next != face else { return }
        if start == nil { record(face) }
        face = next
        if selected == nil { selection = nil }
    }
    func edit(_ id: UUID, _ action: (inout Element) -> Void) {
        change { f in
            guard let index = f.layers.firstIndex(where: { $0.id == id }) else { return }
            action(&f.layers[index])
            f.layers[index].constrain()
        }
    }
    func undo() {
        end()
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(face)
        face = prev
        if selected == nil { selection = nil }
    }
    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(face)
        face = next
        if selected == nil { selection = nil }
    }
    func add(_ kind: Kind) {
        guard face.layers.count < 128 else { return }
        let size = switch kind {
        case .weatherIcon: 52
        case .hands: 300
        case .gauge: 116
        case .hour, .minute, .second: 86
        default: 26
        }
        var element = Element(kind, 216, 257, size, kind == .gauge ? face.accent : face.ink)
        if kind == .temperature { element.showIcon = false }
        if kind == .weather && face.style == .orbit && !face.layers.contains(where: { $0.kind == .weather }) {
            element.y = 161
        }
        if ambient && kind != .second { element.ambient = true; element.onlyAmbient = true }
        change { $0.layers.append(element) }
        if ambient && kind == .second { self.ambient = false }
        selection = element.id
        previewing = false
    }
    func addSource(_ field: Field) {
        guard face.layers.count < 128 else { return }
        var e = Element(.custom, 216, 257, 26, face.ink)
        e.source = field
        e.ambient = ambient
        e.onlyAmbient = ambient
        e.showIcon = field.frames != 2
        change { $0.layers.append(e) }
        selection = e.id
        previewing = false
    }
    func apply(_ style: Style) {
        let template = Face.preset(style)
        guard !template.layers.isEmpty else { error = "Le modèle est absent ou endommagé."; return }
        framing = false
        change { f in
            let id = f.id
            let name = f.name
            let custom = f.name != f.style.rawValue
            f = template
            f.id = id
            if custom { f.name = name }
        }
        previewing = false
    }
    func message(_ text: String) {
        feedback = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            if feedback == text { feedback = nil }
        }
    }
    func safeToClose() -> Bool {
        guard dirty else { return true }
        let panel = NSAlert()
        panel.messageText = "Enregistrer les modifications de « \(face.name) » ?"
        panel.informativeText = "Les modifications non enregistrées seront perdues."
        panel.addButton(withTitle: "Enregistrer")
        panel.addButton(withTitle: "Annuler")
        panel.addButton(withTitle: "Ignorer les modifications")
        switch panel.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    func replace(_ project: Face, url: URL?) {
        guard safeToClose() else { return }
        start = nil
        undoStack.removeAll()
        redoStack.removeAll()
        framing = false
        face = project
        file = url
        ambient = false
        saved = project
        selection = nil
        previewing = false
    }
    func load(_ url: URL) {
        let type = url.pathExtension.lowercased()
        if type == "fprj" { importEasy(url); return }
        if ["face","bin","mwz","zip"].contains(type) { importXiaomi(url); return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size < 80_000_000 else { throw CocoaError(.fileReadCorruptFile) }
            let project = try Face.decode(Data(contentsOf: url))
            replace(project, url: url)
        } catch { self.error = "Le projet est illisible ou incompatible. \(error.localizedDescription)" }
    }
    func open() {
        let p = NSOpenPanel()
        p.allowedContentTypes = ["cadran","fprj","face","bin","mwz","zip"].compactMap { UTType(filenameExtension: $0) }
        if p.runModal() == .OK, let url = p.url { load(url) }
    }
    func importPhoto() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        guard p.runModal() == .OK, let url = p.url else { return }
        do {
            guard let image = Renderer.photoImage(try Data(contentsOf: url)) else { throw CocoaError(.fileReadCorruptFile) }
            let png = Renderer.png(image)
            change {
                $0.photo = png
                $0.depthForeground = nil
                $0.decoration = false
                $0.resetFraming()
                $0.darkness = 0
            }
            startFraming()
        } catch { self.error = "Impossible de lire cette image. \(error.localizedDescription)" }
    }
    func destination(_ suffix: String) -> URL? {
        let p = NSSavePanel()
        p.nameFieldStringValue = face.name.replacingOccurrences(of: "/", with: "-") + "." + suffix
        p.allowedContentTypes = [UTType(filenameExtension: suffix) ?? .data]
        p.canCreateDirectories = true
        return p.runModal() == .OK ? p.url : nil
    }
    @discardableResult func save(as copy: Bool = false) -> Bool {
        guard let url = (copy ? nil : file) ?? destination("cadran") else { return false }
        do {
            let data = try JSONEncoder().encode(face)
            guard data.count < 80_000_000 else { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: url, options: .atomic)
            file = url
            saved = face
            message("Projet enregistré")
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
}

extension Studio {
    func removeSelected() {
        guard let id = selection else { return }
        change { $0.layers.removeAll { $0.id == id } }
    }
    func copySelected() {
        guard var element = selected, face.layers.count < 128 else { return }
        element.id = UUID()
        element.x += 12
        element.y += 12
        element.constrain()
        change { $0.layers.append(element) }
        selection = element.id
    }
}
