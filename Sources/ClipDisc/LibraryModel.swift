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
    @Published var searchText = "" { didSet { refilter() } }
    @Published var sortOrder: SortOrder = .name { didSet { if sortOrder == .shuffle { shuffleSeed = UInt64.random(in: 1...UInt64.max) }; refilter() } }
    @Published var similarTo: String? { didSet { refilter() } }
    @Published var trimWhitespace = UserDefaults.standard.object(forKey: "trimWhitespace") as? Bool ?? true {
        didSet { UserDefaults.standard.set(trimWhitespace, forKey: "trimWhitespace"); ThumbnailCache.shared.clear() }
    }
    @Published var thumbnailSize: Double = UserDefaults.standard.object(forKey: "thumbnailSize") as? Double ?? 110 {
        didSet { UserDefaults.standard.set(thumbnailSize, forKey: "thumbnailSize") }
    }
    func zoomThumbnails(_ factor: Double) { thumbnailSize = min(240, max(60, (thumbnailSize * factor).rounded())) }
    @Published var selection: ClipItem.ID?
    private var shuffleSeed: UInt64 = 1

    /// Items after sidebar + search + format/size/color + vibe filters, before category/subject chips.
    @Published private(set) var scoped: [ClipItem] = []
    @Published private(set) var filtered: [ClipItem] = []
    @Published private(set) var query = SearchQuery("", baseThreshold: 0.45)

    private var mountedImage: URL?
    fileprivate var scanTask: Task<Void, Never>?

    // archive.org
    @Published fileprivate(set) var remote: RemoteDisc?
    @Published fileprivate(set) var remoteNote: String?
    @Published fileprivate(set) var downloading: Double?
    @Published var showLinkSheet = false
    fileprivate var remoteKey: String?
    fileprivate var remoteEntries: [String: RemoteDisc.Entry] = [:]
    fileprivate var remoteURLToID: [URL: String] = [:]
    fileprivate var pendingRefresh = Set<String>()
    fileprivate var refreshScheduled = false
    fileprivate var fetchObserver: NSObjectProtocol?
    fileprivate var remoteCancel = Atomic(false)
    fileprivate var analysisTimer: Timer?
    fileprivate var autoArea = true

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

    var selectedItem: ClipItem? { selection.flatMap { itemsByID[$0] } }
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
        searchText = ""; similarTo = nil
    }

    // MARK: Filtering

    private func refilter() {
        let q = SearchQuery(searchText, baseThreshold: Float(vibeStrength))
        query = q
        let favs = Set(user.data.favorites)
        let t = Float(vibeStrength)
        var collectionItems: [String]?
        if case .collection(let cid) = sidebar { collectionItems = user.data.collections.first { $0.id == cid }?.items ?? [] }
        let collSet = collectionItems.map(Set.init)

        var base: [ClipItem]
        if let sim = similarTo, let ref = itemsByID[sim] {
            base = related(to: ref, limit: 150)
        } else {
            switch sidebar {
            case .recent: base = recentItems
            case .duplicates: base = duplicateGroups.flatMap { $0 }.compactMap { itemsByID[$0] }
            case .collection: base = (collectionItems ?? []).compactMap { itemsByID[$0] }
            default: base = items
            }
        }
        var s = base.filter { i in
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
            if !q.words.isEmpty {
                let a = analysis(i.id)
                var hay = "\(i.name) \(i.container) \(i.description) \(subject(i) ?? "") \(category(i)) \(tags(i).joined(separator: " "))"
                if let a { hay += " " + a.labels.filter { $0.value >= 0.2 }.keys.joined(separator: " ").replacingOccurrences(of: "_", with: " ") }
                hay = hay.uppercased()
                if !q.words.allSatisfy({ hay.contains($0) }) { return false }
            }
            return true
        }
        // "More like this", recents and duplicate groups have a meaningful order of their own.
        if similarTo == nil && sidebar != .recent && sidebar != .duplicates { sort(&s) }
        scoped = s
        countCategories()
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
            if jitter != 0 { s += Float.random(in: 0...0.12, using: &g) }
            return (i, s)
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    // MARK: Opening discs

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open a Disc, Folder or Disc Image"
        panel.message = "Choose a mounted CD-ROM, a folder copied from one, or an .iso / .cdr / .dmg image."
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.folder, .volume, .diskImage]
        for ext in ["iso", "cdr", "toast", "img"] { if let t = UTType(filenameExtension: ext) { types.append(t) } }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            errorMessage = "“\(url.lastPathComponent)” could not be found."; return
        }
        if isDir.boolValue { load(root: url); return }
        status = "Mounting \(url.lastPathComponent)…"
        isScanning = true
        Task.detached {
            do {
                let mount = try DiscImageMounter.attach(url)
                await MainActor.run {
                    self.detachImage()
                    self.mountedImage = mount
                    self.load(root: mount)
                }
            } catch {
                await MainActor.run {
                    self.isScanning = false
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
        rootURL = nil; items = []; areas = []; discTitle = ""; selection = nil; store = nil; similarity = nil
        duplicateGroups = []; duplicateIndex = [:]; isAnalyzing = false
        clearRemote()
        UserDefaults.standard.removeObject(forKey: "lastRoot")
    }

    func restoreLast() {
        if let id = UserDefaults.standard.string(forKey: "lastRemote") { openArchive(id); return }
        if let p = UserDefaults.standard.string(forKey: "lastRoot"), FileManager.default.fileExists(atPath: p) {
            load(root: URL(fileURLWithPath: p))
        }
    }

    fileprivate func clearRemote() {
        remoteCancel.set(true); remote = nil; remoteNote = nil; remoteKey = nil; remoteEntries = [:]; remoteURLToID = [:]
        analysisTimer?.invalidate()
        UserDefaults.standard.removeObject(forKey: "lastRemote")
    }

    private func load(root: URL) {
        scanTask?.cancel(); analysisCancelled.set(true)
        if remote != nil { clearRemote() }
        rootURL = root
        discTitle = Catalog.discTitle(in: root) ?? root.lastPathComponent
        items = []; areas = []; selection = nil; sidebar = .all; resetFilters()
        store = nil; similarity = nil; duplicateGroups = []; duplicateIndex = [:]
        isScanning = true; progress = 0; status = "Reading catalogs…"
        ThumbnailCache.shared.clear()
        if mountedImage == nil { UserDefaults.standard.set(root.path, forKey: "lastRoot") }
        scanTask = Task.detached(priority: .userInitiated) {
            let result = DiscScanner.scan(root: root) { p, s in
                Task { @MainActor in self.progress = p; self.status = s }
            }
            await MainActor.run {
                guard self.rootURL == root else { return }
                let key = AssetStore.key(title: self.discTitle, itemCount: result.items.count, firstIDs: result.items.map(\.id).sorted().prefix(8).map { $0 })
                ThumbnailCache.shared.diskDirectory = ThumbnailCache.cacheDirectory(discKey: key)
                self.areas = result.areas
                self.items = result.items
                self.isScanning = false
                self.status = "\(result.items.count) images in \(result.archiveCount) archives"
                // Start on the clipart, shuffled: the most inviting first view.
                if let clip = result.areas.first(where: { ($0.id + " " + ($0.description ?? "")).uppercased().contains("CLIP") }) {
                    self.sidebar = .area(clip.id)
                    self.sortOrder = .shuffle
                }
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
            let pending = list.filter { store.analysis($0.id) == nil && $0.isLocal }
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
                                store.set(item.id, analysis: Analysis(), feature: nil); return
                            }
                            let out = VisualAnalyzer.analyze(cg, item: item)
                            store.set(item.id, analysis: out.analysis, feature: out.feature)
                            ThumbnailCache.shared.storeIfMissing(item.id, decoded: cg, trim: trim)
                        }
                        let d = done.increment()
                        if d % 30 == 0 || d == pending.count {
                            if d % 300 == 0 { store.save() }
                            Task { @MainActor in
                                guard !flag.get() else { return }
                                self.analysisProgress = Double(d) / Double(pending.count)
                                if d % 150 == 0 { self.analysisGeneration += 1; self.refilter() }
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
                    try? Exporter.write(item, to: dir.appendingPathComponent(unique(item.baseName + ".png")), asPNG: true)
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
        return (AssetRef(key: (store?.discKey ?? "disc") + "|" + item.id, name: item.baseName, itemID: item.id), png)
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
            errorMessage = "That isn’t an archive.org link. Copy the address of a disc’s page, like https://archive.org/details/…"
            return
        }
        scanTask?.cancel(); analysisCancelled.set(true); remoteCancel.set(true)
        store?.save()
        detachImage()
        let token = ArchiveOrg.cacheRoot.appendingPathComponent(id)
        rootURL = token
        remote = nil; remoteNote = nil; remoteEntries = [:]; remoteURLToID = [:]; autoArea = true
        discTitle = id
        items = []; areas = []; selection = nil; sidebar = .all; resetFilters()
        store = nil; similarity = nil; duplicateGroups = []; duplicateIndex = [:]
        isScanning = true; progress = 0; status = "Contacting archive.org…"
        ThumbnailCache.shared.clear()
        UserDefaults.standard.set(id, forKey: "lastRemote")
        UserDefaults.standard.removeObject(forKey: "lastRoot")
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
                    self.pickClipartArea()
                    self.startAnalysis(key: key)
                    self.expandZips(result, disc: disc, cancel: cancel)
                }
            } catch {
                await MainActor.run {
                    guard self.rootURL == token else { return }
                    self.isScanning = false
                    self.rootURL = nil
                    UserDefaults.standard.removeObject(forKey: "lastRemote")
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func pickClipartArea() {
        guard autoArea, sidebar == .all,
              let clip = areas.first(where: { ($0.id + " " + ($0.description ?? "")).uppercased().contains("CLIP") }) else { return }
        autoArea = false
        sidebar = .area(clip.id)
        sortOrder = .shuffle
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
                            self.pickClipartArea()
                            self.remoteNote = d < total ? "Opening archives on the disc: \(d) of \(total)…"
                                : all > total ? "Showing pictures from \(total) of \(all) archives. Keep Offline to see everything." : nil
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
        guard let key = remoteKey else { return }
        analysisTimer?.invalidate()
        analysisTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.startAnalysis(key: key) }
        }
    }

    /// Downloads the whole disc into Downloads and opens it from there.
    func keepOffline() {
        guard let disc = remote else { return }
        let size = ByteCountFormatter.string(fromByteCount: Int64(disc.downloadSize), countStyle: .file)
        let alert = NSAlert()
        alert.messageText = "Keep “\(disc.title)” offline?"
        alert.informativeText = "ClipDisc downloads the whole disc (\(size)) from archive.org into your Downloads folder and opens it from there, with every picture available without a connection."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let safe = disc.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent(safe, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = disc.containers.isEmpty ? disc.entries.map(\.file) : disc.containers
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
                // A disc uploaded as one ZIP is unpacked so its folders and archives read like the real CD.
                if local.count == 1, local[0].pathExtension.lowercased() == "zip" {
                    remoteNote = "Unpacking…"
                    let zip = local[0]
                    try await Task.detached { try ArchiveOrg.unzip(zip, into: folder) }.value
                    try? FileManager.default.trashItem(at: zip, resultingItemURL: nil)
                    local = []
                }
                downloading = nil
                NSWorkspace.shared.activateFileViewerSelecting([folder])
                if let iso = local.first(where: { $0.pathExtension.lowercased() == "iso" }) { open(iso) } else { open(folder) }
            } catch {
                downloading = nil
                remoteNote = nil
                errorMessage = "The download stopped: \(error.localizedDescription)"
            }
        }
    }
}
