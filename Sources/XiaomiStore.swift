import Foundation
import CryptoKit
import ImageIO

struct XiaomiFace: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let icon: URL
    let size: Int
    fileprivate let binary: URL
    fileprivate let checksum: String

    // Signed URLs change even for the same face when recommendations are refreshed.
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

enum XiaomiStore {
    private static let endpoint = "https://watch-appstore.iot.mi.com/api/watchface/prize/detail"
    private static let model = "miwear.watch.p65gl"
    private static let maxBinarySize = 32 * 1024 * 1024
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config, delegate: DirectOnly(), delegateQueue: nil)
    }()

    private final class DirectOnly: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
        static let unavailable = Failure("Le catalogue Xiaomi est indisponible. Réessaie dans un instant.")
        static let missing = Failure("Aucun cadran public pour cet identifiant sur la Redmi Watch 6.")
        static let invalid = Failure("Le fichier reçu de Xiaomi est incomplet ou incompatible avec la Redmi Watch 6.")
    }

    /// The public service provides a detail and a rotating set of recommendations, not a bulk listing.
    static func browse(id: String? = nil) async throws -> [XiaomiFace] {
        if let id {
            let normalized = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard validID(normalized) else { throw Failure("Indique l’identifiant numérique du cadran Xiaomi.") }
            return try await detail(normalized)
        }
        let seeds = ["120917368970", "120917368963", "120917368981"]
        let batches = await withTaskGroup(of: (Int, [XiaomiFace]).self) { group in
            for (index, seed) in seeds.enumerated() {
                group.addTask { (index, (try? await detail(seed)) ?? []) }
            }
            var ordered = Array(repeating: [XiaomiFace](), count: seeds.count)
            for await (index, faces) in group { ordered[index] = faces }
            return ordered
        }
        try Task.checkCancellation()
        var seen = Set<String>()
        let ordered = batches.compactMap(\.first) + batches.flatMap { $0.dropFirst() }
        let result = ordered.filter { seen.insert($0.id).inserted }
        guard !result.isEmpty else { throw Failure.unavailable }
        return result
    }

    static func preview(_ face: XiaomiFace) async throws -> Data {
        let image = try await request(face.icon, limit: 3 * 1024 * 1024)
        guard let source = CGImageSourceCreateWithData(image as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              (1...2048).contains(width), (1...2048).contains(height)
        else { throw Failure.invalid }
        return image
    }

    static func download(_ face: XiaomiFace) async throws -> Data {
        let data = try await request(face.binary, limit: face.size)
        guard data.count == face.size, data.count >= 256, data.starts(with: [0x5a, 0xa5, 0x34, 0x12]),
              String(decoding: data[0x28..<0x68].prefix { $0 != 0 }, as: UTF8.self) == face.id
        else { throw Failure.invalid }
        // Xiaomi publishes an MD5 checksum of the exact .bin, distinct from the .mwz checksum.
        let digest = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == face.checksum else { throw Failure.invalid }
        let offset = data[0x20..<0x24].reversed().reduce(0) { ($0 << 8) | Int($1) }
        guard offset >= 256, offset <= data.count - 12 else { throw Failure.invalid }
        let width = Int(data[offset + 4]) | Int(data[offset + 5]) << 8
        let height = Int(data[offset + 6]) | Int(data[offset + 7]) << 8
        guard (width == 432 && height == 514) || (width == 259 && height == 308) else { throw Failure.invalid }
        return data
    }

    private static func validID(_ value: String) -> Bool {
        (1...20).contains(value.utf8.count) && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func asset(_ value: Any?, extensions: Set<String>) -> URL? {
        guard let text = value as? String, let url = URL(string: text),
              url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              url.host == "region-cdn-fds.xiaomiwear.com" || url.host == "cdn-fds.xiaomiwear.com",
              url.standardized.path.hasPrefix("/hlth-operate/watch_face/"),
              extensions.contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }

    private static func parse(_ row: [String: Any]) -> XiaomiFace? {
        // Only accept the public download the server supplies anonymously. Fail closed on paid flags.
        for key in ["price", "price_amount", "pay_type", "is_paid", "is_pay", "need_pay", "is_vip", "vip_only"] {
            if let value = row[key], !["0", "0.0", "false", "free"].contains(String(describing: value).lowercased()) {
                return nil
            }
        }
        guard let id = row["id"] as? String, validID(id),
              let name = row["display_name"] as? String, !name.isEmpty, name.count <= 160,
              let size = row["file_size"] as? Int, (256...maxBinarySize).contains(size),
              let checksum = row["file_hash"] as? String, checksum.utf8.count == 32,
              checksum.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let icon = asset(row["icon"], extensions: ["png", "jpg", "jpeg", "webp"]),
              let binary = asset(row["config_file"], extensions: ["bin"]) else { return nil }
        return XiaomiFace(id: id, name: name, icon: icon, size: size, binary: binary, checksum: checksum.lowercased())
    }

    private static func detail(_ id: String) async throws -> [XiaomiFace] {
        guard let url = URL(string: "\(endpoint)?model=\(model)&id=\(id)") else { throw Failure.missing }
        let data = try await request(url, limit: 1024 * 1024)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["code"] as? Int == 200, let row = root["data"] as? [String: Any]
        else { throw Failure.unavailable }
        guard let primary = parse(row), primary.id == id else { throw Failure.missing }
        let related = row["recommend_list"] as? [[String: Any]] ?? []
        var seen: Set<String> = [id]
        return [primary] + related.prefix(24).compactMap(parse).filter { seen.insert($0.id).inserted }
    }

    private static func request(_ url: URL, limit: Int) async throws -> Data {
        do {
            let (bytes, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  response.expectedContentLength <= limit else {
                bytes.task.cancel()
                throw Failure.unavailable
            }
            var data = Data()
            if response.expectedContentLength > 0 { data.reserveCapacity(Int(response.expectedContentLength)) }
            for try await byte in bytes {
                guard data.count < limit else {
                    bytes.task.cancel()
                    throw Failure.invalid
                }
                data.append(byte)
            }
            try Task.checkCancellation()
            return data
        } catch let error as Failure {
            throw error
        } catch {
            try Task.checkCancellation()
            throw Failure.unavailable
        }
    }
}
