import Foundation

/// Where a file lies inside a disc image on archive.org, so it can be fetched without the rest of the disc.
struct Slice: Hashable, Codable, Sendable {
    let image: URL
    let runs: [Int]         // start, length, start, length… counted in the disc's own bytes
    let raw: Int?           // raw CD sectors (2352 bytes): where the 2048 bytes of data begin in each

    var start: Int { runs.first ?? 0 }

    /// The stretch of the image file that holds these bytes of the disc.
    static func span(_ at: Int, _ n: Int, raw: Int?) -> Range<Int> {
        raw == nil ? at..<(at + n) : (at / 2048 * 2352)..<(((at + n - 1) / 2048 + 1) * 2352)
    }
    /// Takes these bytes of the disc out of a piece of the image file that begins at `base`.
    static func take(_ at: Int, _ n: Int, raw: Int?, from d: Data, base: Int) -> Data? {
        guard n > 0 else { return Data() }
        guard let raw else {
            let a = at - base
            return a >= 0 && a + n <= d.count ? d.subdata(in: (d.startIndex + a)..<(d.startIndex + a + n)) : nil
        }
        var out = Data(capacity: n), p = at, left = n
        while left > 0 {
            let inside = p % 2048, m = min(left, 2048 - inside), a = p / 2048 * 2352 + raw + inside - base
            guard a >= 0, a + m <= d.count else { return nil }
            out.append(d.subdata(in: (d.startIndex + a)..<(d.startIndex + a + m)))
            p += m; left -= m
        }
        return out
    }
    func fetch() throws -> Data {
        guard stride(from: 1, to: runs.count, by: 2).allSatisfy({ (0...ArchiveOrg.largest).contains(runs[$0]) }),
              stride(from: 1, to: runs.count, by: 2).reduce(0, { $0 + runs[$1] }) <= ArchiveOrg.largest else { throw ArchiveError("This file is too large to fetch from inside a disc.") }
        var out = Data()
        for i in stride(from: 0, to: runs.count - 1, by: 2) where runs[i + 1] > 0 {
            let s = Slice.span(runs[i], runs[i + 1], raw: raw)
            guard let d = Slice.take(runs[i], runs[i + 1], raw: raw, from: try ArchiveOrg.range(image, s), base: s.lowerBound) else { throw ArchiveError("The disc ends too early.") }
            out.append(d)
        }
        return out
    }
}

/// Reads the list of files on a disc image straight from archive.org, a few pieces at a time.
/// Knows CD-ROMs (ISO 9660, also as raw .bin copies), Macintosh discs (HFS and HFS+) and PC floppies.
final class DiscImage {
    struct File { let path: String; let size: Int; let runs: [Int]; var date: String? }

    let url: URL
    private(set) var raw: Int?
    private let bytes: (Range<Int>) throws -> Data
    private var pieces: [Int: Data] = [:]
    private static let piece = 256 * 1024
    private var fetched = 0

    init(url: URL, bytes: ((Range<Int>) throws -> Data)? = nil) throws {
        self.url = url
        self.bytes = bytes ?? { try ArchiveOrg.range(url, $0) }
        let head = try piece(0)
        raw = Self.rawData(head)
    }

    /// Raw copies of a CD keep 2352 bytes for each sector; the data sits behind a small header.
    static func rawData(_ d: Data) -> Int? {
        let sync = Data([0] + [UInt8](repeating: 255, count: 10) + [0])
        guard d.count > 2352 + 16, d.prefix(12) == sync, d.dropFirst(2352).prefix(12) == sync else { return nil }
        return d[d.startIndex + 15] == 2 ? 24 : 16
    }

    func file(_ f: File) -> RemoteFile {
        let u = URL(string: url.absoluteString + "/" + f.path.split(separator: "/").map { ArchiveOrg.encode(String($0)) }.joined(separator: "/")) ?? url
        var r = RemoteFile(url: u, size: f.size, date: f.date)
        r.slice = Slice(image: url, runs: f.runs, raw: raw)
        return r
    }

    // MARK: Bytes

    private func piece(_ n: Int) throws -> Data {
        if let d = pieces[n] { return d }
        guard fetched < 160 else { throw ArchiveError("The list of files on this disc is too long to read from here.") }     // 40 MB of directory: something is wrong
        fetched += 1
        let d = try bytes((n * Self.piece)..<((n + 1) * Self.piece))
        pieces[n] = d
        return d
    }
    /// Fetches several places at once, for the reads that follow.
    private func warm(_ places: [(at: Int, size: Int)]) {
        var want = Set<Int>()
        for p in places where p.size > 0 && p.size < 30_000_000 { let s = Slice.span(p.at, p.size, raw: raw); for k in (s.lowerBound / Self.piece)...((s.upperBound - 1) / Self.piece) where pieces[k] == nil { want.insert(k) } }
        let list = want.sorted().prefix(max(0, 160 - fetched)), lock = NSLock()
        guard list.count > 1 else { return }
        let keys = Array(list)
        var got: [Int: Data] = [:]
        let next = Atomic(0)
        DispatchQueue.concurrentPerform(iterations: min(6, keys.count)) { _ in
            while true {
                let i = next.increment() - 1
                guard i < keys.count else { return }
                if let d = try? bytes((keys[i] * Self.piece)..<((keys[i] + 1) * Self.piece)) { lock.lock(); got[keys[i]] = d; lock.unlock() }
            }
        }
        fetched += got.count
        pieces.merge(got) { a, _ in a }
    }
    private func read(_ at: Int, _ n: Int) throws -> [UInt8] {
        guard at >= 0, n > 0, n < 30_000_000 else { throw ArchiveError("This disc can’t be read.") }
        let s = Slice.span(at, n, raw: raw)
        var all = Data()
        let first = s.lowerBound / Self.piece
        for k in first...((s.upperBound - 1) / Self.piece) { all.append(try piece(k)) }
        guard let d = Slice.take(at, n, raw: raw, from: all, base: first * Self.piece) else { throw ArchiveError("The disc ends too early.") }
        return [UInt8](d)
    }

    // MARK: Files

    /// Every file on the disc. Discs made for both PC and Mac have two lists: the one with more pictures counts.
    func files() -> [File] {
        let good: ([File]) -> Int = { l in l.reduce(0) { let e = ($1.path as NSString).pathExtension.lowercased(); return $0 + (e == "zip" || ImageFormat.candidateExtensions.contains(e) ? 1 : 0) } }
        let pc = (try? iso()) ?? (try? fat()) ?? []
        if good(pc) > 5 { return pc }
        let mac = (try? self.mac()) ?? []
        return good(mac) > good(pc) ? mac : pc
    }

    private func iso() throws -> [File] {
        var root: ArraySlice<UInt8>?, wide = false
        for n in 16..<32 {
            let s = try read(n * 2048, 2048)
            guard String(bytes: s[1..<6], encoding: .ascii) == "CD001" else { break }
            if s[0] == 255 { break }
            if s[0] == 1, root == nil { root = s[156..<190] }
            // The second list has the long names.
            if s[0] == 2, s[88] == 0x25, s[89] == 0x2F, [0x40, 0x43, 0x45].contains(s[90]) { root = s[156..<190]; wide = true }
        }
        guard let root else { throw ArchiveError("Not a CD-ROM.") }
        func le(_ b: ArraySlice<UInt8>, _ o: Int) -> Int { (0..<4).reduce(0) { $0 | Int(b[b.startIndex + o + $1]) << (8 * $1) } }
        var out: [File] = [], seen = Set<Int>()
        var todo: [(at: Int, size: Int, path: String)] = [(le(root, 2), le(root, 10), "")]
        while !todo.isEmpty {
            warm(todo.map { ($0.at * 2048, $0.size) })
            let level = todo; todo = []
            for dir in level {
            guard seen.insert(dir.at).inserted, out.count < 200_000, dir.size > 0, let b = try? read(dir.at * 2048, dir.size) else { if dir.path.isEmpty { throw ArchiveError("No files.") }; continue }
            var p = 0, long: File?
            while p < b.count {
                let len = Int(b[p])
                if len == 0 { p = (p / 2048 + 1) * 2048; continue }       // records don't cross sectors
                guard len >= 34, p + len <= b.count else { break }
                let r = b[p..<(p + len)], n = Int(r[p + 32]); defer { p += len }
                guard 33 + n <= len else { continue }
                let nb = r[(p + 33)..<(p + 33 + n)]
                if n == 1, nb.first! < 2 { continue }                     // this folder, and the one above
                var name = wide ? String(bytes: nb, encoding: .utf16BigEndian) ?? "" : String(bytes: nb, encoding: .isoLatin1) ?? ""
                name = DiscScanner.cleanName(name)
                if name.hasSuffix(".") { name.removeLast() }
                name = name.replacingOccurrences(of: "/", with: "-")
                guard !name.isEmpty else { continue }
                let at = le(r, 2) + Int(r[p + 1]), size = le(r, 10), flags = r[p + 25], path = dir.path + name
                if flags & 2 != 0 { todo.append((at, size, path + "/")); continue }
                let f = File(path: path, size: (long?.size ?? 0) + size, runs: (long?.runs ?? []) + [at * 2048, size],
                             date: r[p + 19] > 0 ? String(format: "%04d-%02d-%02d", 1900 + Int(r[p + 18]), Int(r[p + 19]), Int(r[p + 20])) : nil)
                if flags & 0x80 != 0 { long = f } else { long = nil; out.append(f) }
            }
            }
        }
        return out.sorted { $0.path < $1.path }
    }

    // MARK: Floppies

    private func fat() throws -> [File] {
        let b = try read(0, 512)
        func w(_ b: [UInt8], _ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        let bps = w(b, 11), spc = Int(b[13]), reserved = w(b, 14), fats = Int(b[16]), roots = w(b, 17), size = w(b, 22)
        guard [512, 1024, 2048].contains(bps), spc > 0, spc.nonzeroBitCount == 1, (1...2).contains(fats), (16...1024).contains(roots), (1...256).contains(size) else { throw ArchiveError("Not a floppy.") }
        let total = w(b, 19) > 0 ? w(b, 19) : w(b, 32) | w(b, 34) << 16
        let table = try read(reserved * bps, size * bps), rootAt = (reserved + fats * size) * bps, data = rootAt + (roots * 32 + bps - 1) / bps * bps
        let clusters = (total * bps - data) / (spc * bps), small = clusters < 4085
        func next(_ c: Int) -> Int {
            if !small { return c * 2 + 1 < table.count ? w(table, c * 2) : 0xFFFF }
            let o = c * 3 / 2
            guard o + 1 < table.count else { return 0xFFF }
            return c & 1 == 0 ? w(table, o) & 0xFFF : w(table, o) >> 4
        }
        func runs(_ first: Int, _ size: Int?) -> [Int] {
            var out: [Int] = [], c = first, left = size ?? .max, guardian = 0
            while c >= 2, c < clusters + 2, left > 0, guardian < 70_000 {
                let at = data + (c - 2) * spc * bps, n = min(left, spc * bps)
                if out.count >= 2, out[out.count - 2] + out[out.count - 1] == at { out[out.count - 1] += n } else { out += [at, n] }
                left -= n; c = next(c); guardian += 1
            }
            return out
        }
        var out: [File] = [], seen = Set<Int>()       // a damaged floppy can have a folder inside itself
        func folder(_ b: [UInt8], _ path: String, _ depth: Int) throws {
            for p in stride(from: 0, to: b.count - 31, by: 32) {
                if b[p] == 0 { break }
                let a = b[p + 11]
                if b[p] == 0xE5 || b[p] == 0x2E || a & 0x08 != 0 { continue }
                func text(_ r: Range<Int>) -> String { (String(bytes: b[r], encoding: .isoLatin1) ?? "").trimmingCharacters(in: .whitespaces) }
                let ext = text((p + 8)..<(p + 11)), name = text(p..<(p + 8)) + (ext.isEmpty ? "" : "." + ext), first = w(b, p + 26), d = w(b, p + 24)
                if a & 0x10 != 0 {
                    guard depth < 8, seen.insert(first).inserted else { continue }
                    let r = runs(first, nil); var inside: [UInt8] = []
                    for i in stride(from: 0, to: r.count, by: 2) { inside += try read(r[i], r[i + 1]) }
                    try folder(inside, path + name + "/", depth + 1)
                } else {
                    let size = w(b, p + 28) | w(b, p + 30) << 16
                    out.append(File(path: path + name, size: size, runs: runs(first, size), date: d > 0 ? String(format: "%04d-%02d-%02d", 1980 + d >> 9, d >> 5 & 15, d & 31) : nil))
                }
            }
        }
        try folder(try read(rootAt, roots * 32), "", 0)
        return out
    }

    // MARK: Macintosh

    private func mac() throws -> [File] {
        var starts = [0]
        let head = try read(0, 512)
        if head[0] == 0x45, head[1] == 0x52 {            // "ER": a partition map
            let block = Int(head[2]) << 8 | Int(head[3])
            for step in Set([512, block]) where step >= 512 {
                for n in 1..<33 {
                    let e = try read(n * step, 512)
                    guard e[0] == 0x50, e[1] == 0x4D else { break }
                    if String(bytes: e[48..<57], encoding: .ascii) == "Apple_HFS" { let s = Self.be(e, 8, 4); starts += [s * 512, s * step] }
                }
            }
        }
        for s in starts {
            guard let m = try? read(s + 1024, 512) else { continue }
            if m[0] == 0x42, m[1] == 0x44 {
                let block = Self.be(m, 20, 4), first = s + Self.be(m, 28, 2) * 512
                if m[124] == 0x48, m[125] == 0x2B { return try hfsPlus(first + Self.be(m, 126, 2) * block) }      // a newer disc in an old wrapper
                return try catalog(plus: false, (0..<3).flatMap { [first + Self.be(m, 150 + $0 * 4, 2) * block, Self.be(m, 152 + $0 * 4, 2) * block] }, first, block)
            }
            if m[0] == 0x48, m[1] == 0x2B || m[1] == 0x58 { return try hfsPlus(s) }
        }
        throw ArchiveError("Not a Macintosh disc.")
    }
    private func hfsPlus(_ s: Int) throws -> [File] {
        let m = try read(s + 1024, 512), block = Self.be(m, 40, 4)
        guard (512...(1 << 26)).contains(block) else { throw ArchiveError("Not a Macintosh disc.") }      // larger ones would run past what an Int holds
        return try catalog(plus: true, (0..<8).flatMap { [s + Self.be(m, 288 + $0 * 8, 4) * block, Self.be(m, 292 + $0 * 8, 4) * block] }, s, block)
    }
    private static func be(_ b: [UInt8], _ o: Int, _ n: Int) -> Int { o + n <= b.count ? (0..<n).reduce(0) { $0 << 8 | Int(b[o + $1]) } : 0 }

    /// Walks the disc's catalogue from its first leaf to its last.
    private func catalog(plus: Bool, _ where_: [Int], _ base: Int, _ block: Int) throws -> [File] {
        guard (512...(1 << 26)).contains(block) else { throw ArchiveError("Not a Macintosh disc.") }
        func at(_ offset: Int, _ n: Int) throws -> [UInt8] {
            var o = offset
            for i in stride(from: 0, to: where_.count, by: 2) { if o < where_[i + 1] { return try read(where_[i] + o, n) }; o -= where_[i + 1] }
            throw ArchiveError("The disc’s catalogue is incomplete.")
        }
        let be = Self.be
        let head = try at(0, 512), node = be(head, 32, 2)
        var n = be(head, 24, 4), steps = 0
        guard node >= 512, node <= 32768 else { throw ArchiveError("The disc’s catalogue can’t be read.") }
        let used = (be(head, 36, 4) - be(head, 40, 4)) * node         // the part of the catalogue that is filled
        if used > 0 { warm(stride(from: 0, to: where_.count, by: 2).prefix(1).map { (where_[$0], min(where_[$0 + 1], used)) }) }
        var folders: [Int: (parent: Int, name: String)] = [:]
        var found: [(parent: Int, name: String, size: Int, runs: [Int])] = []
        while n != 0, steps < 100_000 {
            steps += 1
            let b = try at(n * node, node)
            for r in 0..<be(b, 10, 2) {
                let p = be(b, node - 2 * (r + 1), 2)
                guard p >= 14, p + 8 < node else { continue }
                let parent: Int, name: String, d: Int
                if plus {
                    let c = be(b, p + 6, 2); guard p + 8 + c * 2 <= node else { continue }
                    parent = be(b, p + 2, 4); name = String(bytes: b[(p + 8)..<(p + 8 + c * 2)], encoding: .utf16BigEndian) ?? ""; d = p + 2 + be(b, p, 2)
                } else {
                    let c = Int(b[p + 6]); guard b[p] > 0, p + 7 + c <= node else { continue }
                    parent = be(b, p + 2, 4); name = String(bytes: b[(p + 7)..<(p + 7 + c)], encoding: .macOSRoman) ?? ""; d = p + (Int(b[p]) + 2) / 2 * 2
                }
                guard d + 2 < node else { continue }
                let clean = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
                switch plus ? be(b, d, 2) : Int(b[d]) {
                case 1: folders[be(b, d + (plus ? 8 : 6), 4)] = (parent, clean)
                case 2:
                    let size = plus ? be(b, d + 92, 4) : be(b, d + 26, 4)
                    var runs: [Int] = [], left = size
                    for i in 0..<(plus ? 8 : 3) where left > 0 {
                        let (a, c) = plus ? (be(b, d + 104 + i * 8, 4), be(b, d + 108 + i * 8, 4)) : (be(b, d + 74 + i * 4, 2), be(b, d + 76 + i * 4, 2))
                        let m = min(left, c * block); if m > 0 { runs += [base + a * block, m]; left -= m }
                    }
                    guard size > 0, left == 0 else { continue }
                    let type = String(bytes: b[(d + (plus ? 48 : 4))..<(d + (plus ? 52 : 8))], encoding: .macOSRoman) ?? ""
                    found.append((parent, Self.named(clean, type), size, runs))
                default: break
                }
            }
            n = be(b, 0, 4)
        }
        var paths: [Int: String] = [2: ""]
        func path(_ id: Int, _ depth: Int = 0) -> String {
            if let p = paths[id] { return p }
            guard depth < 40, let f = folders[id] else { return "" }
            let p = path(f.parent, depth + 1) + f.name + "/"
            paths[id] = p
            return p
        }
        return found.map { File(path: path($0.parent) + $0.name, size: $0.size, runs: $0.runs, date: nil) }
    }

    /// Mac files say what they are beside their name, not in it.
    private static func named(_ name: String, _ type: String) -> String {
        let e = (name as NSString).pathExtension.lowercased()
        if e == "zip" || ImageFormat.candidateExtensions.contains(e) { return name }
        let kinds = ["EPSF": "eps", "GIFf": "gif", "JPEG": "jpg", "TIFF": "tif", "PNGf": "png", "PNG ": "png", "BMPf": "bmp", "BMP ": "bmp", "8BPS": "psd", "TPIC": "tga"]
        return kinds[type].map { name + "." + $0 } ?? name
    }

    // MARK: On this Mac

    /// A raw copy (.bin) turned into an ordinary disc image that macOS can open. Returns nil if it already is one.
    static func plain(_ from: URL) throws -> URL? {
        let h = try FileHandle(forReadingFrom: from); defer { try? h.close() }
        guard let head = try h.read(upToCount: 4096), let raw = rawData(head) else { return nil }
        try h.seek(toOffset: 0)
        let fm = FileManager.default, stem = from.deletingPathExtension()
        var to = stem.appendingPathExtension("iso"), n = 2
        let work = to.appendingPathExtension(UUID().uuidString + ".part")
        defer { try? fm.removeItem(at: work) }       // gone already when all went well
        fm.createFile(atPath: work.path, contents: nil)
        let o = try FileHandle(forWritingTo: work)
        while let d = try h.read(upToCount: 2352 * 2048), !d.isEmpty {
            let n = d.count / 2352 * 2048
            guard n > 0, let p = Slice.take(0, n, raw: raw, from: d, base: 0) else { break }
            try o.write(contentsOf: p)
        }
        try o.close()
        // Another disc image may have that name already: it stays. If it is the same disc, saved before, one is enough.
        while to != from, fm.fileExists(atPath: to.path) {
            if fm.contentsEqual(atPath: work.path, andPath: to.path) { return to }
            to = stem.deletingLastPathComponent().appendingPathComponent("\(stem.lastPathComponent) \(n).iso"); n += 1
        }
        if from == to {
            var old: NSURL?
            try fm.trashItem(at: from, resultingItemURL: &old)
            do { try fm.moveItem(at: work, to: to) } catch { if let old { try? fm.moveItem(at: old as URL, to: from) }; throw error }
        } else { try fm.moveItem(at: work, to: to) }
        return to
    }
}

// MARK: - Looking through a whole disc

/// Fetches the small pictures of an online disc in big gulps, many at a time, so all of it can be searched.
enum DiscSweep {
    static let largest = 300_000, budget = 100_000_000

    struct Gulp { let image: URL, raw: Int?; var span: Range<Int>; var files: [(RemoteFile, Slice)] }

    static func run(_ disc: RemoteDisc, cancel: Atomic<Bool>, progress: @escaping @Sendable (Int, Int) -> Void) {
        var want: [RemoteFile] = [], sum = 0
        // Many discs have every drawing twice, as BMP and as WMF. The smaller one is enough to know what it shows.
        var twins = Set<String>()
        let loose = disc.inside <= 5      // the pictures lie beside the disc image, not in it
        for e in disc.entries.filter({ e in
            let x = (e.path as NSString).pathExtension.lowercased()
            return (loose || e.container != nil) && x != "zip" && e.file.size > 0 && e.file.size <= largest && ImageFormat.candidateExtensions.contains(x)
        }).sorted(by: { $0.file.size < $1.file.size }) {
            let name = ((e.path as NSString).lastPathComponent as NSString), kind = name.pathExtension.lowercased()
            if ["bmp", "wmf", "eps", "pcx", "tif"].contains(kind) {
                let stem = "\(e.container ?? "")|\(name.deletingPathExtension.uppercased())"
                if twins.contains(stem + "|" + kind) == false, ["bmp", "wmf", "eps", "pcx", "tif"].contains(where: { twins.contains(stem + "|" + $0) }) { continue }
                twins.insert(stem + "|" + kind)
            }
            sum += e.file.size
            if sum > budget { break }
            if !ArchiveOrg.isCached(e.file) { want.append(e.file) }
        }
        guard !want.isEmpty else { return }
        let total = want.count
        progress(0, total)

        // Where each one lies on its disc.
        var placed: [(RemoteFile, Slice)] = [], single: [RemoteFile] = []
        let homes = Dictionary(grouping: want) { f in f.slice?.image ?? disc.containers.first { f.url.absoluteString.contains("/" + $0.url.lastPathComponent.replacingOccurrences(of: " ", with: "%20") + "/") || f.url.absoluteString.hasPrefix($0.url.absoluteString + "/") }?.url }
        for (home, list) in homes {
            let known = list.compactMap { f in f.slice.map { (f, $0) } }
            placed += known
            let rest = list.filter { $0.slice == nil }
            guard !rest.isEmpty else { continue }
            guard let home, home.pathExtension.lowercased() == "iso", !cancel.get(), let image = try? DiscImage(url: home) else { single += rest; continue }
            let table = Dictionary(grouping: image.files()) { "\(($0.path as NSString).lastPathComponent.uppercased())|\($0.size)" }
            for f in rest {
                let path = (f.url.absoluteString.removingPercentEncoding ?? "").uppercased(), name = (path as NSString).lastPathComponent
                let same = table["\(DiscScanner.cleanName(name))|\(f.size)"] ?? []
                if let m = same.count == 1 ? same.first : same.first(where: { path.hasSuffix("/" + $0.path.uppercased()) }), let s = image.file(m).slice { placed.append((f, s)) } else { single.append(f) }
            }
        }

        // Neighbours are fetched together.
        var gulps: [Gulp] = []
        for (_, list) in Dictionary(grouping: placed, by: { $0.1.image }) {
            for (f, s) in list.sorted(by: { $0.1.start < $1.1.start }) {
                guard s.runs.count == 2, s.runs[1] > 0 else { single.append(f); continue }
                let span = Slice.span(s.runs[0], s.runs[1], raw: s.raw)
                if let l = gulps.last, l.image == s.image, span.lowerBound - l.span.upperBound < 40_000, max(span.upperBound, l.span.upperBound) - l.span.lowerBound < 1_000_000 {
                    gulps[gulps.count - 1].span = l.span.lowerBound..<max(span.upperBound, l.span.upperBound)
                    gulps[gulps.count - 1].files.append((f, s))
                } else { gulps.append(Gulp(image: s.image, raw: s.raw, span: span, files: [(f, s)])) }
            }
        }
        // The gulps with the most pictures for their size go first.
        let jobs = gulps.sorted { $0.files.count * $1.span.count > $1.files.count * $0.span.count }, rest = single
        let next = Atomic(0), done = Atomic(0)
        // Six at a time are allowed; one stays free for the pictures you scroll to.
        DispatchQueue.concurrentPerform(iterations: 5) { _ in
            while !cancel.get() {
                let k = next.increment() - 1
                guard k < jobs.count + rest.count else { break }
                if k < jobs.count {
                    let g = jobs[k]
                    autoreleasepool {
                        let d = try? ArchiveOrg.range(g.image, g.span)
                        for (f, s) in g.files {
                            if let d, let mine = Slice.take(s.runs[0], s.runs[1], raw: g.raw, from: d, base: g.span.lowerBound) { ArchiveOrg.store(f, mine) }
                            _ = done.increment()
                        }
                    }
                } else { _ = try? ArchiveOrg.data(rest[k - jobs.count]); _ = done.increment() }
                progress(min(done.get(), total), total)
            }
        }
    }
}
