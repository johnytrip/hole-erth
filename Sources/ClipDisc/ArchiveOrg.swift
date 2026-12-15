import Foundation
import CryptoKit

/// A file on archive.org: loose in an item, or inside one of its disc images / ZIPs.
struct RemoteFile: Hashable, Codable, Sendable {
    let url: URL
    let size: Int
    let date: String?
}

/// What ClipDisc knows about an archive.org item (a CD-ROM), cached so it reopens instantly.
struct RemoteDisc: Codable, Sendable {
    struct Entry: Codable, Hashable, Sendable {
        let container: String?      // disc image or archive it is inside; nil = loose file in the item
        let path: String            // path inside the container (or file name)
        let file: RemoteFile
    }
    static let version = 1
    var version = RemoteDisc.version
    let identifier: String
    var title: String
    var year: String?
    var summary: String?
    var rights: String?
    var containers: [RemoteFile] = []          // disc images / ZIPs that can be looked inside
    var otherDownloads: [String] = []          // e.g. BIN/CUE images that can only be downloaded
    var entries: [Entry] = []
    var catalogs: [String: String] = [:]       // "<container>::<dir>" → FILES.BBS-style text; "<container>::#INFO" → INFO.TXT

    var pageURL: URL { URL(string: "https://archive.org/details/\(identifier)")! }
    var coverURL: URL { URL(string: "https://archive.org/services/img/\(identifier)")! }
    var downloadSize: Int { containers.isEmpty ? entries.reduce(0) { $0 + $1.file.size } : containers.reduce(0) { $0 + $1.size } }
}

struct ArchiveError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

enum ArchiveOrg {
    static let userAgent = "ClipDisc/3.0 (macOS clipart viewer; caches everything it fetches)"
    /// At most four requests at a time: archive.org is a non-profit, be gentle.
    private static let gate = DispatchSemaphore(value: 4)
    static let fetchedNotification = Notification.Name("ClipDiscRemoteFetched")

    static let cacheRoot: URL = {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ClipDisc/Remote", isDirectory: true)
        try? FileManager.default.createDirectory(at: u.appendingPathComponent("files"), withIntermediateDirectories: true)
        return u
    }()

    // MARK: Links

    /// Accepts archive.org page, download and file links (and bare identifiers when `strict` is false).
    static func identifier(from text: String, strict: Bool = false) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let u = URL(string: t), let host = u.host?.lowercased(), host == "archive.org" || host.hasSuffix(".archive.org") {
            var comps = u.pathComponents
            if comps.last == "view_archive.php",
               let a = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "archive" })?.value {
                comps = (a as NSString).pathComponents
            }
            for key in ["details", "download", "items", "metadata", "embed", "stream"] {
                if let i = comps.firstIndex(of: key), i + 1 < comps.count, valid(comps[i + 1]) { return comps[i + 1] }
            }
            return nil
        }
        if !strict, !t.contains("/"), valid(t) { return t }
        return nil
    }
    private static func valid(_ s: String) -> Bool { s.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{1,99}$"#, options: .regularExpression) != nil }

    static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? s
    }
    static func downloadURL(_ id: String, _ name: String) -> URL {
        URL(string: "https://archive.org/download/\(id)/" + name.split(separator: "/").map { encode(String($0)) }.joined(separator: "/"))!
    }

    // MARK: Fetching (synchronous; never call on the main thread for uncached files)

    static func get(_ url: URL, timeout: TimeInterval = 60) throws -> Data {
        gate.wait(); defer { gate.signal() }
        var lastError: Error = ArchiveError("archive.org didn’t answer.")
        for attempt in 0..<3 {
            var req = URLRequest(url: url, timeoutInterval: timeout)
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            let sem = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var result: (Data?, URLResponse?, Error?) = (nil, nil, nil)
            URLSession.shared.dataTask(with: req) { d, r, e in result = (d, r, e); sem.signal() }.resume()
            sem.wait()
            let code = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
            if let d = result.0, code == 200 { return d }
            if code == 404 || code == 403 { throw ArchiveError(code == 404 ? "Not found on archive.org." : "archive.org doesn’t allow downloading this item.") }
            lastError = result.2 ?? ArchiveError("archive.org answered with error \(code).")
            guard code == 429 || code >= 500 || result.2 != nil else { break }
            Thread.sleep(forTimeInterval: pow(2, Double(attempt + 1)))   // back off, then retry
        }
        throw lastError
    }

    static func cachedURL(_ url: URL) -> URL {
        let h = Insecure.SHA1.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let ext = (url.lastPathComponent.removingPercentEncoding.map { ($0 as NSString).pathExtension } ?? "").lowercased()
        return cacheRoot.appendingPathComponent("files/\(h)" + (ext.isEmpty || ext.count > 5 ? "" : ".\(ext)"))
    }
    static func isCached(_ f: RemoteFile) -> Bool { FileManager.default.fileExists(atPath: cachedURL(f.url).path) }

    /// The file's bytes: from the cache, or fetched once and cached.
    static func data(_ f: RemoteFile) throws -> Data {
        let local = cachedURL(f.url)
        if let d = try? Data(contentsOf: local) { return d }
        let d = try get(f.url)
        try? d.write(to: local, options: .atomic)
        NotificationCenter.default.post(name: fetchedNotification, object: f.url)
        return d
    }

    /// Large download with progress (for “Keep Offline”). Writes to a temporary name until complete.
    static func download(_ url: URL, to dest: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        var req = URLRequest(url: url, timeoutInterval: 120)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        final class Box: @unchecked Sendable { var observation: NSKeyValueObservation? }
        let box = Box()
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            let task = URLSession.shared.downloadTask(with: req) { tmp, resp, err in
                box.observation?.invalidate()
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard let tmp, code == 200 else { c.resume(throwing: err ?? ArchiveError("archive.org answered with error \(code).")); return }
                do { try FileManager.default.moveItem(at: tmp, to: dest); c.resume() } catch { c.resume(throwing: error) }
            }
            box.observation = task.progress.observe(\.fractionCompleted) { p, _ in
                let v = p.fractionCompleted
                Task { @MainActor in progress(v) }
            }
            task.resume()
        }
    }

    static func unzip(_ zip: URL, into folder: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, folder.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw ArchiveError("Couldn’t unpack \(zip.lastPathComponent).") }
    }

    // MARK: Reading an item

    static let catalogNames: Set<String> = ["FILES.BBS", "FILES.LST", "DESCRIPT.ION", "FILES.ALL", "INFO.TXT"]
    private static let browsable: Set<String> = ["iso", "zip"]
    private static let downloadOnly: Set<String> = ["bin", "cue", "img", "nrg", "mdf", "mds", "toast", "cdr", "7z", "rar", "dmg"]
    private static let coverWords = ["_artwork", "_back", "_disc", "_front", "_cover", "_inlay", "_spine", "_thumb", "__ia_thumb", "_insert", "_manual"]

    static func discFile(_ id: String) -> URL { cacheRoot.appendingPathComponent("\(id).json") }

    /// Reads an item's metadata and the file lists inside its disc images. Cached after the first time.
    static func loadDisc(_ id: String, refresh: Bool = false, progress: @escaping @Sendable (String) -> Void) throws -> RemoteDisc {
        if !refresh, let d = try? Data(contentsOf: discFile(id)), let disc = try? JSONDecoder().decode(RemoteDisc.self, from: d),
           disc.version == RemoteDisc.version {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: discFile(id).path)   // keeps “Opened” in recent order
            return disc
        }

        progress("Reading the item on archive.org…")
        guard let meta = try JSONSerialization.jsonObject(with: get(URL(string: "https://archive.org/metadata/\(id)")!)) as? [String: Any],
              let files = meta["files"] as? [[String: Any]], !files.isEmpty else {
            throw ArchiveError("“\(id)” wasn’t found on archive.org, or it has no files.")
        }
        let md = meta["metadata"] as? [String: Any] ?? [:]
        func text(_ k: String) -> String? {
            let v = md[k]
            if let s = v as? String { return s }
            if let a = v as? [String] { return a.first }
            return nil
        }
        var disc = RemoteDisc(identifier: id, title: text("title") ?? id)
        disc.year = (text("date") ?? text("year")).map { String($0.prefix(4)) }
        disc.summary = text("description").map(stripHTML).map { String($0.prefix(600)) }
        disc.rights = text("rights") ?? text("licenseurl")

        for f in files where (f["source"] as? String) == "original" {
            guard let name = f["name"] as? String else { continue }
            let ext = (name as NSString).pathExtension.lowercased()
            let size = Int(f["size"] as? String ?? "") ?? 0
            let date = (f["mtime"] as? String).flatMap(Double.init).map { isoDate(Date(timeIntervalSince1970: $0)) }
            let file = RemoteFile(url: downloadURL(id, name), size: size, date: date)
            if browsable.contains(ext) { disc.containers.append(file) }
            else if downloadOnly.contains(ext) { disc.otherDownloads.append(name) }
            else if ImageFormat.candidateExtensions.contains(ext), !coverWords.contains(where: { name.lowercased().contains($0) }) {
                disc.entries.append(.init(container: nil, path: name, file: file))
            }
        }

        // Look inside each disc image without downloading it.
        var catalogFiles: [(key: String, file: RemoteFile)] = []
        for (n, c) in disc.containers.enumerated() {
            let cname = c.url.lastPathComponent.removingPercentEncoding ?? c.url.lastPathComponent
            progress("Looking inside \(cname)\(disc.containers.count > 1 ? " (\(n + 1) of \(disc.containers.count))" : "")…")
            let listURL = URL(string: c.url.absoluteString + "/")!
            let html = String(decoding: try get(listURL, timeout: 120), as: UTF8.self)
            let rows = parseListing(html)
            // Many uploads wrap the whole disc in one top folder: drop it so the disc's own folders become areas.
            let tops = Set(rows.map { $0.path.split(separator: "/").first.map(String.init) ?? "" })
            let wrapper = tops.count == 1 && rows.allSatisfy { $0.path.contains("/") } ? tops.first! + "/" : ""
            for row in rows {
                let clean = String(row.path.dropFirst(wrapper.count)).split(separator: "/").map { DiscScanner.cleanName(String($0)) }.joined(separator: "/")
                let base = (clean as NSString).lastPathComponent.uppercased()
                let ext = (clean as NSString).pathExtension.lowercased()
                let file = RemoteFile(url: row.url, size: row.size, date: row.date)
                if catalogNames.contains(base) || base == "DR_CDROM.ID" {
                    let dir = (clean as NSString).deletingLastPathComponent.uppercased()
                    if row.size < 400_000 {
                        catalogFiles.append((base == "INFO.TXT" && !dir.contains("/") ? "\(cname)::#INFO" : base == "DR_CDROM.ID" ? "\(cname)::#TITLE"
                                             : base == "FILES.ALL" ? "\(cname)::#ALL" : "\(cname)::\(dir)", file))
                    }
                } else if ext == "zip" || ImageFormat.candidateExtensions.contains(ext) {
                    disc.entries.append(.init(container: cname, path: clean, file: file))
                }
            }
        }

        // The disc's own catalogs give pictures their descriptions (small text files, fetched once).
        let wanted = catalogFiles.prefix(200)
        for (n, c) in wanted.enumerated() {
            if n % 10 == 0 { progress("Reading the disc’s catalogs \(n + 1) of \(wanted.count)…") }
            guard let d = try? data(c.file) else { continue }
            let t = decodeDOSText(d)
            if c.key.hasSuffix("::#TITLE") {
                if let line = t.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces), !line.isEmpty { disc.catalogs[c.key] = line }
            } else { disc.catalogs[c.key, default: ""] += t + "\n" }
        }
        if disc.entries.isEmpty {
            throw ArchiveError(disc.otherDownloads.isEmpty
                ? "“\(disc.title)” has no pictures or disc images ClipDisc can open."
                : "“\(disc.title)” is stored as \(disc.otherDownloads.joined(separator: ", ")), which can’t be looked into remotely or opened on a Mac.")
        }
        if let d = try? JSONEncoder().encode(disc) { try? d.write(to: discFile(id), options: .atomic) }
        return disc
    }

    struct ListingRow { let url: URL; let path: String; let date: String?; let size: Int }

    /// Parses archive.org’s “files inside this disc image” page.
    static func parseListing(_ html: String) -> [ListingRow] {
        let re = try! NSRegularExpression(pattern: #"<a href="([^"]+)">([^<]+)</a>\s*<td>[^<]*<td>([^<]*)<td[^>]*>(\d*)"#)
        let ns = html as NSString
        return re.matches(in: html, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            var href = ns.substring(with: m.range(at: 1))
            if href.hasPrefix("//") { href = "https:" + href }
            guard let u = URL(string: href.replacingOccurrences(of: "&amp;", with: "&")) else { return nil }
            let path = unescape(ns.substring(with: m.range(at: 2)))
            guard !path.hasSuffix("/") else { return nil }
            let date = ns.substring(with: m.range(at: 3)).prefix(10)
            return ListingRow(url: u, path: path, date: date.isEmpty ? nil : String(date), size: Int(ns.substring(with: m.range(at: 4))) ?? 0)
        }
    }

    private static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
    }
    private static func stripHTML(_ s: String) -> String {
        unescape(s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }
    private static func isoDate(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d) }
}

// MARK: - Turning a remote disc into library items

enum RemoteScanner {
    struct Result { var areas: [DiscArea]; var items: [ClipItem]; var zips: [RemoteDisc.Entry]; var zipTotal: Int }

    static func area(_ e: RemoteDisc.Entry, _ disc: RemoteDisc) -> String {
        if disc.containers.count > 1, let c = e.container { return ((c as NSString).deletingPathExtension).uppercased() }
        let comps = e.path.split(separator: "/")
        return comps.count > 1 ? comps[0].uppercased() : "Top Level"
    }

    static func describe(_ e: RemoteDisc.Entry, _ disc: RemoteDisc, lists: [String: [String: String]]) -> String {
        let dir = (e.path as NSString).deletingLastPathComponent.uppercased()
        let name = (e.path as NSString).lastPathComponent.uppercased()
        let c = e.container ?? ""
        return lists["\(c)::\(dir)"]?[name] ?? lists["\(c)::#ALL"]?[name] ?? ""
    }

    static func catalogLists(_ disc: RemoteDisc) -> [String: [String: String]] {
        disc.catalogs.filter { !$0.key.hasSuffix("#INFO") && !$0.key.hasSuffix("#TITLE") }.mapValues { Catalog.parseFileList($0) }
    }

    /// Items for every picture; pictures already fetched get their real size and format now, the rest when first shown.
    static func scan(_ disc: RemoteDisc) -> Result {
        let lists = catalogLists(disc)
        var zips: [RemoteDisc.Entry] = []
        var out = [ClipItem?](repeating: nil, count: disc.entries.count)
        let pics = disc.entries.enumerated().filter { _, e in
            if (e.path as NSString).pathExtension.lowercased() == "zip" { zips.append(e); return false }
            return true
        }
        out.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: pics.count) { k in
                let (i, e) = pics[k]
                buf[i] = makeItem(e, disc: disc, description: describe(e, disc, lists: lists))   // each index written once
            }
        }
        let items = out.compactMap { $0 }
        return Result(areas: areas(items, disc), items: items, zips: prioritized(zips, disc, lists), zipTotal: zips.count)
    }

    static func makeItem(_ e: RemoteDisc.Entry, disc: RemoteDisc, description: String) -> ClipItem? {
        let name = (e.path as NSString).lastPathComponent.uppercased()
        let ext = (name as NSString).pathExtension.lowercased()
        let dir = (e.path as NSString).deletingLastPathComponent.uppercased()
        let id = (e.container.map { $0 + "::" } ?? "") + e.path
        let container = dir.isEmpty ? (e.container ?? disc.title) : dir
        var format = ImageFormat.guess(ext: ext), w = 0, h = 0, colors: Int?, frames = 1
        if ArchiveOrg.isCached(e.file), let d = try? Data(contentsOf: ArchiveOrg.cachedURL(e.file.url)) {
            guard let f = ImageFormat.sniff(d, ext: ext), let info = ImageDecoder.probe(d, format: f) else { return nil }
            format = f; w = info.width; h = info.height; colors = info.colors; frames = info.frames
        }
        guard let format else { return nil }
        return ClipItem(id: id, area: area(e, disc), source: .remote(e.file), name: name, container: container,
                        description: description, format: format, width: w, height: h, colors: colors, frames: frames,
                        subject: SubjectClassifier.subject(for: name) ?? SubjectClassifier.subject(for: container))
    }

    static func areas(_ items: [ClipItem], _ disc: RemoteDisc) -> [DiscArea] {
        var counts: [String: Int] = [:]
        for i in items { counts[i.area, default: 0] += 1 }
        var table: [String: String] = [:]
        for (k, v) in disc.catalogs where k.hasSuffix("::#INFO") { table.merge(Catalog.parseAreaTable(v)) { a, _ in a } }
        return counts.keys.sorted().map { DiscArea(id: $0, description: table[$0], count: counts[$0]!) }
    }

    /// ZIPs inside the disc that probably hold pictures come first; huge ones are left for “Keep Offline”.
    static let zipLimit = 800
    static func prioritized(_ zips: [RemoteDisc.Entry], _ disc: RemoteDisc, _ lists: [String: [String: String]]) -> [RemoteDisc.Entry] {
        let words = ["CLIP", "GIF", "PIC", "ART", "GRAPH", "IMAG", "ICON", "PCX", "BMP", "PHOTO", "DRAW", "CARTOON", "ANIMAL", "BORDER", "FONT"]
        let programs = ["UTIL", "VIEW", "PROG", "TOOL", "EDITOR", "CONVERT", "DRIVER", "SHAREWARE", "VERSION", "REGISTER", "GAME", "BBS"]
        func score(_ e: RemoteDisc.Entry) -> Int {
            let dir = (e.path as NSString).deletingLastPathComponent.uppercased()
            let desc = describe(e, disc, lists: lists).uppercased()
            var s = 4 * words.filter { dir.contains($0) }.count + words.filter { desc.contains($0) }.count
            // BBS catalogs note picture sizes like "(536*188*2)": a sure sign of clipart.
            if desc.range(of: #"\d+\s*[*X]\s*\d+"#, options: .regularExpression) != nil { s += 6 }
            s -= 3 * programs.filter { dir.contains($0) || desc.contains($0) }.count
            return s
        }
        return zips.filter { $0.file.size <= 3_000_000 }.sorted { (score($0), -$0.file.size) > (score($1), -$1.file.size) }
    }

    /// Downloads one ZIP from inside the disc and lists its pictures (read locally from then on).
    static func expand(_ zip: RemoteDisc.Entry, disc: RemoteDisc, lists: [String: [String: String]]) -> [ClipItem] {
        guard (try? ArchiveOrg.data(zip.file)) != nil else { return [] }
        let local = ArchiveOrg.cachedURL(zip.file.url)
        guard let (entries, shift) = try? ZipArchive.entries(at: local) else { return [] }
        let zipName = (zip.path as NSString).lastPathComponent.uppercased()
        let desc = describe(zip, disc, lists: lists)
        let areaName = area(zip, disc)
        let idBase = (zip.container.map { $0 + "::" } ?? "") + zip.path
        var out: [ClipItem] = []
        for e in entries where !e.name.hasSuffix("/") && e.uncompressedSize > 16 {
            let ext = (e.name as NSString).pathExtension.lowercased()
            guard ImageFormat.candidateExtensions.contains(ext) else { continue }
            let c = DiscScanner.Candidate(id: idBase + "::" + e.name, area: areaName, name: (e.name as NSString).lastPathComponent.uppercased(),
                                          container: zipName, description: desc, ext: ext, source: .zip(local, e, shift: shift), size: e.uncompressedSize)
            if let item = DiscScanner.probe(c) { out.append(item) }
        }
        return out
    }
}
