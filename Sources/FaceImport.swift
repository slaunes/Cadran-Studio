import CoreGraphics
import Darwin
import Foundation

/// Xiaomi v2 resources are addressed by type + index. Only declarative image,
/// numbers, pointers, progress, animations and built-in shortcuts are decoded.
/// Embedded scripts are never evaluated.
enum FaceImport {
    private typealias Layer = WatchExport.Layer
    private typealias Field = WatchExport.Field
    private static let maxBytes = 72 * 1024 * 1024

    private enum Failure: LocalizedError {
        case format, size, screen, corrupt, image, unsupported
        var errorDescription: String? {
            switch self {
            case .format: "Le fichier ne contient pas de cadran Xiaomi v2 reconnu."
            case .size: "Le cadran dépasse les limites de taille de l’importateur."
            case .screen: "Ce cadran ne correspond pas à l’écran 432 × 514 de la Redmi Watch 6."
            case .corrupt: "Le fichier du cadran est incomplet ou endommagé."
            case .image: "Le format d’une image du cadran n’est pas pris en charge."
            case .unsupported: "Ce cadran ne contient aucun calque compatible avec l’éditeur."
            }
        }
    }

    private static func load(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw Failure.format }
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw Failure.format }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw Failure.format }
        guard info.st_size <= maxBytes else { throw Failure.size }
        guard let data = try handle.read(upToCount: maxBytes + 1), data.count == info.st_size else { throw Failure.corrupt }
        return data
    }

    static func read(_ url: URL) throws -> EasyImport.Result { try read(load(url)) }
    static func preview(_ url: URL) throws -> CGImage { try preview(load(url)) }

    static func preview(_ data: Data) throws -> CGImage {
        var reader = try Reader(data)
        return try reader.thumbnail()
    }

    static func read(_ data: Data) throws -> EasyImport.Result {
        var reader = try Reader(data)
        return try reader.project()
    }

    private struct Reader {
        let bytes: [UInt8]
        var pixelBudget = 16_000_000
        var warnings: [String] = []
        var remainingLayers = 130 // Up to 128 editable layers plus two backgrounds.

        init(_ data: Data) throws {
            guard data.count <= maxBytes else { throw Failure.size }
            guard data.count >= 168 else { throw Failure.format }
            bytes = Array(data)
            guard u32(0) == 0x1234A55A else { throw Failure.format }
        }

        // Every table, entry and variable-length payload is bounded before access.
        func block(_ start: Int, _ length: Int, end: Int? = nil) throws -> Range<Int> {
            guard start >= 0, length >= 0, start <= (end ?? bytes.count) - length else { throw Failure.corrupt }
            return start..<(start + length)
        }

        func u16(_ i: Int) -> Int { Int(bytes[i]) | (Int(bytes[i + 1]) << 8) }
        func u32(_ i: Int) -> Int { u16(i) | (u16(i + 2) << 16) }
        func i16(_ i: Int) -> Int { Int(Int16(bitPattern: UInt16(u16(i)))) }
        func i32(_ i: Int) -> Int { Int(Int32(bitPattern: UInt32(u32(i)))) }

        mutating func warn(_ text: String) {
            if !warnings.contains(text) { warnings.append(text) }
        }

        mutating func thumbnail() throws -> CGImage {
            let start = u32(0x20)
            guard start >= 168 else { throw Failure.corrupt }
            _ = try block(start, 12)
            let width = u16(start + 4), height = u16(start + 6)
            guard (width == 432 && height == 514) || (width == 259 && height == 308) else { throw Failure.screen }
            let range = try block(start, 12 + u32(start + 8))
            return try images(range, list: false)[0]
        }

        mutating func project() throws -> EasyImport.Result {
            _ = try thumbnail()
            let slots = Int(bytes[28]), hasAOD = bytes[30] & 4 != 0
            guard (1...32).contains(slots), !hasAOD || slots > 1 else { throw Failure.corrupt }
            let directory = 168 + 4 * (Int(bytes[24]) + Int(bytes[29]))
            let profile = bytes[30] & 0x60
            let slotSize = profile == 0x60 ? 176 : (profile == 0 ? 88 : 160)
            _ = try block(directory, slots * slotSize)
            if slots > (hasAOD ? 2 : 1) { warn("Seul le premier style du cadran a été importé.") }
            let text = try projectName()
            let title = text.components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            var main = try screen(directory)
            var background: CGImage?
            if let first = main.first, first.fullScreen {
                background = first.images[0]
                main.removeFirst()
            }
            guard !main.isEmpty || background != nil else { throw Failure.unsupported }
            var dim: [Layer]?
            if hasAOD {
                // Xiaomi and EasyFace both put the first style's AOD directly after it.
                var entries = try screen(directory + slotSize)
                if let first = entries.first, first.fullScreen, isBlack(first.images[0]) { entries.removeFirst() }
                if entries.isEmpty { warn("Aucun calque de veille compatible n’a été trouvé.") }
                else { dim = entries }
            }
            guard main.count + (dim?.count ?? 0) <= 128 else { throw Failure.size }
            return (title.isEmpty ? "Cadran Xiaomi" : title, background, main, dim, warnings)
        }

        func projectName() throws -> String {
            if u32(104) != 0xFFFFFFFF {
                return String(bytes: bytes[104..<168].prefix(while: { $0 != 0 }), encoding: .utf8) ?? ""
            }
            // A localized string contains a 64-bit language mask, one length
            // per language, then concatenated UTF-8 titles. Use the first title.
            let offset = u32(116)
            let table = try block(offset, u32(120))
            guard table.count >= 12 else { return "" }
            let count = u32(offset).nonzeroBitCount + u32(offset + 4).nonzeroBitCount
            let length = u32(offset + 8)
            guard count > 0, length <= 512 else { return "" }
            let title = try block(offset + 8 + count * 4, length, end: table.upperBound)
            return String(bytes: bytes[title], encoding: .utf8) ?? ""
        }

        mutating func screen(_ start: Int) throws -> [Layer] {
            var elements = [Range<Int>]()
            var resources = [Int: Range<Int>]()
            for section in 0..<10 {
                let header = start + 8 + section * 8
                let count = u32(header), table = u32(header + 4)
                guard count > 0 else { continue }
                guard count <= 2048 else { throw Failure.size }
                _ = try block(table, count * 16)
                for i in 0..<count {
                    let entry = table + 16 * i
                    let id = u32(entry)
                    guard id >> 24 == section else { throw Failure.corrupt }
                    let payload = try block(u32(entry + 8), u32(entry + 12))
                    if section == 0 { elements.append(payload) }
                    else { resources[id] = payload }
                }
            }
            // Group coordinates are relative. Xiaomi's horizontal date groups
            // instead lay out the year, month, day and separators in sequence.
            typealias HitArea = (shortcut: WatchShortcut, width: Int, height: Int)
            typealias Part = (id: Int, x: Int, y: Int, hit: HitArea?)
            var parts = [Part]()
            var visits = 0
            var hasActions = false
            var unknownAction = false
            func expand(_ id: Int, _ x: Int, _ y: Int, depth: Int) throws -> Int {
                visits += 1
                guard depth <= 8, visits <= 4096 else { throw Failure.size }
                guard let resource = resources[id] else { throw Failure.corrupt }
                let p = resource.lowerBound
                if id >> 24 == 9 {
                    guard resource.count >= 48 else { throw Failure.corrupt }
                    let count = u16(p + 40), mode = u16(p + 42)
                    _ = try block(p + 44, count * 8 + 4, end: resource.upperBound)
                    let isAction = mode & 0xFFF != 0
                    hasActions = hasActions || isAction
                    let sequential = mode & 0xF000 == 0x5000
                    var advance = 0
                    for i in 0..<count {
                        let at = p + 44 + 8 * i
                        let dx = sequential ? advance : u16(at)
                        advance += try expand(u32(at + 4), x + dx, y + u16(at + 2), depth: depth + 1)
                    }
                    let tail = p + 44 + count * 8
                    if isAction, mode & 3 == 3, let shortcut = WatchShortcut(rawValue: (mode & 0xFF0) >> 4) {
                        // Some stock groups store the pressed image before the hit dimensions.
                        let box = tail + (mode & 4 == 0 ? 0 : 4)
                        if box <= resource.upperBound - 4 {
                            // Stock group dimensions are height/width. Plain EasyFace actions use width/height.
                            let grouped = mode & 0xF000 != 0
                            let width = u16(box + (grouped ? 2 : 0)), height = u16(box + (grouped ? 0 : 2))
                            if width > 0, height > 0, x >= 0, y >= 0, x <= 432 - width, y <= 514 - height {
                                parts.append((id, x, y, (shortcut, width, height)))
                                return width
                            }
                        }
                    }
                    unknownAction = unknownAction || isAction
                    return u16(tail + 2)
                }
                parts.append((id, x, y, nil))
                if id >> 24 == 2, resource.count >= 12 { return u16(p + 4) }
                if id >> 24 == 4, resource.count >= 4, let r = resources[u32(p)], r.count >= 12 {
                    return u16(r.lowerBound + 4)
                }
                if id >> 24 == 7, resource.count >= 16, let r = resources[u32(p + 8)], r.count >= 12 {
                    let count = max(1, Int(bytes[p + 2]))
                    return count * u16(r.lowerBound + 4) + (count - 1) * Int(Int8(bitPattern: bytes[p + 13]))
                }
                return 0
            }
            for element in elements {
                guard element.count >= 8 else { throw Failure.corrupt }
                let offset = element.lowerBound
                _ = try expand(u32(offset), u16(offset + 4), u16(offset + 6), depth: 0)
            }
            if unknownAction { warn("Certains raccourcis tactiles du cadran ne sont pas pris en charge.") }
            var layers = [Layer]()
            for (id, left, y, hit) in parts {
                if let hit {
                    pixelBudget -= hit.width * hit.height
                    guard remainingLayers > 0, pixelBudget >= 0 else { throw Failure.size }
                    remainingLayers -= 1
                    let image = try transparent(width: hit.width, height: hit.height)
                    layers.append(Layer(field: .image, x: left, y: y, images: [image], shortcut: hit.shortcut))
                    continue
                }
                guard let payload = resources[id] else { throw Failure.corrupt }
                var x = left
                let field: Field
                var frames: [CGImage]
                var pivot: CGPoint?
                var needleSweep: NeedleSweep?
                var progress: WatchExport.Progress?
                var animation: WatchExport.Animation?
                var suffix: CGImage?
                var interval = 1000
                switch id >> 24 {
                case 2:
                    field = .image
                    frames = try images(payload, list: false)
                    // Some tap targets are pure transparency.
                    if hasActions && invisible(frames[0]) { continue }
                case 4:
                    let offset = payload.lowerBound
                    guard payload.count == 12, u16(offset + 10) == 0 else {
                        warn("Certaines variantes d’animation Xiaomi ne sont pas prises en charge.")
                        continue
                    }
                    let reference = u32(offset)
                    guard reference >> 24 == 3, let image = resources[reference] else { throw Failure.corrupt }
                    // Legacy EasyFace leaves the frame count at zero.
                    let count = u16(offset + 4)
                    let timing = WatchExport.Animation(frameDelayMS: u16(offset + 6), repeatCount: u16(offset + 8))
                    field = .image
                    frames = try images(image, list: true)
                    guard (count == 0 || count == frames.count), timing.valid(frameCount: frames.count) else {
                        warn("Une animation Xiaomi contient une cadence ou un nombre d’images non pris en charge.")
                        continue
                    }
                    animation = timing
                case 7:
                    guard payload.count >= 16 else { throw Failure.corrupt }
                    let widget = payload.lowerBound, source = u16(widget), flags = Int(bytes[widget + 3])
                    let kind = flags >> 4
                    guard let match = Field.allCases.first(where: { value in
                        guard value.source == source, value != .image else { return false }
                        switch kind {
                        case 1, 4, 5: return value.supportsProgress
                        case 2: return value.isImageList ||
                            (value.frames == 10 && value.columns == 1 && value != .heartZone)
                        case 3: return value.isHand
                        default: return false
                        }
                    }) else {
                        warn("Certains indicateurs dynamiques ne sont pas pris en charge.")
                        continue
                    }
                    field = match
                    let reference = u32(widget + 8)
                    let list = kind == 1 || kind == 2
                    guard reference >> 24 == (list ? 3 : 2),
                          let image = resources[reference] else { throw Failure.corrupt }
                    frames = try images(image, list: list)
                    if kind == 4 || kind == 5 {
                        guard payload.count >= 40 else { throw Failure.corrupt }
                        let backgroundID = u32(widget + 12)
                        let lower = i32(widget + 20), upper = i32(widget + 24)
                        let x0 = u16(widget + 28), y0 = u16(widget + 30), thickness = u16(widget + 38)
                        let geometry: WatchExport.Progress.Geometry = kind == 4
                            ? .circular(pivotX: x0, pivotY: y0, start: i16(widget + 32), travel: i16(widget + 34),
                                        radius: u16(widget + 36), thickness: thickness)
                            : .linear(startX: x0, startY: y0, endX: u16(widget + 32), endY: u16(widget + 34), thickness: thickness)
                        let shape = WatchExport.Progress(min: lower / 256, max: upper / 256, geometry: geometry,
                                                         capStyle: bytes[widget + 16])
                        guard flags & 0x0F == 0, u32(widget + 4) == 0, u32(widget + 16) <= 1,
                              backgroundID >> 24 == 2, let background = resources[backgroundID],
                              lower.isMultiple(of: 256), upper.isMultiple(of: 256),
                              shape.valid(width: frames[0].width, height: frames[0].height) else {
                            warn("Certaines jauges utilisent une configuration non prise en charge.")
                            continue
                        }
                        let inactive = try images(background, list: false)[0]
                        guard inactive.width == frames[0].width, inactive.height == frames[0].height else {
                            warn("Certaines jauges utilisent des images de tailles différentes.")
                            continue
                        }
                        progress = shape
                        frames.insert(inactive, at: 0)
                    } else if kind == 3 {
                        guard payload.count >= 24 else { throw Failure.corrupt }
                        let px = u16(widget + 20), py = u16(widget + 22)
                        guard px < frames[0].width, py < frames[0].height else { throw Failure.corrupt }
                        pivot = CGPoint(x: px, y: py)
                        if field.isGaugeHand {
                            guard payload.count >= 28 else { throw Failure.corrupt }
                            let start = i16(widget + 24)
                            let sweep = NeedleSweep(start: start, travel: u16(widget + 26))
                            guard bytes[widget + 17] == 100, sweep.valid else {
                                warn("Certaines aiguilles d’indicateur utilisent une échelle non prise en charge.")
                                continue
                            }
                            needleSweep = sweep
                        }
                        if field == .secondHand && u16(widget + 6) > 0 {
                            interval = min(1000, max(30, u16(widget + 6)))
                        }
                    } else if kind == 2 {
                        if u16(widget + 12) & 0x200 != 0 {
                            _ = try block(widget + 16, frames.count * 4, end: payload.upperBound)
                            var keyed = [Int: CGImage]()
                            for (i, frame) in frames.enumerated() { keyed[u32(widget + 16 + 4 * i)] = frame }
                            frames = field.imageIndices.compactMap { keyed[$0] }
                        }
                        // Some dials store just 0…2 for the tens of hours and
                        // 0…5 for minutes. The numeric widget expects ten slots.
                        if (field == .hourHigh && frames.count == 3) ||
                            (field == .minuteHigh && frames.count == 6) {
                            frames += Array(repeating: frames[0], count: 10 - frames.count)
                        }
                    } else {
                        if frames.count > field.frames { frames = Array(frames.prefix(field.frames)) }
                        if payload.count >= 20, u32(widget + 16) >> 24 == 2,
                           let icon = resources[u32(widget + 16)] {
                            suffix = try images(icon, list: false)[0]
                            warn("Les unités attachées aux nombres sont devenues des images indépendantes.")
                        }
                        let width = frames[0].width * field.columns(forFrameCount: frames.count) + (suffix?.width ?? 0)
                        switch flags & 3 {
                        case 0: x -= width
                        case 2: x -= width / 2
                        default: break
                        }
                        if bytes[widget + 13] != 0 || (flags & 7) != (field.centered ? 2 : 5) ||
                            Int(bytes[widget + 2]) != field.columns(forFrameCount: frames.count) {
                            warn("L’alignement, l’espacement ou les zéros de certains nombres ont été adaptés.")
                        }
                    }
                default:
                    warn("Les scripts, raccourcis et composants spéciaux ne sont pas importés.")
                    continue
                }
                let columns = progress == nil ? field.columns(forFrameCount: frames.count) : 1
                guard let first = frames.first, progress != nil || animation != nil || field.accepts(frameCount: frames.count),
                      x >= 0, x <= 432 - first.width * columns,
                      y <= 514 - first.height else {
                    warn("Certains éléments hors écran ou incomplets ont été ignorés.")
                    continue
                }
                guard remainingLayers > 0 else { throw Failure.size }
                remainingLayers -= 1
                layers.append(Layer(field: field, x: x, y: y, images: frames, pivot: pivot,
                                    intervalMS: interval, needleSweep: needleSweep, progress: progress, animation: animation))
                if let suffix {
                    let unitX = x + first.width * field.columns(forFrameCount: frames.count)
                    guard unitX <= 432 - suffix.width, y <= 514 - suffix.height else {
                        warn("Une unité hors écran a été ignorée.")
                        continue
                    }
                    guard remainingLayers > 0 else { throw Failure.size }
                    remainingLayers -= 1
                    layers.append(Layer(field: .image, x: unitX, y: y, images: [suffix]))
                }
            }
            return layers
        }

        func transparent(width: Int, height: Int) throws -> CGImage {
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.image }
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            guard let image = context.makeImage() else { throw Failure.image }
            return image
        }

        mutating func images(_ range: Range<Int>, list: Bool) throws -> [CGImage] {
            guard range.count >= 12 else { throw Failure.corrupt }
            let start = range.lowerBound
            let format = Int(bytes[start]), compression = Int(bytes[start + (list ? 2 : 1)])
            let count = list ? Int(bytes[start + 1]) : 1
            let w = u16(start + 4), h = u16(start + 6)
            guard (1...432).contains(w), (1...514).contains(h), count > 0 else { throw Failure.screen }
            pixelBudget -= w * h * count
            guard pixelBudget >= 0 else { throw Failure.size }
            let payload = start + 12 + (list ? 4 * count : 0)
            let data = try block(payload, u32(start + 8), end: range.upperBound)
            var cursor = payload
            var result = [CGImage]()
            for i in 0..<count {
                let length = list ? u32(start + 12 + 4 * i) : data.count
                let frame = try block(cursor, length, end: data.upperBound)
                result.append(try decode(frame, width: w, height: h, format: format, compression: compression))
                cursor = frame.upperBound
            }
            guard cursor == data.upperBound else { throw Failure.corrupt }
            return result
        }

        func decode(_ frame: Range<Int>, width: Int, height: Int, format: Int, compression: Int) throws -> CGImage {
            let pixels = width * height
            let stride: Int
            switch format {
            case 0: stride = 4
            case 1, 3, 4, 7: stride = 2
            case 6: stride = 3
            case 16: stride = 1
            default: throw Failure.image
            }
            let expected = pixels * stride + (format == 16 ? 1024 : 0)
            let raw = try unpack(frame, compression: compression, expected: expected)
            let colors: [UInt8]
            if format == 0 { colors = raw }
            else {
                var out = [UInt8]()
                out.reserveCapacity(pixels * 4)
                for i in 0..<pixels {
                    if format == 16 {
                        let p = Int(raw[1024 + i]) * 4
                        out.append(contentsOf: raw[p..<(p + 4)])
                    } else {
                        let p = stride * i
                        let word = Int(raw[p]) | (Int(raw[p + 1]) << 8)
                        let rgb = format == 7 ? Int(UInt16(word).byteSwapped) : word
                        out.append(UInt8((rgb & 31) * 255 / 31))
                        out.append(UInt8(((rgb >> 5) & 63) * 255 / 63))
                        out.append(UInt8((rgb >> 11) * 255 / 31))
                        out.append(format == 6 ? raw[p + 2] : 255)
                    }
                }
                colors = out
            }
            let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.first.rawValue
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let provider = CGDataProvider(data: Data(colors) as CFData),
                  let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                      bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: flags),
                                      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            else { throw Failure.image }
            return image
        }

        func unpack(_ frame: Range<Int>, compression: Int, expected: Int) throws -> [UInt8] {
            if compression == 0 {
                guard frame.count == expected else { throw Failure.corrupt }
                return Array(bytes[frame])
            }
            let start = frame.lowerBound
            guard [4, 8].contains(compression), frame.count >= 8, u32(start) == 0x5AA521E0 else { throw Failure.image }
            let descriptor = u32(start + 4), unit = max(1, descriptor & 15)
            guard descriptor >> 4 == expected, unit <= 4 else { throw Failure.corrupt }
            var result = [UInt8]()
            result.reserveCapacity(expected)
            var cursor = start + 8
            while cursor < frame.upperBound {
                let tag = Int(bytes[cursor])
                cursor += 1
                let count = (tag & 127) + (compression == 8 ? 1 : 0)
                guard count > 0, result.count + count * unit <= expected else { throw Failure.corrupt }
                let literal = (tag & 128 != 0) == (compression == 4)
                let run = try block(cursor, literal ? count * unit : unit, end: frame.upperBound)
                for _ in 0..<(literal ? 1 : count) { result.append(contentsOf: bytes[run]) }
                cursor = run.upperBound
            }
            guard result.count == expected else { throw Failure.corrupt }
            return result
        }

        func isBlack(_ image: CGImage) -> Bool {
            guard let data = image.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return false }
            for i in stride(from: 0, to: CFDataGetLength(data), by: 4) {
                if ptr[i] != 0 || ptr[i + 1] != 0 || ptr[i + 2] != 0 { return false }
            }
            return true
        }

        func invisible(_ image: CGImage) -> Bool {
            guard let data = image.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return false }
            return stride(from: 3, to: CFDataGetLength(data), by: 4).allSatisfy { ptr[$0] == 0 }
        }
    }
}

private extension WatchExport.Layer {
    var fullScreen: Bool {
        field == .image && shortcut == nil && animation == nil && x == 0 && y == 0 && images[0].width == 432 && images[0].height == 514
    }
}
