import Foundation
import Compression
import CoreGraphics
import ImageIO

// Scanned zines, magazines and books on archive.org: one issue, its pages, and the pictures on them.
// Two small files per issue say which words are on which page, so nothing big is downloaded to look inside.

/// One page of a scanned issue, or a piece cut from it.
struct PageRef: Hashable, Codable, Sendable {
    /// A piece of the page, as fractions of its width and height, from the top left.
    struct Cut: Hashable, Codable, Sendable {
        var x, y, w, h: Double
        var area: Double { w * h }
        func rect(_ width: Int, _ height: Int) -> CGRect {
            CGRect(x: x * Double(width), y: y * Double(height), width: w * Double(width), height: h * Double(height)).integral
                .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }
    let issue: String       // archive.org item
    let doc: String         // the scan inside the item (an item can hold several issues)
    let leaf: Int
    let title: String
    let year: String?
    var cut: Cut?

    var id: String {
        "scan::\(issue)/\(doc)/\(leaf)" + (cut.map { String(format: "#%.4f,%.4f,%.4f,%.4f", $0.x, $0.y, $0.w, $0.h) } ?? "")
    }
    /// The page as a picture: `width` pixels wide, or as scanned.
    func file(width: Int?) -> RemoteFile {
        RemoteFile(url: ArchiveOrg.downloadURL(issue, "\(doc)/page/leaf\(leaf)" + (width.map { "_w\($0)" } ?? "") + ".jpg"), size: 0, date: year)
    }
    /// Where the finished piece is kept once cut.
    var cutFile: URL { ArchiveOrg.cachedURL(URL(string: "clipdisc://cut/" + ArchiveOrg.encode(id) + ".png")!) }
    var isLocal: Bool { cut == nil ? ArchiveOrg.isCached(file(width: nil)) : FileManager.default.fileExists(atPath: cutFile.path) }
    var link: URL { URL(string: "https://archive.org/details/\(issue)/\(ArchiveOrg.encode(doc))/page/leaf\(leaf)") ?? URL(string: "https://archive.org/details/\(issue)")! }
    var place: String { [title, year, "page \(leaf + 1)"].compactMap { $0 }.joined(separator: ", ") }

    var item: ClipItem {
        var short = title.replacingOccurrences(of: #"[/:\\\n]+"#, with: " ", options: .regularExpression)
        if short.count > 40 { short = short.prefix(39).trimmingCharacters(in: .whitespaces) + "…" }
        return ClipItem(id: id, area: "Scanned pages", source: .page(self), name: "\(short) p\(leaf + 1)" + (cut == nil ? ".jpg" : " cut.png"),
                        container: place, description: "", format: cut == nil ? .jpeg : .png, width: 0, height: 0, colors: nil, frames: 1, subject: nil)
    }
    /// The page behind a kept picture's name, so a zine can be opened again from Kept.
    init?(id: String) {
        guard id.hasPrefix("scan::") else { return nil }
        let two = id.dropFirst(6).split(separator: "#", maxSplits: 1).map(String.init)
        guard let path = two.first else { return nil }
        let c = path.components(separatedBy: "/")
        guard c.count >= 3, let leaf = Int(c.last!) else { return nil }
        let k = Scans.known(c[0]), doc = c.dropFirst().dropLast().joined(separator: "/")
        let cut = two.count > 1 ? two[1].split(separator: ",").compactMap { Double($0) } : []
        let made = k.flatMap { i in i.docs.first { $0.name == doc }.map { i.ref($0, leaf) } }
        self.init(issue: c[0], doc: doc, leaf: leaf, title: made?.title ?? doc.replacingOccurrences(of: "_", with: " "), year: made?.year,
                  cut: cut.count == 4 ? Cut(x: cut[0], y: cut[1], w: cut[2], h: cut[3]) : nil)
    }
    init(issue: String, doc: String, leaf: Int, title: String, year: String?, cut: Cut? = nil) {
        self.issue = issue; self.doc = doc; self.leaf = leaf; self.title = title; self.year = year; self.cut = cut
    }
    func with(cut c: Cut?) -> PageRef { var p = self; p.cut = c; return p }
    func turned(by n: Int) -> PageRef { PageRef(issue: issue, doc: doc, leaf: max(0, leaf + n), title: title, year: year, cut: nil) }

    /// Full size: the page as scanned, or the piece cut from it.
    func data() throws -> Data {
        guard let cut else { return try ArchiveOrg.data(file(width: nil)) }
        if let d = try? Data(contentsOf: cutFile) { return d }
        guard let page = Self.decode(try ArchiveOrg.data(file(width: nil))), let piece = page.cropping(to: cut.rect(page.width, page.height)),
              let png = Imaging.pngData(piece) else { throw ArchiveError("That page couldn’t be read.") }
        try? png.write(to: cutFile, options: .atomic)
        return png
    }
    /// Quick and small, for the wall.
    func small() -> CGImage? {
        guard let page = preview() else { return nil }
        guard let cut else { return page }
        return page.cropping(to: cut.rect(page.width, page.height))
    }
    /// The whole page, small.
    func preview() -> CGImage? { (try? ArchiveOrg.data(file(width: 800))).flatMap(Self.decode) }
    static func decode(_ d: Data) -> CGImage? {
        CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }
}

/// What the app knows about an item with scans, kept so it opens at once the next time.
struct Issue: Codable, Sendable {
    struct Doc: Codable, Sendable {
        let name: String
        let index: Bool         // has the small word index
        let xmlSize: Int?       // older scans: one bigger file with all words
    }
    let id: String
    let title: String
    let year: String?
    let rights: String?
    let pages: Int?
    let docs: [Doc]
    let pictures: [String]      // single images in the item

    func ref(_ doc: Doc, _ leaf: Int) -> PageRef {
        // An item with many issues is best named after the file.
        PageRef(issue: id, doc: doc.name, leaf: leaf, title: (docs.count > 1 ? doc.name.replacingOccurrences(of: "_", with: " ") : title).split(whereSeparator: \.isWhitespace).joined(separator: " "), year: year)
    }
}

struct PageText: Sendable {
    let leaf: Int
    let text: String
}

enum Scans {
    private static var folder: URL {
        let u = ArchiveOrg.cacheRoot.appendingPathComponent("issues", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// An issue opened before, without going online.
    static func known(_ id: String) -> Issue? {
        (try? Data(contentsOf: folder.appendingPathComponent(id + ".json"))).flatMap { try? JSONDecoder().decode(Issue.self, from: $0) }
    }

    static func issue(_ id: String) throws -> Issue {
        let local = folder.appendingPathComponent(id + ".json")
        if let i = known(id) { return i }
        guard let meta = try JSONSerialization.jsonObject(with: ArchiveOrg.get(URL(string: "https://archive.org/metadata/\(id)")!, timeout: 25)) as? [String: Any],
              let files = meta["files"] as? [[String: Any]], let md = meta["metadata"] as? [String: Any] else { throw ArchiveError("“\(id)” wasn’t found on archive.org.") }
        func text(_ k: String) -> String? { (md[k] as? String) ?? (md[k] as? [String])?.first }
        if text("access-restricted-item") == "true" { throw ArchiveError("“\(id)” is a lending-library book.") }
        ArchiveOrg.learnServer(id: id, meta: meta, containers: [])
        var sizes: [String: Int] = [:]
        for f in files { if let n = f["name"] as? String { sizes[n] = Int(f["size"] as? String ?? "") ?? 0 } }
        var docs: [Issue.Doc] = [], pictures: [String] = []
        for f in files {
            guard let n = f["name"] as? String else { continue }
            if n.hasSuffix("_jp2.zip") || n.hasSuffix("_jp2.tar") {
                let base = String(n.dropLast(8))
                docs.append(.init(name: base, index: sizes[base + "_hocr_pageindex.json.gz"] != nil && sizes[base + "_hocr_searchtext.txt.gz"] != nil, xmlSize: sizes[base + "_djvu.xml"]))
            } else if f["source"] as? String == "original", ["jpg", "jpeg", "png", "gif"].contains((n as NSString).pathExtension.lowercased()),
                      !n.hasPrefix("__ia"), let s = sizes[n], s > 8_000, s < 25_000_000 { pictures.append(n) }
        }
        let i = Issue(id: id, title: text("title") ?? id, year: (text("date") ?? text("year")).map { String($0.prefix(4)) }, rights: text("rights") ?? text("licenseurl"),
                      pages: text("imagecount").flatMap(Int.init), docs: docs, pictures: Array(pictures.prefix(200)))
        if let d = try? JSONEncoder().encode(i) { try? d.write(to: local, options: .atomic) }
        return i
    }

    /// How many pages an issue has, if anyone knows.
    static func count(_ p: PageRef) -> Int? {
        guard let i = try? issue(p.issue) else { return nil }
        if i.docs.count == 1, let n = i.pages { return n }      // an item with many issues only counts them all together
        guard let d = i.docs.first(where: { $0.name == p.doc }), let last = pages(i, d).map(\.leaf).max() else { return nil }
        return last + 1
    }

    private static func fetch(_ i: Issue, _ name: String) throws -> Data {
        try ArchiveOrg.data(RemoteFile(url: ArchiveOrg.downloadURL(i.id, name), size: 0, date: nil))
    }

    /// The words on every page. Empty when the scan was never read.
    static func pages(_ i: Issue, _ d: Issue.Doc) -> [PageText] {
        if d.index {
            var a: Data?, b: Data?
            DispatchQueue.concurrentPerform(iterations: 2) { n in
                let r = (try? fetch(i, d.name + (n == 0 ? "_hocr_pageindex.json.gz" : "_hocr_searchtext.txt.gz"))).flatMap(gunzip)
                if n == 0 { a = r } else { b = r }
            }
            if let a, let b, let idx = try? JSONSerialization.jsonObject(with: a) as? [[Int]] {
                let s = Array(String(decoding: b, as: UTF8.self).unicodeScalars)
                return idx.enumerated().compactMap { n, r in
                    guard r.count >= 2, r[0] >= 0, r[1] >= r[0], r[1] <= s.count else { return nil }
                    var v = String.UnicodeScalarView(); v.append(contentsOf: s[r[0]..<r[1]])
                    return PageText(leaf: n, text: String(v))
                }
            }
        }
        if let n = d.xmlSize, n < 5_000_000, let x = try? fetch(i, d.name + "_djvu.xml") {
            return String(decoding: x, as: UTF8.self).components(separatedBy: "<OBJECT").dropFirst().enumerated().map { n, page in
                var out = ""
                for w in page.components(separatedBy: "<WORD").dropFirst() {
                    if let a = w.firstIndex(of: ">"), let b = w[a...].range(of: "</WORD>") { out += w[w.index(after: a)..<b.lowerBound] + " " }
                }
                return PageText(leaf: n, text: out)
            }
        }
        return []
    }

    static func gunzip(_ d: Data) -> Data? {
        let b = [UInt8](d)
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b else { return nil }
        var o = 10
        if b[3] & 4 != 0 { o += 2 + Int(b[o]) + Int(b[o + 1]) << 8 }
        for flag: UInt8 in [8, 16] where b[3] & flag != 0 { while o < b.count && b[o] != 0 { o += 1 }; o += 1 }
        if b[3] & 2 != 0 { o += 2 }
        guard o < b.count - 8 else { return nil }
        // The last four bytes say how much is inside. The words of the thickest book are a few megabytes.
        let e = b.count - 4, packed = b.count - 8 - o
        var size = 0
        for k in 0..<4 { size |= Int(b[e + k]) << (8 * k) }
        guard size > 0, size <= 128 << 20, size <= (packed + 1) * ZipArchive.tightest else { return nil }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { to in b.withUnsafeBufferPointer { from in
            compression_decode_buffer(to.bindMemory(to: UInt8.self).baseAddress!, size, from.baseAddress! + o, packed, nil, COMPRESSION_ZLIB)
        } }
        return written == size ? out : nil
    }
}

// MARK: - Piles

/// Somewhere to dig. The seven built in, and your own, which can be handed to someone else as a small file.
struct Pile: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case pages, discs, images }
    var id = UUID().uuidString
    var name: String
    var collections: [String] = []
    var subjects: [String] = []
    var leaveOut: [String] = []
    var kind = Kind.pages

    static let clipArt = Pile(id: "clipart", name: "CLIP ART", kind: .discs)      // the disc that is open
    /// What CLIP ART digs in on archive.org when you search: every clip art disc, and single drawings.
    static let clipArtDiscs = Pile(id: "clipart-discs", name: "CLIP ART", collections: ["photoclipart"], subjects: ["clipart", "clip art"], kind: .discs)
    static let clipArtImages = Pile(id: "clipart-images", name: "CLIP ART", subjects: ["clipart", "clip art", "engraving", "illustration", "drawing", "woodcut"], kind: .images)
    static let builtIn: [Pile] = [
        Pile(id: "zines", name: "ZINES", collections: ["zines"]),
        Pile(id: "magazines", name: "MAGAZINES", collections: ["magazine_rack"]),
        Pile(id: "comics", name: "COMICS", collections: ["comics"]),
        clipArt,
        Pile(id: "fringe", name: "FRINGE", collections: ["ufonewsletters", "folkscanomy_occult", "folkscanomy_fringe"], subjects: ["occult", "paranormal", "ufo"]),
        Pile(id: "catalogues", name: "CATALOGUES", collections: ["catalogs"]),
        Pile(id: "oddbooks", name: "ODD BOOKS", collections: ["folkscanomy_miscellaneous"]),
    ]

    var isEmpty: Bool { collections.isEmpty && subjects.isEmpty }

    /// What to ask archive.org's catalogue: things anyone may open, in a form the app can read.
    var query: String {
        func quoted(_ s: String) -> String { "\"" + ArchiveOrg.cleanQuery(s.replacingOccurrences(of: "\"", with: " ")) + "\"" }
        var any: [String] = []
        if !collections.isEmpty { any.append("collection:(" + collections.map(ArchiveOrg.cleanQuery).joined(separator: " OR ") + ")") }
        if !subjects.isEmpty { any.append("subject:(" + subjects.map(quoted).joined(separator: " OR ") + ")") }
        var q = "(" + any.joined(separator: " OR ") + ")"
        switch kind {
        case .pages: q += " AND format:\"Single Page Processed JP2 ZIP\""
        case .discs: q += " AND mediatype:software AND format:(\"ISO Image\" OR ZIP)"
        case .images: q += " AND mediatype:image"
        }
        q += " AND -access-restricted-item:true AND -collection:(no-preview OR loggedin OR inlibrary)"
        for w in leaveOut { q += " AND NOT " + quoted(w) }      // one by one: archive.org finds nothing at all for -("one word")
        return q
    }
}

extension ArchiveOrg {
    /// One issue worth opening, and why.
    struct Lead: Sendable, Codable { let id: String; let doc: String?; let title: String }

    /// Issues whose title or description has the word; with no word, a random handful.
    static func leads(_ pile: Pile, word: String, page: Int, rows: Int = 40, sort: String? = nil) throws -> [Lead] {
        var q = pile.query
        let w = cleanQuery(word.replacingOccurrences(of: "\"", with: " "))
        if !w.isEmpty { q += " AND (" + (w.contains(" ") ? "\"\(w)\"" : w) + ")" }
        return try catalogue(q, fields: ["identifier", "title"], rows: rows, page: page, sort: sort, handful: w.isEmpty && sort == nil).compactMap { d in
            guard let id = d["identifier"] as? String else { return nil }
            return Lead(id: id, doc: nil, title: (d["title"] as? String) ?? (d["title"] as? [String])?.first ?? id)
        }
    }

    /// One page of answers from archive.org's catalogue. A `handful` comes from anywhere: archive.org's own random order stays the same for hours,
    /// so the page is picked by chance too.
    static func catalogue(_ q: String, fields: [String], rows: Int, page: Int, sort: String?, handful: Bool) throws -> [[String: Any]] {
        func ask(_ n: Int) throws -> (docs: [[String: Any]], total: Int) {
            var parts = ["q=" + encode(q)] + fields.map { "fl%5B%5D=" + $0 } + ["rows=\(rows)", "page=\(n)", "output=json"]
            if let s = sort ?? (handful ? "random" : nil) { parts.append("sort%5B%5D=" + encode(s)) }
            let d = try get(URL(string: "https://archive.org/advancedsearch.php?" + parts.joined(separator: "&"))!, timeout: 30)
            guard let r = (try JSONSerialization.jsonObject(with: d) as? [String: Any])?["response"] as? [String: Any] else { throw ArchiveError("archive.org’s search didn’t answer as expected.") }
            return (r["docs"] as? [[String: Any]] ?? [], r["numFound"] as? Int ?? 0)
        }
        guard handful else { return try ask(page).docs }
        let a = try ask(Int.random(in: 1...max(1, 9000 / rows)))        // archive.org shows the first 10,000 of anything
        if !a.docs.isEmpty || a.total == 0 { return a.docs }
        return try ask(Int.random(in: 1...((a.total - 1) / rows + 1))).docs
    }

    /// How many issues, discs or images a pile holds.
    static func count(_ pile: Pile) throws -> Int {
        let d = try get(URL(string: "https://archive.org/advancedsearch.php?q=" + encode(pile.query) + "&fl%5B%5D=identifier&rows=0&output=json")!, timeout: 30)
        return ((try JSONSerialization.jsonObject(with: d) as? [String: Any])?["response"] as? [String: Any])?["numFound"] as? Int ?? 0
    }

    /// Issues with the word printed inside them. Slow the first time (up to half a minute), so answers are kept for a week.
    static func printed(_ pile: Pile, word: String, page: Int, stop: Atomic<Bool>) throws -> [Lead] {
        let w = cleanQuery(word.replacingOccurrences(of: "\"", with: " "))
        guard !w.isEmpty, !pile.isEmpty else { return [] }
        let filter: [String: Any] = pile.collections.isEmpty ? ["subject": Dictionary(uniqueKeysWithValues: Set(pile.subjects).map { ($0, "inc") })]
            : ["collection": Dictionary(uniqueKeysWithValues: Set(pile.collections).map { ($0, "inc") })]
        let f = String(decoding: try JSONSerialization.data(withJSONObject: filter, options: .sortedKeys), as: UTF8.self)
        let url = URL(string: "https://archive.org/services/search/beta/page_production/?service_backend=fts&user_query=" + encode(w.contains(" ") ? "\"\(w)\"" : w)
            + "&hits_per_page=60&page=\(page)&aggregations=false&filter_map=" + encode(f))!
        let local = cachedURL(url).appendingPathExtension("leads")
        if let a = try? FileManager.default.attributesOfItem(atPath: local.path)[.modificationDate] as? Date, a.timeIntervalSinceNow > -7 * 86400,
           let d = try? Data(contentsOf: local), let l = try? JSONDecoder().decode([Lead].self, from: d) { return l }
        let data = try wait(for: URLRequest(url: url, timeoutInterval: 60), stop: stop)
        guard let body = ((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["response"] as? [String: Any])?["body"] as? [String: Any],
              let hits = (body["hits"] as? [String: Any])?["hits"] as? [[String: Any]] else { throw ArchiveError("archive.org’s text search didn’t answer as expected.") }
        let leads = hits.compactMap { h -> Lead? in
            guard let f = h["fields"] as? [String: Any], let id = f["identifier"] as? String else { return nil }
            let closed = Set((f["collection"] as? [String]) ?? []).intersection(["inlibrary", "no-preview", "loggedin", "printdisabled"])
            return closed.isEmpty ? Lead(id: id, doc: f["file_basename"] as? String, title: f["title"] as? String ?? id) : nil
        }
        if let d = try? JSONEncoder().encode(leads) { try? d.write(to: local, options: .atomic) }
        return leads
    }

    private static func wait(for request: URLRequest, stop: Atomic<Bool>) throws -> Data {
        var req = request
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: (Data?, URLResponse?, Error?) = (nil, nil, nil)
        let task = URLSession.shared.dataTask(with: req) { d, r, e in result = (d, r, e); sem.signal() }
        task.resume()
        while sem.wait(timeout: .now() + 0.25) == .timedOut { if stop.get() || task.countOfBytesReceived > largest { task.cancel() } }
        let code = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard let d = result.0, code == 200 else { throw result.2 ?? ArchiveError("archive.org answered with error \(code).") }
        return d
    }
}
