import SwiftUI
import AppKit

/// One search through some piles. Works in the background and only as far ahead as you scroll.
final class Dig: @unchecked Sendable {
    struct Find: Sendable { let item: ClipItem; let word: String; let pile: String; let score: Float; var look: [Float]? = nil }
    /// The same drawing, saved again: another size, format or a white rim.
    static func same(_ a: [Float], _ b: [Float]) -> Bool { MeaningModel.dot(a, b) > 0.975 }

    private final class Source {
        enum Way { case titles, printed, every(String) }        // every: all discs, in this order; the word may be in their file names
        let pile: Pile, word: String, way: Way
        var tries = 0
        var leads: [ArchiveOrg.Lead] = [], page = 0, loading = false, done = false
        init(_ p: Pile, _ w: String, _ way: Way) { pile = p; word = w; self.way = way }
        var pages: Int { if case .every = way { return 45 }; return 12 }
    }
    /// A picture that has the word in its file name, not downloaded yet.
    private struct Shot { let item: ClipItem; let source: Source; let size: Int; let named: Bool }
    private enum Job { case lead(ArchiveOrg.Lead, Source), shot(Shot) }

    private let sources: [Source]
    private let cond = NSCondition()
    private let stopped = Atomic(false)
    private var wanted: Int, found = 0, turn = 0, working = 0, failures = 0
    private var seen = Set<String>(), perIssue: [String: Int] = [:]
    private var shots: [Shot] = [], opening = 0, opened = 0, files = Set<String>()       // shots: smallest file first
    private let onFind: @Sendable ([Find]) -> Void
    private let onEnd: @Sendable (_ online: Bool) -> Void
    var log: (@Sendable (String) -> Void)?
    /// The search inside the issues doesn't answer (true), or does again (false).
    var onTitlesOnly: (@Sendable (Bool) -> Void)?
    /// How many discs were looked into.
    var onOpened: (@Sendable (Int) -> Void)?
    /// The disc that is open already; its pictures are on the wall.
    var skip: String?
    /// For measuring: every picture that was judged, with its meaning.
    var seenPicture: (@Sendable (CGImage, [Float], String) -> Void)?

    /// Only pictures that look like this one.
    var near: [Float]?
    /// Measured: drawings of one thing are at 0.5 to 0.8, of different things at 0.2 to 0.45.
    static let alike: Float = 0.52
    private func close(_ v: [Float]?) -> Bool { near == nil || v == nil || MeaningModel.dot(v!, near!) >= Self.alike }
    private let held = Atomic(false)
    /// Rests while another wall is shown.
    func hold(_ on: Bool) { held.set(on); cond.lock(); cond.broadcast(); cond.unlock() }

    init(piles: [Pile], words: [String], wanted: Int, onFind: @escaping @Sendable ([Find]) -> Void, onEnd: @escaping @Sendable (Bool) -> Void) {
        let words = words.isEmpty ? [""] : words
        var s: [Source] = []
        for w in words { for p in piles where !p.isEmpty { s.append(Source(p, w, .titles)) } }
        for w in words where !w.isEmpty { for p in piles where p.kind == .pages && !p.isEmpty { s.append(Source(p, w, .printed)) } }
        for w in words where !w.isEmpty { for p in piles where p.kind == .discs && !p.isEmpty {
            // Small discs open quickly, the popular ones hold the most. Discs seen before come first: they need no download at all.
            let near = Source(p, w, .every("item_size asc"))
            if p.id == Pile.clipArtDiscs.id { near.leads = ArchiveOrg.discsSeen().map { ArchiveOrg.Lead(id: $0, doc: nil, title: $0) } }
            s += [near, Source(p, w, .every("downloads desc"))]
        } }
        sources = s; self.wanted = wanted; self.onFind = onFind; self.onEnd = onEnd
    }

    func start() { for _ in 0..<8 { Thread.detachNewThread { self.work() } } }
    func stop() { stopped.set(true); cond.lock(); cond.broadcast(); cond.unlock() }
    /// The wall was scrolled: go on until there are this many.
    func want(_ n: Int) { cond.lock(); if n > wanted { wanted = n; cond.broadcast() }; cond.unlock() }

    // MARK: Leads

    /// Called with the lock held.
    private func refill() {
        for s in sources where s.leads.count < 6 && !s.loading && !s.done {
            s.loading = true; s.page += 1
            let page = s.page
            Thread.detachNewThread {
                var got: [ArchiveOrg.Lead]?
                let t = Date()
                var printed = false
                switch s.way {
                case .printed: printed = true; got = try? ArchiveOrg.printed(s.pile, word: s.word, page: page, stop: self.stopped)
                case .every(let order): got = try? ArchiveOrg.leads(s.pile, word: "", page: page, sort: order)
                case .titles: got = try? ArchiveOrg.leads(s.pile, word: s.word, page: page, sort: s.pile.kind == .images && !s.word.isEmpty ? "item_size asc" : nil)
                }
                self.log?(String(format: "%@ %@ “%@” page %d: %@ in %.1f s", s.pile.name, "\(s.way)", s.word, page, got.map { "\($0.count)" } ?? "failed", Date().timeIntervalSince(t)))
                self.cond.lock()
                if printed && !self.stopped.get() { self.onTitlesOnly?(got == nil) }
                if got == nil, s.tries < 3, !self.stopped.get() {       // archive.org has bad moments: ask again, a little later each time
                    s.tries += 1; s.page -= 1
                    let pause = [4.0, 12, 30][s.tries - 1]
                    self.cond.unlock()
                    let until = Date().addingTimeInterval(pause)
                    while Date() < until && !self.stopped.get() { Thread.sleep(forTimeInterval: 0.25) }
                    self.cond.lock(); s.loading = false; self.cond.broadcast(); self.cond.unlock()
                    return
                }
                if got == nil { self.failures += 1 } else { s.tries = 0 }
                let l = got ?? []
                if l.isEmpty || page >= s.pages { s.done = true }
                // A random handful comes in random order already; the text search repeats items with many issues.
                s.leads += l; s.loading = false
                self.cond.broadcast(); self.cond.unlock()
            }
        }
    }

    private func next() -> Job? {
        cond.lock(); defer { cond.unlock() }
        while !stopped.get() {
            if !held.get(), found + working < wanted {
                refill()
                // A few keep opening discs, so there is a choice; the rest fetch the smallest picture known so far.
                if opening < (shots.isEmpty ? 8 : shots.count < 60 ? 4 : 0) {
                    for n in 0..<sources.count {
                        let s = sources[(turn + n) % sources.count]
                        while !s.leads.isEmpty {
                            let l = s.leads.removeFirst()
                            guard l.id != skip, perIssue[l.id, default: 0] < (l.doc == nil ? 1 : 3), seen.insert(l.id + "/" + (l.doc ?? "") + (s.pile.kind == .discs ? s.word : "")).inserted else { continue }
                            if s.pile.kind != .discs { perIssue[l.id, default: 0] += 1 }
                            turn = (turn + n + 1) % sources.count
                            opening += 1
                            return .lead(l, s)
                        }
                    }
                }
                if !shots.isEmpty { working += 1; return .shot(shots.removeFirst()) }
                if working == 0, opening == 0, sources.allSatisfy({ $0.done && !$0.loading }) {
                    stopped.set(true); cond.broadcast(); onEnd(failures < sources.count); return nil
                }
            }
            cond.wait(until: Date().addingTimeInterval(2))
        }
        return nil
    }

    private func work() {
        while let job = next() {
            let t = Date()
            var finds: [Find] = []
            switch job {
            case .lead(let lead, let s):
                var more: [Shot] = []
                autoreleasepool { if s.pile.kind == .discs { more = look(in: lead, s) } else { finds = open(lead, s) } }
                log?(String(format: "  %@ %@: %d in %.1f s", lead.id, lead.doc ?? "", finds.count + more.count, Date().timeIntervalSince(t)))
                cond.lock()
                opening -= 1
                if s.pile.kind == .discs { opened += 1; onOpened?(opened) }
                // The same file is on many discs: once is enough.
                shots += more.filter { files.insert("\($0.item.name)|\($0.size)").inserted }
                shots.sort { $0.size < $1.size }
            case .shot(let x):
                autoreleasepool { finds = develop(x) }
                cond.lock(); working -= 1
            }
            found += finds.count; cond.broadcast(); cond.unlock()
            if !finds.isEmpty && !stopped.get() { onFind(finds) }
        }
    }

    // MARK: Opening one disc

    /// The pictures on a disc that have the word in their name, folder or catalogue note. Only the list of files is read.
    private func look(in lead: ArchiveOrg.Lead, _ s: Source) -> [Shot] {
        guard !stopped.get(), let d = try? ArchiveOrg.loadDisc(lead.id, remember: false, progress: { _ in }) else { return [] }
        var all = RemoteScanner.scan(d).items.filter { !$0.junkByListing }
        // A few pictures lying beside a disc image are photos of the box and the disc.
        if !d.containers.isEmpty { let beside = all.filter { !$0.id.contains("::") }; if beside.count < 30 { all.removeAll { !$0.id.contains("::") } } }
        var hits: [(ClipItem, Bool)]
        if s.word.isEmpty { hits = all.shuffled().prefix(4).map { ($0, false) } }
        else {
            let n = Named(s.word), judged = MeaningModel.shared != nil      // BARNOWL and BOWL look the same to a file list; only looking at them tells
            hits = all.compactMap { i in
                if n.exactly(i.name) { return (i, true) }
                return n.maybe("\(i.name) \(i.description) \(i.container)", loose: judged) ? (i, false) : nil
            }
        }
        hits.sort { ($0.0.byteSize ?? .max) < ($1.0.byteSize ?? .max) }
        return hits.prefix(60).map { i, named in
            Shot(item: ClipItem(id: "dug::\(d.identifier)/\(i.id)", area: i.area, source: i.source, name: i.name, container: d.title, description: i.description,
                                format: i.format, width: i.width, height: i.height, colors: i.colors, frames: i.frames, subject: i.subject),
                 source: s, size: i.byteSize ?? .max, named: named)
        }
    }

    /// Fetches one of them, and keeps it if it shows the word.
    private func develop(_ x: Shot) -> [Find] {
        guard !stopped.get(), let data = try? x.item.loadData(), let img = x.item.decode(data), min(img.width, img.height) >= 16,
              let look = Look(img), !look.isBlank else { return [] }
        let v = MeaningModel.shared?.embed(image: img)
        guard shows(v, img, x.source.word, x.item.name, named: x.named), close(v), new(v) else { return [] }
        return [Find(item: x.item, word: x.source.word, pile: x.source.pile.id, score: 0, look: v)]
    }

    private var looks: [[Float]] = []
    private func new(_ v: [Float]?) -> Bool {
        guard let v else { return true }
        cond.lock(); defer { cond.unlock() }
        if looks.contains(where: { Self.same($0, v) }) { return false }
        looks.append(v)
        return true
    }

    /// File names from the days of eight letters: OWL2, BARNOWL, TELEPHON.
    struct Named: Sendable {
        let words: [String], stems: [String]
        init(_ word: String) {
            words = word.uppercased().split { !$0.isLetter && !$0.isNumber }.map { w in w.count > 3 && w.hasSuffix("S") && !w.hasSuffix("SS") ? String(w.dropLast()) : String(w) }
            stems = words.map { $0.count > 7 ? String($0.prefix(5)) : $0 }
        }
        private static func parts(_ t: String) -> [Substring] { t.uppercased().split { !$0.isLetter } }
        /// The name is the word, give or take a number or an ending.
        func exactly(_ name: String) -> Bool {
            let p = Self.parts((name as NSString).deletingPathExtension)
            return !words.isEmpty && words.allSatisfy { w in p.contains { $0 == w || $0 == w + "S" || (w.count > 8 && $0.count >= 8 && w.hasPrefix($0)) } }
        }
        func maybe(_ text: String, loose: Bool) -> Bool {
            let p = Self.parts(text)
            return !stems.isEmpty && stems.allSatisfy { s in p.contains { $0.hasPrefix(s) || (loose && ($0.hasSuffix(s) || (s.count > 4 && $0.contains(s)))) } }
        }
    }

    // MARK: Opening one issue

    private func open(_ lead: ArchiveOrg.Lead, _ s: Source) -> [Find] {
        switch s.pile.kind {
        case .pages: return pages(lead, s)
        case .discs: return []
        case .images:
            guard let i = try? Scans.issue(lead.id), let n = i.pictures.first(where: { ($0 as NSString).pathExtension.lowercased() != "gif" }) ?? i.pictures.first else { return [] }
            let f = RemoteFile(url: ArchiveOrg.downloadURL(i.id, n), size: 0, date: i.year)
            guard let d = try? ArchiveOrg.data(f), let img = PageRef.decode(d) else { return [] }
            let v = MeaningModel.shared?.embed(image: img)
            guard shows(v, img, s.word, i.title), close(v), new(v) else { return [] }
            let sized = RemoteFile(url: f.url, size: d.count, date: f.date)
            let item = ClipItem(id: "dug::\(i.id)/\(n)", area: "Images", source: .remote(sized), name: (n as NSString).lastPathComponent, container: [i.title, i.year].compactMap { $0 }.joined(separator: ", "),
                                description: "", format: ImageFormat.guess(ext: (n as NSString).pathExtension.lowercased()) ?? .jpeg, width: 0, height: 0, colors: nil, frames: 1, subject: nil)
            return [Find(item: item, word: s.word, pile: s.pile.id, score: 0, look: v)]
        }
    }

    private struct Candidate { let page: PageText; let hits: Int; let score: Double }

    private func pages(_ lead: ArchiveOrg.Lead, _ s: Source) -> [Find] {
        guard let issue = try? Scans.issue(lead.id), !issue.docs.isEmpty, !stopped.get() else { return [] }
        let word = s.word
        let doc = lead.doc.flatMap { n in issue.docs.first { $0.name == n } }
            ?? (word.isEmpty ? issue.docs.randomElement() : issue.docs.first { $0.name.localizedCaseInsensitiveContains(word) }) ?? issue.docs[0]
        let texts = Scans.pages(issue, doc)
        guard !stopped.get() else { return [] }

        // Pages that say the word come first, and the fewer other words on them the better: that is where the pictures are.
        let find = Self.pattern(word), avoid = s.pile.leaveOut.compactMap(Self.pattern)
        func count(_ r: NSRegularExpression, _ t: String) -> Int { r.numberOfMatches(in: t, range: NSRange(t.startIndex..., in: t)) }
        var list: [Candidate] = texts.compactMap { p in
            if avoid.contains(where: { count($0, p.text) > 0 }) { return nil }
            let n = p.text.unicodeScalars.count, quiet = 1 - Double(min(n, 3500)) / 3500
            let h = find.map { count($0, p.text) } ?? 0
            if find != nil { return h > 0 ? Candidate(page: p, hits: h, score: Double(min(h, 4)) * 0.4 + quiet * 1.6) : nil }
            return n > 15 ? Candidate(page: p, hits: 0, score: quiet + Double.random(in: 0...0.8)) : nil
        }
        list.sort { $0.score > $1.score }
        list = Array(list.prefix(4))
        // The title says it but no page does: the cover, and the pages with the fewest words.
        if list.isEmpty {
            guard lead.doc == nil else { return [] }
            if texts.isEmpty { list = [0, 1, 2].filter { $0 < issue.pages ?? 3 }.map { Candidate(page: PageText(leaf: $0, text: ""), hits: 0, score: 1) } }
            else {
                let quiet = texts.dropFirst(2).filter { $0.text.count > 15 }.sorted { $0.text.count < $1.text.count }.prefix(3)
                list = (Array(texts.prefix(2)) + quiet).map { Candidate(page: $0, hits: 0, score: 1) }
            }
        }

        // Look at them: cut out the pictures, throw away blank and wordy pages, and judge the rest by meaning.
        var out = [[(Find, Bool)]](repeating: [], count: list.count)
        let lock = NSLock(), model = MeaningModel.shared
        let match = model.flatMap { Match.of(word, $0) }
        DispatchQueue.concurrentPerform(iterations: list.count) { n in
            guard !stopped.get() else { return }
            let c = list[n], base = issue.ref(doc, c.page.leaf)
            guard let page = base.preview() else { return }
            let pics = PictureFinder.find(page)
            var mine: [(Find, Bool)] = []
            /// Judges the page or a piece of it; true if it is a picture.
            func judge(_ cut: PageRef.Cut?) -> Bool {
                guard let img = cut.map({ page.cropping(to: $0.rect(page.width, page.height)) }) ?? page, let look = Look(img), !look.isBlank else { return false }
                var score = Float(c.score) * 0.02, fits = word.isEmpty, seen: [Float]?
                if let model, let v = model.embed(image: img) {
                    seen = v
                    let wordy = MeaningModel.dot(v, Self.wordyPage(model)), pictury = MeaningModel.dot(v, Self.picturePage(model))
                    log?(String(format: "    p%d%@ wordy %.3f pic %.3f fit %.3f", c.page.leaf + 1, cut == nil ? "" : " cut", wordy, pictury, match?.score(v).fit ?? 0))
                    if wordy > pictury + (cut == nil ? 0.03 : 0.045) { return false }
                    if let match { score += match.score(v).fit; fits = match.shows(v) && close(v) }
                    seenPicture?(img, v, "\(base.issue) p\(c.page.leaf + 1)")
                } else if cut == nil && c.page.text.count > 1500 && !pics.full { return false }
                mine.append((Find(item: base.with(cut: cut).item, word: word, pile: s.pile.id, score: score, look: seen), fits))
                return true
            }
            if !judge(nil) { for cut in pics.cuts.prefix(4) { _ = judge(cut) } }
            lock.lock(); out[n] = mine; lock.unlock()
        }
        let all = out.flatMap { $0 }.sorted { $0.0.score > $1.0.score }
        // Only what shows the word. That it is printed on the same page isn't enough.
        // (With no word, or without search by meaning, one picture from each issue.)
        return match == nil ? all.prefix(1).map(\.0) : all.filter(\.1).prefix(3).map(\.0)
    }

    /// Does a picture show the word? A plain likeness score can't tell: it runs high for some words and low for others.
    /// So the word competes with everyday other things, and has to stand out from them.
    struct Match: Sendable {
        let want: [Float], others: [[Float]]

        func score(_ v: [Float]) -> (fit: Float, stands: Float) {
            let fit = MeaningModel.dot(v, want), o = others.map { MeaningModel.dot(v, $0) }
            let mean = o.reduce(0, +) / Float(o.count), spread = (o.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(o.count)).squareRoot()
            return (fit, (fit - mean) / max(spread, 0.001))
        }
        /// Both limits were set on 145 judged pictures for cat, rabbit, fish and money.
        func shows(_ v: [Float]) -> Bool { let s = score(v); return s.stands >= 2 && s.fit >= 0.15 }

        private static let lock = NSLock()
        nonisolated(unsafe) private static var things: [[Float]] = [], known: [String: Match] = [:]
        static func of(_ word: String, _ m: MeaningModel) -> Match? {
            guard !word.isEmpty else { return nil }
            lock.lock(); defer { lock.unlock() }
            if let k = known[word] { return k }
            if things.isEmpty { things = everyday.compactMap { m.embed(concept: $0) } }
            guard let want = m.embed(concept: word) else { return nil }
            // "dog" shouldn't compete with "a dog".
            let others = things.filter { MeaningModel.dot($0, want) < 0.85 }
            guard others.count > 10 else { return nil }
            let k = Match(want: want, others: others)
            known[word] = k
            return k
        }
        static let everyday = ["a man", "a woman", "a child", "a group of people", "a crowd", "a face", "a hand", "a musician with a guitar", "a rock band",
            "a building", "a house", "a street", "a landscape", "a tree", "flowers", "a car", "an airplane", "a ship", "a machine", "a computer", "a telephone", "furniture",
            "a room", "food", "a bottle", "clothes", "a book", "a map", "a chart", "a table of numbers", "an advertisement", "a logo", "lettering", "handwriting", "a pattern",
            "a comic strip", "a magazine cover", "a superhero", "a monster", "a dog", "a horse", "a bird", "an animal", "a weapon", "a sports player", "a skull",
            "the moon and stars", "a spaceship", "a sign", "a form to fill in", "a page of text"]
    }

    /// For pictures found by their title or file name; without search by meaning the name has to do.
    private func shows(_ v: [Float]?, _ img: CGImage, _ word: String, _ what: String, named: Bool = false) -> Bool {
        guard let m = MeaningModel.shared, let match = Match.of(word, m), let v else { return true }
        seenPicture?(img, v, what)
        if match.shows(v) { return true }
        guard named else { return false }
        let s = match.score(v)          // called OWL2: then it only has to look a little like one
        return s.stands >= 0.8 && s.fit >= 0.1
    }

    /// The word, or the words in a row, also with an ending: “rabbit” finds “rabbits”.
    static func pattern(_ word: String) -> NSRegularExpression? {
        let parts = word.split { !$0.isLetter && !$0.isNumber }.map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard !parts.isEmpty else { return nil }
        return try? NSRegularExpression(pattern: "\\b" + parts.joined(separator: "\\W+") + (parts.last!.count > 3 ? "\\w{0,3}" : "") + "\\b", options: .caseInsensitive)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: (wordy: [Float], picture: [Float])?
    private static func kinds(_ m: MeaningModel) -> (wordy: [Float], picture: [Float]) {
        lock.lock(); defer { lock.unlock() }
        if let c = cached { return c }
        func mean(_ t: [String]) -> [Float] {
            let v = t.compactMap { m.embed(text: $0) }
            guard let f = v.first else { return [] }
            return MeaningModel.unit(f.indices.map { i in v.reduce(0) { $0 + $1[i] } })
        }
        let c = (mean(["a page of text", "a scanned page full of printed text", "a newspaper page with columns of text", "a table of contents"]),
                 mean(["a drawing", "a photograph", "an illustration in a magazine", "a cartoon", "a magazine cover", "a comic strip"]))
        cached = c
        return c
    }
    private static func wordyPage(_ m: MeaningModel) -> [Float] { kinds(m).wordy }
    private static func picturePage(_ m: MeaningModel) -> [Float] { kinds(m).picture }

    /// A glance at a small picture: is there anything on it?
    struct Look {
        let spread: Double
        var isBlank: Bool { spread < 9 }
        init?(_ img: CGImage) {
            let n = 48
            guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            c.interpolationQuality = .medium
            c.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
            guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            // The rim is left out: a scanned blank page has dark edges.
            var v: [Double] = []
            for y in 4..<(n - 4) { for x in 4..<(n - 4) { v.append(Double(p[y * n + x])) } }
            let m = v.reduce(0, +) / Double(v.count)
            spread = (v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count)).squareRoot()
        }
    }
}

// MARK: - What FIND shows

/// Which piles are ticked, what was dug up, and the wall made from that and the open disc.
@MainActor
final class Digger: ObservableObject {
    static let shared = Digger()

    @Published private(set) var own: [Pile] = []
    @Published private(set) var ticked: Set<String>
    @Published private(set) var finds: [Dig.Find] = []
    @Published private(set) var busy = false
    @Published private(set) var note: String?
    /// archive.org's search inside the issues is out of order, so only titles are searched.
    @Published private(set) var titlesOnly = false
    /// The word the wall is for; nil before the first dig.
    private(set) var words: [String]?
    private var known: [String: ClipItem] = [:]
    /// Everything dug up since the app was opened, with what it looks like.
    private(set) var all: [String: Dig.Find] = [:]
    /// Walls you left, so that going back finds them as they were.
    private struct Aside { let key: String, words: [String], run: Int, finds: [Dig.Find], goal: Int, opened: Int, note: String?, titlesOnly: Bool, busy: Bool, dig: Dig? }
    private var aside: [Aside] = []
    private var key = "", count = 0
    private var dig: Dig?
    private var run = 0
    private var wait: Task<Void, Never>?
    /// Tests don't touch the ticks you made.
    var remembers = true
    /// How many scanned pictures the wall has asked for; below it the dig is at work.
    @Published private(set) var goal = 0
    var working: Bool { busy && finds.count < goal }

    var piles: [Pile] { Pile.builtIn + own }
    var usesDisc: Bool { inside || ticked.contains(Pile.clipArt.id) }
    /// Only what you opened is on the wall; the piles wait.
    var inside = false { didSet { if inside != oldValue { leave() } } }
    /// The covers are on the wall, so there is no digging for pictures.
    var resting = false
    var digging: [Pile] {
        if inside { return [] }
        return piles.filter { ticked.contains($0.id) && $0.id != Pile.clipArt.id }
            + (usesDisc && clipArtOnline ? [Pile.clipArtDiscs, Pile.clipArtImages] : [])
    }
    /// CLIP ART is every clip art disc on archive.org. Tests of the shell stay off the net.
    var clipArtOnline = true
    /// The archive.org disc that is open.
    var openDisc: String?
    /// Discs looked into for this search.
    @Published private(set) var opened = 0

    init() {
        ticked = Set(UserDefaults.standard.stringArray(forKey: "piles") ?? ["zines", "magazines", "clipart"])
        loadOwn()
    }

    func item(_ id: String) -> ClipItem? {
        if let i = known[id] { return i }
        return PageRef(id: id).map(add)         // kept earlier, before the app was last closed
    }
    /// Makes a page or a piece of one known, so it can be chosen, kept and put on the page.
    @discardableResult func add(_ p: PageRef) -> ClipItem { let i = p.item; known[i.id] = i; return i }

    /// For tests and pictures of the screen: exactly these piles.
    func only(_ ids: Set<String>) { ticked = ids; stop(); finds = []; aside = [] }

    func tick(_ p: Pile, _ on: Bool) {
        if on { ticked.insert(p.id) } else { ticked.remove(p.id) }
        if remembers { UserDefaults.standard.set(Array(ticked), forKey: "piles") }
        let w = words ?? []; look(w, delay: 0.5, near: near)
    }

    /// "rabbit, telephone" digs for each word; anything else is one phrase.
    static func words(in text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(3).map { $0.lowercased() }
    }

    private var near: [Float]?

    /// `near`: only what looks like this picture.
    func look(_ w: [String], delay: Double = 0.9, near like: [Float]? = nil) {
        if resting { leave(); return }
        let piles = digging, now = ([w.joined(separator: ","), like.map { "\($0.prefix(4))" } ?? ""] + piles.map(\.id).sorted()).joined(separator: "|")
        // Return was pressed while the typing pause was still running: start now.
        guard now != key || words == nil || (delay == 0 && busy && dig == nil) else { return }
        leave()
        words = w; key = now; near = like
        if let n = aside.lastIndex(where: { $0.key == now }) {      // you were here before
            let a = aside.remove(at: n)
            run = a.run; finds = a.finds; goal = a.goal; opened = a.opened; note = a.note; titlesOnly = a.titlesOnly; busy = a.busy; dig = a.dig
            dig?.hold(false)
            return
        }
        count += 1; run = count
        let me = run
        goal = 24
        busy = !piles.isEmpty
        guard busy else { return }
        wait = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }        // let typing settle: every search is work for archive.org
            guard let self, !Task.isCancelled, me == self.run else { return }
            let d = Dig(piles: piles, words: w, wanted: self.goal, onFind: { f in
                Task { @MainActor in
                    guard me == self.run else { return }
                    // The picture comes onto the wall finished, not as an empty box.
                    let trim = UserDefaults.standard.object(forKey: "trimWhitespace") as? Bool ?? true
                    for x in f { self.known[x.item.id] = x.item; self.all[x.item.id] = x; _ = await ThumbnailCache.shared.thumbnail(for: x.item, trim: trim) }
                    guard me == self.run else { return }
                    self.finds += f
                }
            }, onEnd: { online in
                Task { @MainActor in
                    guard me == self.run else { return }
                    self.busy = false
                    self.note = !online ? "archive.org doesn’t answer. Try again in a moment."
                        : self.finds.isEmpty ? (w.isEmpty ? "Nothing came up." : (self.titlesOnly ? "archive.org can’t search inside issues right now, and no title led to “\(w.joined(separator: ", "))”." : "Nothing in these piles shows “\(w.joined(separator: ", "))”.")) : nil
                }
            })
            d.onTitlesOnly = { down in Task { @MainActor in if me == self.run { self.titlesOnly = down } } }
            d.skip = self.openDisc
            d.near = like
            d.onOpened = { n in Task { @MainActor in if me == self.run { self.opened = n } } }
            self.dig = d
            d.start()
        }
    }

    func stop() { wait?.cancel(); dig?.stop(); dig = nil; count += 1; run = count; busy = false; words = nil; key = "" }

    /// Clears the wall. What was found, and the digging, wait in case you come back.
    private func leave() {
        wait?.cancel()
        if let w = words, !finds.isEmpty {
            dig?.hold(true)
            aside.append(Aside(key: key, words: w, run: run, finds: finds, goal: goal, opened: opened, note: note, titlesOnly: titlesOnly, busy: busy && dig != nil, dig: dig))
            if aside.count > 5 { aside.removeFirst().dig?.stop() }
        } else { dig?.stop() }
        dig = nil; count += 1; run = count; words = nil; key = ""; near = nil
        finds = []; busy = false; note = nil; titlesOnly = false; opened = 0
    }
    /// Nothing to dig for.
    func rest() { leave() }

    /// The wall was scrolled to its `n`th scanned picture.
    func reached(_ n: Int) { if busy, n + 24 > goal { goal = n + 24; dig?.want(goal) } }

    // MARK: Your own piles

    var folder: URL {
        let u = AssetStore.baseDirectory.appendingPathComponent("Piles", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private func file(_ p: Pile) -> URL { folder.appendingPathComponent(p.id + ".pile") }

    private func loadOwn() {
        let f = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        own = f.filter { $0.pathExtension == "pile" }.compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(Pile.self, from: $0) } }
            .sorted { $0.name < $1.name }
    }

    static func encoded(_ p: Pile) -> Data? {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? e.encode(p)
    }

    func save(_ p: Pile) {
        try? Self.encoded(p)?.write(to: file(p), options: .atomic)
        loadOwn()
        tick(p, true)
    }

    func throwOut(_ p: Pile) {
        if AssetStore.overrideBase != nil { try? FileManager.default.removeItem(at: file(p)) }       // tests keep out of your Trash
        else { try? FileManager.default.trashItem(at: file(p), resultingItemURL: nil) }
        let was = ticked.contains(p.id)
        loadOwn()
        if was { tick(p, false) }
    }

    /// A pile file from someone else. It always gets its own place, so it can't replace one of yours.
    @discardableResult func take(_ url: URL) -> Pile? {
        guard let d = try? Data(contentsOf: url), d.count < 100_000, var p = try? JSONDecoder().decode(Pile.self, from: d), !p.isEmpty else { return nil }
        if let same = own.first(where: { $0.name == p.name && $0.query == p.query }) { tick(same, true); return same }
        p.id = UUID().uuidString
        p.name = String(p.name.prefix(24))
        save(p)
        return p
    }
}
