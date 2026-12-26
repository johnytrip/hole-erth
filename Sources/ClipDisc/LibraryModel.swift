import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct DiscArea: Identifiable, Hashable {
    let id: String
    let description: String?
    var count: Int
}

enum SidebarItem: Hashable {
    case all, favorites, recent, animations, duplicates
    case collection(UUID)
    case area(String)
}

enum SizeFilter: String, CaseIterable, Identifiable {
    case any = "Any Size", icon = "Icons (≤ 64 px)", small = "Small (≤ 200 px)",
         medium = "Medium (≤ 480 px)", large = "Large (> 480 px)"
    var id: String { rawValue }
    func matches(_ i: ClipItem) -> Bool {
        let m = max(i.width, i.height)
        switch self {
        case .any: return true
        case .icon: return m <= 64
        case .small: return m > 64 && m <= 200
        case .medium: return m > 200 && m <= 480
        case .large: return m > 480
        }
    }
}

enum ColorFilter: String, CaseIterable, Identifiable {
    case any = "Any Colors", mono = "Monochrome", low = "4–16 colors", palette = "256 colors", truecolor = "True color"
    var id: String { rawValue }
    func matches(_ i: ClipItem) -> Bool {
        guard self != .any else { return true }
        guard let c = i.colors else { return false }
        switch self {
        case .any: return true
        case .mono: return c <= 2
        case .low: return c > 2 && c <= 16
        case .palette: return c > 16 && c <= 256
        case .truecolor: return c > 256
        }
    }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case match = "Best Match", similar = "Look-alikes Together", name = "Name", area = "Area", size = "Size", colors = "Colors", shuffle = "Shuffle"
    var id: String { rawValue }
}

/// A parsed search: free words plus vibe / category requests ("90s, playful, slightly kitsch animals").
struct SearchQuery {
    struct VibeTerm { var options: [Vibe]; var threshold: Float }
    var words: [String] = []
    var vibes: [VibeTerm] = []
    var categories: Set<String> = []
    var isEmpty: Bool { words.isEmpty && vibes.isEmpty && categories.isEmpty }

    init(_ text: String, baseThreshold: Float) {
        let tokens = text.lowercased().components(separatedBy: CharacterSet(charactersIn: " ,;+")).filter { !$0.isEmpty }
        var modifier: Float = 1
        var i = 0
        while i < tokens.count {
            let t = tokens[i]
            if ["slightly", "somewhat", "bit", "a", "little", "kinda", "kind", "of", "and", "with"].contains(t) {
                if ["slightly", "somewhat", "bit", "little", "kinda"].contains(t) { modifier = 0.5 }
                i += 1; continue
            }
            if ["very", "really", "super", "extremely", "totally"].contains(t) { modifier = 1.6; i += 1; continue }
            let thr = min(0.85, max(0.15, baseThreshold * modifier))
            if i + 1 < tokens.count, let v = Vibe.named(t + " " + tokens[i + 1]) {
                vibes.append(VibeTerm(options: [v], threshold: thr)); i += 2; modifier = 1; continue
            }
            if let v = Vibe.named(t) { vibes.append(VibeTerm(options: [v], threshold: thr)) }
            else if let syn = Vibe.synonyms[t.replacingOccurrences(of: "-", with: "")] {
                vibes.append(VibeTerm(options: syn.compactMap { Vibe.named($0) }, threshold: thr))
            } else if let c = ContentCategory.order.first(where: { $0.lowercased().hasPrefix(t) && t.count >= 4 }) {
                categories.insert(c)
            } else {
                words.append(t.uppercased())
            }
            modifier = 1
            i += 1
        }
    }
}

@MainActor
final class Library: ObservableObject {
    @Published fileprivate(set) var rootURL: URL?
    @Published fileprivate(set) var discTitle = ""
    @Published fileprivate(set) var areas: [DiscArea] = []
    @Published fileprivate(set) var items: [ClipItem] = [] { didSet { itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }); refilter() } }
    private(set) var itemsByID: [String: ClipItem] = [:]
    @Published fileprivate(set) var isScanning = false
    @Published fileprivate(set) var progress: Double = 0
    @Published fileprivate(set) var status = ""
    @Published var errorMessage: String?

    // Analysis
    @Published private(set) var isAnalyzing = false
    @Published private(set) var analysisProgress: Double = 0
    @Published private(set) var analysisGeneration = 0
    fileprivate(set) var store: AssetStore?
    fileprivate(set) var similarity: SimilarityIndex?
    @Published fileprivate(set) var duplicateGroups: [[String]] = []
    fileprivate var duplicateIndex: [String: Int] = [:]
    fileprivate var analysisCancelled = Atomic(false)

    // User data
    let user = UserStore()
    @Published private(set) var userGeneration = 0

    // Filters
    @Published var sidebar: SidebarItem = .all { didSet { selectedSubjects = []; similarTo = nil; refilter() } }
    @Published var categories: Set<String> = [] { didSet { if categories.count != 1 || categories.first != "Animals" { selectedSubjects = [] }; refilter() } }
    @Published var selectedSubjects: Set<String> = [] { didSet { refilter() } }
    @Published var vibeFilters: Set<Vibe> = [] { didSet { if !vibeFilters.isEmpty && oldValue.isEmpty && sortOrder == .name { sortOrder = .match }; refilter() } }
    @Published var vibeStrength: Double = 0.45 { didSet { refilter() } }
    @Published var formats: Set<ImageFormat> = [] { didSet { refilter() } }
    @Published var sizeFilter: SizeFilter = .any { didSet { refilter() } }
    @Published var colorFilter: ColorFilter = .any { didSet { refilter() } }
    @Published var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            if meaningFocus != nil { meaningFocus = nil }
            if similarTo != nil { similarTo = nil }        // a new search leaves "find more"
            searchChanged()
        }
    }
    @Published var sortOrder: SortOrder = .name { didSet { if sortOrder == .shuffle { shuffleSeed = UInt64.random(in: 1...UInt64.max) }; refilter() } }
    @Published var similarTo: String? { didSet { prepareExplore(); refilter() } }
    /// Which way "find more" goes from `similarTo`.
    @Published var exploreMode: Explore = .looksLike { didSet { if similarTo != nil && exploreMode != oldValue { prepareExplore(); refilter() } } }
    /// The picture LOOKS LIKE or OPPOSITE OF starts from. It can come from anywhere.
    fileprivate(set) var exploreRef: ClipItem?
    /// What is dug for in the piles because of it: what it shows, or the opposites. Nil while that is being worked out.
    @Published fileprivate(set) var exploreWords: [String]?
    fileprivate(set) var exploreVector: [Float]?
    /// What was dug up before and fits, the best first.
    fileprivate var explorePool: [ClipItem] = []
    fileprivate var exploreRun = 0

    // Meaning (MobileCLIP): search by meaning, word chips, readings.
    @Published fileprivate(set) var meaningIndex: MeaningIndex?
    @Published fileprivate(set) var meaningQuery: MeaningQuery?
    /// One concept of a multi-part search ("time is money" → time), or nil for all of them.
    @Published var meaningFocus: Int? { didSet { if oldValue != meaningFocus { refilter() } } }
    @Published fileprivate(set) var subjectWord: [String: Int] = [:]
    fileprivate var onIt: (key: String, words: [String]) = ("", [])
    @Published fileprivate(set) var meaningGeneration = 0
    /// Pictures the model has looked at (including ones it couldn't read).
    @Published fileprivate(set) var meaningSeen = 0
    @Published fileprivate(set) var meaningInstall: Double?
    /// The meaning model is on this Mac.
    @Published fileprivate(set) var meaningInstalled = MeaningModel.isAvailable
    fileprivate(set) var ideaPrior: [Float]?
    fileprivate(set) var meaningScores: [String: Float] = [:]
    fileprivate var meaningTask: Task<Void, Never>?
    fileprivate var meaningBuild = 0
    @Published var trimWhitespace = UserDefaults.standard.object(forKey: "trimWhitespace") as? Bool ?? true {
        didSet { UserDefaults.standard.set(trimWhitespace, forKey: "trimWhitespace"); ThumbnailCache.shared.clear() }
    }
    @Published var thumbnailSize: Double = UserDefaults.standard.object(forKey: "thumbnailSize") as? Double ?? 110 {
        didSet { UserDefaults.standard.set(thumbnailSize, forKey: "thumbnailSize") }
    }
    func zoomThumbnails(_ factor: Double) { thumbnailSize = min(240, max(60, (thumbnailSize * factor).rounded())) }
    @Published var selection: ClipItem.ID?
    private(set) var shuffleSeed: UInt64 = 1

    /// Items after sidebar + search + format/size/color + vibe filters, before category/subject chips.
    @Published private(set) var scoped: [ClipItem] = []
    @Published private(set) var filtered: [ClipItem] = [] { didSet { stamp += 1; prefetchedUpTo = -1 } }
    /// Changes with every new list, so the wall knows when to look again.
    private(set) var stamp = 0
    private var prefetchedUpTo = -1
    @Published private(set) var query = SearchQuery("", baseThreshold: 0.45)

    private var mountedImage: URL?
    fileprivate var scanTask: Task<Void, Never>?

    // archive.org
    @Published fileprivate(set) var remote: RemoteDisc?
    @Published fileprivate(set) var remoteNote: String?
    @Published fileprivate(set) var downloading: Double?
    /// What is open, so that it can be opened again: by GO BACK, or tomorrow.
    enum Opened: Equatable { case archive(String), place(URL), files([URL]) }
    @Published fileprivate(set) var opened: Opened?
    /// The search and the picture to return to once something is open again.
    fileprivate var carry: (search: String, picture: String?)?
    private var loadRun = 0
    fileprivate var remoteKey: String?
    fileprivate var remoteEntries: [String: RemoteDisc.Entry] = [:]
    fileprivate var remoteURLToID: [URL: String] = [:]
    fileprivate var pendingRefresh = Set<String>()
    fileprivate var refreshScheduled = false
    fileprivate var fetchObserver: NSObjectProtocol?
    fileprivate var remoteCancel = Atomic(false)
    fileprivate var analysisTimer: Timer?
    /// The disc being looked through, and how far that is.
    fileprivate var looked: String?
    @Published fileprivate(set) var looking: String?

    // MARK: Lookups

    func analysis(_ id: String) -> Analysis? { store?.analysis(id) }
    func category(_ i: ClipItem) -> String {
        user.data.categoryOverrides[i.id] ?? analysis(i.id)?.category ?? (i.subject != nil ? "Animals" : "Other")
    }
    func subject(_ i: ClipItem) -> String? { i.subject ?? analysis(i.id)?.visionSubject }
    func tags(_ i: ClipItem) -> [String] { user.data.tags[i.id] ?? [] }
    func vibeScore(_ i: ClipItem, _ v: Vibe) -> Float {
        if tags(i).contains(where: { $0.caseInsensitiveCompare(v.name) == .orderedSame }) { return 1 }
        return analysis(i.id)?.vibes[v.id] ?? 0
    }
    func topVibes(_ i: ClipItem, limit: Int = 5) -> [(Vibe, Float)] {
        Vibe.all.map { ($0, vibeScore(i, $0)) }.filter { $0.1 >= 0.45 }.sorted { $0.1 > $1.1 }.prefix(limit).map { $0 }
    }
    func duplicateCount(_ i: ClipItem) -> Int { duplicateIndex[i.id].map { duplicateGroups[$0].count } ?? 0 }
    func duplicates(of i: ClipItem) -> [ClipItem] {
        guard let g = duplicateIndex[i.id] else { return [] }
        return duplicateGroups[g].filter { $0 != i.id }.compactMap { itemsByID[$0] }
    }

    @Published private(set) var categoryCounts: [(String, Int)] = []
    private func countCategories() {
        var counts: [String: Int] = [:]
        for i in scoped { counts[category(i), default: 0] += 1 }
        categoryCounts = ContentCategory.order.compactMap { c in counts[c].map { (c, $0) } }
    }
    var subjectCounts: [(String, Int)] {
        guard categories == ["Animals"] else { return [] }
        var counts: [String: Int] = [:]
        for i in scoped where category(i) == "Animals" { counts[subject(i) ?? "Other", default: 0] += 1 }
        let order = SubjectClassifier.order + ["Other"]
        return counts.sorted { (order.firstIndex(of: $0.key) ?? 99) < (order.firstIndex(of: $1.key) ?? 99) }
    }
    var vibeCounts: [Vibe: Int] {
        var r: [Vibe: Int] = [:]
        let t = Float(vibeStrength)
        for i in scoped { for v in Vibe.all where vibeScore(i, v) >= t { r[v, default: 0] += 1 } }
        return r
    }

    var selectedItem: ClipItem? { selection.flatMap { anyItem($0) } }
    var animationCount: Int { items.filter(\.isAnimated).count }
    var availableFormats: [ImageFormat] { let have = Set(items.map(\.format)); return ImageFormat.allCases.filter { have.contains($0) } }
    var favoriteCount: Int { user.data.favorites.filter { itemsByID[$0] != nil }.count }
    var collections: [AssetCollection] { user.data.collections }
    var recentItems: [ClipItem] { user.data.recent.compactMap { itemsByID[$0] } }
    var allTags: [String] { Array(Set(user.data.tags.values.flatMap { $0 })).sorted() }

    // MARK: User data

    func isFavorite(_ i: ClipItem) -> Bool { user.data.favorites.contains(i.id) }
    func toggleFavorite(_ i: ClipItem) {
        user.update { d in if let k = d.favorites.firstIndex(of: i.id) { d.favorites.remove(at: k) } else { d.favorites.append(i.id) } }
        userChanged()
    }
    func noteUsed(_ id: String) {
        user.update { d in d.recent.removeAll { $0 == id }; d.recent.insert(id, at: 0); d.recent = Array(d.recent.prefix(60)) }
        userChanged()
    }
    func addTag(_ tag: String, to i: ClipItem) {
        let t = tag.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        user.update { d in var l = d.tags[i.id] ?? []; if !l.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { l.append(t) }; d.tags[i.id] = l }
        userChanged()
    }
    func removeTag(_ tag: String, from i: ClipItem) {
        user.update { d in d.tags[i.id]?.removeAll { $0 == tag }; if d.tags[i.id]?.isEmpty == true { d.tags[i.id] = nil } }
        userChanged()
    }
    func setCategory(_ c: String?, for i: ClipItem) {
        user.update { $0.categoryOverrides[i.id] = c }
        userChanged()
    }
    @discardableResult func newCollection(_ name: String, with ids: [String] = []) -> UUID {
        let c = AssetCollection(name: name, items: ids)
        user.update { $0.collections.append(c) }
        userChanged()
        return c.id
    }
    func addToCollection(_ cid: UUID, ids: [String]) {
        user.update { d in
            guard let k = d.collections.firstIndex(where: { $0.id == cid }) else { return }
            for id in ids where !d.collections[k].items.contains(id) { d.collections[k].items.append(id) }
        }
        userChanged()
    }
    func removeFromCollection(_ cid: UUID, id: String) {
        user.update { d in if let k = d.collections.firstIndex(where: { $0.id == cid }) { d.collections[k].items.removeAll { $0 == id } } }
        userChanged()
    }
    func renameCollection(_ cid: UUID, _ name: String) {
        user.update { d in if let k = d.collections.firstIndex(where: { $0.id == cid }) { d.collections[k].name = name } }
        userChanged()
    }
    func deleteCollection(_ cid: UUID) {
        if sidebar == .collection(cid) { sidebar = .all }
        user.update { $0.collections.removeAll { $0.id == cid } }
        userChanged()
    }
    private func userChanged() { userGeneration += 1; refilter() }

    func resetFilters() {
        categories = []; selectedSubjects = []; vibeFilters = []; formats = []; sizeFilter = .any; colorFilter = .any
        searchText = ""; similarTo = nil; meaningFocus = nil
    }

    // MARK: Filtering

    private func refilter() {
        // "Find more" from a picture shows its whole list; the search comes back when you go back.
        let exploring = exploreRef != nil
        let useMeaning = !exploring && meaningQuery != nil && meaningReady && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // With meaning search the whole phrase goes to the model; typed moods and categories aren't separate filters then.
        let q = SearchQuery(useMeaning || exploring ? "" : searchText, baseThreshold: Float(vibeStrength))
        query = q
        let either = searchText.contains(",")
        meaningScores = useMeaning ? rankMeaning() : [:]
        let favs = Set(user.data.favorites)
        let t = Float(vibeStrength)
        var collectionItems: [String]?
        if case .collection(let cid) = sidebar { collectionItems = user.data.collections.first { $0.id == cid }?.items ?? [] }
        let collSet = collectionItems.map(Set.init)

        var base: [ClipItem]
        if let ref = exploreRef {
            base = explore(ref, limit: 150)
        } else {
            switch sidebar {
            case .recent: base = recentItems
            case .duplicates: base = duplicateGroups.flatMap { $0 }.compactMap { itemsByID[$0] }
            case .collection: base = (collectionItems ?? []).compactMap { itemsByID[$0] }
            default: base = items
            }
        }
        var s = base.filter { i in
            if sidebar != .duplicates && isJunk(i) { return false }
            if similarTo == nil {
                switch sidebar {
                case .favorites: if !favs.contains(i.id) { return false }
                case .animations: if !i.isAnimated { return false }
                case .area(let a): if i.area != a { return false }
                case .collection: if collSet?.contains(i.id) != true { return false }
                default: break
                }
            }
            if !formats.isEmpty && !formats.contains(i.format) { return false }
            if !sizeFilter.matches(i) || !colorFilter.matches(i) { return false }
            for v in vibeFilters where vibeScore(i, v) < t { return false }
            for term in q.vibes where !term.options.contains(where: { vibeScore(i, $0) >= term.threshold }) { return false }
            if !q.categories.isEmpty && !q.categories.contains(category(i)) { return false }
            if useMeaning && meaningScores[i.id] == nil { return false }
            if !q.words.isEmpty {
                let a = analysis(i.id)
                var hay = "\(i.name) \(i.container) \(i.description) \(subject(i) ?? "") \(category(i)) \(tags(i).joined(separator: " "))"
                if let a { hay += " " + a.labels.filter { $0.value >= 0.2 }.keys.joined(separator: " ").replacingOccurrences(of: "_", with: " ") }
                hay = hay.uppercased()
                // Words with commas between them are looked for one by one, like two kept words searched together.
                if !(either ? q.words.contains(where: { hay.contains($0) }) : q.words.allSatisfy({ hay.contains($0) })) { return false }
            }
            return true
        }
        // "More like this", recents and duplicate groups have a meaningful order of their own.
        if useMeaning || similarTo != nil {
            // In search results and "find more", identical files show once.
            var seen = Set<Int>()
            s = s.filter { i in guard let g = duplicateIndex[i.id] else { return true }; return seen.insert(g).inserted }
        }
        if useMeaning && similarTo == nil {
            let sc = meaningScores
            s.sort { (sc[$0.id] ?? -9) > (sc[$1.id] ?? -9) }
        } else if similarTo == nil && sidebar != .recent && sidebar != .duplicates { sort(&s) }
        scoped = s
        countCategories()
        // With meaning on, the category and subject bars are replaced by word chips, so their picks don't apply.
        if meaningReady { filtered = s; return }
        filtered = s.filter { i in
            if !categories.isEmpty && !categories.contains(category(i)) { return false }
            if !selectedSubjects.isEmpty && !selectedSubjects.contains(subject(i) ?? "Other") { return false }
            return true
        }
    }

    private func matchScore(_ i: ClipItem) -> Float {
        var s: Float = 0
        for v in vibeFilters { s += vibeScore(i, v) }
        for term in query.vibes { s += term.options.map { vibeScore(i, $0) }.max() ?? 0 }
        return s
    }

    private func sort(_ s: inout [ClipItem]) {
        switch sortOrder {
        case .match where vibeFilters.isEmpty && query.vibes.isEmpty:
            s.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .match:
            let scores = Dictionary(s.map { ($0.id, matchScore($0)) }, uniquingKeysWith: { a, _ in a })
            s.sort { (scores[$0.id]!, $1.name) > (scores[$1.id]!, $0.name) }
        case .name: s.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .area: s.sort { ($0.area, $0.name) < ($1.area, $1.name) }
        case .size: s.sort { $0.width * $0.height > $1.width * $1.height }
        case .colors: s.sort { ($0.colors ?? 0) > ($1.colors ?? 0) }
        case .shuffle:
            var g = SeededRandom(seed: shuffleSeed)
            s.shuffle(using: &g)
        case .similar:
            if let sim = similarity {
                let order = sim.similarityOrder(s.map(\.id))
                let pos = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
                s.sort { (pos[$0.id] ?? .max) < (pos[$1.id] ?? .max) }
            } else { s.sort { $0.name < $1.name } }
        }
    }

    func reshuffle() { sortOrder = .shuffle; shuffleSeed = UInt64.random(in: 1...UInt64.max); refilter() }

    // MARK: Recommendations

    private func vibeVector(_ i: ClipItem) -> [Float] { Vibe.all.map { vibeScore(i, $0) } }
    private static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        var d: Float = 0, na: Float = 0, nb: Float = 0
        for k in a.indices { d += a[k] * b[k]; na += a[k] * a[k]; nb += b[k] * b[k] }
        return na > 0 && nb > 0 ? d / (na.squareRoot() * nb.squareRoot()) : 0
    }

    /// "More like this": visual similarity first, nudged by shared style, tone and category.
    func related(to ref: ClipItem, limit: Int) -> [ClipItem] {
        let rv = vibeVector(ref), rc = category(ref)
        var scored: [(ClipItem, Float)] = []
        if let sim = similarity, sim.index[ref.id] != nil {
            for (id, s) in sim.neighbors(of: ref.id, limit: limit * 3) {
                guard let i = itemsByID[id] else { continue }
                scored.append((i, 0.72 * s + 0.18 * Self.cosine(rv, vibeVector(i)) + (category(i) == rc ? 0.1 : 0)))
            }
        } else {
            for i in items where i.id != ref.id {
                scored.append((i, 0.6 * Self.cosine(rv, vibeVector(i)) + (category(i) == rc ? 0.25 : 0) + (subject(i) == subject(ref) ? 0.15 : 0)))
            }
        }
        let dup = Set(duplicates(of: ref).map(\.id))
        return scored.filter { !dup.contains($0.0.id) }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    /// Pictures that would sit well next to what's already in a composition: similar vibe and palette,
    /// but a different subject, so suggestions add variety rather than repeat.
    func complements(forUsed used: [String], pool: [ClipItem]? = nil, limit: Int = 12, jitter: UInt64 = 0) -> [ClipItem] {
        let usedItems = used.compactMap { itemsByID[$0] }
        let candidates = (pool ?? items).filter { !used.contains($0.id) }
        guard !usedItems.isEmpty else {
            var g = SeededRandom(seed: jitter | 1)
            return Array(candidates.shuffled(using: &g).prefix(limit))
        }
        var profile = [Float](repeating: 0, count: Vibe.all.count)
        for u in usedItems { for (k, v) in vibeVector(u).enumerated() { profile[k] += v / Float(usedItems.count) } }
        let usedSubjects = Set(usedItems.compactMap { subject($0) })
        let usedWords = Set(usedItems.compactMap { subjectWord[$0.id] })
        let usedHSB = usedItems.compactMap { analysis($0.id)?.paletteHSB.prefix(3) }.flatMap { $0 }
        let usedDup = Set(usedItems.flatMap { duplicates(of: $0).map(\.id) })
        var g = SeededRandom(seed: jitter | 1)
        func paletteMatch(_ i: ClipItem) -> Float {
            guard let p = analysis(i.id)?.paletteHSB.prefix(3), !p.isEmpty, !usedHSB.isEmpty else { return 0.5 }
            var total: Float = 0
            for c in p {
                let best = usedHSB.map { u -> Float in
                    let dh = min(abs(c[0] - u[0]), 360 - abs(c[0] - u[0])) / 180 * min(c[1], u[1])
                    return dh * 0.6 + abs(c[1] - u[1]) * 0.25 + abs(c[2] - u[2]) * 0.15
                }.min() ?? 1
                total += 1 - min(1, best * 2)
            }
            return total / Float(p.count)
        }
        let scored = candidates.filter { !usedDup.contains($0.id) }.map { i -> (ClipItem, Float) in
            var s = 0.5 * Self.cosine(profile, vibeVector(i)) + 0.3 * paletteMatch(i)
            if let sim = similarity {
                let v = usedItems.compactMap { sim.similarity($0.id, i.id) }
                if !v.isEmpty { s += 0.2 * v.reduce(0, +) / Float(v.count) }
            }
            if let sub = subject(i), usedSubjects.contains(sub) { s -= 0.12 }
            if let w = subjectWord[i.id], usedWords.contains(w) { s -= 0.12 }
            if jitter != 0 { s += Float.random(in: 0...0.12, using: &g) }
            return (i, s)
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    // MARK: Opening discs

    /// What you are inside of, in words: "this disc", "this folder".
    var placeWord: String {
        switch opened {
        case .files(let f)?: f.count == 1 ? "this file" : "these files"
        case .place(let u)?: Self.discImages.contains(u.pathExtension.lowercased()) || u.path.hasPrefix("/Volumes/") ? "this disc" : "this folder"
        default: "this disc"
        }
    }

    nonisolated static let discImages: Set<String> = ["iso", "cdr", "toast", "img", "dmg"]

    /// Asks for something of your own. Empty when you change your mind.
    func choose() -> [URL] {
        let panel = NSOpenPanel()
        panel.prompt = "Import"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.message = "Choose a disc, a folder or files. Disc images, PDFs and ZIPs work too. HOLE ERTH only reads them."
        panel.allowedContentTypes = [.volume, .folder, .diskImage, .image, .pdf, .zip] + (Self.discImages.sorted() + ImageFormat.localExtensions).compactMap { UTType(filenameExtension: $0) }
        if !Self.insertedDiscs().isEmpty { panel.directoryURL = URL(fileURLWithPath: "/Volumes") }
        return panel.runModal() == .OK ? panel.urls : []
    }

    nonisolated static func insertedDiscs() -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsRootFileSystemKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [])
            .filter { (try? $0.resourceValues(forKeys: Set(keys)).volumeIsRootFileSystem) != true && $0.path.hasPrefix("/Volumes/") }
    }

    /// A disc, a folder, or any number of files. False when there is nothing in it for the app; then what was open stays.
    @discardableResult func take(_ urls: [URL]) -> Bool {
        func isFolder(_ u: URL) -> Bool { (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        if urls.count == 1, isFolder(urls[0]) || Self.discImages.contains(urls[0].pathExtension.lowercased()) { open(urls[0]); return true }
        let good = urls.filter { isFolder($0) || DiscScanner.readable($0) }
        guard !good.isEmpty else {
            if let d = urls.first(where: { Self.discImages.contains($0.pathExtension.lowercased()) }) { open(d); return true }
            if let u = urls.first { errorMessage = "“\(u.lastPathComponent)” isn’t a kind of picture HOLE ERTH can read." }
            return false
        }
        load(files: good)
        return true
    }

    func reopen(_ o: Opened, search: String, picture: String?) {
        carry = (search, picture)
        switch o {
        case .archive(let id): openArchive(id)
        case .place(let u): open(u)
        case .files(let f): load(files: f)
        }
    }

    func open(_ url: URL) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            carry = nil; errorMessage = "“\(url.lastPathComponent)” could not be found."; return
        }
        if !isDir.boolValue, !Self.discImages.contains(url.pathExtension.lowercased()) { take([url]); return }
        if isDir.boolValue {
            if let m = mountedImage, !url.path.hasPrefix(m.path) { detachImage() }
            load(root: url, opened: .place(url)); return
        }
        opened = .place(url)
        status = "Mounting \(url.lastPathComponent)…"
        isScanning = true
        Task.detached {
            do {
                let mount = try DiscImageMounter.attach(url)
                await MainActor.run {
                    self.detachImage()
                    self.mountedImage = mount
                    self.load(root: mount, opened: .place(url))
                }
            } catch {
                await MainActor.run {
                    self.isScanning = false; self.carry = nil; self.opened = nil
                    self.errorMessage = "Couldn’t mount “\(url.lastPathComponent)”: \(error.localizedDescription)"
                }
            }
        }
    }

    func detachImage() {
        if let m = mountedImage { DiscImageMounter.detach(m); mountedImage = nil }
    }

    func closeDisc() {
        scanTask?.cancel(); analysisCancelled.set(true)
        store?.save()
        if let m = mountedImage { DiscImageMounter.detach(m); mountedImage = nil }
        similarTo = nil; isScanning = false; remoteNote = nil; sidebar = .all
        rootURL = nil; items = []; areas = []; discTitle = ""; selection = nil; store = nil; similarity = nil; clearMeaning()
        duplicateGroups = []; duplicateIndex = [:]; isAnalyzing = false
        clearRemote(); opened = nil
        for k in ["lastRoot", "lastFiles"] { UserDefaults.standard.removeObject(forKey: k) }
    }

    func restoreLast() {
        let d = UserDefaults.standard, fm = FileManager.default
        if let id = d.string(forKey: "lastRemote") { openArchive(id); return }
        if let f = d.stringArray(forKey: "lastFiles")?.filter({ fm.fileExists(atPath: $0) }), !f.isEmpty { load(files: f.map { URL(fileURLWithPath: $0) }); return }
        if let p = d.string(forKey: "lastRoot"), fm.fileExists(atPath: p) { open(URL(fileURLWithPath: p)) }
    }

    fileprivate func clearRemote() {
        remoteCancel.set(true); remote = nil; remoteNote = nil; remoteKey = nil; remoteEntries = [:]; remoteURLToID = [:]
        analysisTimer?.invalidate()
        UserDefaults.standard.removeObject(forKey: "lastRemote")
        looked = nil; looking = nil
    }

    private func load(files: [URL]) {
        detachImage()
        load(root: DiscScanner.commonFolder(files), files: files, opened: .files(files))
    }

    /// Goes back to the search and the picture that were there, when something is opened again.
    fileprivate func restoreCarried() {
        guard let c = carry else { return }
        carry = nil
        searchText = c.search; selection = c.picture
    }

    private func load(root: URL, files: [URL]? = nil, opened now: Opened) {
        loadRun += 1
        let run = loadRun
        opened = now
        scanTask?.cancel(); analysisCancelled.set(true)
        if remote != nil { clearRemote() }
        rootURL = root
        discTitle = files.map { $0.count == 1 ? $0[0].lastPathComponent : "\($0.count) files" } ?? Catalog.discTitle(in: root) ?? root.lastPathComponent
        items = []; areas = []; selection = nil; sidebar = .all; resetFilters(); restoreCarried()
        store = nil; similarity = nil; duplicateGroups = []; duplicateIndex = [:]; clearMeaning()
        isScanning = true; progress = 0; status = files == nil ? "Reading catalogs…" : "Reading"
        ThumbnailCache.shared.clear()
        let d = UserDefaults.standard
        for k in ["lastRoot", "lastFiles", "lastRemote"] { d.removeObject(forKey: k) }
        if case .place(let u) = now { d.set(u.path, forKey: "lastRoot") } else if let files { d.set(files.map(\.path), forKey: "lastFiles") }
        scanTask = Task.detached(priority: .userInitiated) {
            let result = DiscScanner.scan(root: root, files: files) { p, s in
                Task { @MainActor in if run == self.loadRun { self.progress = p; self.status = s } }
            }
            await MainActor.run {
                guard run == self.loadRun, self.rootURL == root else { return }
                // A disc is known by the pictures of the first formats the app could read, so what was kept from it still belongs to it.
                let old = result.items.filter { ![.pdf, .psd, .svg, .webp, .heic, .other].contains($0.format) }, by = old.isEmpty ? result.items : old
                let key = AssetStore.key(title: self.discTitle, itemCount: by.count, firstIDs: by.map(\.id).sorted().prefix(8).map { $0 })
                ThumbnailCache.shared.diskDirectory = ThumbnailCache.cacheDirectory(discKey: key)
                self.areas = result.areas
                self.items = result.items
                self.isScanning = false
                self.status = "\(result.items.count) images in \(result.archiveCount) archives"
                if result.items.count == 1 { self.selection = result.items[0].id }
                if result.areas.count > 1 { self.sortOrder = .shuffle }       // a bit of every folder first
                self.startAnalysis(key: key)
            }
        }
    }

    // MARK: Analysis

    fileprivate func startAnalysis(key: String) {
        analysisCancelled.set(true)
        let flag = Atomic(false)
        analysisCancelled = flag
        let list = items
        let trim = trimWhitespace
        let existing = store?.discKey == key ? store : nil
        Task.detached(priority: .utility) {
            let store = existing ?? AssetStore(discKey: key)
            if existing == nil { await MainActor.run { self.store = store; self.analysisGeneration += 1; self.refilter() } }
            // Remote pictures are analysed once they have been fetched (by looking at them); nothing is downloaded just for sorting.
            let model = MeaningModel.shared
            let pending = list.filter { (store.analysis($0.id) == nil || (model != nil && store.meaning($0.id) == nil)) && $0.isLocal }
            if model != nil { await MainActor.run { self.buildMeaning(store: store, ids: list.map(\.id), words: true) } }
            if !pending.isEmpty {
                await MainActor.run { self.isAnalyzing = true; self.analysisProgress = 0 }
                let next = Atomic(0), done = Atomic(0)
                let workers = max(2, min(6, ProcessInfo.processInfo.activeProcessorCount / 2))
                DispatchQueue.concurrentPerform(iterations: workers) { _ in
                    while !flag.get() {
                        let k = next.increment() - 1
                        guard k < pending.count else { break }
                        let item = pending[k]
                        autoreleasepool {
                            guard let data = try? item.loadData(), let cg = item.decode(data) else {
                                store.set(item.id, analysis: Analysis(), feature: nil); store.setMeaning(item.id, []); return
                            }
                            if store.analysis(item.id) == nil {
                                let out = VisualAnalyzer.analyze(cg, item: item)
                                store.set(item.id, analysis: out.analysis, feature: out.feature)
                                ThumbnailCache.shared.storeIfMissing(item.id, decoded: cg, trim: trim)
                            }
                            if let model, store.meaning(item.id) == nil { store.setMeaning(item.id, model.embed(image: cg) ?? []) }
                        }
                        let d = done.increment()
                        if d % 30 == 0 || d == pending.count {
                            if d % 300 == 0 { store.save() }
                            Task { @MainActor in
                                guard !flag.get() else { return }
                                self.analysisProgress = Double(d) / Double(pending.count)
                                if d % 150 == 0 { self.analysisGeneration += 1; self.refilter() }
                                if model != nil, d % 300 == 0 { self.buildMeaning(store: store, ids: list.map(\.id), words: true) }
                            }
                        }
                    }
                }
                store.save()
            }
            guard !flag.get() else { return }
            let (analyses, features) = store.snapshot()
            let ids = list.map(\.id)
            let sim = SimilarityIndex(features: features, ids: ids)
            let sizes = Dictionary(list.map { ($0.id, ($0.width, $0.height)) }, uniquingKeysWith: { a, _ in a })
            let present = Set(ids)
            let groups = DuplicateFinder.groups(analyses.filter { present.contains($0.key) }, sizes: sizes, similarity: sim)
            await MainActor.run {
                guard !flag.get() else { return }
                self.similarity = sim
                self.duplicateGroups = groups
                var idx: [String: Int] = [:]
                for (g, ids) in groups.enumerated() { for id in ids { idx[id] = g } }
                self.duplicateIndex = idx
                self.isAnalyzing = false
                self.analysisProgress = 1
                self.analysisGeneration += 1
                self.refilter()
                if model != nil, !pending.isEmpty { self.buildMeaning(store: store, ids: ids, words: true) }
            }
        }
    }

    // MARK: Export

    func exportShown(asPNG: Bool) { export(filtered, asPNG: asPNG, title: "Export \(filtered.count) images") }

    func exportCollection(_ cid: UUID) {
        guard let c = collections.first(where: { $0.id == cid }) else { return }
        export(c.items.compactMap { itemsByID[$0] }, asPNG: nil, title: "Export collection “\(c.name)”", folder: c.name)
    }

    /// asPNG nil = both originals and PNG previews.
    func export(_ list: [ClipItem], asPNG: Bool?, title: String, folder: String? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = title + (asPNG == true ? " as PNG" : asPNG == false ? " in their original formats" : " (originals + PNG copies)")
        guard panel.runModal() == .OK, var dir = panel.url else { return }
        if let folder {
            dir = dir.appendingPathComponent(folder.replacingOccurrences(of: "/", with: "-"), isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        isScanning = true; status = "Exporting…"; progress = 0
        Task.detached {
            var used = Set<String>()
            func unique(_ name: String) -> String {
                var name = name, k = 2
                while used.contains(name.uppercased()) {
                    name = (name as NSString).deletingPathExtension + "-\(k)." + (name as NSString).pathExtension; k += 1
                }
                used.insert(name.uppercased()); return name
            }
            for (n, item) in list.enumerated() {
                let original = asPNG != true
                let png = asPNG != false || item.format.needsConversion
                if original { try? Exporter.write(item, to: dir.appendingPathComponent(unique(item.name)), asPNG: false) }
                if png {
                    try? Exporter.write(item, to: dir.appendingPathComponent(unique(Prep.name(item, Prep.Options.current))), asPNG: true)
                }
                let p = Double(n + 1) / Double(max(1, list.count))
                await MainActor.run { self.progress = p }
            }
            await MainActor.run {
                self.isScanning = false; self.status = "Exported \(list.count) images"
                NSWorkspace.shared.activateFileViewerSelecting([dir])
            }
        }
    }

    /// PNG of the original (full resolution) picture, for placing in a composition.
    func assetPNG(_ item: ClipItem) -> (AssetRef, Data)? {
        guard let data = try? item.loadData(), let cg = item.decode(data),
              let png = Imaging.pngData(cg) else { return nil }
        return (AssetRef(key: (item.link != nil ? "archive.org" : store?.discKey ?? "disc") + "|" + item.id, name: item.baseName, itemID: item.id), png)
    }
}

// MARK: - Small utilities

final class Atomic<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()
    init(_ v: T) { value = v }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ v: T) { lock.lock(); value = v; lock.unlock() }
}
extension Atomic where T == Int {
    func increment() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
}

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

// MARK: - archive.org discs

extension Library {
    /// Opens an archive.org item (a CD-ROM upload) from a link, browsing it without downloading the whole disc.
    func openArchive(_ text: String) {
        guard let id = ArchiveOrg.identifier(from: text) else {
            carry = nil
            errorMessage = "That isn’t an archive.org link. Copy the address of a disc’s page, like https://archive.org/details/…"
            return
        }
        opened = .archive(id)
        scanTask?.cancel(); analysisCancelled.set(true); remoteCancel.set(true)
        store?.save()
        detachImage()
        let token = ArchiveOrg.cacheRoot.appendingPathComponent(id)
        rootURL = token
        remote = nil; remoteNote = nil; remoteEntries = [:]; remoteURLToID = [:]; looked = nil; looking = nil
        discTitle = id
        items = []; areas = []; selection = nil; sidebar = .all; resetFilters(); restoreCarried()
        store = nil; similarity = nil; duplicateGroups = []; duplicateIndex = [:]; clearMeaning()
        isScanning = true; progress = 0; status = "Contacting archive.org…"
        ThumbnailCache.shared.clear()
        UserDefaults.standard.set(id, forKey: "lastRemote")
        for k in ["lastRoot", "lastFiles"] { UserDefaults.standard.removeObject(forKey: k) }
        observeFetches()
        let cancel = Atomic(false)
        remoteCancel = cancel
        scanTask = Task.detached(priority: .userInitiated) {
            do {
                let disc = try ArchiveOrg.loadDisc(id) { s in Task { @MainActor in self.status = s } }
                let result = RemoteScanner.scan(disc)
                let key = AssetStore.key(title: "archive.org " + disc.title, itemCount: 0, firstIDs: [id])
                await MainActor.run {
                    guard self.rootURL == token, !cancel.get() else { return }
                    self.remote = disc
                    self.remoteKey = key
                    self.discTitle = disc.title
                    self.remoteEntries = Dictionary(disc.entries.map { (($0.container.map { $0 + "::" } ?? "") + $0.path, $0) }, uniquingKeysWith: { a, _ in a })
                    for i in result.items { if case .remote(let f) = i.source { self.remoteURLToID[f.url] = i.id } }
                    ThumbnailCache.shared.diskDirectory = ThumbnailCache.cacheDirectory(discKey: key)
                    self.areas = result.areas
                    self.items = result.items
                    self.isScanning = false
                    self.status = "\(result.items.count) pictures on archive.org"
                    if result.items.count == 1, result.zips.isEmpty { self.selection = result.items[0].id }
                    if result.areas.count > 1 { self.sortOrder = .shuffle }       // a bit of every folder first
                    self.startAnalysis(key: key)
                    self.expandZips(result, disc: disc, cancel: cancel)
                }
            } catch {
                await MainActor.run {
                    guard self.rootURL == token else { return }
                    self.isScanning = false
                    self.rootURL = nil; self.opened = nil
                    UserDefaults.standard.removeObject(forKey: "lastRemote")
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// Pictures packed in ZIPs inside the disc: fetched in the background (four at a time), picture folders first.
    private func expandZips(_ r: RemoteScanner.Result, disc: RemoteDisc, cancel: Atomic<Bool>) {
        let zips = Array(r.zips.prefix(RemoteScanner.zipLimit))
        guard !zips.isEmpty else { return }
        let total = zips.count, all = r.zipTotal
        remoteNote = "Opening archives on the disc…"
        DispatchQueue.global(qos: .utility).async {
            let lists = RemoteScanner.catalogLists(disc)
            let next = Atomic(0), done = Atomic(0)
            let lock = NSLock()
            var found: [ClipItem] = []
            DispatchQueue.concurrentPerform(iterations: 4) { _ in
                while !cancel.get() {
                    let k = next.increment() - 1
                    guard k < total else { break }
                    let items = RemoteScanner.expand(zips[k], disc: disc, lists: lists)
                    let d = done.increment()
                    lock.lock()
                    found += items
                    let flush = found.count >= 40 || d % 25 == 0 || d == total
                    let batch = flush ? found : []
                    if flush { found = [] }
                    lock.unlock()
                    if flush {
                        Task { @MainActor in
                            guard !cancel.get() else { return }
                            self.items.append(contentsOf: batch)
                            self.areas = RemoteScanner.areas(self.items, disc)
                            self.remoteNote = d < total ? "Opening archives on the disc: \(d) of \(total)…"
                                : all > total ? "Showing pictures from \(total) of \(all) archives. Save it on this Mac to see everything." : nil
                            self.scheduleAnalysis()
                        }
                    }
                }
            }
        }
    }

    private func observeFetches() {
        guard fetchObserver == nil else { return }
        fetchObserver = NotificationCenter.default.addObserver(forName: ArchiveOrg.fetchedNotification, object: nil, queue: .main) { [weak self] n in
            guard let url = n.object as? URL else { return }
            MainActor.assumeIsolated { self?.remoteFetched(url) }
        }
    }

    /// A picture arrived from archive.org: learn its real size and format, then let analysis include it.
    private func remoteFetched(_ url: URL) {
        guard let id = remoteURLToID[url] else { return }
        pendingRefresh.insert(id)
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            MainActor.assumeIsolated { self?.refreshRemoteItems() }
        }
    }

    private func refreshRemoteItems() {
        refreshScheduled = false
        guard let disc = remote else { pendingRefresh = []; return }
        let work = pendingRefresh.compactMap { id in remoteEntries[id].map { (id, $0, itemsByID[id]?.description ?? "") } }
        pendingRefresh = []
        Task.detached(priority: .utility) {
            let updated = work.map { id, e, desc in (id, RemoteScanner.makeItem(e, disc: disc, description: desc)) }
            await MainActor.run {
                guard self.remote?.identifier == disc.identifier else { return }
                var list = self.items
                let index = Dictionary(list.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
                var removed = Set<String>()
                for (id, item) in updated {
                    guard let i = index[id] else { continue }
                    if let item { list[i] = item } else { removed.insert(id) }   // not a readable picture after all
                }
                if !removed.isEmpty { list.removeAll { removed.contains($0.id) } }
                self.items = list
                self.scheduleAnalysis()
            }
        }
    }

    /// Sorting by category and mood covers the pictures fetched so far; it catches up a few seconds after new ones arrive.
    func scheduleAnalysis() {
        guard let key = remoteKey, analysisTimer?.isValid != true else { return }      // pictures may keep coming for minutes
        analysisTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.analysisTimer = nil
                guard self.remoteKey == key else { self.scheduleAnalysis(); return }
                // A round that is still going finishes first, so that each one ends with an answer.
                if self.isAnalyzing { self.scheduleAnalysis() } else { self.startAnalysis(key: key) }
            }
        }
    }

    /// Unpacks what was downloaded and returns the disc images in it.
    nonisolated static func unpack(_ files: [URL], in folder: URL) throws -> [URL] {
        let fm = FileManager.default, packs = files.filter { ["7z", "rar"].contains($0.pathExtension.lowercased()) || ($0.pathExtension.lowercased() == "zip" && files.count == 1) }
        for p in packs {
            if p.pathExtension.lowercased() == "zip" { try ArchiveOrg.unzip(p, into: folder) } else { try ArchiveOrg.untar(p, into: folder) }
            try? fm.trashItem(at: p, resultingItemURL: nil)
        }
        let images = (packs.isEmpty ? files : fm.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { (discImages.contains($0.pathExtension.lowercased()) || ["bin", "mdf"].contains($0.pathExtension.lowercased())) && !$0.path.contains("__MACOSX") }
        return try images.sorted { $0.path < $1.path }.compactMap { u in
            let plain = try DiscImage.plain(u)
            if let plain, plain != u { try? fm.trashItem(at: u, resultingItemURL: nil) }
            return plain ?? (discImages.contains(u.pathExtension.lowercased()) ? u : nil)
        }
    }

    /// Fetches the small pictures of an online disc in the background, so that searching finds them all and not only the ones you scrolled past.
    func lookThrough() {
        guard let disc = remote, !isScanning, looked != disc.identifier else { return }
        looked = disc.identifier
        let cancel = remoteCancel
        Task.detached(priority: .utility) {
            DiscSweep.run(disc, cancel: cancel) { n, of in
                Task { @MainActor in
                    guard !cancel.get(), self.remote?.identifier == disc.identifier else { return }
                    self.looking = n < of ? "Looking through the disc: \(n * 100 / of)%" : nil
                }
            }
        }
    }

    /// Where a picture lives: its disc on archive.org and its name there, or the disc that is open.
    func home(of i: ClipItem) -> (disc: String?, picture: String)? {
        if itemsByID[i.id] != nil { return (nil, i.id) }
        func dug(_ id: String) -> (String?, String)? {
            guard id.hasPrefix("dug::"), let s = id.dropFirst(5).firstIndex(of: "/") else { return nil }
            let d = String(id[id.index(id.startIndex, offsetBy: 5)..<s])
            return ArchiveOrg.isDisc(d) ? (d, String(id[id.index(after: s)...])) : nil
        }
        if let d = dug(i.id) { return d }
        // One of several pictures that were put on archive.org together.
        if i.id.hasPrefix("dug::"), i.page == nil, let s = i.id.dropFirst(5).firstIndex(of: "/") {
            let d = String(i.id[i.id.index(i.id.startIndex, offsetBy: 5)..<s])
            if let k = Scans.known(d), k.pictures.count > 1 { return (d, String(i.id[i.id.index(after: s)...])) }
        }
        guard let e = KeptStore.shared.entry(for: i) else { return nil }
        if e.disc == keptDiscKey, itemsByID[e.itemID] != nil { return (nil, e.itemID) }
        if let d = dug(e.itemID) { return d }
        guard PageRef(id: e.itemID) == nil, let l = e.link, let d = ArchiveOrg.link(l), !e.itemID.hasPrefix("dug::") else { return nil }
        return (d.id, e.itemID)
    }

    /// Downloads the whole disc into Downloads and opens it from there.
    func keepOffline(_ which: RemoteDisc? = nil) {
        guard let disc = which ?? remote, downloading == nil else { return }
        let size = ByteCountFormatter.string(fromByteCount: Int64(disc.downloadSize), countStyle: .file)
        let alert = NSAlert()
        alert.messageText = "Save “\(disc.title)” on this Mac?"
        alert.informativeText = "HOLE ERTH downloads the whole disc (\(size)) from archive.org into your Downloads folder and opens it from there, with every picture available without a connection."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let safe = disc.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent(safe, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = disc.wholes
        downloading = 0
        Task {
            do {
                var local: [URL] = []
                for (n, f) in files.enumerated() {
                    let name = f.url.lastPathComponent.removingPercentEncoding ?? f.url.lastPathComponent
                    let dest = folder.appendingPathComponent(name)
                    local.append(dest)
                    remoteNote = "Downloading \(files.count > 1 ? "\(n + 1) of \(files.count)" : name)…"
                    if FileManager.default.fileExists(atPath: dest.path) { continue }
                    try await ArchiveOrg.download(f.url, to: dest) { p in self.downloading = (Double(n) + p) / Double(files.count) }
                }
                // Packed discs are unpacked, so their folders and archives read like the real CD. Raw copies become ordinary disc images.
                remoteNote = "Unpacking…"
                let got = local
                local = try await Task.detached { try Self.unpack(got, in: folder) }.value
                downloading = nil; remoteNote = nil
                NSWorkspace.shared.activateFileViewerSelecting([folder])
                if let d = local.first(where: { Self.discImages.contains($0.pathExtension.lowercased()) }) { open(d) } else { open(folder) }
            } catch {
                downloading = nil
                remoteNote = nil
                errorMessage = "The download stopped: \(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Meaning: search by meaning, word chips, readings, directions

/// Ways to go from one picture to others.
enum Explore: String, CaseIterable, Identifiable {
    case looksLike, oppositeOf
    var id: String { rawValue }
    var title: String {
        switch self {
        case .looksLike: "Looks Like"
        case .oppositeOf: "Opposite Of"
        }
    }
    var icon: String {
        switch self {
        case .looksLike: "eye"
        case .oppositeOf: "arrow.left.and.right"
        }
    }
    var help: String {
        switch self {
        case .looksLike: "Pictures that look alike"
        case .oppositeOf: "Pictures that show or mean the opposite"
        }
    }
}

extension Library {
    /// Meaning search can run: the model is here and at least some pictures are indexed.
    var meaningReady: Bool { meaningIndex.map { !$0.isEmpty } ?? false }

    fileprivate func clearMeaning() {
        meaningBuild += 1
        meaningIndex = nil; subjectWord = [:]; ideaPrior = nil; meaningScores = [:]; meaningSeen = 0
        meaningGeneration += 1
    }

    /// Rebuilds the meaning index from the store; with `words`, also the subject words and idea weights.
    fileprivate func buildMeaning(store: AssetStore, ids: [String], words: Bool) {
        meaningBuild += 1
        let build = meaningBuild
        Task.detached(priority: .utility) {
            let vectors = store.meaningSnapshot()
            let index = MeaningIndex(vectors: vectors, ids: ids)
            let seen = ids.reduce(0) { $0 + (vectors[$1] != nil ? 1 : 0) }
            await MainActor.run {
                guard build == self.meaningBuild, self.store === store else { return }
                let wasReady = self.meaningReady
                self.meaningIndex = index
                self.meaningSeen = seen
                self.meaningGeneration += 1
                if !wasReady || self.meaningQuery != nil { self.searchChanged(force: true) }
            }
            guard words, !index.isEmpty else { return }
            WordSpace.shared.prepare()          // cached after the first time
            guard WordSpace.shared.isReady else { return }      // another rebuild is still preparing the words; it will fill them in
            let top = WordSpace.shared.topShows(index.matrix, count: index.count)
            guard top.count == index.count else { return }
            let prior = WordSpace.shared.ideaPrior(index.matrix, count: index.count)
            let map = Dictionary(zip(index.ids, top), uniquingKeysWith: { a, _ in a })
            await MainActor.run {
                guard self.store === store else { return }
                self.subjectWord = map
                self.ideaPrior = prior
                self.meaningGeneration += 1
            }
        }
    }

    /// The search text changed: work out its meaning off the main thread, then filter.
    fileprivate func searchChanged(force: Bool = false) {
        meaningTask?.cancel()
        let text = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, meaningReady else { meaningQuery = nil; refilter(); return }
        if !force, let q = meaningQuery, q.text == text { refilter(); return }
        meaningTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))      // let typing settle
            guard !Task.isCancelled else { return }
            let labels = MeaningQuery.concepts(in: text)
            let resolved = await Task.detached(priority: .userInitiated) { () -> MeaningQuery? in
                guard let m = MeaningModel.shared else { return nil }
                let cs = labels.compactMap { l in m.embed(concept: l).map { MeaningQuery.Concept(label: l, vector: $0) } }
                let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
                    .filter { $0.count >= 3 && !MeaningQuery.stopWords.contains($0) }
                return cs.isEmpty ? nil : MeaningQuery(text: text, concepts: cs, words: words)
            }.value
            guard let self, !Task.isCancelled, self.searchText.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
            self.meaningQuery = resolved
            self.refilter()
        }
    }

    /// The search let it through, but it doesn't stand out for the words.
    func onlyMaybe(_ i: ClipItem) -> Bool { meaningScores[i.id].map { $0 < Self.clear } ?? false }
    static let clear: Float = 3
    func look(_ id: String) -> [Float]? { meaningIndex?.vector(id) }

    /// Scores for the current meaning search: how unusually well each picture fits (the best of its concepts),
    /// plus a nudge when its name, catalog note or your tags contain the words.
    fileprivate func rankMeaning() -> [String: Float] {
        guard let mi = meaningIndex, let mq = meaningQuery, !mi.isEmpty else { return [:] }
        let concepts = meaningFocus.flatMap { $0 < mq.concepts.count ? [mq.concepts[$0]] : nil } ?? mq.concepts
        if concepts.count > 1 && searchText.contains(",") { return takeTurns(concepts, mi) }
        var best = [Float](repeating: -.infinity, count: mi.count)
        for c in concepts {
            let z = MeaningIndex.zScores(mi.scores(c.vector))
            guard z.count == mi.count else { continue }
            for i in 0..<mi.count where z[i] > best[i] { best[i] = z[i] }
        }
        let words = meaningFocus == nil ? mq.words.map { $0.uppercased() } : concepts.flatMap { $0.label.uppercased().split(separator: " ").map(String.init) }
        if !words.isEmpty {
            for i in 0..<mi.count {
                guard let it = itemsByID[mi.ids[i]] else { continue }
                let hay = "\(it.name) \(it.description) \(tags(it).joined(separator: " "))".uppercased()
                if words.contains(where: { hay.contains($0) }) { best[i] += 1.5 }
            }
        }
        let order = best.indices.sorted { best[$0] > best[$1] }
        var out: [String: Float] = [:]
        var seenGroups = Set<Int>()
        var rank = 0
        for i in order {
            if rank >= 400 || (rank >= 36 && best[i] < 1.6) { break }
            if let g = duplicateIndex[mi.ids[i]] { if seenGroups.contains(g) { continue }; seenGroups.insert(g) }   // one copy of identical files
            out[mi.ids[i]] = best[i]
            rank += 1
        }
        // Pictures the model hasn't seen yet (online, not downloaded) still turn up by name or catalog note.
        if !words.isEmpty && mi.count < items.count {
            for it in items where mi.index[it.id] == nil {
                let hay = "\(it.name) \(it.description) \(tags(it).joined(separator: " "))".uppercased()
                if words.contains(where: { hay.contains($0) }) { out[it.id] = 1.5 }
            }
        }
        return out
    }

    /// Separate words ("rabbit, telephone") take turns, so a disc full of rabbits doesn't hide the telephones.
    private func takeTurns(_ concepts: [MeaningQuery.Concept], _ mi: MeaningIndex) -> [String: Float] {
        let lists = concepts.compactMap { c -> [Int]? in
            var z = MeaningIndex.zScores(mi.scores(c.vector))
            guard z.count == mi.count else { return nil }
            let word = c.label.uppercased()
            for i in 0..<mi.count {
                if let it = itemsByID[mi.ids[i]], "\(it.name) \(it.description) \(tags(it).joined(separator: " "))".uppercased().contains(word) { z[i] += 1.5 }
            }
            let order = z.indices.sorted { z[$0] > z[$1] }.prefix(200)
            return order.enumerated().filter { $0.offset < 20 || z[$0.element] >= 1.6 }.map(\.element)
        }
        var out: [String: Float] = [:], groups = Set<Int>(), rank: Float = 0
        for turn in 0..<(lists.map(\.count).max() ?? 0) {
            for l in lists where turn < l.count {
                let id = mi.ids[l[turn]]
                if out[id] != nil { continue }
                if let g = duplicateIndex[id], !groups.insert(g).inserted { continue }
                out[id] = 1000 - rank; rank += 1
            }
        }
        // Pictures not looked at yet (online) still turn up by name, after the others.
        if mi.count < items.count {
            let words = concepts.map { $0.label.uppercased() }
            for it in items where mi.index[it.id] == nil && words.contains(where: "\(it.name) \(it.description)".uppercased().contains) { out[it.id] = 0 }
        }
        return out
    }

    /// Most common subjects among the pictures shown.
    var wordChips: [(String, Int)] { commonWords(filtered) }
    /// What is on the whole disc, word by word. A search doesn't change it.
    var wordsOnIt: [String] {
        let key = "\(discTitle)|\(items.count)|\(subjectWord.count)"
        if onIt.key != key { onIt = (key, commonWords(items).map(\.0)) }
        return onIt.words
    }
    private func commonWords(_ list: [ClipItem]) -> [(String, Int)] {
        guard !subjectWord.isEmpty else { return [] }
        var counts: [Int: Int] = [:]
        for i in list { if let w = subjectWord[i.id] { counts[w, default: 0] += 1 } }
        let words = WordSpace.shared.shows
        return counts.filter { $0.value >= 2 }.sorted { ($0.value, words[$1.key]) > ($1.value, words[$0.key]) }
            .prefix(16).map { (words[$0.key], $0.value) }
    }

    /// What a picture shows and what it could stand for.
    func readings(_ item: ClipItem) -> (shows: [String], ideas: [String])? {
        guard WordSpace.shared.isReady, let v = meaningIndex?.vector(item.id) ?? store?.meaning(item.id), !v.isEmpty else { return nil }
        let r = WordSpace.shared.readings(v, ideaPrior: ideaPrior)
        return (r.shows.map(\.0), r.ideas.map(\.0))
    }

    /// Opens "find more" from a picture in one of the directions.
    func explore(from item: ClipItem, _ mode: Explore) {
        selection = item.id
        exploreMode = mode
        similarTo = item.id
    }

    /// Works out what the picture shows and which of the finds go with it. A picture from archive.org has to be looked at first.
    fileprivate func prepareExplore() {
        exploreRun += 1
        exploreVector = nil; explorePool = []
        if exploreWords != nil { exploreWords = nil }
        guard let id = similarTo, let item = anyItem(id) else { exploreRef = nil; return }
        exploreRef = item
        let me = exploreRun, mode = exploreMode, known = meaningIndex?.vector(id) ?? Digger.shared.all[id]?.look, called = Digger.shared.all[id]?.word ?? ""
        let found = Digger.shared.inside ? [] : Digger.shared.all.values.filter { $0.item.id != id && $0.look != nil }, prior = ideaPrior
        Task.detached(priority: .userInitiated) {
            guard let m = MeaningModel.shared, let v = known ?? Self.picture(item).flatMap({ m.embed(image: $0) }) else {
                await MainActor.run { if me == self.exploreRun { self.exploreWords = [] } }
                return
            }
            WordSpace.shared.prepare()
            for _ in 0..<100 where !WordSpace.shared.isReady { try? await Task.sleep(for: .milliseconds(100)) }      // someone else is preparing it
            let r = WordSpace.shared.isReady ? WordSpace.shared.readings(v, ideaPrior: prior) : (shows: [], ideas: [])
            let words = mode == .looksLike ? ([called] + r.shows.prefix(1).map(\.0).filter { $0 != called }).filter { !$0.isEmpty } : Self.opposite(shows: r.shows.map(\.0), ideas: r.ideas.map(\.0))
            var pool: [(ClipItem, Float)] = []
            if mode == .looksLike {
                pool = found.map { ($0.item, MeaningModel.dot($0.look!, v)) }.filter { $0.1 >= Dig.alike }
            } else {
                let want = words.compactMap { Dig.Match.of($0, m) }
                pool = found.compactMap { f in want.compactMap { $0.shows(f.look!) ? $0.score(f.look!).stands : nil }.max().map { (f.item, $0) } }
            }
            pool.sort { $0.1 > $1.1 }
            let list = pool.prefix(80).map(\.0)
            await MainActor.run {
                guard me == self.exploreRun else { return }
                self.exploreVector = v; self.explorePool = list; self.exploreWords = words
                self.refilter()
            }
        }
    }
    nonisolated private static func picture(_ i: ClipItem) -> CGImage? { i.page?.preview() ?? (try? i.loadData()).flatMap(i.decode) }

    fileprivate func explore(_ ref: ClipItem, limit: Int) -> [ClipItem] {
        switch exploreMode {
        case .looksLike where itemsByID[ref.id] != nil: return related(to: ref, limit: limit)
        case .looksLike: return explorePool + alike(ref, limit: limit)
        case .oppositeOf: return explorePool + opposites(of: ref, limit: limit)
        }
    }

    /// Pictures on the open disc that look like one from somewhere else.
    private func alike(_ ref: ClipItem, limit: Int) -> [ClipItem] {
        guard let mi = meaningIndex, let v = exploreVector else { return [] }
        let s = mi.scores(v)
        guard s.count == mi.count else { return [] }
        return s.indices.sorted { s[$0] > s[$1] }.prefix(limit).enumerated().filter { $0.offset < 12 || s[$0.element] >= Dig.alike }.compactMap { itemsByID[mi.ids[$0.element]] }
    }

    /// The words OPPOSITE OF looks for: the opposites of what a picture shows and could mean.
    func opposite(_ ref: ClipItem) -> [String] {
        if let w = exploreWords, exploreRef?.id == ref.id, exploreMode == .oppositeOf { return w }
        guard let r = readings(ref) else { return [] }
        return Self.opposite(shows: r.shows, ideas: r.ideas)
    }
    nonisolated static func opposite(shows: [String], ideas: [String]) -> [String] {
        let own = Set(shows.prefix(2) + ideas)
        var out: [String] = []
        // What it plainly shows comes first, then what it could mean.
        for w in shows.prefix(2) + ideas { for o in MeaningVocabulary.opposites[w] ?? [] where !own.contains(o) && !out.contains(o) { out.append(o); break } }
        return Array(out.prefix(3))
    }

    /// Pictures for each of those words, taking turns.
    private func opposites(of ref: ClipItem, limit: Int) -> [ClipItem] {
        guard let mi = meaningIndex, let v = mi.vector(ref.id) ?? (exploreRef?.id == ref.id ? exploreVector : nil) else { return [] }
        let near = MeaningIndex.zScores(mi.scores(v))
        guard near.count == mi.count else { return [] }
        let skip = Set(duplicates(of: ref).map(\.id) + [ref.id])
        var lists: [[Int]] = opposite(ref).compactMap { w in
            guard let o = WordSpace.shared.vector(w) else { return nil }
            let z = MeaningIndex.zScores(mi.scores(o))
            guard z.count == mi.count else { return nil }
            // It has to show the opposite, and not be like the picture itself.
            let order = z.indices.filter { !skip.contains(mi.ids[$0]) && near[$0] < 1.5 }.sorted { z[$0] - 0.3 * max(0, near[$0]) > z[$1] - 0.3 * max(0, near[$1]) }
            return order.prefix(60).enumerated().filter { $0.offset < 12 || z[$0.element] >= 2 }.map(\.element)
        }
        if lists.isEmpty { lists = [Array(near.indices.sorted { near[$0] < near[$1] }.prefix(60))] }       // no word for it: whatever is furthest away
        var out: [ClipItem] = [], seen = Set<Int>()
        for turn in 0..<(lists.map(\.count).max() ?? 0) {
            for l in lists where turn < l.count && seen.insert(l[turn]).inserted { if let i = itemsByID[mi.ids[l[turn]]] { out.append(i) } }
        }
        return Array(out.prefix(limit))
    }

    // MARK: Installing the model from inside the app

    func offerMeaningInstall() {
        let size = ByteCountFormatter.string(fromByteCount: Int64(MeaningSetup.downloadSize), countStyle: .file)
        let alert = NSAlert()
        alert.messageText = "Search pictures by meaning?"
        alert.informativeText = "HOLE ERTH will download Apple’s MobileCLIP-S2 model (\(size)) from Hugging Face and Apple’s GitHub page. "
            + "It runs only on this Mac: your pictures are never uploaded.\n\n\(MeaningSetup.licenseNote)"
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        meaningInstall = 0
        Task.detached {
            do {
                try await MeaningSetup.install { p, _ in Task { @MainActor in self.meaningInstall = p } }
                await MainActor.run {
                    self.meaningInstall = nil
                    self.meaningInstalled = MeaningModel.isAvailable
                    if let key = self.store?.discKey { self.startAnalysis(key: key) }
                }
            } catch {
                await MainActor.run { self.meaningInstall = nil; self.errorMessage = error.localizedDescription }
            }
        }
    }

    func removeMeaningModel() {
        let alert = NSAlert()
        alert.messageText = "Remove the meaning model?"
        alert.informativeText = "This frees about 200 MB. Search goes back to names and catalog notes; you can download the model again later."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        MeaningSetup.remove()
        meaningInstalled = false
        clearMeaning()
        meaningQuery = nil
        refilter()
    }
}

// MARK: - Junk: left out everywhere, and never downloaded when the listing already gives it away

extension Library {
    func isJunk(_ i: ClipItem) -> Bool {
        if i.junkByListing || i.junkBySize { return true }
        // Opened and found empty: blank, one flat colour, or unreadable. Remembered with the disc's analysis.
        if !i.isAnimated, !i.format.isAnimationFormat, let a = analysis(i.id), a.inkCoverage < 0.002 { return true }   // animations often start on a black frame
        return false
    }
}

// MARK: - Prefetching online pictures just below the visible ones

extension Library {
    /// A picture cell came into view: fetch the next forty after it (only moving forward, so it's cheap).
    func cellAppeared(_ i: Int, of list: [ClipItem]) {
        guard remote != nil else { return }
        guard i > prefetchedUpTo - 30 else { return }
        prefetchedUpTo = min(list.count - 1, i + 40)
        guard i + 1 <= prefetchedUpTo else { return }
        let files = list[(i + 1)...prefetchedUpTo].compactMap { item -> RemoteFile? in
            if case .remote(let f) = item.source, !item.junkByListing { return f }
            return nil
        }
        RemotePrefetcher.shared.want(files)
    }
}

