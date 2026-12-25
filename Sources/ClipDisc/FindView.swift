import SwiftUI
import AppKit

// FIND: one search box, the piles it digs in, a wall of pictures or covers, and a close look at one of them.

struct FindView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var digger = Digger.shared
    @ObservedObject private var covers = Covers.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: "FIND", steps: [("Write a word,", "or paste a link."), ("Tick where", "to look."), ("Keep what", "grabs you.")]) {
                Text("As long as you like").ink(16.5, bold: true)
            }
            HStack(alignment: .center, spacing: 30 * k) {
                SearchBox().frame(width: 560 * k)
                PileTicks(edit: { desk.pile = $0 }).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 64 * k).padding(.top, 26 * k)
            HStack(spacing: 24 * k) {
                Show()
                if desk.covers { CoverLine() } else { FoundLine() }
            }
            .frame(height: 26 * k).padding(.top, 11 * k)
            HStack(alignment: .top, spacing: 24 * k) {
                VStack(alignment: .leading, spacing: 8 * k) {
                    if desk.covers { CoverWall() }
                    else if lib.rootURL == nil && !lib.isScanning && digger.usesDisc && digger.digging.isEmpty { NoDisc() }
                    else { Wall(openLarge: { desk.large = Big(item: $0) }) }
                    ImportLine()
                }
                Group {
                    if let item = lib.selectedItem { CloseLook(item: item, openLarge: { desk.large = Big(item: item) }, openIssue: { desk.large = Big(item: item, issue: true) }) }
                    else if !desk.covers { LookHint() }
                    else if let c = covers.cover { CoverLook(cover: c).id(c.id) } else { CoverHint() }
                }
                .frame(width: 408 * k)
            }
            .padding(.top, 7 * k)
        }
        .sheet(item: $desk.large) { b in LargeViewer(item: b.item, issue: b.issue, new: b.new) { i in if let p = i.page { lib.selection = digger.add(p).id } } }
        .background(Keys { key in
            guard key == Keys.space, let i = lib.selectedItem else { return false }
            desk.large = Big(item: i); return true
        })
        .sheet(item: $desk.pile) { PileSheet(pile: $0) }
        .onAppear { digger.openDisc = lib.remote?.identifier; look(0) }
        .onChange(of: lib.remote?.identifier) { _, d in digger.openDisc = d }
        .onChange(of: lib.searchText) { _, _ in look() }
        .onChange(of: desk.covers) { _, on in if on { lib.selection = nil }; look(0) }
        .onChange(of: desk.inside) { _, _ in look(0) }
        .task(id: "\(lib.remote?.identifier ?? "") \(lib.isScanning) \(digger.usesDisc && (desk.inside || !lib.searchText.isEmpty || lib.similarTo != nil))") {
            if digger.usesDisc && (desk.inside || !lib.searchText.isEmpty || lib.similarTo != nil) { lib.lookThrough() }
        }
        .onChange(of: digger.ticked) { _, _ in if desk.inside { desk.inside = false } else if desk.covers { look() } }       // a tick means: look there
    }

    private func look(_ delay: Double? = nil) {
        let w = Digger.words(in: lib.searchText)
        digger.look(w, delay: delay ?? 0.9)
        if desk.covers { covers.look(digger.piles.filter { digger.ticked.contains($0.id) }, w, delay: delay ?? 0.7) }
    }
}

/// Single pictures, or whole things.
struct Show: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    var body: some View {
        HStack(spacing: 16 * k) {
            Text("SHOW").ink(14.5, bold: true)
            WordButton("PICTURES", on: !desk.covers) { desk.covers = false }.help("⌘4")
            WordButton("COVERS", on: desk.covers) { desk.covers = true }.help("Whole discs, zines and catalogues (⌘5)")
        }
        .fixedSize()
    }
}

/// Beside SHOW while the covers are on the wall.
struct CoverLine: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var covers = Covers.shared
    @ObservedObject private var digger = Digger.shared
    var body: some View {
        HStack(spacing: 16 * k) {
            Text(desk.fetching ?? lib.downloading.map { "Downloading the disc: \(Int($0 * 100))%" } ?? "Whole discs, zines and catalogues. Click one to look inside.").ink(14.5).monospacedDigit().lineLimit(1)
            Spacer(minLength: 0)
            if lib.searchText.isEmpty { WordButton("SHUFFLE") { covers.look(digger.piles.filter { digger.ticked.contains($0.id) }, [], delay: 0, again: true) }.fixedSize().help("Other covers") }
        }
    }
}

/// The piles to dig in, as boxes to tick.
struct PileTicks: View {
    @Environment(\.k) private var k
    @ObservedObject private var digger = Digger.shared
    let edit: (Pile) -> Void
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            FlowLayout(spacing: 15 * k) {
                ForEach(digger.piles) { p in
                    TickBox(title: p.name, isOn: Binding(get: { digger.ticked.contains(p.id) }, set: { digger.tick(p, $0) }), size: 14.5)
                        .padding(.trailing, 14 * k)
                        .help(help(p))
                        .contextMenu {
                            if digger.own.contains(p) {
                                Button("Change This Pile…") { edit(p) }
                                Button("Throw It Out") { digger.throwOut(p) }
                            } else if p.id != Pile.clipArt.id {
                                Button("Make Your Own from This…") { var c = p; c.id = UUID().uuidString; c.name = "MY " + p.name; edit(c) }
                            }
                        }
                }
                WordButton("+ YOUR OWN PILE") { edit(Pile(name: "")) }.help("Say where to dig, and give it a name")
            }
            .padding(.top, 9 * k).padding(.leading, 3 * k)      // room for the ticks, which go over the edge of their boxes
        }
    }
    private func help(_ p: Pile) -> String {
        if p.id == Pile.clipArt.id { return "The disc you have open. With a word: every clip art disc on archive.org too." }
        return "On archive.org: " + (p.collections + p.subjects).joined(separator: ", ") + (digger.own.contains(p) ? ". Right-click to change it." : "")
    }
}

/// Over the wall: how much was found, ways to narrow or follow the search, and what the digging is up to.
struct FoundLine: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var digger = Digger.shared

    var body: some View {
        HStack(spacing: 20 * k) {
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 16 * k) { if desk.inside { place }; ways } }
            if let f = desk.fetching { Text(f).ink(14.5).fixedSize() }
            if digger.usesDisc, let l = lib.looking { Text(l).ink(14.5).monospacedDigit().fixedSize() }
            if let d = digging { Text(d).ink(14.5).monospacedDigit().fixedSize() }
            if blank { WordButton("SHUFFLE") { if digger.usesDisc { lib.reshuffle() }; digger.look([], delay: 0, again: true) }.fixedSize().help("Other pictures") }
        }
    }

    /// What you are inside of, and the way out.
    @ViewBuilder private var place: some View {
        Text("INSIDE").ink(14.5, bold: true)
        Text(lib.discTitle.count > 34 ? lib.discTitle.prefix(33) + "…" : lib.discTitle).ink(14.5).help(lib.discTitle)
        WordButton("OUT AGAIN") { desk.inside = false }.help("Back to everything you ticked")
        if let r = lib.remote {
            if r.sealed { Text("It is packed, only the cover shows.").ink(14.5) }
            WordButton("SAVE IT ON THIS MAC") { lib.keepOffline() }.disabled(lib.downloading != nil)
            WordButton("SEE ITS PAGE") { NSWorkspace.shared.open(r.pageURL) }.help("On archive.org")
        }
    }

    private var blank: Bool { lib.searchText.isEmpty && lib.similarTo == nil }
    private var digging: String? {
        guard lib.similarTo == nil, !digger.digging.isEmpty else { return nil }
        if let n = digger.note { return n }
        guard digger.working else { return nil }
        if digger.titlesOnly { return "Digging by title only: archive.org can’t look inside issues right now" }
        if digger.opened > 0 { return "Digging. \(digger.opened) \(digger.opened == 1 ? "disc" : "discs") opened" }
        return digger.finds.isEmpty ? (blank ? "Digging. The first ones take about ten seconds." : "Digging for pictures that show it") : "Digging"
    }
    private var count: String {
        let d = digger.usesDisc ? lib.filtered.count : 0, s = digger.finds.count
        let a = "\(d) \(d == 1 ? "picture" : "pictures")", b = "\(s) from archive.org"
        if digger.digging.isEmpty { return a }
        return digger.usesDisc && lib.rootURL != nil ? "\(a) on the disc, \(b)" : b
    }

    @ViewBuilder private var ways: some View {
        let concepts = lib.searchText.isEmpty ? [] : (lib.meaningQuery?.concepts ?? [])
        if let s = lib.similarTo, let i = lib.itemsByID[s] {
            Text("\(lib.exploreMode.title.uppercased()): \(i.baseName)").ink(14.5, bold: true)
            if lib.exploreMode == .oppositeOf { ForEach(lib.opposite(i), id: \.self) { w in WordButton(w) { lib.similarTo = nil; lib.searchText = w }.help("Search for “\(w)”") } }
            WordButton("BACK") { lib.similarTo = nil }
        } else if digger.usesDisc, let busy = status {
            Text(busy).ink(14.5)
        } else if concepts.count > 1 && digger.usesDisc {
            WordButton("ALL OF IT", on: lib.meaningFocus == nil) { lib.meaningFocus = nil }
            ForEach(Array(concepts.enumerated()), id: \.offset) { n, c in
                WordButton(c.label.uppercased(), on: lib.meaningFocus == n) { lib.meaningFocus = lib.meaningFocus == n ? nil : n }
            }
            Text(count).ink(14.5)
        } else {
            Text(count).ink(14.5)
            if digger.usesDisc {
                if lib.meaningReady {
                    ForEach(lib.wordChips, id: \.0) { w, _ in
                        let on = lib.searchText.lowercased() == w
                        WordButton(w, on: on) { lib.searchText = on ? "" : w }
                    }
                } else {
                    if !lib.meaningInstalled { WordButton("TURN ON SEARCH BY MEANING") { lib.offerMeaningInstall() }.disabled(lib.meaningInstall != nil) }
                    ForEach(lib.categoryCounts, id: \.0) { c, _ in WordButton(c, on: lib.categories.contains(c)) { toggle(c, in: &lib.categories) } }
                }
            }
        }
    }

    private var status: String? {
        if let p = lib.meaningInstall { return "Downloading search by meaning: \(Int(p * 100))%" }
        if let p = lib.downloading { return "Downloading the disc: \(Int(p * 100))%" }
        if lib.isScanning { return lib.status }
        if let n = lib.remoteNote { return n }
        if lib.isAnalyzing { return "Looking at the pictures: \(Int(lib.analysisProgress * 100))%. You can search already." }
        return nil
    }
}

struct SearchBox: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var kept = KeptStore.shared
    @FocusState private var focused: Bool

    /// Words go to the search. A link stays here: pasted, it opens at once; typed, with Return.
    private var text: Binding<String> {
        Binding(get: { desk.link ?? lib.searchText }, set: { new in
            let old = desk.link ?? lib.searchText
            guard new != old else { return }
            guard ArchiveOrg.looksLikeLink(new) else { desk.link = nil; lib.searchText = new; return }
            if desk.link == nil, !lib.searchText.isEmpty, new.hasPrefix(lib.searchText) { lib.searchText = "" }     // its first letters weren't a word
            desk.link = new
            let pasted = new.count > old.count + 1 || new.count == old.count && zip(new, old).filter { $0 != $1 }.count > 1
            if pasted, ArchiveOrg.link(new) != nil { open() }
        })
    }
    private func open() { if let l = desk.link { focused = false; desk.lookInside(l, lib: lib) } }

    var body: some View {
        let word = lib.searchText.trimmingCharacters(in: .whitespaces)
        HStack(spacing: 14 * k) {
            TextField("", text: text, prompt: Text("rabbit, secret, any archive.org link").foregroundStyle(Ink.faint))
                .textFieldStyle(.plain).ink(desk.link == nil ? 28 : 18, bold: true).focused($focused)
                .onSubmit {
                    if desk.link != nil { open(); return }
                    focused = false; Digger.shared.look(Digger.words(in: lib.searchText), delay: 0)
                }
            if desk.link != nil {
                WordButton("LOOK INSIDE", size: 13) { open() }.disabled(desk.fetching != nil)
                WordButton("CLEAR", size: 13) { desk.link = nil }
            } else if !word.isEmpty {
                if !kept.isKept(word: word) { WordButton("KEEP WORD", size: 13) { kept.keep(word: word, from: "FIND") }.help("Put these words in Kept") }
                WordButton("CLEAR", size: 13) { lib.searchText = "" }
            }
        }
        .padding(.horizontal, 20 * k)
        .frame(maxHeight: .infinity)
        .background(Color.white)
        .inkFrame(8)
        .contentShape(Rectangle()).onTapGesture { focused = true }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in focused = true }
    }
}
extension Notification.Name { static let focusSearch = Notification.Name("clipdisc.focusSearch") }

/// Under the wall: bringing in your own, and what is open behind CLIP ART.
struct ImportLine: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var digger = Digger.shared

    /// The disc's clip art folder, when it has other things too.
    private var clipArea: String? {
        guard lib.areas.count > 1 else { return nil }
        return lib.areas.first { ($0.id + " " + ($0.description ?? "")).uppercased().contains("CLIP") }?.id
    }

    var body: some View {
        HStack(spacing: 16 * k) {
            Text("GOT YOUR OWN?").ink(13, bold: true)
            WordButton("IMPORT A DISC", size: 13) { bring(.disc) }.help("A CD in the drive, or a disc image")
            WordButton("A FOLDER", size: 13) { bring(.folder) }
            WordButton("A FILE", size: 13) { bring(.file) }.help("Pictures, PDFs, Photoshop files, ZIPs")
            Text("Or drop it anywhere.").ink(13)
            Spacer(minLength: 0)
            if !desk.covers, digger.usesDisc, lib.rootURL != nil {
                if let a = clipArea {
                    TickBox(title: "ITS CLIP ART FOLDER ONLY", isOn: Binding(get: { lib.sidebar == .area(a) }, set: { lib.sidebar = $0 ? .area(a) : .all }), size: 12).fixedSize()
                }
                if !desk.inside { WordButton(lib.discTitle.count > 22 ? lib.discTitle.prefix(21).trimmingCharacters(in: .whitespaces) + "…" : lib.discTitle, size: 12) { desk.inside = true }.help("Look only inside “\(lib.discTitle)”") }
            }
        }
        .lineLimit(1).fixedSize(horizontal: false, vertical: true)
        .padding(.top, 5 * k)
        .frame(height: 27 * k)
    }
    private func bring(_ what: Library.Bring) { desk.bring(lib.choose(what), lib: lib) }
}

@MainActor func toggle(_ v: String, in set: inout Set<String>) {
    if NSEvent.modifierFlags.contains(.command) {
        if set.contains(v) { set.remove(v) } else { set.insert(v) }
    } else {
        set = set == [v] ? [] : [v]
    }
}

struct NoDisc: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @State private var volumes: [URL] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 18 * k) {
            Text("No disc yet.").ink(46, bold: true)
            HStack(spacing: 16 * k) {
                SolidButton(title: "IMPORT A DISC", size: 22, height: 60, fill: false) { desk.bring(lib.choose(.disc), lib: lib) }
                FrameButton(title: "PICK ONE BY ITS COVER", size: 22, height: 60, fill: false) { desk.covers = true }
            }
            ForEach(volumes, id: \.self) { v in WordButton("Open “\(v.lastPathComponent)”", size: 17) { desk.bring([v], lib: lib) } }
            Text("A CD, a disc image, a folder, pictures, or an archive.org link dropped here all work.\nOriginals are only read, never changed.").ink(16.5)
            Spacer(minLength: 0)
        }
        .padding(28 * k)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .inkFrame(3.4)
        .onAppear { volumes = Library.insertedDiscs() }
    }
}

// MARK: - The wall

/// A small picture, sharp when it's tiny. Used on the wall and in Kept.
struct Thumb: View {
    let item: ClipItem
    let trim: Bool
    @State private var image: NSImage?
    @State private var failed = false
    @State private var slow = false
    var body: some View {
        GeometryReader { g in
            ZStack {
                if let image = image ?? ThumbnailCache.shared.cached(item.id) {      // seen before: there at once, no empty box first
                    let w = image.size.width, h = image.size.height
                    let s = min(g.size.width / max(1, w), g.size.height / max(1, h), 3)     // tiny icons grow at most three times
                    Image(nsImage: image).resizable().interpolation(s > 1 ? .none : .high).frame(width: w * s, height: h * s)
                } else if failed {
                    Text("?").ink(24, bold: true).foregroundStyle(Ink.faint)
                } else if slow {
                    Digging().scaleEffect(min(1, g.size.width / 100, g.size.height / 70))
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .task(id: item.id + (trim ? "t" : "")) {
            failed = false; slow = false
            image = ThumbnailCache.shared.cached(item.id)
            guard image == nil else { return }
            // Pictures on this Mac are there in a blink; a shovel that only flashes up would be a flicker of its own.
            let wait = Task { try? await Task.sleep(for: .milliseconds(120)); if !Task.isCancelled { slow = true } }
            image = await ThumbnailCache.shared.thumbnail(for: item, trim: trim)
            wait.cancel()
            failed = image == nil && !Task.isCancelled
        }
    }
}

/// Keeps the wall still. What you have seen stays where it is; only the part further down is sorted again when more is found.
final class WallOrder {
    private var key = "", list: [ClipItem] = []
    /// The pictures in view right now.
    var visible = Set<String>()
    private var sizes: [String: Int] = [:]
    var made: (sign: String, slots: [Wall.Slot])?

    func arrange(_ key: String, _ want: [ClipItem]) -> [ClipItem] {
        let seen = key == self.key ? (list.lastIndex { visible.contains($0.id) }).map { $0 + 1 } ?? 0 : 0
        self.key = key
        if seen > 0 {
            var rest = Dictionary(want.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let head = list.prefix(seen).compactMap { rest.removeValue(forKey: $0.id) }
            list = head + want.filter { rest[$0.id] != nil }
        } else { list = want }
        return list
    }

    /// Small files first. A scanned page is the biggest thing there is.
    func size(_ i: ClipItem) -> Int {
        if let s = sizes[i.id] { return s }
        let s = i.page != nil ? Int.max : i.byteSize ?? 1_000_000
        sizes[i.id] = s
        return s
    }
}

struct Wall: View {
    /// One place on the wall: a picture, or room kept for one that is still being dug up.
    struct Slot: Identifiable {
        let id: String
        var item: ClipItem?
        var dug: Int?           // the how-manieth find it is, or will be
        var at = 0              // the how-manieth picture on the wall
    }
    @State private var order = WallOrder()
    @EnvironmentObject var lib: Library
    @ObservedObject private var digger = Digger.shared
    @EnvironmentObject var studio: Studio
    @Environment(\.k) private var k
    @ObservedObject private var kept = KeptStore.shared
    @AppStorage("showNames") private var showNames = false
    @FocusState private var focused: Bool
    @State private var pinchBase: Double?
    let openLarge: (ClipItem) -> Void

    /// With a word: everything found, small files first, and a digging shovel wherever more is on its way.
    /// Without one: the disc and the piles take turns.
    private var slots: [Slot] {
        let disc = digger.usesDisc ? lib.filtered : [], typed = lib.searchText.trimmingCharacters(in: .whitespaces)
        let key = [typed, lib.meaningQuery?.text ?? "", "\(lib.meaningFocus ?? -1)", lib.similarTo ?? "", lib.exploreMode.title, "\(lib.sidebar)", "\(lib.sortOrder)", "\(lib.shuffleSeed)",
                   lib.categories.sorted().joined(), digger.ticked.sorted().joined(), "\(digger.inside)", lib.rootURL?.path ?? "", lib.discTitle].joined(separator: "|")
        let sign = "\(key)|\(lib.stamp)|\(digger.finds.count)|\(digger.finds.first?.item.id ?? "")|\(digger.busy)|\(digger.goal)"
        if let m = order.made, m.sign == sign { return m.slots }
        let out = lay(disc, key, typed)
        order.made = (sign, out)
        return out
    }

    private func lay(_ disc: [ClipItem], _ key: String, _ typed: String) -> [Slot] {
        func places(_ l: [ClipItem]) -> [Slot] { l.enumerated().map { Slot(id: $1.id, item: $1, at: $0) } }
        func room(_ n: Int) -> Slot { Slot(id: "waiting \(n)", dug: n) }
        guard lib.similarTo == nil else { return places(order.arrange(key, lib.filtered)) }
        var word: String?
        if let f = lib.meaningFocus, let c = lib.meaningQuery?.concepts, f < c.count, let w = digger.words, w.count > 1 { word = c[f].label.lowercased() }
        if !typed.isEmpty {
            let here = Set(disc.map { "\($0.name)|\(order.size($0))" })
            let clear = disc.filter { !lib.onlyMaybe($0) }
            // The same drawing is on many discs. One of each is enough.
            let looks = clear.prefix(200).compactMap { lib.look($0.id) }
            let dug = digger.finds.filter { f in
                (word == nil || f.word == word) && !here.contains("\(f.item.name)|\(order.size(f.item))") && !(f.look.map { l in looks.contains { Dig.same($0, l) } } ?? false)
            }.map(\.item)
            var maybe = disc.filter(lib.onlyMaybe), first: [ClipItem] = []
            // A word nothing on the disc clearly shows, like “secret”: the disc's best guesses are there to look at while the digging goes on.
            if clear.isEmpty { first = Array(maybe.prefix(12)); maybe.removeFirst(first.count) }
            let sorted = (clear + dug).map { ($0, order.size($0)) }.enumerated().sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }.map(\.element.0)
            let fromNet = Set(dug.map(\.id))
            var out = places(order.arrange(key, first + sorted)), n = 0
            for i in out.indices where fromNet.contains(out[i].id) { out[i].dug = n; n += 1 }
            // Each find takes the place of a shovel, so nothing below moves.
            if digger.busy { let end = out.count; out += (0..<max(4, digger.goal - digger.finds.count)).map { Slot(id: "waiting \(end + $0)", dug: digger.finds.count + $0) } }
            // What may show it, by a stretch, comes last, the likeliest first.
            return out + maybe.enumerated().map { Slot(id: $1.id, item: $1, at: first.count + sorted.count + $0) }
        }
        let mine = places(order.arrange(key, disc))
        var dug = digger.finds.enumerated().map { Slot(id: $1.item.id, item: $1.item, dug: $0, at: $0) }
        if digger.busy { dug += (0..<8).map { room(digger.finds.count + $0) } }
        guard !dug.isEmpty else { return mine }
        var out: [Slot] = []
        for n in 0..<max(dug.count, mine.count) {
            if n < mine.count { out.append(mine[n]) }
            if n < dug.count { out.append(dug[n]) }
        }
        return out
    }

    var body: some View {
        let slots = slots
        GeometryReader { g in
            let cols = max(2, Int((g.size.width / (lib.thumbnailSize * 1.55)).rounded()))
            let w = g.size.width / CGFloat(cols), h = w * 0.64
            ZStack {
                Color.white
                if slots.isEmpty {
                    if lib.isScanning || !settled { Digging() } else { nothing }
                } else {
                    wall(slots, cols, h)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
            .inkFrame(3.4)
        }
    }

    /// The search has begun but its answer isn't in yet.
    private var settled: Bool { !lib.meaningReady || lib.searchText.trimmingCharacters(in: .whitespacesAndNewlines) == (lib.meaningQuery?.text ?? "") || lib.similarTo != nil }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 12 * k) {
            Text("Nothing here.").ink(34, bold: true)
            Text(digger.ticked.isEmpty && !digger.inside ? "Tick a pile to dig in." : digger.note != nil ? "Try another word, or tick another pile."
                 : lib.searchText.isEmpty ? digger.inside ? "There are no pictures in it the app can read." : "This disc has no pictures the app can read." : "Try another word, or fewer.").ink(16.5)
            if !lib.searchText.isEmpty { WordButton("SHOW EVERYTHING") { lib.resetFilters(); lib.sidebar = .all } }
        }
    }

    private func wall(_ slots: [Slot], _ cols: Int, _ h: CGFloat) -> some View {
        let list = slots.compactMap(\.item)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: cols), spacing: 0) {
                    ForEach(slots) { s in
                        if let item = s.item {
                            cell(item, h).onAppear {
                                order.visible.insert(item.id); lib.cellAppeared(s.at, of: list)
                                if let d = s.dug { digger.reached(d) }
                            }
                            .onDisappear { order.visible.remove(item.id) }
                        } else {
                            Digging()
                                .frame(maxWidth: .infinity).frame(height: h).background(Color.white)
                                .overlay(Rectangle().stroke(.black, lineWidth: max(1, 3 * k)))
                                .onAppear { digger.reached(s.dug ?? 0) }
                        }
                    }
                }
            }
            .simultaneousGesture(MagnifyGesture()
                .onChanged { v in
                    if pinchBase == nil { pinchBase = lib.thumbnailSize }
                    lib.thumbnailSize = min(240, max(60, pinchBase! * v.magnification))
                }
                .onEnded { _ in pinchBase = nil })
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(.escape) { lib.selection = nil; return .handled }
            .onKeyPress(characters: [".", "k", "K"]) { _ in if let i = lib.selectedItem { lib.toggleKeep(i) }; return .handled }
            .onKeyPress(.rightArrow) { move(1, list, proxy) }
            .onKeyPress(.leftArrow) { move(-1, list, proxy) }
            .onKeyPress(.downArrow) { move(cols, list, proxy) }
            .onKeyPress(.upArrow) { move(-cols, list, proxy) }
            .onKeyPress(.return) { if let i = lib.selectedItem { StudioActions.add(i, lib: lib, studio: studio) }; return .handled }
            .onChange(of: lib.searchText) { _, _ in if let f = list.first { proxy.scrollTo(f.id, anchor: .top) } }
        }
    }

    private func cell(_ item: ClipItem, _ h: CGFloat) -> some View {
        let on = lib.selection == item.id
        return Thumb(item: item, trim: lib.trimWhitespace)
            .padding(.horizontal, 14 * k).padding(.vertical, 10 * k)
            .padding(.bottom, showNames ? 14 * k : 0)
            .frame(maxWidth: .infinity).frame(height: h)
            .background(Color.white)
            .overlay(alignment: .bottom) { if showNames { Text(item.baseName).ink(11).lineLimit(1).padding(.bottom, 7 * k) } }
            .overlay(alignment: .topLeading) { if item.isAnimated { Text("MOVES").ink(11, bold: true).padding(9 * k) } }
            .overlay(alignment: .topTrailing) {
                if lib.isKept(item) { Text("KEPT").ink(11, bold: true).foregroundStyle(.white).padding(.horizontal, 6 * k).padding(.vertical, 3 * k).background(.black) }
            }
            .overlay(Rectangle().stroke(.black, lineWidth: max(1, 3 * k)))
            .overlay { if on { Rectangle().strokeBorder(.black, lineWidth: 9 * k) } }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { StudioActions.add(item, lib: lib, studio: studio) }
            .simultaneousGesture(TapGesture().onEnded { lib.selection = item.id; focused = true })
            .contextMenu { ItemMenu(item: item, openLarge: { openLarge(item) }) }
            .onDrag { AssetDrop.provider(for: item) }
            .help(item.link == nil ? item.baseName : item.container)
    }

    private func move(_ delta: Int, _ list: [ClipItem], _ proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !list.isEmpty else { return .ignored }
        let idx = list.firstIndex { $0.id == lib.selection } ?? -delta.signum()
        let n = min(max(0, idx + delta), list.count - 1)
        lib.selection = list[n].id
        proxy.scrollTo(list[n].id)
        return .handled
    }
}

struct ItemMenu: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @EnvironmentObject var studio: Studio
    let item: ClipItem
    var openLarge: () -> Void
    var body: some View {
        Button("Put on Page") { StudioActions.add(item, lib: lib, studio: studio) }
        if let l = studio.primary, !l.isText { Button("Replace “\(l.asset.name)” on Page") { StudioActions.replace(l.id, with: item, lib: lib, studio: studio) } }
        ExploreMenu(item: item)
        if desk.home(of: item, lib) != nil { Button("Look Inside Its Disc") { desk.lookInside(item, lib: lib) } }
        Button("Large View") { openLarge() }
        Divider()
        Button(lib.isKept(item) ? "Remove from Kept" : "Keep") { lib.toggleKeep(item) }
        Divider()
        Button("Copy Image") { Exporter.copyToPasteboard(item) }
        Button("Export as PNG…") { Exporter.saveSingle(item, original: false) }
        Button("Save Original File…") { Exporter.saveSingle(item, original: true) }
    }
}

struct ExploreMenu: View {
    @EnvironmentObject var lib: Library
    let item: ClipItem
    var body: some View {
        Menu("Find More") {
            ForEach(Explore.allCases) { mode in
                Button(mode.title) { lib.explore(from: item, mode) }.disabled(!lib.canExplore(item, mode))
            }
        }
    }
}

extension Library {
    /// Only pictures on the open disc can lead to others; opposites also need search by meaning.
    func canExplore(_ item: ClipItem, _ mode: Explore) -> Bool {
        itemsByID[item.id] != nil && (mode == .looksLike || meaningReady)
    }
}

// MARK: - A close look

private struct LookHint: View {
    @Environment(\.k) private var k
    var body: some View {
        VStack(alignment: .leading, spacing: 14 * k) {
            Text("Click a picture.").ink(30, bold: true)
            ForEach([("K", "keep it"), ("RETURN", "put it on the page"), ("SPACE", "see it big, and close it"), ("ARROWS", "walk the wall"), ("⌘ +  ⌘ −", "bigger, smaller")], id: \.0) { a, b in
                HStack(spacing: 0) {
                    Text(a).ink(14.5, bold: true).frame(width: 110 * k, alignment: .leading)
                    Text(b).ink(16.5)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20 * k)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .inkFrame(3.4)
    }
}

struct CloseLook: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var kept = KeptStore.shared
    @StateObject private var model = PreviewModel()
    @AppStorage(Prep.cutoutKey) private var cutout = true
    @State private var showInfo = false
    @State private var cutting = false
    let item: ClipItem
    let openLarge: () -> Void
    let openIssue: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PreviewImage(model: model, cutout: cutout && !item.isWholePage, page: item.page != nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(14 * k)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { openLarge() }
                .onDrag {
                    model.stop()   // a playing GIF redraws many times a second, which freezes the drag
                    return AssetDrop.provider(for: item, image: model.image, frame: model.isAnimation ? model.frameIndex : nil)
                } preview: { DragPreview(image: model.image) }
                .overlay(alignment: .bottomLeading) { PlaybackControls(model: model).padding(12 * k) }
                .help("Drag it to Pixelmator or Finder. Double-click or press Space to see it big.")
                .sheet(isPresented: $cutting) {
                    if let p = item.page {
                        CutSheet(page: p, image: model.image) { cut in
                            cutting = false
                            if let cut { lib.selection = Digger.shared.add(p.with(cut: cut)).id }
                        }
                    }
                }
            Rule(width: 3)
            VStack(alignment: .leading, spacing: 9 * k) {
                HStack(spacing: 14 * k) {
                    Text(item.baseName).ink(17, bold: true).lineLimit(1)
                    Spacer(minLength: 0)
                    WordButton("DETAILS", size: 12) { showInfo.toggle() }
                        .popover(isPresented: $showInfo, arrowEdge: .leading) { PictureInfo(item: item) }
                }
                if let r = lib.readings(item) {
                    words("Shows", r.shows)
                    if !r.ideas.isEmpty { words("Could mean", r.ideas) }
                } else if item.page != nil || desk.home(of: item, lib) == nil {
                    Text(item.id.hasPrefix("kept::") ? "Kept from \(item.container)" : item.page.map { p in (p.year.map { "\($0), " } ?? "") + "page \(p.leaf + 1)" } ?? item.container).ink(14).lineLimit(1).help(item.container)
                }
                if let d = desk.home(of: item, lib) {
                    HStack(spacing: 12 * k) {
                        Text("On the disc \(d)").ink(14).lineLimit(1).help(d)
                        WordButton("LOOK INSIDE", size: 14.5) { desk.lookInside(item, lib: lib) }.fixedSize().help("Everything on this disc")
                    }
                }
                HStack(spacing: 12 * k) {
                    let on = lib.isKept(item)
                    SolidButton(title: on ? "KEPT" : "KEEP") { lib.toggleKeep(item) }
                        .disabled(kept.busy.contains(lib.keptKey(item) + "|" + item.id))
                        .help(on ? "Click to take it out of Kept (K)" : "Keep it, from any disc (K)")
                    if studio.comp.usedItemIDs.contains(item.id) {
                        FrameButton(title: "ON THE PAGE") { desk.place = .page }.help("Go to the page")
                    } else {
                        FrameButton(title: "PUT ON PAGE") { StudioActions.add(item, lib: lib, studio: studio) }.help("⌘↩")
                    }
                }
                .padding(.vertical, 3 * k)
                HStack(spacing: 0) {
                    if let p = item.page {
                        if p.cut != nil { WordButton("WHOLE PAGE", size: 12.5) { turn(p, 0) } }
                        else { WordButton("CUT A PIECE", size: 12.5) { cutting = true }.help("Take just one picture from the page") }
                        Spacer(minLength: 4)
                        WordButton("BEFORE", size: 12.5) { turn(p, -1) }.disabled(p.leaf == 0).help("The page before")
                        Spacer(minLength: 4)
                        WordButton("AFTER", size: 12.5) { turn(p, 1) }.help("The page after")
                        Spacer(minLength: 4)
                        WordButton("WHOLE ISSUE", size: 12.5) { openIssue() }.help("Leaf through every page")
                    } else {
                        ForEach(Explore.allCases) { mode in
                            let on = lib.similarTo == item.id && lib.exploreMode == mode
                            WordButton(mode.title.uppercased(), on: on, size: 12.5) { if on { lib.similarTo = nil } else { lib.explore(from: item, mode) } }
                                .disabled(!lib.canExplore(item, mode)).help(mode.help)
                            if mode != Explore.allCases.last { Spacer(minLength: 4) }
                        }
                    }
                }
                Rule()
                PrepBar(model: model, item: item)
            }
            .padding(.horizontal, 18 * k).padding(.vertical, 12 * k)
        }
        .background(Color.white)
        .inkFrame(3.4)
        .onChange(of: studio.infoRequest) { _, _ in showInfo = true }
        .task(id: item.id) { showInfo = false; cutting = false; await model.load(item) }
        .onDisappear { model.stop() }
    }

    private func turn(_ p: PageRef, _ n: Int) { lib.selection = Digger.shared.add(p.turned(by: n)).id }

    /// Every word here is a search.
    private func words(_ label: String, _ list: [String]) -> some View {
        HStack(spacing: 10 * k) {
            Text(label).ink(13)
            ForEach(list.prefix(4), id: \.self) { w in WordButton(w, size: 13) { lib.similarTo = nil; lib.searchText = w }.help("Search for “\(w)”") }
        }
        .lineLimit(1)
    }
}

/// Where a picture comes from, and your own words for it.
struct PictureInfo: View {
    @EnvironmentObject var lib: Library
    let item: ClipItem
    @State private var newTag = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(item.name).ink(17, bold: true).textSelection(.enabled)
            if !item.description.isEmpty { Text(item.description).ink(14).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            Rule(width: 3)
            if item.link == nil { row("SAVED", item.savedDate ?? "unknown") }
            row("FROM", item.container)
            row("PART OF", item.area.capitalized)
            row("KIND", item.format.rawValue + (item.format.isVector ? ", drawn in lines" : ""))
            row("SIZE", item.width > 0 ? "\(item.width) × \(item.height) pixels" : item.page != nil ? "as big as the scan" : "not downloaded yet")
            if let p = item.page, let r = Scans.known(p.issue)?.rights { row("RIGHTS", String(r.prefix(200))) }
            if !item.format.isVector && item.link == nil { row("COLOURS", item.colorDescription) }
            if item.frames > 1 { row("FRAMES", "\(item.frames)") }
            if let r = lib.remote, lib.itemsByID[item.id] != nil {
                row("DISC", "\(r.title)\(r.year.map { " (\($0))" } ?? "")")
                if let rights = r.rights { row("RIGHTS", rights) }
            }
            Rule()
            FlowLayout(spacing: 10) {
                ForEach(lib.tags(item), id: \.self) { t in WordButton(t + " ×", size: 13) { lib.removeTag(t, from: item) }.help("Remove this word") }
                TextField("", text: $newTag, prompt: Text("add your own word").foregroundStyle(Ink.faint))
                    .textFieldStyle(.plain).ink(13, bold: true).frame(width: 140)
                    .onSubmit { lib.addTag(newTag, to: item); newTag = "" }
                    .help("Search finds your own words too.")
            }
            HStack(spacing: 16) {
                if let l = item.link ?? KeptStore.shared.entry(for: item)?.link.flatMap({ URL(string: $0) }) { WordButton("SEE ON ARCHIVE.ORG", size: 13) { NSWorkspace.shared.open(l) } }
                else if item.id.hasPrefix("kept::") { EmptyView() }
                else if let r = lib.remote { WordButton("SEE ON ARCHIVE.ORG", size: 13) { NSWorkspace.shared.open(r.pageURL) } }
                else { WordButton("SHOW IN FINDER", size: 13) { NSWorkspace.shared.activateFileViewerSelecting([item.containerURL]) } }
                WordButton("SAVE THE ORIGINAL", size: 13) { Exporter.saveSingle(item, original: true) }
            }
        }
        .padding(18).frame(width: 360, alignment: .leading)
        .foregroundStyle(.black).background(Color.white)
    }
    private func row(_ a: String, _ b: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(a).ink(12, bold: true).frame(width: 84, alignment: .leading)
            Text(b).ink(14).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}
