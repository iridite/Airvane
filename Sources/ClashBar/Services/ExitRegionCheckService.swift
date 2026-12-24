import Foundation

enum ExitRegionStatus: Equatable, Sendable {
    case supported(String)
    case restricted(String?)
    case unknown
}

struct ExitRegionCheckReport: Equatable, Sendable {
    let ip: String?
    let country: String?
    let city: String?
    let org: String?
    let isHosting: Bool?
    let gemini: ExitRegionStatus
    let chatgpt: ExitRegionStatus
    let checkedAt: Date

    var hasRegionRestriction: Bool {
        if case .restricted = self.gemini { return true }
        if case .restricted = self.chatgpt { return true }
        return false
    }

    var primaryLine: String {
        var parts: [String] = []
        if let ip = self.ip, !ip.isEmpty { parts.append(ip) }
        let loc = [self.country, self.city].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        if !loc.isEmpty { parts.append(loc) }
        if let isHosting = self.isHosting {
            parts.append(isHosting ? "DC" : "Clean")
        }
        if let org = self.org, !org.isEmpty {
            parts.append(String(org.prefix(32)))
        }
        return parts.isEmpty ? "--" : parts.joined(separator: " · ")
    }

    var aiStatusLine: String {
        let gText: String = switch self.gemini {
        case let .supported(code): "Gemini: \(code) ✓"
        case let .restricted(code): "Gemini: \(code ?? "BLOCK") ✗"
        case .unknown: "Gemini: ?"
        }
        let cText: String = switch self.chatgpt {
        case let .supported(code): "ChatGPT: \(code) ✓"
        case let .restricted(code): "ChatGPT: \(code ?? "BLOCK") ✗"
        case .unknown: "ChatGPT: ?"
        }
        return "\(gText)  |  \(cText)"
    }
}

enum ExitRegionCheckService {
    private static let blockedTwoLetter: Set<String> = ["CN", "HK", "MO", "RU", "BY", "IR", "KP", "SY", "CU"]
    private static let blockedThreeLetter: Set<String> = [
        "CHN", "HKG", "MAC", "RUS", "BLR", "IRN", "PRK", "SYR", "CUB",
    ]

    static func run(proxyHost: String = "127.0.0.1", proxyPort: Int) async -> ExitRegionCheckReport {
        let session = Self.makeProxiedSession(host: proxyHost, port: proxyPort)
        defer { session.invalidateAndCancel() }

        async let ipTask = Self.fetchExitIP(session: session)
        async let geminiTask = Self.probeGeminiRegion(session: session)
        async let chatgptTask = Self.probeChatGPTRegion(session: session)

        let ipInfo = await ipTask
        let gemini = await geminiTask
        let chatgpt = await chatgptTask

        return ExitRegionCheckReport(
            ip: ipInfo.ip,
            country: ipInfo.country,
            city: ipInfo.city,
            org: ipInfo.org,
            isHosting: ipInfo.isHosting,
            gemini: gemini,
            chatgpt: chatgpt,
            checkedAt: Date())
    }

    private static func makeProxiedSession(host: String, port: Int) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 7
        config.timeoutIntervalForResource = 10
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: true,
            kCFNetworkProxiesHTTPProxy as String: host,
            kCFNetworkProxiesHTTPPort as String: port,
            kCFNetworkProxiesHTTPSEnable as String: true,
            kCFNetworkProxiesHTTPSProxy as String: host,
            kCFNetworkProxiesHTTPSPort as String: port,
        ]
        return URLSession(configuration: config)
    }

    private struct IPPayload: Sendable {
        let ip: String?
        let country: String?
        let city: String?
        let org: String?
        let isHosting: Bool?
    }

    private static func fetchExitIP(session: URLSession) async -> IPPayload {
        if let url = URL(string: "http://ip-api.com/json/?fields=status,countryCode,city,org,as,hosting,query"),
           let (data, response) = try? await session.data(from: url),
           (response as? HTTPURLResponse)?.statusCode == 200,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           (obj["status"] as? String) == "success"
        {
            return IPPayload(
                ip: obj["query"] as? String,
                country: obj["countryCode"] as? String,
                city: obj["city"] as? String,
                org: (obj["as"] as? String) ?? (obj["org"] as? String),
                isHosting: obj["hosting"] as? Bool)
        }

        if let url = URL(string: "https://ipinfo.io/json"),
           let (data, response) = try? await session.data(from: url),
           (response as? HTTPURLResponse)?.statusCode == 200,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            return IPPayload(
                ip: obj["ip"] as? String,
                country: obj["country"] as? String,
                city: obj["city"] as? String,
                org: obj["org"] as? String,
                isHosting: nil)
        }

        return IPPayload(ip: nil, country: nil, city: nil, org: nil, isHosting: nil)
    }

    private static func probeGeminiRegion(session: URLSession) async -> ExitRegionStatus {
        guard let url = URL(string: "https://gemini.google.com/app") else { return .unknown }
        var req = URLRequest(url: url)
        req.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200 || http.statusCode == 403,
              let html = String(data: data, encoding: .utf8)
        else { return .unknown }

        let unescaped = html.replacingOccurrences(of: #"\""#, with: "\"")
        let regionPattern = #/,\s*2\s*,\s*1\s*,\s*200\s*,\s*"([A-Z]{3})"/#
        let regions = Set(unescaped.matches(of: regionPattern).map { String($0.output.1) })
        let region = regions.count == 1 ? regions.first : nil

        let denial = #"(?i)Gemini\s*(?:(?:currently\s+)?is(?:n't| (?:currently )?not)\s+(?:(?:currently|yet)\s+)?(?:supported|available)\s+in\s+your\s+(?:country|region|location))"#
        if unescaped.range(of: denial, options: .regularExpression) != nil {
            return .restricted(region)
        }
        if let region, Self.blockedThreeLetter.contains(region) {
            return .restricted(region)
        }
        if let region, !["ZZZ", "XXX", "UNK"].contains(region), http.statusCode == 200 {
            let negativeFlag = #"(?:\b45631641\s*,\s*null\s*,\s*false\b|"45631641"\s*:\s*false\b)"#
            if unescaped.range(of: negativeFlag, options: .regularExpression) != nil {
                return .restricted(region)
            }
            return .supported(region)
        }
        return .unknown
    }

    private static func probeChatGPTRegion(session: URLSession) async -> ExitRegionStatus {
        guard let url = URL(string: "https://chatgpt.com/cdn-cgi/trace") else { return .unknown }
        guard let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let text = String(data: data, encoding: .utf8)
        else { return .unknown }

        var loc: String?
        var colo: String?
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("loc=") {
                loc = String(line.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            } else if line.hasPrefix("colo=") {
                colo = String(line.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            }
        }
        guard let loc, loc.count == 2, loc != "XX" else { return .unknown }
        if Self.blockedTwoLetter.contains(loc) {
            return .restricted(loc)
        }
        return .supported(colo.map { "\(loc)/\($0)" } ?? loc)
    }
}
