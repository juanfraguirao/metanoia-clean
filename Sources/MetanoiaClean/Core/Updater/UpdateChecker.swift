import Foundation

struct UpdateRelease: Equatable {
    let version: String            // tag without the leading "v"
    let name: String
    let notes: String              // markdown, without the `minimum-version:` line
    let pageURL: URL?
    let publishedAt: Date?
    let dmgURL: URL?
    let dmgSize: Int64?
    let minimumVersion: String?
}

enum UpdateOutcome: Equatable {
    case upToDate
    case available(UpdateRelease, required: Bool)
}

enum UpdateError: Error { case badResponse, invalidRelease }

enum UpdateChecker {
    // MARK: Pure logic (unit tested)

    private struct APIRelease: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: String; let size: Int64? }
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String?
        let published_at: String?
        let assets: [Asset]?
    }

    static func parse(_ data: Data) throws -> UpdateRelease {
        guard let api = try? JSONDecoder().decode(APIRelease.self, from: data) else { throw UpdateError.invalidRelease }
        var tag = api.tag_name.trimmingCharacters(in: .whitespaces)
        if tag.hasPrefix("v") || tag.hasPrefix("V") { tag.removeFirst() }
        guard SemanticVersion(tag) != nil else { throw UpdateError.invalidRelease }
        let (notes, minimum) = splitNotes(api.body ?? "")
        let dmg = api.assets?.first { $0.name.lowercased().hasSuffix(".dmg") }
        return UpdateRelease(
            version: tag,
            name: api.name ?? "",
            notes: notes,
            pageURL: api.html_url.flatMap(URL.init(string:)),
            publishedAt: api.published_at.flatMap { ISO8601DateFormatter().date(from: $0) },
            dmgURL: dmg.flatMap { URL(string: $0.browser_download_url) },
            dmgSize: dmg?.size,
            minimumVersion: minimum)
    }

    /// Removes the `minimum-version: X.Y.Z` line (case-insensitive) and returns it separately.
    static func splitNotes(_ body: String) -> (notes: String, minimum: String?) {
        var minimum: String?
        var kept: [Substring] = []
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.trimmingCharacters(in: .whitespaces).lowercased()
            if t.hasPrefix("minimum-version:") {
                let value = t.dropFirst("minimum-version:".count).trimmingCharacters(in: .whitespaces)
                if SemanticVersion(value) != nil { minimum = value; continue }
            }
            kept.append(line)
        }
        return (kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), minimum)
    }

    static func evaluate(_ release: UpdateRelease, current: String) -> UpdateOutcome {
        guard let latest = SemanticVersion(release.version), let now = SemanticVersion(current), !latest.isPrerelease,
              now < latest else { return .upToDate }
        var required = false
        if let m = release.minimumVersion.flatMap(SemanticVersion.init) { required = now < m }
        return .available(release, required: required)
    }

    // MARK: Network

    static func check(current: String = AppConfig.version) async throws -> UpdateOutcome {
        guard let url = URL(string: AppConfig.releasesAPIURL) else { throw UpdateError.badResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MetanoiaClean-Updater", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw UpdateError.badResponse }
        return evaluate(try parse(data), current: current)
    }
}
