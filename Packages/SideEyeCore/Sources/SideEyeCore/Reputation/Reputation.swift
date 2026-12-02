import Foundation

// Optional link reputation checks. Threat feeds (URLhaus, OpenPhish) are downloaded and matched
// on the Mac, so no email data leaves it. Google Safe Browsing, if enabled, receives link URLs only.
// A match is a hard hit: the email is Totally sus no matter what else is found.

public protocol ReputationProvider: Sendable {
    var name: String { get }
    func check(_ message: EmailMessage) async throws -> [Finding]
}

enum URLNormalizer {
    /// Lowercases scheme and host, drops the fragment and a trailing slash, so feed entries and links compare equal.
    static func normalize(_ url: URL) -> String? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host, !host.isEmpty else { return nil }
        components.scheme = components.scheme?.lowercased()
        components.host = host.lowercased()
        components.fragment = nil
        if components.port == 80 && components.scheme == "http" { components.port = nil }
        if components.port == 443 && components.scheme == "https" { components.port = nil }
        var string = components.string ?? url.absoluteString
        if string.hasSuffix("/") { string.removeLast() }
        return string
    }
}

// MARK: - Local threat feeds

/// Matches links against threat feeds stored on disk (URLhaus, OpenPhish).
/// Matching is entirely local: no email data leaves the Mac.
public struct LocalFeedProvider: ReputationProvider {
    public var name: String { "Threat feeds" }
    let badURLs: Set<String>
    /// Hosts listed with no path, meaning the whole host is malicious.
    let badHosts: Set<String>

    public init(feedContents: [String]) {
        var urls = Set<String>()
        var hosts = Set<String>()
        for content in feedContents {
            for line in content.split(whereSeparator: \.isNewline) {
                let entry = line.trimmingCharacters(in: .whitespaces)
                guard !entry.isEmpty, !entry.hasPrefix("#"), let url = URL(string: entry),
                      let normalized = URLNormalizer.normalize(url), let host = url.host?.lowercased() else { continue }
                urls.insert(normalized)
                if url.path.isEmpty || url.path == "/", url.query == nil {
                    hosts.insert(host)
                }
            }
        }
        badURLs = urls
        badHosts = hosts
    }

    public init(feedFiles: [URL]) throws {
        try self.init(feedContents: feedFiles.map { try String(contentsOf: $0, encoding: .utf8) })
    }

    public var entryCount: Int { badURLs.count }

    public func check(_ message: EmailMessage) async throws -> [Finding] {
        for link in message.links {
            guard let normalized = URLNormalizer.normalize(link.url) else { continue }
            let host = link.url.host?.lowercased() ?? ""
            if badURLs.contains(normalized) || badHosts.contains(host) {
                return [Finding(id: "reputation.feed_match", source: .reputation, severity: .critical,
                                title: "Known malicious link",
                                detail: "\(host) is on a public list of active phishing or malware sites.",
                                isHardHit: true)]
            }
        }
        return []
    }
}

/// Downloads threat feeds to a local folder. Run on launch and every few hours.
public enum FeedUpdater {
    /// Check each feed's terms of use before shipping; both are free for non-commercial use as of writing.
    public static let defaultFeeds: [String: URL] = [
        "urlhaus.txt": URL(string: "https://urlhaus.abuse.ch/downloads/text_online/")!,
        "openphish.txt": URL(string: "https://openphish.com/feed.txt")!,
    ]

    public static func update(into directory: URL, feeds: [String: URL] = defaultFeeds, session: URLSession = .shared) async -> [String: Result<Int, any Error>] {
        var results: [String: Result<Int, any Error>] = [:]
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (filename, url) in feeds {
            do {
                let (data, response) = try await session.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LLMError.http(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: "") }
                try data.write(to: directory.appending(path: filename), options: .atomic)
                results[filename] = .success(data.count)
            } catch {
                results[filename] = .failure(error)
            }
        }
        return results
    }
}

// MARK: - Google Safe Browsing (v4 Lookup API)

/// Checks link URLs with Google Safe Browsing.
///
/// Privacy note: the v4 Lookup API sends full URLs to Google. The roadmap moves this to the
/// hash-prefix Update API so only URL hash prefixes leave the Mac. Users opt in with their own key.
public struct SafeBrowsingProvider: ReputationProvider {
    public var name: String { "Google Safe Browsing" }
    public var apiKey: String
    var session: URLSession

    public init(apiKey: String, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
    }

    private struct RequestBody: Encodable {
        struct Client: Encodable { var clientId: String; var clientVersion: String }
        struct Entry: Encodable { var url: String }
        struct ThreatInfo: Encodable {
            var threatTypes: [String]
            var platformTypes: [String]
            var threatEntryTypes: [String]
            var threatEntries: [Entry]
        }
        var client: Client
        var threatInfo: ThreatInfo
    }

    private struct ResponseBody: Decodable {
        struct Match: Decodable {
            struct Threat: Decodable { var url: String }
            var threatType: String
            var threat: Threat
        }
        var matches: [Match]?
    }

    public func check(_ message: EmailMessage) async throws -> [Finding] {
        let urls = Array(Set(message.links.compactMap { link -> String? in
            guard let scheme = link.url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
            return link.url.absoluteString
        })).prefix(500)
        guard !urls.isEmpty else { return [] }

        var components = URLComponents(string: "https://safebrowsing.googleapis.com/v4/threatMatches:find")!
        components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let endpoint = components.url else { throw LLMError.badURL }

        let body = RequestBody(
            client: .init(clientId: "sideeye", clientVersion: "0.1.0"),
            threatInfo: .init(
                threatTypes: ["MALWARE", "SOCIAL_ENGINEERING", "UNWANTED_SOFTWARE", "POTENTIALLY_HARMFUL_APPLICATION"],
                platformTypes: ["ANY_PLATFORM"],
                threatEntryTypes: ["URL"],
                threatEntries: urls.map { .init(url: $0) }))

        let data = try await HTTP.postJSON(endpoint, headers: [:], body: body, session: session, timeout: 15)
        let matches = try JSONDecoder().decode(ResponseBody.self, from: data).matches ?? []
        guard let first = matches.first else { return [] }
        let host = URL(string: first.threat.url)?.host ?? first.threat.url
        let kind = first.threatType == "SOCIAL_ENGINEERING" ? "phishing" : "malware"
        return [Finding(id: "reputation.safe_browsing", source: .reputation, severity: .critical,
                        title: "Google flags a link as \(kind)",
                        detail: "Safe Browsing lists \(host) as dangerous.",
                        isHardHit: true)]
    }
}
