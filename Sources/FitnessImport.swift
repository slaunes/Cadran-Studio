import Foundation
import SQLite3

struct FitnessImport {
    let name: String
    let address: String
    let key: String
    let current: Bool

    enum Issue: LocalizedError {
        case noFolder, badData, noWatch, noKey
        var errorDescription: String? {
            switch self {
            case .noFolder: "Choisis le dossier de ton compte Mi Fitness qui contient VirtualDevice_registerList."
            case .badData: "Registre Mi Fitness illisible. Copie le dossier complet, y compris les fichiers SQLite et WAL."
            case .noWatch: "Aucune Redmi Watch 6 dans ce registre. Choisis le dossier numéroté du compte Mi Fitness de l’iPhone."
            case .noKey: "La fiche de cette montre ne contient pas de clé Xiaomi utilisable."
            }
        }
    }

    static func canonical(_ address: String) -> String {
        address.uppercased().replacingOccurrences(of:"-",with:":")
    }
    static func read(_ folder: URL) throws -> [Self] {
        let root = folder.lastPathComponent == "VirtualDevice_registerList" ? folder.deletingLastPathComponent() : folder
        let archives = try objects(root, directory:"VirtualDevice_registerList", prefix:"registerList")
        let currentIDs = (try? objects(root, directory:"VirtualDevice_currentConnectDeviceDid", prefix:"currentConnectDeviceDid"))?
            .flatMap { $0.compactMap { $0 as? String } } ?? []
        var matches: [Self] = []
        var found = false
        for objects in archives {
            func string(_ ref: Any?) -> String? {
                if let s = ref as? String { return s }
                guard let uid = (ref as? [String:Any])?["CSArchiveUID"] as? Int, uid > 0,
                      objects.indices.contains(uid) else { return nil }
                return objects[uid] as? String
            }
            for case let record as [String:Any] in objects {
                guard let name = string(record["name"]), name.range(of:#"(?i)\bredmi\s+watch\s+6\b(?!\s+(?:active|lite)\b)"#,options:.regularExpression) != nil,
                      let raw = string(record["mac"]) else { continue }
                let address = canonical(raw)
                guard address.range(of:#"^([0-9A-F]{2}:){5}[0-9A-F]{2}$"#,options:.regularExpression) != nil else { continue }
                found = true
                guard let key = string(record["encryptKey"]), key.utf8.count == 32, key.allSatisfy(\.isHexDigit) else { continue }
                let current = string(record["did"]).map(currentIDs.contains) ?? false
                matches.append(Self(name:name,address:address,key:key,current:current))
            }
        }
        if matches.isEmpty { throw found ? Issue.noKey : Issue.noWatch }
        let active = matches.filter(\.current)
        return active.isEmpty ? matches : active
    }

    // Only the two device registries are read. Work on a private snapshot so SQLite
    // can replay its WAL without opening the user's original files for writing.
    private static func objects(_ root: URL, directory: String, prefix: String) throws -> [[Any]] {
        let fm = FileManager.default
        let source = root.appendingPathComponent(directory,isDirectory:true)
        guard fm.fileExists(atPath:source.path), try source.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true
        else { throw Issue.noFolder }
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at: temp, withIntermediateDirectories:false, attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:temp) }
        for file in ["manifest.sqlite","manifest.sqlite-wal"] {
            let item = source.appendingPathComponent(file)
            if file.hasSuffix("-wal") && !fm.fileExists(atPath:item.path) { continue }
            let attributes = try item.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
            guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                  let length = attributes.fileSize, length <= 32_000_000 else { throw Issue.badData }
            try fm.copyItem(at:item,to:temp.appendingPathComponent(file))
        }
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(temp.appendingPathComponent("manifest.sqlite").path,&database,SQLITE_OPEN_READONLY,nil) == SQLITE_OK else { throw Issue.badData }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let sql = "SELECT key, inline_data FROM manifest WHERE length(inline_data) BETWEEN 1 AND 2097152 ORDER BY modification_time DESC LIMIT 32"
        guard sqlite3_prepare_v2(database,sql,-1,&statement,nil) == SQLITE_OK else { throw Issue.badData }
        var result: [[Any]] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW else { throw Issue.badData }
            guard let label = sqlite3_column_text(statement,0), String(cString:label).hasPrefix(prefix),
                  let ptr = sqlite3_column_blob(statement,1) else { continue }
            let data = Data(bytes:ptr,count:Int(sqlite3_column_bytes(statement,1)))
            // Resolve archive UIDs through the documented XML property-list representation.
            // No archived object is instantiated.
            let archive = try PropertyListSerialization.propertyList(from:data,options:[],format:nil)
            let xml = try PropertyListSerialization.data(fromPropertyList:archive,format:.xml,options:0)
            let plainXML = String(decoding: xml, as: UTF8.self)
                .replacingOccurrences(of: "<key>CF$UID</key>", with: "<key>CSArchiveUID</key>")
            guard let dictionary = try PropertyListSerialization.propertyList(from:Data(plainXML.utf8),options:[],format:nil) as? [String:Any],
                  let objects = dictionary["$objects"] as? [Any] else { throw Issue.badData }
            result.append(objects)
        }
        return result
    }
}
