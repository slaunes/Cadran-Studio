import CoreGraphics
import Darwin
import Foundation
import ImageIO

/// Reads the local EasyFace project and its PNG assets. No compiler is executed.
enum EasyImport {
    typealias Layer = WatchExport.Layer
    typealias Field = WatchExport.Field
    typealias Result = (name: String, background: CGImage?, layers: [Layer], aod: [Layer]?, warnings: [String])

    private enum Failure: LocalizedError {
        case project, device, unsafePath, tooLarge, resource(String), empty
        var errorDescription: String? {
            switch self {
            case .project: "Le projet EasyFace est illisible ou son XML est invalide."
            case .device: "Ce projet EasyFace doit cibler la Redmi Watch 6 (modèle 565)."
            case .unsafePath: "Le projet contient un chemin de fichier interdit ou un lien symbolique."
            case .tooLarge: "Le projet EasyFace dépasse les limites de taille de l’importateur."
            case .resource(let name): "Image absente ou invalide dans le dossier images (\(name))."
            case .empty: "Aucun élément de ce projet EasyFace ne peut être importé."
            }
        }
    }

    static func read(_ url: URL) throws -> Result {
        guard url.isFileURL, url.pathExtension.lowercased() == "fprj" else { throw Failure.project }
        let directory = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else { throw Failure.project }
        defer { close(directory) }
        var reader = Reader(directory: directory)
        guard let main = try reader.file(url.lastPathComponent, limit: 1_048_576) else { throw Failure.project }
        let (name, background, layers) = try reader.screen(main, prefix: "")
        var aod: [Layer]?
        for path in ["AOD/AOD.fprj", "AOD/aod.fprj", "AOD/main.fprj", "aod/aod.fprj"] {
            guard let xml = try reader.file(path, limit: 1_048_576) else { continue }
            let (_, base, entries) = try reader.screen(xml, prefix: String(path.prefix(4)))
            aod = entries
            if let base, !isBlack(base) {
                aod?.insert(Layer(field: .image, x: 0, y: 0, images: [base]), at: 0)
            }
            break
        }
        return (name, background, layers, aod, reader.warnings)
    }

    private static func isBlack(_ image: CGImage) -> Bool {
        var pixels = [UInt32](repeating: 0, count: image.width * image.height)
        let rendered = pixels.withUnsafeMutableBytes { bytes in
            let format = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return rendered && pixels.allSatisfy { $0 & 0xFFFFFF == 0 }
    }

    private struct Reader {
        let directory: Int32
        var warnings: [String] = []
        var byteBudget = 32 * 1024 * 1024
        var pixelBudget = 12_000_000
        var cache: [String: CGImage] = [:]

        /// Resolve the entire path relative to the already-open project directory
        /// in one syscall, so no component can be replaced by a symlink mid-check.
        mutating func file(_ path: String, limit: Int) throws -> Data? {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard !path.contains(":"), !path.contains("\0"), !path.contains("\\"),
                  path.utf8.count <= 1024, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
            else { throw Failure.unsafePath }
            let fd = openat(directory, path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
            if fd < 0 {
                if errno == ENOENT { return nil }
                throw Failure.unsafePath
            }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw Failure.unsafePath }
            let maximum = min(byteBudget, limit)
            guard info.st_size > 0, info.st_size <= maximum,
                  let data = try handle.read(upToCount: maximum + 1), data.count == info.st_size
            else { throw Failure.tooLarge }
            byteBudget -= data.count
            return data
        }

        mutating func bitmap(_ name: String, prefix: String) throws -> CGImage {
            var relative = name.replacingOccurrences(of: "\\", with: "/")
            if relative.hasPrefix("images/") { relative.removeFirst(7) }
            let path = prefix + "images/" + relative
            if let cached = cache[path] {
                pixelBudget -= cached.width * cached.height
                guard pixelBudget >= 0 else { throw Failure.tooLarge }
                return cached
            }
            guard let data = try file(path, limit: 4 * 1024 * 1024),
                  data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(source) == 1,
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  (1...432).contains(width), (1...514).contains(height)
            else { throw Failure.resource(String(name.prefix(80))) }
            pixelBudget -= width * height
            guard pixelBudget >= 0 else { throw Failure.tooLarge }
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            else { throw Failure.resource(String(name.prefix(80))) }
            cache[path] = image
            return image
        }

        mutating func screen(_ data: Data, prefix: String) throws -> (String, CGImage?, [Layer]) {
            let utf16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
            guard var xml = String(data: data, encoding: utf16 ? .utf16 : .utf8) else { throw Failure.project }
            // Parse the same Unicode text we checked, without a second encoding negotiation.
            if xml.first == "\u{FEFF}" { xml.removeFirst() }
            if xml.hasPrefix("<?xml "), let end = xml.range(of: "?>") {
                xml.removeSubrange(xml.startIndex..<end.upperBound)
            }
            guard !xml.contains("\0"), !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY"),
                  let document = try? XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever]),
                  let root = document.rootElement(), root.name == "FaceProject",
                  let screen = root.elements(forName: "Screen").first else { throw Failure.project }
            guard root.attribute(forName: "DeviceType")?.stringValue == "565" else { throw Failure.device }
            let name = String((screen.attribute(forName: "Title")?.stringValue ?? "Cadran").prefix(64))
            if root.elements(forName: "Screen").count > 1 { warn("Seul le premier écran a été importé.") }
            // Screen.Bitmap is the flattened preview. Only widgets belong to the drawing.
            let widgets = screen.elements(forName: "Widget")
            guard widgets.count <= 128 else { throw Failure.tooLarge }
            var layers = [Layer]()
            for widget in widgets {
                let attributes = (widget.attributes ?? []).reduce(into: [String: String]()) { result, item in
                    if let key = item.name { result[key] = item.stringValue }
                }
                let added = try decode(attributes, prefix: prefix)
                for layer in added {
                    let first = layer.images[0]
                    let columns = layer.field.columns(forFrameCount: layer.images.count)
                    guard layer.field.accepts(frameCount: layer.images.count),
                          layer.images.allSatisfy({ $0.width == first.width && $0.height == first.height }),
                          layer.x >= 0, layer.y >= 0, layer.x <= 432 - first.width * columns,
                          layer.y <= 514 - first.height else {
                        warn("Certains éléments hors écran ou de taille incompatible ont été ignorés.")
                        continue
                    }
                    layers.append(layer)
                }
                guard layers.count <= 128 else { throw Failure.tooLarge }
            }
            guard let first = layers.first else { throw Failure.empty }
            if first.field == .image && first.x == 0 && first.y == 0 &&
                first.images[0].width == 432 && first.images[0].height == 514 {
                layers.removeFirst()
                return (name, first.images[0], layers)
            }
            return (name, nil, layers)
        }

        mutating func warn(_ message: String) {
            if !warnings.contains(message) { warnings.append(message) }
        }

        mutating func decode(_ a: [String: String], prefix: String) throws -> [Layer] {
            func number(_ key: String) throws -> Int {
                guard let value = Int(a[key] ?? "0"), (-4096...4096).contains(value) else { throw Failure.project }
                return value
            }
            let x = try number("X"), y = try number("Y")
            if (a["Alpha"] ?? "255") != "255" || (a["Visible_Src"] ?? "0") != "0" {
                warn("L’opacité et la visibilité conditionnelle de certains éléments ont été simplifiées.")
            }
            switch a["Shape"] {
            case "30":
                guard let file = a["Bitmap"] else { throw Failure.project }
                return [Layer(field: .image, x: x, y: y, images: [try bitmap(file, prefix: prefix)])]
            case "27":
                let centerX = try number("BgImage_rotate_xc") + x
                let centerY = try number("BgImage_rotate_yc") + y
                let clockName = (a["Name"] ?? "").lowercased()
                var interval = 1000
                if clockName.contains("_smooth") {
                    let match = clockName.firstMatch(of: #/_smooth\[(\d+)\]/#)
                    let requested = match.flatMap { Int($0.1) } ?? 30
                    interval = min(1000, max(30, requested))
                }
                var hands = [Layer]()
                let keys: [(Field, String, String)] = [(.hourHand, "Hour", "HourHand_ImageName"),
                                                       (.minuteHand, "Minute", "MinuteHand_Image"),
                                                       (.secondHand, "Second", "SecondHand_Image")]
                for (field, part, key) in keys {
                    guard let file = a[key], !file.isEmpty else { continue }
                    let image = try bitmap(file, prefix: prefix)
                    let px = try number(part + "Image_rotate_xc"), py = try number(part + "Image_rotate_yc")
                    guard (0..<image.width).contains(px), (0..<image.height).contains(py) else { throw Failure.project }
                    hands.append(Layer(field: field, x: centerX - px, y: centerY - py,
                                       images: [image], pivot: CGPoint(x: px, y: py),
                                       intervalMS: field == .secondHand ? interval : 1000))
                }
                return hands
            case "31", "32":
                let numeric = a["Shape"] == "32"
                let id = a[numeric ? "Value_Src" : "Index_Src"] ?? ""
                guard let raw = UInt16(id, radix: 16),
                      let field = Field.allCases.first(where: {
                          $0.source == Int(raw.byteSwapped) && $0.frames > 1 && $0.isImageList != numeric
                      }) else {
                    warn("Certaines sources de données ou listes d’images ne sont pas prises en charge.")
                    return []
                }
                let pieces = (a["BitmapList"] ?? "").split(separator: "|").map(String.init)
                var names = [Int: String]()
                for (i, entry) in pieces.enumerated() {
                    let pair = entry.split(separator: ":", maxSplits: 1)
                    if pair.count == 2, let key = Int(pair[0].trimmingCharacters(in: CharacterSet(charactersIn: "()"))) {
                        names[key] = String(pair[1])
                    } else { names[i] = entry }
                }
                var indices = field.imageIndices
                if field.isTemperature && names[10] == nil { indices.removeLast() }
                var images = [CGImage]()
                for i in indices {
                    var file = names[i]
                    if field == .weatherIcon && file == nil {
                        let fallback = try number("DefaultIndex")
                        file = names[99] ?? names[fallback] ?? names[0]
                        warn("Les conditions météo manquantes utilisent l’icône par défaut.")
                    }
                    guard let file else {
                        warn("Une liste d’images incomplète a été ignorée.")
                        return []
                    }
                    images.append(try bitmap(file, prefix: prefix))
                }
                let columns = field.columns(forFrameCount: images.count)
                if numeric && (a["Spacing"] != "0" || a["Digits"] != String(columns) ||
                      a["Alignment"] != (field.centered ? "1" : "0") || a["Blanking"] != (field.centered ? "1" : "0")) {
                    warn("Certains nombres ont été adaptés à l’espacement et à l’alignement de l’éditeur.")
                }
                return [Layer(field: field, x: x, y: y, images: images)]
            default:
                warn("Certains types de composants EasyFace ont été ignorés.")
                return []
            }
        }
    }
}
