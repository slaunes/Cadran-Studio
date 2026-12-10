import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

struct NeedleSweep: Codable, Equatable {
    // Both angles are in tenths of a degree, clockwise from the top.
    var start = 1350
    var travel = 2700

    var valid: Bool { Int16(exactly: start) != nil && travel > 0 && UInt16(exactly: travel) != nil }
}

enum WatchShortcut: Int, Codable, CaseIterable {
    case heartRate = 0x05, weather = 0x21, activity = 0x13
    case alarm = 0x28, timer = 0x26, stopwatch = 0x20, spo2 = 0x0e, stress = 0x03, sleep = 0x0c
    case music = 0x15, compass = 0x18, settings = 0x16, worldClock = 0x3b

    private var details: (title: String, symbol: String, easyFace: String) {
        switch self {
        case .heartRate: ("Fréquence cardiaque", "heart", "hrm")
        case .weather: ("Météo", "cloud.sun", "weather")
        case .activity: ("Activité", "figure.walk", "steps")
        case .alarm: ("Alarme", "alarm", "alarm")
        case .timer: ("Minuteur", "timer", "timer")
        case .stopwatch: ("Chronomètre", "stopwatch", "stopwatch")
        case .spo2: ("Oxygène sanguin", "drop", "spo2")
        case .stress: ("Stress", "waveform.path", "stress")
        case .sleep: ("Sommeil", "moon", "sleep")
        case .music: ("Musique", "music.note", "music")
        case .compass: ("Boussole", "safari", "compass")
        case .settings: ("Réglages", "gearshape", "settings")
        case .worldClock: ("Horloge mondiale", "globe", "worldclock")
        }
    }

    var title: String { details.title }
    var symbol: String { details.symbol }
    var easyFaceName: String { details.easyFace }
}

/// Xiaomi v2, one active dial and optional always-on screen. Layout and widget codes checked against Redmi Watch 6
/// samples at github.com/christiancabrero/redmi-watch-6-watchfaces-pack.
enum WatchExport {
    // Source 3031 uses sparse weather IDs. The order follows the ElderS3
    // image list in github.com/thecoolboyhan/xiaomi-watch-s3-diy.
    static let weatherCodes = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 13, 14, 15, 16, 17,
                               18, 19, 20, 29, 30, 33, 53, 99, 301]

    enum Field: String, Codable, CaseIterable {
        case image, hour, minute, second, day, month, year, weekday, steps, heart, battery
        case hourHand, minuteHand, secondHand, smallHours, smallMinutes, smallSeconds
        case batteryHand, stepGoalHand, calorieGoalHand
        case calories, distance, temperature, spo2, stress, sleep, weatherIcon
        case alarmHour, alarmMinute, charging, bluetooth

        case hourHigh, hourLow, minuteLow, minuteHigh, secondLow, dayLow, monthLow
        case monthHigh, heartZone, lunarMonth, lunarDay, feelsLike, windLevel
        case aqiLevel, uv, dressIndex, todayMax, todayMin, tomorrowMax
        case tomorrowMin, stand, sleepQuality, weatherCode, humidity, windAngle
        case windSpeed, aqi, rainChance, stepPercent, heartMin, heartMax
        case caloriePercent, standPercent, sleepPercent, lunarYear, pressure, visibility
        case sleepDuration, amPm, sleepStatus, locked

        var source: Int {
            switch self {
            case .image: 0
            case .hour, .hourHand, .smallHours: 0x1108
            case .minute, .minuteHand, .smallMinutes: 0x1110
            case .second, .secondHand, .smallSeconds: 0x1118
            case .day: 0x1218
            case .month: 0x1210
            case .year: 0x1208
            case .weekday: 0x1220
            case .steps: 0x2108
            case .heart: 0x2208
            case .battery, .batteryHand: 0x4108
            case .calories: 0x2308
            case .distance: 0x2118
            case .temperature: 0x3120
            case .spo2: 0x2508
            case .stress: 0x2608
            case .sleep: 0x2810
            case .alarmHour: 0x5108
            case .alarmMinute: 0x5110
            case .charging: 0x4110
            case .bluetooth: 0x4120
            case .hourHigh: 0x110a
            case .hourLow: 0x1109
            case .minuteLow: 0x1111
            case .minuteHigh: 0x1112
            case .secondLow: 0x1119
            case .dayLow: 0x1219
            case .monthLow: 0x1211
            case .monthHigh: 0x1212
            case .heartZone: 0x2210
            case .lunarMonth: 0x1230
            case .lunarDay: 0x1238
            case .feelsLike: 0x3118
            case .windLevel: 0x3148
            case .aqiLevel: 0x3158
            case .uv: 0x3178
            case .dressIndex: 0x3180
            case .todayMax: 0x3218
            case .todayMin: 0x3220
            case .tomorrowMax: 0x3318
            case .tomorrowMin: 0x3320
            case .stand: 0x2408
            case .sleepQuality: 0x2820
            case .weatherCode, .weatherIcon: 0x3130
            case .humidity: 0x3128
            case .windAngle: 0x3138
            case .windSpeed: 0x3140
            case .aqi: 0x3150
            case .rainChance: 0x3160
            case .stepPercent, .stepGoalHand: 0x2110
            case .heartMin: 0x2218
            case .heartMax: 0x2220
            case .caloriePercent, .calorieGoalHand: 0x2310
            case .standPercent: 0x2410
            case .sleepPercent: 0x2818
            case .lunarYear: 0x1228
            case .pressure: 0x3168
            case .visibility: 0x3170
            case .sleepDuration: 0x2808
            case .amPm: 0x1308
            case .sleepStatus: 0x4118
            case .locked: 0x4130
            }
        }

        var centered: Bool {
            switch self {
            case .hour, .minute, .second, .day, .month, .year, .alarmHour, .alarmMinute,
                 .lunarYear, .lunarMonth, .lunarDay, .hourHigh, .hourLow, .minuteLow, .minuteHigh,
                 .secondLow, .dayLow, .monthLow, .monthHigh: false
            default: frames == 10 || isTemperature
            }
        }

        var isTemperature: Bool {
            switch self {
            case .temperature, .feelsLike, .todayMax, .todayMin, .tomorrowMax, .tomorrowMin: true
            default: false
            }
        }

        var frames: Int {
            switch self {
            case .smallHours: 24
            case .smallMinutes, .smallSeconds: 60
            case .weatherIcon: WatchExport.weatherCodes.count
            case .weekday: 7
            case .bluetooth, .charging, .amPm, .sleepStatus, .locked: 2
            case .image: 1
            case _ where isHand: 1
            default: isTemperature ? 11 : 10
            }
        }

        // Older projects only supplied digits. New temperature sprites include
        // a minus sign at index 10, with space for two digits plus the sign.
        func accepts(frameCount: Int) -> Bool {
            frameCount == frames || (isTemperature && frameCount == 10)
        }

        func columns(forFrameCount count: Int) -> Int {
            isTemperature && count == 10 ? 2 : columns
        }

        var imageIndices: [Int] {
            self == .weatherIcon ? WatchExport.weatherCodes : Array(0..<frames)
        }

        var isGaugeHand: Bool { self == .batteryHand || self == .stepGoalHand || self == .calorieGoalHand }
        var isHand: Bool { self == .hourHand || self == .minuteHand || self == .secondHand || isGaugeHand }
        var supportsProgress: Bool { frames == 10 || isTemperature }

        // The same source can drive a number, a hand, or an indexed image list.
        var isImageList: Bool {
            switch self {
            case .weekday, .bluetooth, .charging, .amPm, .sleepStatus, .locked, .weatherIcon,
                 .smallHours, .smallMinutes, .smallSeconds: true
            default: false
            }
        }

        var columns: Int {
            switch self {
            case _ where isImageList || isHand: 1
            case .image, .hourHigh, .hourLow, .minuteLow, .minuteHigh, .secondLow,
                 .dayLow, .monthLow, .monthHigh, .heartZone: 1
            case .heart, .battery, .spo2, .stress, .sleep, .humidity, .windAngle, .windSpeed,
                 .aqi, .rainChance, .stepPercent, .heartMin, .heartMax, .caloriePercent,
                 .standPercent, .sleepPercent: 3
            case .steps: 5
            case .year, .calories, .lunarYear, .pressure, .visibility, .sleepDuration: 4
            default: isTemperature ? 3 : 2
            }
        }
    }

    struct Progress: Codable, Equatable {
        enum Geometry: Codable, Equatable {
            case circular(pivotX: Int, pivotY: Int, start: Int, travel: Int, radius: Int, thickness: Int)
            case linear(startX: Int, startY: Int, endX: Int, endY: Int, thickness: Int)
        }

        var min: Int
        var max: Int
        var geometry: Geometry
        var capStyle: UInt8 = 1

        func valid(width: Int, height: Int) -> Bool {
            guard (1...432).contains(width), (1...514).contains(height),
                  min >= -8_388_608, max <= 8_388_607, min < max, capStyle <= 1 else { return false }
            let extent = Swift.max(width, height)
            switch geometry {
            case let .circular(x, y, start, travel, radius, thickness):
                return (0...width).contains(x) && (0...height).contains(y) && Int16(exactly: start) != nil &&
                    (-3600...3600).contains(travel) && travel != 0 &&
                    (1...extent).contains(radius) && (1...extent).contains(thickness)
            case let .linear(x, y, endX, endY, thickness):
                return (0...width).contains(x) && (0...height).contains(y) &&
                    (0...width).contains(endX) && (0...height).contains(endY) &&
                    (x != endX || y != endY) && (1...extent).contains(thickness)
            }
        }
    }

    struct Animation: Codable, Equatable {
        var frameDelayMS: Int
        var repeatCount: Int

        func valid(frameCount: Int) -> Bool {
            (2...255).contains(frameCount) && (1...65535).contains(frameDelayMS) && (0...65535).contains(repeatCount)
        }
    }

    struct SpatialFile {
        let name: String
        let data: Data
    }

    struct Layer {
        let field: Field
        let x: Int
        let y: Int
        let images: [CGImage]
        var pivot: CGPoint? = nil
        var intervalMS = 1000
        var needleSweep: NeedleSweep? = nil
        // A progress widget keeps two separate bitmaps, background then foreground.
        var progress: Progress? = nil
        var shortcut: WatchShortcut? = nil
        var animation: Animation? = nil
    }

    private enum Failure: LocalizedError {
        case screen, bounds, frames, hand, needleSweep, progress, shortcut, animation, spatialFiles, easyFaceGauge, pixels, size

        var errorDescription: String? {
            switch self {
            case .screen: "Le fond et l’aperçu doivent mesurer 432 × 514 pixels."
            case .bounds: "Un élément dépasse de l’écran. Réduis sa taille ou déplace-le vers le centre."
            case .frames: "Les images d’un élément dynamique sont incomplètes ou de tailles différentes."
            case .hand: "Le centre de rotation d’une aiguille est hors de son image."
            case .needleSweep: "L’angle de départ ou l’amplitude d’une aiguille est hors limites."
            case .progress: "La source, les images ou les dimensions d’une jauge sont invalides."
            case .shortcut: "La zone tactile doit être associée à une seule image."
            case .animation: "Les images ou la cadence d’une animation sont invalides."
            case .spatialFiles: "Les fichiers du cadran spatial sont invalides. Un seul fichier main.lua est nécessaire."
            case .easyFaceGauge: "Pour conserver les jauges et les aiguilles d’indicateur, exporte le cadran au format .face."
            case .pixels: "Impossible de convertir une image du cadran en pixels."
            case .size: "Le cadran est trop volumineux. Réduis le nombre d’éléments."
            }
        }
    }

    static func compile(name: String, background: CGImage, preview: CGImage,
                        layers: [Layer], projectID: UUID? = nil, aod: [Layer]? = nil,
                        spatialFiles: [SpatialFile] = []) throws -> Data {
        var dial = Dial()
        for layer in try checkedLayers(layers, background: background, preview: preview) {
            try dial.add(layer)
        }
        if !spatialFiles.isEmpty { try dial.addSpatialFiles(spatialFiles) }
        var dials = [dial]
        if let aod {
            var dim = Dial()
            for section in [2, 3, 4, 7, 9] { dim.offsets[section] = dial.sections[section].count }
            for layer in try checkedLayers(aod, background: black(), preview: preview) {
                try dim.add(layer)
            }
            dials.append(dim)
        }
        return try Dial.encode(dials, name: name, projectID: projectID, preview: preview)
    }

    private static func black() throws -> CGImage {
        guard let context = CGContext(data: nil, width: 432, height: 514, bitsPerComponent: 8, bytesPerRow: 432 * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Failure.pixels }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 432, height: 514))
        guard let image = context.makeImage() else { throw Failure.pixels }
        return image
    }

    private static func watchID(name: String, projectID: UUID?) -> String {
        let hash = SHA256.hash(data: Data((projectID?.uuidString ?? name).utf8))
        let serial = hash.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        return String(100_000_000 + serial % 900_000_000)
    }

    private static func checkedLayers(_ layers: [Layer], background: CGImage, preview: CGImage) throws -> [Layer] {
        guard [background, preview].allSatisfy({ $0.width == 432 && $0.height == 514 }) else {
            throw Failure.screen
        }
        let all = [Layer(field: .image, x: 0, y: 0, images: [background])] + layers
        for layer in all {
            let field = layer.field
            let columns = layer.progress == nil ? field.columns(forFrameCount: layer.images.count) : 1
            guard let first = layer.images.first,
                  layer.images.allSatisfy({ $0.width == first.width && $0.height == first.height }) else {
                throw Failure.frames
            }
            if layer.shortcut != nil {
                guard field == .image, layer.images.count == 1, layer.pivot == nil,
                      layer.animation == nil, layer.progress == nil else { throw Failure.shortcut }
            } else if let animation = layer.animation {
                guard field == .image, layer.pivot == nil, layer.progress == nil,
                      animation.valid(frameCount: layer.images.count) else { throw Failure.animation }
            } else if let progress = layer.progress {
                guard field.supportsProgress, layer.images.count == 2, layer.pivot == nil,
                      progress.valid(width: first.width, height: first.height) else { throw Failure.progress }
            } else if !field.accepts(frameCount: layer.images.count) { throw Failure.frames }
            guard layer.x >= 0, layer.x <= 432 - first.width * columns,
                  layer.y >= 0, layer.y <= 514 - first.height else { throw Failure.bounds }
            if field.isHand {
                guard (30...1000).contains(layer.intervalMS), let pivot = layer.pivot, pivot.x >= 0, pivot.y >= 0,
                      pivot.x < CGFloat(first.width), pivot.y < CGFloat(first.height) else { throw Failure.hand }
                if field.isGaugeHand && layer.needleSweep?.valid == false { throw Failure.needleSweep }
            }
        }
        return all
    }

    /// Editable EasyFace project. Publish only after the XML and all PNGs exist.
    static func writeEasyFace(name: String, background: CGImage, preview: CGImage, layers: [Layer],
                              projectID: UUID, aod: [Layer]? = nil, aodPreview: CGImage? = nil, to destination: URL) throws {
        guard !layers.contains(where: { $0.field.isGaugeHand || $0.progress != nil }),
              aod?.contains(where: { $0.field.isGaugeHand || $0.progress != nil }) != true else { throw Failure.easyFaceGauge }
        let all = try checkedLayers(layers, background: background, preview: preview)
        let manager = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)")
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }
        let id = watchID(name: name, projectID: projectID)
        try writeScreen(all, name: name, id: id, preview: preview, folder: staging, file: "main.fprj")
        if let aod {
            let background = try black()
            let visual = aodPreview ?? background
            let dim = try checkedLayers(aod, background: background, preview: visual)
            let folder = staging.appendingPathComponent("AOD")
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            try writeScreen(dim, name: name + " AOD", id: id, preview: visual, folder: folder, file: "aod.fprj")
        }
        try manager.moveItem(at: staging, to: destination)
    }

    private static func writeScreen(_ all: [Layer], name: String, id: String, preview: CGImage,
                                    folder: URL, file: String) throws {
        let directory = folder.appendingPathComponent("images")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)

        func png(_ image: CGImage, _ filename: String) throws {
            let url = directory.appendingPathComponent(filename)
            guard let output = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
            else { throw Failure.pixels }
            CGImageDestinationAddImage(output, image, nil)
            guard CGImageDestinationFinalize(output) else { throw Failure.pixels }
        }

        try png(preview, "preview.png")
        let root = XMLElement(name: "FaceProject")
        root.setAttributesWith(["DeviceType": "565", "Id": id])
        let screen = XMLElement(name: "Screen")
        let title = name.components(separatedBy: .controlCharacters).joined(separator: " ")
        screen.setAttributesWith(["Title": title.isEmpty ? "Cadran" : title, "Bitmap": "preview.png"])
        root.addChild(screen)
        var clock: XMLElement?
        var hands = [String: String]()
        for (index, layer) in all.enumerated() {
            let field = layer.field
            let frame = layer.images[0]
            let stem = "\(field)_\(index)"
            let names = try layer.images.enumerated().map { n, image in
                let filename = "\(stem)_\(n).png"
                try png(image, filename)
                return filename
            }
            var attributes = [
                "Name": stem, "X": String(layer.x), "Y": String(layer.y),
                "Width": String(frame.width), "Height": String(frame.height),
                "Alpha": "255", "Visible_Src": "0"
            ]
            let source = String(format: "%04X", UInt16(field.source).byteSwapped)
            let widget = XMLElement(name: "Widget")
            if field.isHand, let pivot = layer.pivot {
                // Three runtime pointers share a single clock widget in EasyFace.
                let axisX = String(layer.x + Int(pivot.x)), axisY = String(layer.y + Int(pivot.y))
                let part = field == .hourHand ? "Hour" : (field == .minuteHand ? "Minute" : "Second")
                let fileKey = field == .hourHand ? "HourHand_ImageName" : "\(part)Hand_Image"
                if clock == nil || hands[fileKey] != nil || hands["BgImage_rotate_xc"] != axisX ||
                    hands["BgImage_rotate_yc"] != axisY {
                    hands = ["p3:type": "FaceWidgetAnalogClock", "Shape": "27", "Name": "clock_\(index)",
                             "X": "0", "Y": "0", "Width": "432", "Height": "514", "Alpha": "255",
                             "Visible_Src": "0", "HourHandCorrection_En": "1", "MinuteHandCorrection_En": "1",
                             "BgImage_rotate_xc": axisX, "BgImage_rotate_yc": axisY]
                    clock = widget
                    screen.addChild(widget)
                }
                if field == .secondHand && layer.intervalMS < 1000 {
                    hands["Name"] = "clock_\(index)_smooth[\(layer.intervalMS)]"
                }
                hands[fileKey] = names[0]
                hands["\(part)Image_rotate_xc"] = String(Int(pivot.x))
                hands["\(part)Image_rotate_yc"] = String(Int(pivot.y))
                clock?.setAttributesWith(hands)
                continue
            }
            clock = nil
            switch field {
            case .image where layer.animation != nil:
                guard let animation = layer.animation else { throw Failure.animation }
                attributes["p3:type"] = "FaceWidgetImageList"
                attributes["Shape"] = "31"
                attributes["Name"] = "anim_\(index)[\(animation.repeatCount)@\(animation.frameDelayMS)]_RGBA"
                attributes["Index_Src"] = "0000"
                attributes["DefaultIndex"] = "0"
                attributes["BitmapList"] = names.enumerated().map { "\($0.offset):\($0.element)" }.joined(separator: "|")
            case .image:
                attributes["p3:type"] = "FaceWidgetImage"
                attributes["Shape"] = "30"
                attributes["Bitmap"] = names[0]
                if let shortcut = layer.shortcut { attributes["Name"] = "btn_\(index)[\(shortcut.easyFaceName)]_RGBA" }
            case _ where field.isImageList:
                attributes["p3:type"] = "FaceWidgetImageList"
                attributes["Shape"] = "31"
                attributes["Index_Src"] = source
                attributes["DefaultIndex"] = "0"
                attributes["BitmapList"] = zip(field.imageIndices, names).map { "\($0):\($1)" }.joined(separator: "|")
            default:
                attributes["p3:type"] = "FaceWidgetDigitalNum"
                attributes["Shape"] = "32"
                attributes["Digits"] = String(field.columns(forFrameCount: layer.images.count))
                attributes["Alignment"] = field.centered ? "1" : "0"
                attributes["Spacing"] = "0"
                attributes["Blanking"] = field.centered ? "1" : "0"
                attributes["Value_Src"] = source
                attributes["BitmapList"] = names.joined(separator: "|")
            }
            widget.setAttributesWith(attributes)
            screen.addChild(widget)
        }
        if let namespace = XMLNode.namespace(withName: "p3", stringValue: "http://www.w3.org/2001/XMLSchema-instance") as? XMLNode {
            root.addNamespace(namespace)
        }
        let xml = "<?xml version=\"1.0\" encoding=\"utf-16\"?>\n" + root.xmlString(options: [.nodePrettyPrint, .nodeCompactEmptyElement])
        try xml.write(to: folder.appendingPathComponent(file), atomically: true, encoding: .utf16)
    }

    private struct Dial {
        // The high byte of each identifier selects a section. The low bytes
        // select an entry in that section. Elements define painter's order.
        var sections = [[Data]](repeating: [], count: 10)
        var offsets = [Int](repeating: 0, count: 10)
        var spriteIDs = [Data: Int]()
        var storedBytes = 0

        mutating func addSpatialFiles(_ files: [SpatialFile]) throws {
            guard files.count <= 2048 else { throw Failure.size }
            var names = Set<String>()
            var entry: Int?
            for (index, file) in files.enumerated() {
                let path = file.name.split(separator: "/", omittingEmptySubsequences: false)
                let name = Data(file.name.utf8)
                guard (1...255).contains(name.count), !file.name.contains("\\"),
                      file.name.rangeOfCharacter(from: .controlCharacters) == nil,
                      path.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                      names.insert(file.name).inserted, !file.data.isEmpty else { throw Failure.spatialFiles }
                if path.last == "main.lua" {
                    guard entry == nil else { throw Failure.spatialFiles }
                    entry = index
                }
                storedBytes += 20 + name.count + file.data.count
                guard file.data.count <= 0xFF_FFFF, storedBytes <= 32 * 1024 * 1024 else { throw Failure.size }
                // P65 File resource: 24-bit content length, UTF-8 path length, 16 reserved bytes.
                var payload = Data(count: 20)
                payload.writeWord(file.data.count | (name.count << 24), at: 0)
                payload.append(name)
                payload.append(file.data)
                sections[5].append(payload)
            }
            guard let entry else { throw Failure.spatialFiles }
            var layout = Data()
            layout.words(0x0500_0000 | entry, 0, 0, 0)
            // The supplied backdrop is drawn first. Keep native indicators above the Lua scene.
            sections[0].insert(layout, at: 1)
        }

        mutating func storeImages(_ images: [CGImage]) throws -> Int {
            let image = try WatchExport.bitmap(images)
            if let cached = spriteIDs[image] { return cached }
            let section = images.count == 1 ? 2 : 3
            let id = (section << 24) | (offsets[section] + sections[section].count)
            sections[section].append(image)
            spriteIDs[image] = id
            storedBytes += image.count
            guard storedBytes <= 32 * 1024 * 1024 else { throw Failure.size }
            return id
        }

        mutating func add(_ layer: Layer) throws {
            guard sections[0].count < 65535 else { throw Failure.size }
            let field = layer.field
            let columns = field.columns(forFrameCount: layer.images.count)
            let width = layer.images[0].width * columns

            let widgetID = (7 << 24) | (offsets[7] + sections[7].count)
            var anchorX = layer.x
            var widget = Data()
            if let progress = layer.progress {
                let background = try storeImages([layer.images[0]])
                let foreground = try storeImages([layer.images[1]])
                let lower = Int(UInt32(bitPattern: Int32(progress.min << 8)))
                let upper = Int(UInt32(bitPattern: Int32(progress.max << 8)))
                switch progress.geometry {
                case let .circular(x, y, start, travel, radius, thickness):
                    let angles = Int(UInt16(bitPattern: Int16(start))) | (Int(UInt16(bitPattern: Int16(travel))) << 16)
                    widget.words(field.source | 0x40000000, 0, foreground, background, Int(progress.capStyle),
                                 lower, upper, x | (y << 16), angles, radius | (thickness << 16))
                case let .linear(x, y, endX, endY, thickness):
                    widget.words(field.source | 0x50000000, 0, foreground, background, Int(progress.capStyle),
                                 lower, upper, x | (y << 16), endX | (endY << 16), thickness << 16)
                }
                sections[7].append(widget)
                var element = Data()
                element.words(widgetID, anchorX | (layer.y << 16), 0, 0)
                sections[0].append(element)
                return
            }

            let imageID = try storeImages(layer.images)
            if let shortcut = layer.shortcut {
                let id = (9 << 24) | (offsets[9] + sections[9].count)
                let mode = 0x1003 | (shortcut.rawValue << 4)
                // Native grouped action, with one child at (0, 0) and a height/width hit area.
                var action = Data([0xe7, 0xbb, 0x84, 0x31])
                action.append(Data(repeating: 0, count: 36))
                action.words(1 | (mode << 16), 0, imageID, layer.images[0].height | (width << 16))
                sections[9].append(action)
                var element = Data()
                element.words(id, anchorX | (layer.y << 16), 0, 0)
                sections[0].append(element)
                return
            }
            if let animation = layer.animation {
                let id = (4 << 24) | (offsets[4] + sections[4].count)
                var animated = Data()
                animated.words(imageID, layer.images.count | (animation.frameDelayMS << 16), animation.repeatCount)
                sections[4].append(animated)
                var element = Data()
                element.words(id, anchorX | (layer.y << 16), 0, 0)
                sections[0].append(element)
                return
            }
            switch field {
            case .image:
                break
            case _ where field.isImageList:
                widget.words(field.source | 0x20000000, 0, imageID, 0x200)
                for index in field.imageIndices { widget.words(index) }
            case _ where field.isHand:
                guard let pivot = layer.pivot else { throw Failure.hand }
                let axis = Int(pivot.x) | (Int(pivot.y) << 16)
                // EasyFace stores the pointer refresh interval at byte offset 6.
                let interval = field == .secondHand ? layer.intervalMS : 1000
                let hour = field == .hourHand
                let maximum = field.isGaugeHand ? 100 : (hour ? 24 : 60)
                let sweep = field.isGaugeHand ? (layer.needleSweep ?? NeedleSweep())
                    : NeedleSweep(start: 0, travel: hour ? 7200 : 3600)
                let angles = Int(UInt16(bitPattern: Int16(sweep.start))) | (sweep.travel << 16)
                widget.words(field.source | 0x30000000, interval << 16, imageID, 0, maximum << 8, axis, angles, 0)
            default:
                // 0x12 centers a variable-width value and hides leading zeros.
                // 0x15 anchors a zero-padded date or time at its left edge.
                let centered = field.centered
                if centered { anchorX += width / 2 }
                let flags = centered ? 0x12 : 0x15
                widget.words(field.source | (columns << 16) | (flags << 24), 0, imageID, 0, 0)
            }
            if !widget.isEmpty { sections[7].append(widget) }
            var element = Data()
            element.words(widget.isEmpty ? imageID : widgetID, anchorX | (layer.y << 16), 0, 0)
            sections[0].append(element)
        }

        static func encode(_ dials: [Dial], name: String, projectID: UUID?, preview: CGImage) throws -> Data {
            var title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            title.removeAll { $0 == "\0" }
            let id = WatchExport.watchID(name: name, projectID: projectID)
            while title.utf8.count > 63 { title.removeLast() }
            if title.isEmpty { title = "Cadran" }

            // All screen descriptors and resource tables precede the payloads.
            let scripted = !dials[0].sections[5].isEmpty
            let stride = scripted ? 160 : 88
            let flags = (scripted ? 0x40 : 0) | (dials.count == 2 ? 0x04 : 0)
            var result = Data(count: 168 + stride * dials.count)
            result.writeWord(0x1234A55A, at: 0)
            result.writeWord(0x800, at: 0x10)
            result.writeWord(dials.count | (flags << 16), at: 0x1C)
            if scripted {
                result[0x06] = 1
                result[0x16] = 1
            } else if dials.count == 2 {
                result.writeWord(0xFFFFFFFF, at: 0x104)
            }
            result.replaceSubrange(0x28..<(0x28 + id.utf8.count), with: id.utf8)
            result.replaceSubrange(0x68..<(0x68 + title.utf8.count), with: title.utf8)

            var tables = [[Int]](repeating: [], count: dials.count)
            for (slot, dial) in dials.enumerated() {
                let record = 0xA8 + slot * stride
                if scripted {
                    let theme = Data((slot == 0 ? title : "Veille").utf8)
                    result.replaceSubrange((record + 88)..<(record + 88 + theme.count), with: theme)
                    result.writeWord(slot, at: record + stride - 4)
                }
                for (section, entries) in dial.sections.enumerated() {
                    let position = record + 8 + section * 8
                    result.writeWord(entries.count, at: position)
                    result.writeWord(result.count, at: position + 4)
                    tables[slot].append(result.count)
                    result.append(Data(count: entries.count * 16))
                }
            }
            for (slot, dial) in dials.enumerated() {
                for section in [0, 7, 2, 3, 4, 9, 5] {
                    for (index, payload) in dial.sections[section].enumerated() {
                        let entry = tables[slot][section] + 16 * index
                        result.writeWord((section << 24) | (dial.offsets[section] + index), at: entry)
                        result.writeWord(result.count, at: entry + 8)
                        result.writeWord(payload.count, at: entry + 12)
                        result.append(payload)
                        result.align4()
                    }
                }
            }
            result.writeWord(result.count, at: 0x20)
            result.writeWord(result.count, at: 0xAC)
            result.append(try WatchExport.bitmap([preview]))
            result.align4()
            return result
        }
    }

    private static func bitmap(_ frames: [CGImage]) throws -> Data {
        let first = frames[0]
        let payloads = try frames.map(compress)
        var result = Data()
        let format = frames.count == 1 ? 0x400 : (frames.count << 8) | 0x40000
        result.words(format, first.width | (first.height << 16), payloads.reduce(0) { $0 + $1.count })
        if frames.count > 1 {
            for frame in payloads { result.words(frame.count) }
        }
        for frame in payloads { result.append(frame) }
        return result
    }

    // LVGL RLE v2, 32-bit BGRA with straight alpha. Control bytes encode up to
    // 127 equal pixels, or up to 127 literal pixels when bit 7 is set.
    private static func compress(_ frame: CGImage) throws -> Data {
        let width = frame.width, height = frame.height
        var pixels = [UInt32](repeating: 0, count: width * height)
        try pixels.withUnsafeMutableBytes { bytes in
            let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            guard let color = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: color, bitmapInfo: info) else { throw Failure.pixels }
            context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
            for base in stride(from: 0, to: bytes.count, by: 4) {
                let alpha = Int(bytes[base + 3])
                if alpha == 0 || alpha == 255 { continue }
                for offset in base...base + 2 {
                    bytes[offset] = UInt8(clamping: (Int(bytes[offset]) * 255 + alpha / 2) / alpha)
                }
            }
        }
        var data = Data()
        data.words(0x5AA521E0, (pixels.count << 6) | 4)
        pixels.withUnsafeBytes { bytes in
            let raw = bytes.bindMemory(to: UInt8.self)
            var cursor = 0
            while cursor < pixels.count {
                let start = cursor
                let limit = min(start + 127, pixels.count)
                cursor += 1
                while cursor < limit && pixels[cursor] == pixels[start] { cursor += 1 }
                let repeated = cursor - start > 1
                if !repeated {
                    while cursor < limit {
                        if cursor + 1 < pixels.count && pixels[cursor] == pixels[cursor + 1] { break }
                        cursor += 1
                    }
                }
                data.append(UInt8(cursor - start) | (repeated ? 0 : 0x80))
                let end = repeated ? start + 1 : cursor
                data.append(contentsOf: raw[(start * 4)..<(end * 4)])
            }
        }
        return data
    }
}

private extension Data {
    mutating func words(_ values: Int...) {
        for value in values {
            var word = UInt32(value).littleEndian
            Swift.withUnsafeBytes(of: &word) { append(contentsOf: $0) }
        }
    }

    mutating func writeWord(_ value: Int, at position: Int) {
        var word = UInt32(value).littleEndian
        Swift.withUnsafeBytes(of: &word) { replaceSubrange(position..<(position + 4), with: $0) }
    }

    mutating func align4() {
        while count % 4 != 0 { append(0) }
    }
}
