import Foundation

/// One disc in archive.org search results.
struct ArchiveHit: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let year: String?
    let size: Int64?
    let downloads: Int?
    let summary: String?
    /// Has an ISO or ZIP that HOLE ERTH can look inside without downloading it all.
    let browsable: Bool

    var pageURL: URL { URL(string: "https://archive.org/details/\(id)")! }
    var coverURL: URL { URL(string: "https://archive.org/services/img/\(id)")! }
    var sizeText: String? { size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } }
}

extension ArchiveOrg {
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

    static func yearInTitle(_ t: String?) -> String? {
        guard let t, let r = t.range(of: #"\b(19[89]\d|20[0-2]\d)\b"#, options: .regularExpression) else { return nil }
        return String(t[r])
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

    /// Discs whose list of files is on this Mac already, opened or only looked into.
    static func discsSeen() -> [String] {
        let dug = (try? FileManager.default.contentsOfDirectory(atPath: cacheRoot.appendingPathComponent("issues").path)) ?? []
        return Array(openedIDs()) + dug.filter { $0.hasSuffix(".disc.json") }.map { String($0.dropLast(10)) }
    }

    static func openedIDs() -> Set<String> {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: cacheRoot.path)) ?? []
        return Set(files.filter { $0.hasSuffix(".json") && $0 != "servers.json" }.map { String($0.dropLast(5)) })
    }
}
