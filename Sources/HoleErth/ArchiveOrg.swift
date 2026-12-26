import Foundation
import CryptoKit

/// A file on archive.org: loose in an item, or inside one of its disc images / ZIPs.
struct RemoteFile: Hashable, Codable, Sendable {
    let url: URL
    let size: Int
    let date: String?
    /// Set when it is a piece of a disc image that archive.org itself can’t look into.
    var slice: Slice? = nil
    init(url: URL, size: Int, date: String?) { self.url = url; self.size = size; self.date = date }
}

/// What HOLE ERTH knows about an archive.org item (a CD-ROM), cached so it reopens instantly.
struct RemoteDisc: Codable, Sendable {
    struct Entry: Codable, Hashable, Sendable {
        let container: String?      // disc image or archive it is inside; nil = loose file in the item
        let path: String            // path inside the container (or file name)
        let file: RemoteFile
    }
    static let version = 3      // 2: duplicate copies (ISO + unpacked) removed; 3: reads raw, Macintosh and floppy images too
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

    /// Archives that have to be downloaded and unpacked before anything in them can be seen.
    var packs: [RemoteFile]? = nil

    /// Pictures on the disc itself, not beside it.
    var inside: Int { entries.reduce(0) { $0 + ($1.container == nil ? 0 : 1) } }
    /// Only its cover can be seen from here.
    var sealed: Bool { inside == 0 && !(packs ?? []).isEmpty }
    /// Lists read before HOLE ERTH knew more kinds of discs are still good, unless hardly anything was found.
    var current: Bool { version == Self.version || (version == 2 && (inside > 5 || (containers.isEmpty && otherDownloads.isEmpty))) }

    var pageURL: URL { URL(string: "https://archive.org/details/\(identifier)")! }
    var coverURL: URL { URL(string: "https://archive.org/services/img/\(identifier)")! }
    /// What SAVE ON THIS MAC fetches.
    var wholes: [RemoteFile] { let w = containers + (inside == 0 ? packs ?? [] : []); return w.isEmpty ? entries.map(\.file) : w }
    var downloadSize: Int { wholes.reduce(0) { $0 + $1.size } }
}

struct ArchiveError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

enum ArchiveOrg {
    static let userAgent = "HoleErth/3.0 (macOS clipart viewer; caches everything it fetches)"
    /// At most six requests at a time to any one server, and sixteen in all: archive.org is a non-profit, be gentle.
    final class Gate: @unchecked Sendable {
        private let cond = NSCondition()
        private var open: [String: Int] = [:], total = 0
        func wait(_ host: String) {
            cond.lock(); defer { cond.unlock() }
            while total >= 16 || open[host, default: 0] >= 6 { cond.wait() }
            total += 1; open[host, default: 0] += 1
        }
        func signal(_ host: String) {
            cond.lock(); total -= 1; open[host, default: 1] -= 1; if open[host] == 0 { open[host] = nil }
            cond.broadcast(); cond.unlock()
        }
    }
    static let gate = Gate()
    static let fetchedNotification = Notification.Name("HoleErthRemoteFetched")

    static let cacheRoot: URL = {
        // Tests can point the cache elsewhere so they measure a cold start without touching the user's cache.
        let u = ProcessInfo.processInfo.environment["HOLEERTH_REMOTE_CACHE"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ClipDisc/Remote", isDirectory: true)
        try? FileManager.default.createDirectory(at: u.appendingPathComponent("files"), withIntermediateDirectories: true)
        return u
    }()

    // MARK: Links

    /// Accepts archive.org page, download and file links (and bare identifiers when `strict` is false).
    static func identifier(from text: String, strict: Bool = false) -> String? {
        let t = address(text)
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
    /// Browsers leave out the https:// in front.
    private static func address(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines), l = t.lowercased()
        return l.hasPrefix("archive.org/") || l.hasPrefix("www.archive.org/") ? "https://" + t : t
    }

    /// Where a link leads: an item, and maybe one page of a scan in it.
    struct Link: Equatable, Sendable { let id: String; var doc: String?; var leaf: Int? }
    static func link(_ text: String) -> Link? {
        guard let id = identifier(from: text, strict: true) else { return nil }
        var l = Link(id: id)
        guard let c = URL(string: address(text))?.pathComponents, let i = c.firstIndex(of: id), let p = c.lastIndex(of: "page"), p > i, p + 1 < c.count else { return l }
        if p > i + 1 { l.doc = c[(i + 1)..<p].joined(separator: "/") }
        // page/n5 and page/leaf5 count the scans from 0. A bare page/5 is a number printed on the paper; which scan that is, isn't known.
        if let r = c[p + 1].range(of: #"^(n|leaf)\d{1,5}"#, options: .regularExpression) { l.leaf = Int(c[p + 1][r].drop { !$0.isNumber }) }
        return l
    }
    /// Text on its way to being a link. It is no word to search for.
    static func looksLikeLink(_ text: String) -> Bool {
        let l = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["http:/", "https:/", "archive.org/", "www.archive.org"].contains { l.hasPrefix($0) }
    }

    enum Kind: Sendable { case disc, scans(Issue), collection(Pile) }
    /// What an item is, so it opens the right way.
    static func kind(_ id: String) throws -> Kind {
        if FileManager.default.fileExists(atPath: discFile(id).path) { return .disc }
        if let i = Scans.known(id), !i.docs.isEmpty { return .scans(i) }
        guard let m = (try JSONSerialization.jsonObject(with: get(URL(string: "https://archive.org/metadata/\(id)/metadata")!, timeout: 25)) as? [String: Any])?["result"] as? [String: Any] else {
            throw ArchiveError("“\(id)” wasn’t found on archive.org.")
        }
        switch m["mediatype"] as? String {
        case "collection":
            // A collection is a place to dig: the kind of thing it has most of.
            var p = Pile(name: String(((m["title"] as? String) ?? id).uppercased().prefix(24)).trimmingCharacters(in: .whitespaces), collections: [id])
            var most = 0
            for k in Pile.Kind.allCases { var q = p; q.kind = k; if let n = try? count(q), n > most { most = n; p.kind = k } }
            return .collection(p)
        case "software", "image": return .disc
        default:
            let i = try Scans.issue(id)
            return i.docs.isEmpty ? .disc : .scans(i)
        }
    }

    private static func valid(_ s: String) -> Bool { s.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{1,99}$"#, options: .regularExpression) != nil }

    static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? s
    }
    static func downloadURL(_ id: String, _ name: String) -> URL {
        URL(string: "https://archive.org/download/\(id)/" + name.split(separator: "/").map { encode(String($0)) }.joined(separator: "/"))!
    }

    // MARK: Fetching (synchronous; never call on the main thread for uncached files)

    // MARK: Going straight to the storage server
    //
    // Every archive.org/download link first redirects to the server that stores the item, which costs ~2.4 s.
    // The server itself answers in ~0.7 s, so once one file of a disc image has been fetched, the rest go direct.

    /// Only archive.org and its servers, only encrypted. Addresses also come out of answers and saved files, and those could say anything.
    static func trusted(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host?.lowercased() else { return false }
        return host == "archive.org" || host.hasSuffix(".archive.org")
    }

    private static let directLock = NSLock()
    /// "…/download/<id>/<container>" → server base; kept between launches (servers rarely move, and a miss falls back).
    nonisolated(unsafe) private static var direct: [String: String] = {
        ((try? Data(contentsOf: directFile)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]).filter { trusted(URL(string: $0.value)) }
    }()
    private static var directFile: URL { cacheRoot.appendingPathComponent("servers.json") }
    private static func saveDirect() {
        directLock.lock(); let copy = direct; directLock.unlock()
        if let d = try? JSONEncoder().encode(copy) { try? d.write(to: directFile, options: .atomic) }
    }

    /// Splits "https://archive.org/download/<id>/<container>/<inner>" into the container part and the inner path.
    static func containerParts(_ url: URL) -> (key: String, inner: String)? {
        let s = url.absoluteString
        guard let r = s.range(of: "://archive.org/download/") else { return nil }
        let rest = s[r.upperBound...]
        let parts = rest.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[2].isEmpty else { return nil }
        let ext = (String(parts[1]) as NSString).pathExtension.lowercased()
        guard ext == "iso" || ext == "zip" else { return nil }
        return (String(s[..<r.upperBound]) + parts[0] + "/" + parts[1], String(parts[2]))
    }

    /// Splits a loose file link "https://archive.org/download/<id>/<path>" into "…/download/<id>" and the path.
    static func itemParts(_ url: URL) -> (key: String, rest: String)? {
        let s = url.absoluteString
        guard let r = s.range(of: "://archive.org/download/") else { return nil }
        let parts = s[r.upperBound...].split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[1].isEmpty else { return nil }
        return (String(s[..<r.upperBound]) + parts[0], String(parts[1]))
    }

    static func directURL(_ url: URL) -> URL? {
        directLock.lock(); defer { directLock.unlock() }
        if let p = containerParts(url) {
            return direct[p.key].flatMap { URL(string: $0 + "&file=" + p.inner) }
        }
        if let p = itemParts(url), let r = p.rest.range(of: "/page/leaf") {      // a scanned page is made by the server from the scans
            guard let base = direct[p.key], let u = URL(string: base), let host = u.host else { return nil }
            let id = (p.key as NSString).lastPathComponent, dir = u.path
            return URL(string: "https://\(host)/BookReader/BookReaderImages.php?id=\(encode(id))&itemPath=\(encode(dir))&server=\(host)&subPrefix=\(p.rest[..<r.lowerBound])&page=\(p.rest[p.rest.index(r.lowerBound, offsetBy: 6)...])")
        }
        if let p = itemParts(url), !p.rest.hasSuffix("/") {
            return direct[p.key].flatMap { URL(string: $0 + "/" + p.rest) }
        }
        return nil
    }

    /// The item's storage server, from its metadata: every later file goes there directly.
    static func learnServer(id: String, meta: [String: Any], containers: [RemoteFile]) {
        guard let host = (meta["d1"] as? String) ?? (meta["server"] as? String), let dir = meta["dir"] as? String,
              host.hasSuffix(".archive.org"), dir.hasPrefix("/"), !dir.contains(where: { "?#&\\ ".contains($0) }), !dir.contains(".."),
              trusted(URL(string: "https://\(host)\(dir)")) else { return }
        directLock.lock()
        direct["https://archive.org/download/\(id)"] = "https://\(host)\(dir)"
        for c in containers {
            let name = c.url.lastPathComponent
            direct[c.url.absoluteString] = "https://\(host)/view_archive.php?archive=\(dir)/\(name)"
        }
        directLock.unlock()
        saveDirect()
    }

    private static func learnDirect(from url: URL, final: URL?) {
        guard let final, trusted(final), final.host != "archive.org" else { return }
        let f = final.absoluteString
        let key: String, base: String
        if let p = containerParts(url), let r = f.range(of: "&file=") {
            key = p.key; base = String(f[..<r.lowerBound])
        } else if !f.contains("view_archive.php"), let p = itemParts(url), f.hasSuffix("/" + p.rest) {
            key = p.key; base = String(f.dropLast(p.rest.count + 1))
        } else if url.absoluteString.hasSuffix("/"), !f.contains("&file=") {
            key = String(url.absoluteString.dropLast()); base = f            // the disc listing: same server, no file
        } else { return }
        directLock.lock(); let isNew = direct[key] != base; direct[key] = base; directLock.unlock()
        if isNew { saveDirect() }
    }

    private static func forgetDirect(_ url: URL) {
        guard let p = containerParts(url) else { return }
        directLock.lock(); direct[p.key] = nil; directLock.unlock()
    }

    /// The most one answer may weigh: it is held in memory. Whole discs go to a file instead, see `download`.
    static let largest = 256 << 20

    static func get(_ url: URL, timeout: TimeInterval = 60) throws -> Data {
        if let d = directURL(url) {
            let t = Date()
            if let data = try? fetch(d, timeout: min(timeout, 8), attempts: 1) {          // a stuck request gives way quickly
                if debugTiming { print(String(format: "  direct %.2fs", Date().timeIntervalSince(t))) }
                return data
            }
            if debugTiming { print(String(format: "  direct FAILED after %.2fs", Date().timeIntervalSince(t))) }
            forgetDirect(url)        // the server moved or is busy: go through the front door again
        }
        let t = Date()
        defer { if debugTiming { print(String(format: "  front door %.2fs", Date().timeIntervalSince(t))) } }
        return try fetch(url, timeout: timeout, attempts: 3)
    }
    static let debugTiming = ProcessInfo.processInfo.environment["HOLEERTH_DEBUG_TIMING"] != nil

    /// A stretch of a large file. Asking past its end gives what there is.
    static func range(_ url: URL, _ r: Range<Int>) throws -> Data {
        if let d = directURL(url), let data = try? fetch(d, timeout: 25, attempts: 1, range: r) { return data }
        return try fetch(url, timeout: 40, attempts: 3, range: r)
    }

    private static func fetch(_ url: URL, timeout: TimeInterval, attempts: Int, range: Range<Int>? = nil) throws -> Data {
        let host = url.host ?? ""
        gate.wait(host); defer { gate.signal(host) }
        var lastError: Error = ArchiveError("archive.org didn’t answer.")
        for attempt in 0..<attempts {
            var req = URLRequest(url: url, timeoutInterval: timeout)
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            if let range { req.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range"); req.cachePolicy = .reloadIgnoringLocalCacheData }
            let sem = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var result: (Data?, URLResponse?, Error?) = (nil, nil, nil)
            let task = URLSession.shared.dataTask(with: req) { d, r, e in result = (d, r, e); sem.signal() }
            // A server that doesn't know ranges sends the whole disc: a small one is welcome.
            let limit = range.map { max($0.count, 32 << 20) } ?? largest
            var tooLarge = false
            task.resume()
            while sem.wait(timeout: .now() + 0.1) == .timedOut {
                if !tooLarge, max(task.countOfBytesReceived, task.countOfBytesExpectedToReceive) > limit { tooLarge = true; task.cancel() }
            }
            if tooLarge { throw ArchiveError("This is too large to open from archive.org.") }
            let code = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
            if let d = result.0, code == (range == nil ? 200 : 206) { learnDirect(from: url, final: result.1?.url); return d }
            if let d = result.0, code == 200, let range { return Data(d.dropFirst(range.lowerBound).prefix(range.count)) }
            if code == 404 || code == 403 { throw ArchiveError(code == 404 ? "Not found on archive.org." : "archive.org doesn’t allow downloading this item.") }
            lastError = result.2 ?? ArchiveError("archive.org answered with error \(code).")
            guard attempt + 1 < attempts, code == 429 || code >= 500 || result.2 != nil else { break }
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
        let d = try f.slice?.fetch() ?? get(f.url)
        store(f, d)
        return d
    }
    static func store(_ f: RemoteFile, _ d: Data) {
        try? d.write(to: cachedURL(f.url), options: .atomic)
        NotificationCenter.default.post(name: fetchedNotification, object: f.url)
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

    /// 7z and RAR: the tar that comes with macOS knows them.
    static func untar(_ file: URL, into folder: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        p.arguments = ["-xf", file.path, "-C", folder.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw ArchiveError("Couldn’t unpack \(file.lastPathComponent).") }
    }
    private static let titlesLock = NSLock()
    nonisolated(unsafe) private static var titles: [String: String] = [:]
    /// What a disc that was opened before is called.
    static func discTitle(_ id: String) -> String? {
        titlesLock.lock(); defer { titlesLock.unlock() }
        if let t = titles[id] { return t }
        struct Head: Decodable { let title: String }
        for f in [discFile(id), cacheRoot.appendingPathComponent("issues/\(id).disc.json")] {
            if let d = try? Data(contentsOf: f), let h = try? JSONDecoder().decode(Head.self, from: d) { titles[id] = h.title; return h.title }
        }
        return nil
    }
    /// Something opened as a disc before, by you or by a pile.
    static func isDisc(_ id: String) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: discFile(id).path) || fm.fileExists(atPath: cacheRoot.appendingPathComponent("issues/\(id).disc.json").path)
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
    /// Disc images archive.org doesn't look into, but we can.
    private static let images: Set<String> = ["bin", "img", "ima", "mdf", "toast", "cdr", "image", "dsk"]
    private static let packed: Set<String> = ["7z", "rar", "zip"]
    private static let downloadOnly: Set<String> = ["cue", "nrg", "mds", "7z", "rar", "dmg"]
    private static let coverWords = ["_artwork", "_back", "_disc", "_front", "_cover", "_inlay", "_spine", "_thumb", "__ia_thumb", "_insert", "_manual"]

    static func discFile(_ id: String) -> URL { cacheRoot.appendingPathComponent("\(id).json") }

    /// Reads an item's metadata and the file lists inside its disc images. Cached after the first time.
    static func loadDisc(_ id: String, refresh: Bool = false, remember: Bool = true, progress: @escaping @Sendable (String) -> Void) throws -> RemoteDisc {
        // Discs only looked into by a pile don't count as opened.
        let dugDisc = cacheRoot.appendingPathComponent("issues/\(id).disc.json")
        if !refresh, let d = (try? Data(contentsOf: discFile(id))) ?? (try? Data(contentsOf: dugDisc)), let disc = try? JSONDecoder().decode(RemoteDisc.self, from: d),
           disc.current {
            if remember { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: discFile(id).path) }   // keeps “Opened” in recent order
            return disc
        }

        progress("Reading the item on archive.org…")
        guard let meta = try JSONSerialization.jsonObject(with: get(URL(string: "https://archive.org/metadata/\(id)")!)) as? [String: Any],
              let files = meta["files"] as? [[String: Any]], !files.isEmpty else {
            throw ArchiveError("“\(id)” wasn’t found on archive.org, or it has no files.")
        }
        let md = meta["metadata"] as? [String: Any] ?? [:]
        var packs: [RemoteFile] = []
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

        var loaded: [RemoteFile] = []
        for f in files where (f["source"] as? String) == "original" {
            guard let name = f["name"] as? String else { continue }
            let ext = (name as NSString).pathExtension.lowercased()
            let size = Int(f["size"] as? String ?? "") ?? 0
            let date = (f["mtime"] as? String).flatMap(Double.init).map { isoDate(Date(timeIntervalSince1970: $0)) }
            let file = RemoteFile(url: downloadURL(id, name), size: size, date: date)
            if ext == "zip", name.lowercased().hasSuffix("_logs.zip") { continue }      // notes from the copying, no pictures
            if browsable.contains(ext) { disc.containers.append(file) }
            else if images.contains(ext) { if size >= 160_000 { loaded.append(file) } }
            else if downloadOnly.contains(ext) { disc.otherDownloads.append(name); if packed.contains(ext) { packs.append(file) } }
            else if ImageFormat.candidateExtensions.contains(ext), !coverWords.contains(where: { name.lowercased().contains($0) }) {
                disc.entries.append(.init(container: nil, path: name, file: file))
            }
        }

        learnServer(id: id, meta: meta, containers: disc.containers)

        // Look inside each disc image without downloading it.
        var catalogFiles: [(key: String, file: RemoteFile)] = []
        // A CD copied track by track has its pictures on the first; sound tracks read as nothing.
        let readable = disc.containers + loaded.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }.prefix(24)
        disc.containers = []
        for (n, c) in readable.enumerated() {
            let cname = c.url.lastPathComponent.removingPercentEncoding ?? c.url.lastPathComponent
            progress("Looking inside \(cname)\(readable.count > 1 ? " (\(n + 1) of \(readable.count))" : "")…")
            let listURL = URL(string: c.url.absoluteString + "/")!
            let kind = c.url.pathExtension.lowercased()
            func pictures(_ l: [(path: String, file: RemoteFile)]) -> Int { l.reduce(0) { let e = (DiscScanner.cleanName($1.path) as NSString).pathExtension.lowercased(); return $0 + (e == "zip" || ImageFormat.candidateExtensions.contains(e) ? 1 : 0) } }
            var rows: [(path: String, file: RemoteFile)] = []
            if browsable.contains(kind) {
                do { rows = parseListing(String(decoding: try get(listURL, timeout: 120), as: UTF8.self)).map { ($0.path, RemoteFile(url: $0.url, size: $0.size, date: $0.date)) } }
                catch { if kind == "zip" && readable.count == 1 { throw error } }
            }
            // archive.org finds nothing on many discs: Macintosh ones, and raw copies. We look for ourselves.
            if kind != "zip", pictures(rows) <= 5, let image = try? DiscImage(url: c.url) {
                let own = image.files().map { (path: $0.path, file: image.file($0)) }
                if pictures(own) > pictures(rows) { rows = own }
            }
            if kind == "zip", rows.contains(where: { let e = ($0.path as NSString).pathExtension.lowercased(); return e == "iso" || images.contains(e) }) { packs.append(c) }
            if images.contains(kind) && rows.isEmpty { disc.otherDownloads.append(cname); continue }
            disc.containers.append(c)
            // Many uploads wrap the whole disc in one top folder: drop it so the disc's own folders become areas.
            let tops = Set(rows.map { $0.path.split(separator: "/").first.map(String.init) ?? "" })
            let wrapper = tops.count == 1 && rows.allSatisfy { $0.path.contains("/") } ? tops.first! + "/" : ""
            for row in rows {
                let clean = String(row.path.dropFirst(wrapper.count)).split(separator: "/").map { DiscScanner.cleanName(String($0)) }.joined(separator: "/")
                let base = (clean as NSString).lastPathComponent.uppercased()
                let ext = (clean as NSString).pathExtension.lowercased()
                let file = row.file
                if catalogNames.contains(base) || base == "DR_CDROM.ID" {
                    let dir = (clean as NSString).deletingLastPathComponent.uppercased()
                    if file.size < 400_000 {
                        catalogFiles.append((base == "INFO.TXT" && !dir.contains("/") ? "\(cname)::#INFO" : base == "DR_CDROM.ID" ? "\(cname)::#TITLE"
                                             : base == "FILES.ALL" ? "\(cname)::#ALL" : "\(cname)::\(dir)", file))
                    }
                } else if ext == "zip" || ImageFormat.candidateExtensions.contains(ext) {
                    disc.entries.append(.init(container: cname, path: clean, file: file))
                }
            }
        }

        // Many items hold the disc twice: as an ISO and unpacked beside it. Keep one copy of each picture (the loose one is quicker to fetch).
        let loose = Set(disc.entries.filter { $0.container == nil }.map { "\(($0.path as NSString).lastPathComponent.uppercased())|\($0.file.size)" })
        if !loose.isEmpty {
            disc.entries.removeAll { $0.container != nil && loose.contains("\(($0.path as NSString).lastPathComponent.uppercased())|\($0.file.size)") }
        }

        // The disc's own catalogs give pictures their descriptions (small text files, fetched once).
        let wanted = Array(catalogFiles.prefix(200))
        progress("Reading the disc’s \(wanted.count) catalogs…")
        var texts = [Data?](repeating: nil, count: wanted.count)
        texts.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: wanted.count) { k in buf[k] = try? data(wanted[k].file) }   // the gate keeps it polite
        }
        for (c, d) in zip(wanted, texts) {
            guard let d else { continue }
            let t = decodeDOSText(d)
            if c.key.hasSuffix("::#TITLE") {
                if let line = t.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces), !line.isEmpty { disc.catalogs[c.key] = line }
            } else { disc.catalogs[c.key, default: ""] += t + "\n" }
        }
        if !packs.isEmpty { disc.packs = packs }
        if disc.entries.isEmpty && packs.isEmpty {
            throw ArchiveError(disc.otherDownloads.isEmpty
                ? "“\(disc.title)” has no pictures or disc images HOLE ERTH can open."
                : "“\(disc.title)” is stored as \(disc.otherDownloads.joined(separator: ", ")), which can’t be looked into remotely or opened on a Mac.")
        }
        if let d = try? JSONEncoder().encode(disc) { try? d.write(to: remember ? discFile(id) : dugDisc, options: .atomic) }
        return disc
    }

    struct ListingRow { let url: URL; let path: String; let date: String?; let size: Int }

    private static let row = try! NSRegularExpression(pattern: #"<a href="([^"]+)">([^<]+)</a>\s*<td>[^<]*<td>([^<]*)<td[^>]*>(\d*)"#)
    /// Parses archive.org’s “files inside this disc image” page.
    static func parseListing(_ html: String) -> [ListingRow] {
        let ns = html as NSString
        return row.matches(in: html, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            var href = ns.substring(with: m.range(at: 1))
            if href.hasPrefix("//") { href = "https:" + href }
            guard let u = URL(string: href.replacingOccurrences(of: "&amp;", with: "&")), trusted(u) else { return nil }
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
        func rawScore(_ e: RemoteDisc.Entry) -> Int {
            let dir = (e.path as NSString).deletingLastPathComponent.uppercased()
            let desc = describe(e, disc, lists: lists).uppercased()
            var s = 4 * words.filter { dir.contains($0) }.count + words.filter { desc.contains($0) }.count
            // BBS catalogs note picture sizes like "(536*188*2)": a sure sign of clipart.
            if desc.range(of: #"\d+\s*[*X]\s*\d+"#, options: .regularExpression) != nil { s += 6 }
            s -= 3 * programs.filter { dir.contains($0) || desc.contains($0) }.count
            return s
        }
        let small = zips.filter { $0.file.size <= 3_000_000 }
        let scores = small.map(rawScore)            // once per ZIP, not once per comparison
        return small.indices.sorted { (scores[$0], -small[$0].file.size) > (scores[$1], -small[$1].file.size) }.map { small[$0] }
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

// MARK: - Fetching just ahead of the scroll

/// Downloads the next pictures below the ones on screen, three at a time, so they're there when you scroll.
/// A new request replaces the old list: only what's just ahead matters.
final class RemotePrefetcher: @unchecked Sendable {
    static let shared = RemotePrefetcher()
    private let lock = NSLock()
    private var wanted: [RemoteFile] = []
    private var running = 0

    func want(_ files: [RemoteFile]) {
        lock.lock()
        wanted = files.filter { !ArchiveOrg.isCached($0) }
        let start = max(0, min(3, wanted.count) - running)
        running += start
        lock.unlock()
        for _ in 0..<start { DispatchQueue.global(qos: .utility).async { self.work() } }
    }

    func stop() { lock.lock(); wanted = []; lock.unlock() }

    private func work() {
        while true {
            lock.lock()
            guard !wanted.isEmpty else { running -= 1; lock.unlock(); return }
            let f = wanted.removeFirst()
            lock.unlock()
            if !ArchiveOrg.isCached(f) { _ = try? ArchiveOrg.data(f) }
        }
    }
}

