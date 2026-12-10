import Foundation

enum XiaomiPackage {
    /// Only read the runtime resource at the archive root. No filenames or
    /// scripts from the package are ever written to disk or executed.
    static func resource(at url: URL) throws -> Data {
        let limit = 72 * 1024 * 1024
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard url.isFileURL, info.isRegularFile == true, info.isSymbolicLink == false,
              let size = info.fileSize, size > 0, size <= limit else { throw Issue.invalid }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, "resource.bin"]
        process.environment = ["LANG": "C"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let handle = pipe.fileHandleForReading
        defer {
            try? handle.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        var result = Data()
        while let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty {
            guard result.count + chunk.count <= limit else { throw Issue.invalid }
            result.append(chunk)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0, result.starts(with: [0x5a,0xa5,0x34,0x12]) else { throw Issue.invalid }
        return result
    }

    private enum Issue: LocalizedError {
        case invalid
        var errorDescription: String? {
            "Le paquet Xiaomi doit contenir un fichier resource.bin valide à la racine."
        }
    }
}
