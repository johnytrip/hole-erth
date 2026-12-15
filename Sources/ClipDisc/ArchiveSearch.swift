import Foundation

/// One disc in archive.org search results.
struct ArchiveHit: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let year: String?
    let size: Int64?
    let downloads: Int?
    let summary: String?
    /// Has an ISO or ZIP that ClipDisc can look inside without downloading it all.
    let browsable: Bool

    var pageURL: URL { URL(string: "https://archive.org/details/\(id)")! }
    var coverURL: URL { URL(string: "https://archive.org/services/img/\(id)")! }
    var sizeText: String? { size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } }
}

enum ArchiveScope: String, CaseIterable, Identifiable, Sendable {
    case clipart, shareware, allDiscs, opened
    var id: String { rawValue }
    var title: String {
        switch self {
        case .clipart: "Clipart Discs"
        case .shareware: "Shareware CDs"
        case .allDiscs: "All CD-ROMs"
        case .opened: "Opened"
        }
    }
    var help: String {
        switch self {
        case .clipart: "archive.org’s clipart and photo CD collection"
        case .shareware: "BBS and shareware CD-ROMs, full of clipart areas"
        case .allDiscs: "Every CD-ROM on archive.org"
        case .opened: "Discs you’ve browsed before — they open instantly"
        }
    }
    var collection: String? {
        switch self {
        case .clipart: "photoclipart"
        case .shareware: "cdbbsarchive"
        case .allDiscs: "cd-roms"
        case .opened: nil
        }
    }
}

enum ArchiveSort: String, CaseIterable, Identifiable, Sendable {
    case best, popular, newest, oldest, title
    var id: String { rawValue }
    var title: String {
        switch self {
        case .best: "Best Match"
        case .popular: "Most Popular"
        case .newest: "Recently Added"
        case .oldest: "Oldest First"
        case .title: "Title"
        }
    }
    var field: String {
        switch self {
        case .best, .popular: "downloads desc"
        case .newest: "publicdate desc"
        case .oldest: "year asc"
        case .title: "titleSorter asc"
        }
    }
}

extension ArchiveOrg {
    static let decades = [1980, 1990, 2000]

    /// Searches a collection; `page` counts from 1.
    static func search(_ text: String, scope: ArchiveScope, decade: Int?, sort: ArchiveSort,
                       page: Int, rows: Int = 60) throws -> (hits: [ArchiveHit], total: Int) {
        var q = scope.collection.map { "collection:\($0)" } ?? "mediatype:software"
        let words = cleanQuery(text)
        if !words.isEmpty { q += " AND (\(words))" }
        if let d = decade { q += " AND year:[\(d) TO \(d + 9)]" }
        var parts = ["q=" + encode(q)]
        for f in ["identifier", "title", "year", "date", "item_size", "downloads", "description", "format"] { parts.append("fl%5B%5D=" + f) }
        if !(sort == .best && !words.isEmpty) { parts.append("sort%5B%5D=" + encode(sort.field)) }   // best match = archive.org’s relevance
        parts += ["rows=\(rows)", "page=\(page)", "output=json"]
        let url = URL(string: "https://archive.org/advancedsearch.php?" + parts.joined(separator: "&"))!
        let data = try get(url, timeout: 30)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let resp = root["response"] as? [String: Any] else { throw ArchiveError("archive.org’s search didn’t answer as expected.") }
        let total = resp["numFound"] as? Int ?? 0
        let docs = resp["docs"] as? [[String: Any]] ?? []
        return (docs.compactMap(hit), total)
    }

    /// Plain words and "quoted phrases" only, so a stray bracket or AND can't break the search.
    static func cleanQuery(_ text: String) -> String {
        var t = text.replacingOccurrences(of: #"[()\[\]{}:^~\\!/*?+&|<>=]"#, with: " ", options: .regularExpression)
        if t.filter({ $0 == "\"" }).count % 2 == 1 { t = t.replacingOccurrences(of: "\"", with: " ") }
        let words = t.split(whereSeparator: \.isWhitespace).map(String.init)
        return words.map { $0.hasPrefix("\"") || $0.hasSuffix("\"") ? $0 : $0.lowercased() }   // lowercase: “and”, “or” are just words
            .joined(separator: " ")
            .replacingOccurrences(of: #"^-+|\s-+(\s|$)"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func yearInTitle(_ t: String?) -> String? {
        guard let t, let r = t.range(of: #"\b(19[89]\d|20[0-2]\d)\b"#, options: .regularExpression) else { return nil }
        return String(t[r])
    }

    private static func hit(_ d: [String: Any]) -> ArchiveHit? {
        guard let id = d["identifier"] as? String else { return nil }
        func str(_ k: String) -> String? {
            switch d[k] {
            case let s as String: s
            case let a as [Any]: a.compactMap { $0 as? String }.first
            case let n as NSNumber: n.stringValue
            default: nil
            }
        }
        let formats = (d["format"] as? [String]) ?? (d["format"] as? String).map { [$0] } ?? []
        let summary = str("description").map {
            $0.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
              .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
              .trimmingCharacters(in: .whitespaces)
        }
        return ArchiveHit(id: id, title: str("title") ?? id, year: (str("year") ?? str("date")).map { String($0.prefix(4)) } ?? yearInTitle(str("title")),
                          size: (d["item_size"] as? NSNumber)?.int64Value, downloads: (d["downloads"] as? NSNumber)?.intValue,
                          summary: summary?.isEmpty == true ? nil : summary,
                          browsable: formats.contains("ISO Image") || formats.contains("ZIP"))
    }

    /// Discs browsed before (their listing is cached), most recent first.
    static func openedDiscs() -> [ArchiveHit] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: cacheRoot, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let dated = files.filter { $0.pathExtension == "json" }.map {
            ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }.sorted { $0.1 > $1.1 }
        return dated.compactMap { url, _ in
            guard let data = try? Data(contentsOf: url), let disc = try? JSONDecoder().decode(RemoteDisc.self, from: data) else { return nil }
            return ArchiveHit(id: disc.identifier, title: disc.title, year: disc.year, size: Int64(disc.downloadSize), downloads: nil,
                              summary: disc.summary, browsable: !disc.containers.isEmpty || !disc.entries.isEmpty)
        }
    }

    static func openedIDs() -> Set<String> {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: cacheRoot.path)) ?? []
        return Set(files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
    }
}
