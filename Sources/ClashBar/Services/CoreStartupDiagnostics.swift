import Foundation

struct CorePortConflict: Sendable {
    let port: Int
    let pid: Int32
    let processName: String
}

enum CoreStartupDiagnostics {
    private static let declaredPortKeys: Set<String> = [
        "mixed-port",
        "port",
        "socks-port",
        "redir-port",
        "tproxy-port",
    ]

    /// Runs synchronously via `lsof`; always invoke off the main actor.
    static func portConflicts(configPath: String) -> [CorePortConflict] {
        let ports = self.declaredPorts(configPath: configPath)
        guard !ports.isEmpty else { return [] }
        return ports.compactMap { port in
            guard let holder = self.listeningProcess(port: port) else { return nil }
            return CorePortConflict(port: port, pid: holder.pid, processName: holder.name)
        }
    }

    private static func declaredPorts(configPath: String) -> [Int] {
        guard let data = FileManager.default.contents(atPath: configPath),
              let text = String(data: data, encoding: .utf8)
        else {
            return []
        }

        var ports: Set<Int> = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let first = rawLine.first, !first.isWhitespace, first != "#" else { continue }
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let colonIndex = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
            guard self.declaredPortKeys.contains(key) else { continue }
            let rawValue = trimmed[trimmed.index(after: colonIndex)...]
            let valueWithoutComment = rawValue.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
                .first.map(String.init) ?? ""
            let cleaned = valueWithoutComment
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if let port = Int(cleaned), (1...65535).contains(port) {
                ports.insert(port)
            }
        }
        return ports.sorted()
    }

    private static func listeningProcess(port: Int) -> (pid: Int32, name: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-F", "pc"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }

        var pid: Int32?
        var name = ""
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            if line.hasPrefix("p") {
                pid = Int32(line.dropFirst())
            } else if line.hasPrefix("c") {
                name = String(line.dropFirst())
            }
        }
        guard let pid else { return nil }
        return (pid, name.isEmpty ? "unknown" : name)
    }
}
