import Foundation
import CryptoKit

// MARK: - Vocabulary

/// The visual character dimensions users filter by. Scores are 0…1.
enum VibeKind: String, Codable, CaseIterable { case tone = "Tone", style = "Style", era = "Era" }

struct Vibe: Hashable, Codable, Identifiable, Comparable {
    let kind: VibeKind
    let name: String
    var id: String { kind.rawValue + ":" + name }
    static func < (a: Vibe, b: Vibe) -> Bool { a.id < b.id }

    static let tones = ["Playful", "Cheerful", "Elegant", "Minimal", "Nostalgic", "Dark"].map { Vibe(kind: .tone, name: $0) }
    static let styles = ["Cartoon", "Hand-drawn", "Engraving", "Vintage print", "Ornamental", "Geometric", "Pixel art", "Photographic"]
        .map { Vibe(kind: .style, name: $0) }
    static let eras = ["Antique", "50s", "60s", "70s", "80s", "90s"].map { Vibe(kind: .era, name: $0) }
    static let all = tones + styles + eras

    static func named(_ s: String) -> Vibe? {
        let k = s.lowercased().replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "")
        if let v = all.first(where: { $0.name.lowercased().replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "") == k }) { return v }
        let eraAlias = ["1950s": "50s", "1960s": "60s", "1970s": "70s", "1980s": "80s", "1990s": "90s", "fifties": "50s",
                        "sixties": "60s", "seventies": "70s", "eighties": "80s", "nineties": "90s", "victorian": "Antique", "old": "Antique"]
        if let e = eraAlias[k] { return all.first { $0.name == e } }
        return nil
    }

    /// Everyday words mapped onto the vocabulary, so "slightly kitsch" means something.
    static let synonyms: [String: [String]] = [
        "kitsch": ["Playful", "Cartoon"], "kitschy": ["Playful", "Cartoon"], "cute": ["Playful", "Cartoon"],
        "fun": ["Playful"], "funny": ["Playful", "Cartoon"], "happy": ["Cheerful"], "bright": ["Cheerful"], "sunny": ["Cheerful"],
        "classy": ["Elegant"], "refined": ["Elegant"], "fancy": ["Elegant", "Ornamental"], "simple": ["Minimal"], "clean": ["Minimal"],
        "retro": ["Nostalgic"], "vintage": ["Nostalgic", "Vintage print"], "spooky": ["Dark"], "gothic": ["Dark"], "moody": ["Dark"],
        "sketch": ["Hand-drawn"], "sketchy": ["Hand-drawn"], "lineart": ["Hand-drawn"], "drawn": ["Hand-drawn"], "handdrawn": ["Hand-drawn"],
        "etching": ["Engraving"], "woodcut": ["Engraving"], "comic": ["Cartoon"], "toon": ["Cartoon"],
        "pixel": ["Pixel art"], "pixelated": ["Pixel art"], "8bit": ["Pixel art"], "photo": ["Photographic"], "realistic": ["Photographic"],
        "decorative": ["Ornamental"], "ornate": ["Ornamental"], "pattern": ["Geometric"], "abstract": ["Geometric"], "antique": ["Antique"],
    ]
}

/// Broad visual-content categories.
enum ContentCategory {
    static let order = ["Animals", "People", "Nature", "Food", "Vehicles", "Buildings", "Objects", "Symbols & Signs",
                        "Ornaments", "Borders & Frames", "Typography", "Scenes & Screens", "Other"]
    static let icons: [String: String] = [
        "Animals": "pawprint", "People": "person.2", "Nature": "leaf", "Food": "fork.knife", "Vehicles": "car",
        "Buildings": "building.2", "Objects": "cube", "Symbols & Signs": "star", "Ornaments": "seal",
        "Borders & Frames": "square.dashed", "Typography": "textformat", "Scenes & Screens": "photo", "Other": "questionmark.square.dashed",
    ]
}

// MARK: - Records

/// What the analyzer learned about one picture. Derived data; can always be recomputed.
struct Analysis: Codable, Hashable {
    static let currentVersion = 5     // 5: content box fixed for pictures over 1200 px; meaning added
    var version = Analysis.currentVersion
    var labels: [String: Float] = [:]          // on-device Vision classification
    var category = "Other"
    var visionSubject: String?                 // e.g. "Dogs" when the filename didn't tell
    var vibes: [String: Float] = [:]           // Vibe.id -> score
    var palette: [String] = []                 // dominant colors as hex, most common first
    var paletteHSB: [[Float]] = []
    var pixelHash = ""                         // exact duplicate detection
    var dHash: UInt64 = 0                      // near-duplicate detection
    var inkCoverage: Float = 0
    var colorfulness: Float = 0
    var brightness: Float = 0
    var detail: Float = 0
    var symmetry: Float = 0
}

/// Per-disc derived data (analysis + feature vectors), cached under Application Support.
final class AssetStore: @unchecked Sendable {
    let discKey: String
    let directory: URL
    private(set) var analyses: [String: Analysis] = [:]
    private(set) var features: [String: [Float]] = [:]
    /// Meaning vectors (MobileCLIP). An empty vector means "looked, nothing to learn" (e.g. a file that didn't decode).
    private(set) var meanings: [String: [Float]] = [:]
    private let lock = NSLock()

    /// Tests point this at a scratch folder so they never touch the user's own ClipDisc data.
    nonisolated(unsafe) static var overrideBase: URL?
    static var realBaseDirectory: URL {
        ProcessInfo.processInfo.environment["CLIPDISC_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }      // tests keep away from your own things
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ClipDisc", isDirectory: true)
    }
    static var baseDirectory: URL {
        let u = overrideBase ?? realBaseDirectory
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static func key(title: String, itemCount: Int, firstIDs: [String]) -> String {
        let raw = title + "|" + String(itemCount) + "|" + firstIDs.joined(separator: ",")
        let h = Insecure.SHA1.hash(data: Data(raw.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        let safe = title.filter { $0.isLetter || $0.isNumber || $0 == " " }.prefix(40).trimmingCharacters(in: .whitespaces)
        return (safe.isEmpty ? "Disc" : safe) + "-" + h
    }

    init(discKey: String) {
        self.discKey = discKey
        directory = AssetStore.baseDirectory.appendingPathComponent("Discs/\(discKey)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: directory.appendingPathComponent("analysis.json")),
           let a = try? JSONDecoder().decode([String: Analysis].self, from: d) {
            analyses = a.filter { $0.value.version == Analysis.currentVersion }
        }
        features = Self.readFeatures(directory.appendingPathComponent("features.bin"))
        meanings = Self.readFeatures(directory.appendingPathComponent("meaning.bin"))
    }

    func analysis(_ id: String) -> Analysis? { lock.lock(); defer { lock.unlock() }; return analyses[id] }
    func feature(_ id: String) -> [Float]? { lock.lock(); defer { lock.unlock() }; return features[id] }
    func snapshot() -> ([String: Analysis], [String: [Float]]) { lock.lock(); defer { lock.unlock() }; return (analyses, features) }
    func meaning(_ id: String) -> [Float]? { lock.lock(); defer { lock.unlock() }; return meanings[id] }
    func meaningSnapshot() -> [String: [Float]] { lock.lock(); defer { lock.unlock() }; return meanings }
    func setMeaning(_ id: String, _ v: [Float]) { lock.lock(); meanings[id] = v; lock.unlock() }

    func set(_ id: String, analysis: Analysis, feature: [Float]?) {
        lock.lock(); analyses[id] = analysis; if let feature { features[id] = feature }; lock.unlock()
    }

    func save() {
        let (a, f) = snapshot()
        if let d = try? JSONEncoder().encode(a) { try? d.write(to: directory.appendingPathComponent("analysis.json"), options: .atomic) }
        Self.writeFeatures(f, to: directory.appendingPathComponent("features.bin"))
        Self.writeFeatures(meaningSnapshot(), to: directory.appendingPathComponent("meaning.bin"))
    }

    // Compact binary: [u32 count] then per entry [u16 idLen][id utf8][u16 dim][dim × f32].
    static func writeFeatures(_ f: [String: [Float]], to url: URL) {
        var out = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; out.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; out.append(Data(bytes: &x, count: 2)) }
        u32(f.count)
        for (k, v) in f {
            let kb = Data(k.utf8); u16(kb.count); out.append(kb); u16(v.count)
            v.withUnsafeBufferPointer { out.append(Data(buffer: $0)) }
        }
        try? out.write(to: url, options: .atomic)
    }

    static func readFeatures(_ url: URL) -> [String: [Float]] {
        guard let d = try? Data(contentsOf: url), d.count >= 4 else { return [:] }
        var p = 0
        func u16() -> Int? { guard p + 2 <= d.count else { return nil }; defer { p += 2 }; return Int(d[p]) | Int(d[p + 1]) << 8 }
        func u32() -> Int? { guard let a = u16(), let b = u16() else { return nil }; return a | b << 16 }
        guard let n = u32() else { return [:] }
        var r: [String: [Float]] = [:]
        for _ in 0..<n {
            guard let kl = u16(), p + kl <= d.count else { break }
            let k = String(decoding: d[p..<(p + kl)], as: UTF8.self); p += kl
            guard let dim = u16(), p + dim * 4 <= d.count else { break }
            var v = [Float](repeating: 0, count: dim)
            v.withUnsafeMutableBytes { _ = d.copyBytes(to: $0, from: p..<(p + dim * 4)) }
            p += dim * 4
            r[k] = v
        }
        return r
    }
}

// MARK: - User data (favorites, collections, tags, recents)

struct AssetCollection: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var items: [String] = []
}

/// Everything the user decided: kept separately from derived data so it's never lost on re-analysis.
struct UserData: Codable {
    var favorites: [String] = []
    var collections: [AssetCollection] = []
    var recent: [String] = []
    var tags: [String: [String]] = [:]
    var categoryOverrides: [String: String] = [:]
}

final class UserStore {
    private(set) var data: UserData
    private let url = AssetStore.baseDirectory.appendingPathComponent("user.json")

    init() {
        if let d = try? Data(contentsOf: url), let u = try? JSONDecoder().decode(UserData.self, from: d) {
            data = u
        } else {
            data = UserData()
            // Carry over favorites from the first version of the app.
            data.favorites = UserDefaults.standard.stringArray(forKey: "favorites") ?? []
        }
    }

    func update(_ f: (inout UserData) -> Void) {
        f(&data)
        if let d = try? JSONEncoder().encode(data) { try? d.write(to: url, options: .atomic) }
    }
}
