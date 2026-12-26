import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum ItemSource: Hashable {
    case zip(URL, ZipEntry, shift: Int)
    case file(URL)
    case pdf(URL, page: Int)    // one page of a PDF on this Mac
    case remote(RemoteFile)
    case page(PageRef)          // a scanned page, or a piece of one
}

struct ClipItem: Identifiable, Hashable {
    let id: String              // stable: path relative to disc root (+ "::" + entry name)
    let area: String
    let source: ItemSource
    let name: String
    let container: String       // archive name, or folder for loose files
    let description: String
    let format: ImageFormat
    let width: Int
    let height: Int
    let colors: Int?
    let frames: Int
    let subject: String?

    var isAnimated: Bool { frames > 1 }
    /// Date the file was saved, from the ZIP directory or the file system (provenance, not a guess).
    var savedDate: String? {
        switch source {
        case .zip(_, let e, _): return e.dateString
        case .remote(let f): return f.date
        case .page(let p): return p.year
        case .file(let u), .pdf(let u, _):
            guard let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return nil }
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
        }
    }
    var baseName: String { (name as NSString).deletingPathExtension }
    var isRemote: Bool { switch source { case .remote, .page: return true; default: return false } }
    /// A whole scanned page: paper and all, so nothing is cut away from it.
    var isWholePage: Bool { page.map { $0.cut == nil } ?? false }
    /// Where it is on archive.org, for pictures found in the piles.
    var link: URL? {
        if let p = page { return p.link }
        guard id.hasPrefix("dug::"), let i = id.dropFirst(5).split(separator: "/").first else { return nil }
        return URL(string: "https://archive.org/details/\(i)")
    }
    var page: PageRef? { if case .page(let p) = source { return p }; return nil }
    /// Ready to show without going online.
    var isLocal: Bool { switch source { case .remote(let f): return ArchiveOrg.isCached(f); case .page(let p): return p.isLocal; default: return true } }

    func loadData(prefix: Int? = nil) throws -> Data { try ItemProbe.load(source, prefix: prefix) }

    /// File size as stored (known before downloading for archive.org pictures).
    var byteSize: Int? {
        switch source {
        case .remote(let f): return f.size > 0 ? f.size : nil
        case .page: return nil
        case .zip(_, let e, _): return e.uncompressedSize
        case .file(let u): return (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        case .pdf: return nil
        }
    }

    private static let junkNames = ["SPACER", "BLANK", "CLEAR", "TRANSPAR", "PIXEL", "1X1", "SHIM", "EMPTY", "NOTHING"]
    /// Junk that can be told from the listing alone, so it is never downloaded: spacers, 1×1 pixels and the like.
    var junkByListing: Bool {
        if let n = byteSize, n < 100 { return true }
        let b = baseName.uppercased()
        return Self.junkNames.contains { b.hasPrefix($0) } || b == "DOT" || b == "LINE"
    }
    /// Junk once the size is known: crumbs, and thin divider lines.
    var junkBySize: Bool {
        guard width > 0, height > 0 else { return false }
        let lo = min(width, height), hi = max(width, height)
        return hi < 16 || lo < 4 || (hi >= 12 * lo && lo < 24)
    }

    /// Decodes this picture. Remote pictures not yet fetched only have a format guessed from the extension, so check the bytes.
    func decode(_ data: Data) -> CGImage? {
        if let cg = ImageDecoder.decode(data, format: format) { return cg }
        guard isRemote, let real = ImageFormat.sniff(data, ext: (name as NSString).pathExtension.lowercased()), real != format else { return nil }
        return ImageDecoder.decode(data, format: real)
    }

    var containerURL: URL {
        switch source { case .zip(let u, _, _): return u; case .file(let u), .pdf(let u, _): return u; case .remote(let f): return ArchiveOrg.cachedURL(f.url); case .page(let p): return p.cut == nil ? ArchiveOrg.cachedURL(p.file(width: nil).url) : p.cutFile }
    }

    var colorDescription: String {
        guard let c = colors else { return "—" }
        switch c {
        case 2: return "Monochrome"
        case ...256: return "\(c) colors"
        default: return "True color"
        }
    }
}

// MARK: - Scanning

enum DiscScanner {
    struct Result { var areas: [DiscArea]; var items: [ClipItem]; var archiveCount: Int }

    struct Candidate {
        let id, area, name, container, description: String
        let ext: String
        let source: ItemSource
        let size: Int
    }

    static func cleanName(_ s: String) -> String {
        // ISO 9660 version suffixes like "FILE.GIF;1"
        if let r = s.range(of: ";", options: .backwards), Int(s[r.upperBound...]) != nil { return String(s[..<r.lowerBound]) }
        return s
    }

    /// Reads a picture's header to learn its real format, size and colours.
    static func probe(_ c: Candidate) -> ClipItem? {
        autoreleasepool {
            let prefix: Int? = (c.ext == "fli" || c.ext == "flc" || c.size > 4_000_000 && !ImageFormat.readWhole.contains(c.ext) && !ImageFormat.more.contains(c.ext)) ? 4096 : nil
            guard let tmp = try? ItemProbe.load(c.source, prefix: prefix),
                  let fmt = ImageFormat.sniff(tmp, ext: c.ext),
                  let info = ImageDecoder.probe(tmp, format: fmt), max(info.width, info.height) <= (fmt == .psd ? 30_000 : 16384) else { return nil }
            return ClipItem(id: c.id, area: c.area, source: c.source, name: c.name, container: c.container,
                            description: c.description, format: fmt, width: info.width, height: info.height,
                            colors: info.colors, frames: info.frames,
                            subject: SubjectClassifier.subject(for: c.name) ?? SubjectClassifier.subject(for: c.container))
        }
    }

    /// What the app can read in a pile of chosen files.
    static func readable(_ u: URL) -> Bool {
        let e = u.pathExtension.lowercased()
        return e == "zip" || ImageFormat.localExtensions.contains(e)
    }
    /// The folder all these files are in, however far up.
    static func commonFolder(_ files: [URL]) -> URL {
        var c = files.first?.standardizedFileURL.deletingLastPathComponent().pathComponents ?? ["/"]
        for f in files { c = zip(c, f.standardizedFileURL.pathComponents).prefix { $0 == $1 }.map(\.0) }
        return URL(fileURLWithPath: NSString.path(withComponents: c.isEmpty ? ["/"] : c), isDirectory: true)
    }

    /// Everything in a folder, or only the files (and folders) given.
    static func scan(root: URL, files: [URL]? = nil, progress: @escaping (Double, String) -> Void) -> Result {
        let fm = FileManager.default
        var zips: [URL] = [], loose: [URL] = []
        var catalogs: [String: [String: String]] = [:]   // dir path -> descriptions
        var areaTable: [String: String] = [:]
        var global: [String: String] = [:]

        func note(_ u: URL) {
            let name = cleanName(u.lastPathComponent).uppercased()
            let ext = (name as NSString).pathExtension.lowercased()
            if ext == "zip" { zips.append(u) }
            else if ImageFormat.localExtensions.contains(ext) { loose.append(u) }
            else if name == "FILES.BBS" || name == "FILES.LST" || name == "DESCRIPT.ION" {
                if let t = Catalog.readText(u) { catalogs[u.deletingLastPathComponent().path, default: [:]].merge(Catalog.parseFileList(t)) { a, _ in a } }
            } else if name == "FILES.ALL", u.deletingLastPathComponent() == root {
                if let t = Catalog.readText(u) { global = Catalog.parseFileList(t) }
            } else if name == "INFO.TXT", u.deletingLastPathComponent() == root {
                if let t = Catalog.readText(u) { areaTable = Catalog.parseAreaTable(t) }
            }
        }
        func walk(_ folder: URL) {
            let en = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
            while let u = en?.nextObject() as? URL { note(u) }
        }
        if let files {
            for u in files { if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { walk(u) } else { note(u) } }
        } else { walk(root) }

        func relative(_ u: URL) -> [String] {
            let r = u.standardizedFileURL.pathComponents, b = root.standardizedFileURL.pathComponents
            return Array(r.dropFirst(b.count)).map(cleanName)
        }
        func area(_ u: URL) -> String { let r = relative(u); return r.count > 1 ? r[0].uppercased() : "Top Level" }
        func describe(_ u: URL) -> String {
            let key = cleanName(u.lastPathComponent).uppercased()
            return catalogs[u.deletingLastPathComponent().path]?[key] ?? global[key] ?? ""
        }

        var candidates: [Candidate] = []
        for (n, z) in zips.enumerated() {
            if n % 50 == 0 { progress(0.3 * Double(n) / Double(max(1, zips.count)), "Reading archive \(n + 1) of \(zips.count)…") }
            guard let (entries, shift) = try? ZipArchive.entries(at: z) else { continue }
            let rel = relative(z).joined(separator: "/")
            let desc = describe(z)
            for e in entries where !e.name.hasSuffix("/") && e.uncompressedSize > 16 {
                let ext = (e.name as NSString).pathExtension.lowercased()
                guard ImageFormat.localExtensions.contains(ext) else { continue }
                candidates.append(Candidate(id: rel + "::" + e.name, area: area(z), name: (e.name as NSString).lastPathComponent.uppercased(),
                                            container: cleanName(z.lastPathComponent).uppercased(), description: desc,
                                            ext: ext, source: .zip(z, e, shift: shift), size: e.uncompressedSize))
            }
        }
        for u in loose {
            let ext = (cleanName(u.lastPathComponent) as NSString).pathExtension.lowercased()
            let size = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let r = relative(u)
            let pages = ext == "pdf" ? Paper.count(u) : 1
            if pages > 1 {
                let name = cleanName(u.lastPathComponent).uppercased(), stem = (name as NSString).deletingPathExtension
                for n in 0..<min(pages, 400) {
                    candidates.append(Candidate(id: r.joined(separator: "/") + "#\(n + 1)", area: area(u), name: "\(stem) P\(n + 1).PDF", container: name,
                                                description: describe(u), ext: ext, source: .pdf(u, page: n), size: size / pages))
                }
                continue
            }
            candidates.append(Candidate(id: r.joined(separator: "/"), area: area(u), name: cleanName(u.lastPathComponent).uppercased(),
                                        container: r.dropLast().joined(separator: "/").uppercased(), description: describe(u),
                                        ext: ext, source: .file(u), size: size))
        }

        // Probe headers in parallel to learn format, dimensions and colors.
        var probed = [ClipItem?](repeating: nil, count: candidates.count)
        let lock = NSLock()
        var done = 0
        let total = candidates.count
        DispatchQueue.concurrentPerform(iterations: total) { i in
            let item = probe(candidates[i])
            lock.lock()
            probed[i] = item
            done += 1
            let d = done
            lock.unlock()
            if d % 25 == 0 { progress(0.3 + 0.7 * Double(d) / Double(max(1, total)), "Inspecting image \(d) of \(total)…") }
        }
        let items = probed.compactMap { $0 }

        var counts: [String: Int] = [:]
        for i in items { counts[i.area, default: 0] += 1 }
        let areas = counts.keys.sorted().map { DiscArea(id: $0, description: areaTable[$0], count: counts[$0]!) }
        return Result(areas: areas, items: items, archiveCount: zips.count)
    }
}

enum ItemProbe {
    static func load(_ s: ItemSource, prefix: Int?) throws -> Data {
        switch s {
        case .zip(let url, let entry, let shift): return try ZipArchive.extract(entry, shift: shift, from: url, prefix: prefix)
        case .page(let p): return try p.data()
        case .remote(let f): return try ArchiveOrg.data(f)   // whole file: they are small, and it gets cached
        case .pdf(let url, let n): return try Paper.single(url, page: n)
        case .file(let url):
            if let prefix, let h = try? FileHandle(forReadingFrom: url) {
                defer { try? h.close() }
                return (try? h.read(upToCount: prefix)) ?? Data()
            }
            return try Data(contentsOf: url)
        }
    }
}

// MARK: - Disc images

enum DiscImageMounter {
    static func attach(_ url: URL) throws -> URL {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        p.arguments = ["attach", "-readonly", "-nobrowse", "-noverify", "-noautoopen", "-plist", url.path]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let ents = plist["system-entities"] as? [[String: Any]],
              let mp = ents.compactMap({ $0["mount-point"] as? String }).first else {
            let msg = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: "ClipDisc", code: 1, userInfo: [NSLocalizedDescriptionKey: msg.isEmpty ? "No readable volume found" : msg])
        }
        return URL(fileURLWithPath: mp)
    }

    static func detach(_ mount: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        p.arguments = ["detach", "-quiet", mount.path]
        try? p.run()
    }
}
