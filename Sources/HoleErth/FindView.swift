import SwiftUI
import AppKit

// FIND: every thing has one home, and its buttons live there. The search, the wall, one picture, one disc.
// The search and the wall are here, the picture’s card at the end, the disc’s card in DiscCard.swift.

struct FindView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var digger = Digger.shared
    @ObservedObject private var covers = Covers.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: "FIND", steps: desk.inside ? [("You are inside", lib.placeWord.replacingOccurrences(of: "this ", with: "one ") + "."), ("Look around,", "or write a word."), ("Keep what", "grabs you.")]
                      : [("Write a word,", "or paste a link."), ("Tick where", "to look."), ("Keep what", "grabs you.")]) {
                Text("As long as you like").ink(16.5, bold: true)
            }
            HStack(alignment: .center, spacing: 30 * k) {
                SearchBox().frame(width: 560 * k)
                if desk.inside { WordBox() }        // the piles aren't searched in here, so they aren't shown either
                else { PileTicks(edit: { desk.pile = $0 }).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .frame(height: 64 * k).padding(.top, 22 * k)
            HStack(spacing: 24 * k) {
                WallLine().frame(maxWidth: .infinity, alignment: .leading)
                if desk.inside { CardSwitch().frame(width: 408 * k, alignment: .leading) }
            }
            .frame(height: 26 * k).padding(.top, 13 * k)
            HStack(alignment: .top, spacing: 24 * k) {
                Group { if desk.covers { CoverWall() } else { Wall(openLarge: { desk.large = Big(item: $0) }) } }
                Group {
                    if let item = lib.selectedItem, !(desk.inside && desk.about) { CloseLook(item: item, openLarge: { desk.large = Big(item: item) }, openIssue: { desk.large = Big(item: item, issue: true) }) }
                    else if desk.inside { DiscCard() }
                    else if !desk.covers { LookHint() }
                    else if let c = covers.cover { CoverLook(cover: c).id(c.id) } else { CoverHint() }
                }
                .frame(width: 408 * k)
            }
            .padding(.top, 9 * k)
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
        .onChange(of: desk.inside) { _, _ in desk.about = false; look(0) }
        .onChange(of: lib.selection) { _, i in if i != nil { desk.about = false } }       // the card is about what you clicked last
        .task(id: "\(lib.remote?.identifier ?? "") \(lib.isScanning) \(digger.usesDisc && (desk.inside || !lib.searchText.isEmpty || lib.similarTo != nil))") {
            if digger.usesDisc && (desk.inside || !lib.searchText.isEmpty || lib.similarTo != nil) { lib.lookThrough() }
        }
        .onChange(of: lib.exploreWords) { _, _ in look(0) }
        .onChange(of: lib.opened) { _, o in         // it couldn't be opened after all; the link stays, to look at or try again
            if o == nil && desk.inside { let l = desk.link; desk.goOut(lib); desk.link = l }
        }
        .onChange(of: digger.ticked) { _, _ in if desk.inside { desk.goOut(lib) } else if desk.covers { look() } }       // a tick means: look there
    }

    private func look(_ delay: Double? = nil) {
        if lib.similarTo != nil, !desk.covers {
            guard let w = lib.exploreWords else { return }      // still working out what the picture shows
            if w.isEmpty { digger.rest() } else { digger.look(w, delay: 0, near: lib.exploreMode == .looksLike ? lib.exploreVector : nil) }
            return
        }
        let w = Digger.words(in: lib.searchText)
        digger.look(w, delay: delay ?? 0.9)
        if desk.covers { covers.look(digger.piles.filter { digger.ticked.contains($0.id) }, w, delay: delay ?? 0.7) }
    }
}

/// Over the card: the picture you clicked, or the disc you are in.
struct CardSwitch: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    var body: some View {
        let picture = lib.selectedItem != nil && !desk.about
        HStack(spacing: 16 * k) {
            WordButton("PICTURE", on: picture) { desk.about = false }.disabled(lib.selectedItem == nil).help("The picture you clicked")
            WordButton(lib.placeName, on: !picture) { desk.about = true }.help("Everything about \(lib.placeWord)")
        }
        .fixedSize()
    }
}

/// The piles to dig in, as boxes to tick.
struct PileTicks: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var digger = Digger.shared
    let edit: (Pile) -> Void
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            FlowLayout(spacing: 15 * k, lastRight: true) {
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
                WordButton("+ NEW PILE") { edit(Pile(name: "")) }.help("Say where to dig, and give it a name")
                WordButton("IMPORT YOUR OWN") { desk.bring(lib.choose(), lib: lib) }.help("A disc, a folder or files. Or drop them anywhere in this window. (⌘O)")
            }
            .padding(.top, 9 * k).padding(.leading, 3 * k)      // room for the ticks, which go over the edge of their boxes
        }
    }
    private func help(_ p: Pile) -> String {
        if p.id == Pile.clipArt.id { return "Every clip art disc on archive.org." }
        return "On archive.org: " + (p.collections + p.subjects).joined(separator: ", ") + (digger.own.contains(p) ? ". Right-click to change it." : "")
    }
}

/// Over the wall: one sentence that says how many pictures there are, and from where.
struct WallLine: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var digger = Digger.shared

    var body: some View {
        let says = says
        HStack(spacing: 16 * k) {
            if !desk.inside {
                Group {
                    WordButton("PICTURES", on: !desk.covers) { desk.show(covers: false, lib) }.help("⌘4")
                    WordButton("WHOLE ISSUES", on: desk.covers) { desk.show(covers: true, lib) }.help("Finds whole discs, zines and magazines to look inside of (⌘5)")
                }
                .fixedSize()
            }
            Text(says).ink(14.5).monospacedDigit().lineLimit(1).help(says)
            if parts.count > 1 {
                HStack(spacing: 12 * k) {
                    WordButton("ALL OF IT", on: lib.meaningFocus == nil) { lib.meaningFocus = nil }
                    ForEach(Array(parts.enumerated()), id: \.offset) { n, c in
                        WordButton(c.uppercased(), on: lib.meaningFocus == n) { lib.meaningFocus = lib.meaningFocus == n ? nil : n }
                    }
                }
                .fixedSize()
            }
        }
    }

    /// Two things looked for at once can be seen one by one.
    private var parts: [String] {
        guard !lib.searchText.isEmpty, lib.similarTo == nil, !desk.covers, digger.usesDisc || lib.rootURL == nil else { return [] }
        return lib.rootURL == nil ? (digger.words.map { $0.count > 1 ? $0 : [] } ?? []) : (lib.meaningQuery?.concepts.map(\.label) ?? [])
    }

    private var says: String {
        if let f = desk.fetching { return f + "…" }
        if desk.waiting(lib) { return "A link. Click OPEN IT or press Return to see what is in it." }
        if let p = lib.downloading { return "Downloading the disc: \(Int(p * 100))%." }
        return desk.inside ? inside : outside
    }

    private func pictures(_ n: Int) -> String { n == 1 ? "1 picture" : "\(n.formatted()) pictures" }
    private var typed: String { lib.searchText.trimmingCharacters(in: .whitespaces) }

    private var inside: String {
        if lib.isScanning { return "Reading the list of what is on it." }
        if lib.remote?.sealed == true { return "This disc is packed, so only its cover shows. Save it on this Mac to see the rest." }
        let all = lib.items.count, n = lib.filtered.count, place = (lib.placeWord == "this disc" ? "on " : "in ") + lib.discTitle
        var s: String
        if lib.similarTo != nil, lib.exploreWords == nil { return "Looking at the picture." }
        if lib.similarTo != nil { s = "\(n.formatted()) of the \(pictures(all)) \(place), the \(lib.exploreMode == .looksLike ? "closest" : "most opposite") first." }
        else if n == all || typed.isEmpty && lib.categories.isEmpty && lib.sidebar == .all { s = "\(pictures(n)) \(place)." }
        else { s = "\(n.formatted()) of the \(pictures(all)) \(place)." }
        if let p = lib.meaningInstall { s += " Downloading search by meaning: \(Int(p * 100))%." }
        else if let r = lib.remoteNote { s += " " + r }
        else if let l = lib.looking { s += " " + l + "." }
        else if lib.isAnalyzing { s += " Looking at the pictures: \(Int(lib.analysisProgress * 100))%." }
        return s
    }

    private var outside: String {
        let names = digger.piles.filter { digger.ticked.contains($0.id) }.map(\.name), n = names.count
        guard n > 0 else { return "Tick at least one pile. That is where it searches." }
        let from = n > 3 ? "\(n) piles on archive.org" : n > 1 ? names.dropLast().joined(separator: ", ") + " and " + names.last! : names[0]
        if desk.covers { return "Whole discs, zines and magazines " + (typed.isEmpty ? "" : "about “\(typed)” ") + "from \(from)." }
        if lib.similarTo != nil, lib.exploreWords == nil { return "Looking at the picture." }
        let found = digger.finds.count + (digger.usesDisc ? lib.filtered.count : 0)
        if let note = digger.note { return found == 0 ? note : "\(pictures(found)) from \(from). \(note)" }
        let more = !digger.working ? "" : digger.titlesOnly ? " Digging by title only, archive.org can’t look inside issues right now."
            : digger.opened > 0 ? " Still digging, \(digger.opened) \(digger.opened == 1 ? "disc" : "discs") opened." : " Still digging."
        if found == 0 { return digger.working || digger.busy ? "Digging in \(from). The first ones take about ten seconds." : "Nothing found in \(from)." }
        let of: String
        if lib.similarTo == nil { of = typed.isEmpty ? "" : " of “\(typed)”" }
        else if lib.exploreMode == .looksLike { of = " that look like it" }
        else { let w = lib.exploreWords ?? []; of = w.isEmpty ? " of the opposite" : " of the opposite: " + w.prefix(3).joined(separator: ", ") + "," }
        return pictures(found) + of + " from \(from)." + more
    }
}

/// In the search box while LOOKS LIKE or OPPOSITE OF is on: what the pictures are compared with.
private struct LikeThis: View {
    @EnvironmentObject var lib: Library
    @Environment(\.k) private var k
    let item: ClipItem
    var body: some View {
        HStack(spacing: 13 * k) {
            Thumb(item: item, trim: true).frame(width: 74 * k, height: 40 * k)
            Text("\(lib.exploreMode.title.lowercased()) \(item.baseName)").ink(28, bold: true).lineLimit(1).minimumScaleFactor(0.6).truncationMode(.tail)
            Spacer(minLength: 0)
            WordButton("CLEAR", size: 13) { lib.similarTo = nil; lib.searchText = "" }.fixedSize()
        }
        .accessibilityElement(children: .contain)
    }
}

struct SearchBox: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @FocusState private var focused: Bool

    /// Words go to the search. A link stays here and waits for OPEN IT or Return. Inside of something, this says what that is.
    private var text: Binding<String> {
        Binding(get: {
            guard let l = desk.link else { return desk.inside ? lib.discTitle : lib.searchText }
            return desk.waiting(lib) ? l : l.replacingOccurrences(of: #"^https?://(www\.)?"#, with: "", options: .regularExpression)     // once it is open, the short way to write it
        }, set: { new in
            guard new != text.wrappedValue else { return }
            if desk.inside { desk.link = new; return }
            guard ArchiveOrg.looksLikeLink(new) else { desk.link = nil; lib.searchText = new; return }
            if desk.link == nil, !lib.searchText.isEmpty { lib.searchText = "" }     // its first letters weren't a word
            desk.link = new
        })
    }
    private func enter() {
        focused = false
        if desk.waiting(lib), let l = desk.link { desk.lookInside(l, lib: lib); return }
        if desk.inside {        // words in here instead of a link: out, and look for them everywhere
            let w = (desk.link ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ArchiveOrg.looksLikeLink(w), desk.link != nil else { return }
            desk.goOut(lib); lib.searchText = w
        } else { Digger.shared.look(Digger.words(in: lib.searchText), delay: 0) }
    }

    var body: some View {
        HStack(spacing: 14 * k) {
            if !desk.inside, desk.link == nil, !desk.covers, lib.similarTo != nil, let i = lib.exploreRef { LikeThis(item: i) } else { field }
        }
        .modifier(BoxLook()).onTapGesture { focused = true }
        .onChange(of: focused) { _, now in
            // A click picks up the whole link, as in Safari, so the next one replaces it.
            guard now, desk.inside || desk.link != nil else { return }
            Task {
                try? await Task.sleep(for: .seconds(0.12))
                guard focused else { return }
                (NSApp.windows.first { $0.isKeyWindow }?.firstResponder as? NSTextView)?.selectAll(nil)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in
            guard !desk.inside else { return }
            lib.similarTo = nil
            DispatchQueue.main.async { focused = true }
        }
    }

    @ViewBuilder private var field: some View {
            TextField("", text: text, prompt: Text("rabbit, secret, any archive.org link").foregroundStyle(Ink.faint))
                .textFieldStyle(.plain).ink(desk.link == nil && !desk.inside ? 28 : 18, bold: true).focused($focused)
                .onSubmit { enter() }
            if desk.waiting(lib) {
                if desk.fetching == nil { SolidButton(title: "OPEN IT", size: 15, height: 34, fill: false) { enter() }.fixedSize() } else { Digging().scaleEffect(0.5).frame(width: 40 * k, height: 34 * k) }
                WordButton("CLEAR", size: 13) { desk.link = desk.inside ? "" : nil }
            } else if desk.inside {
                WordButton(lib.wayOut.uppercased(), size: 14.5) { desk.goOut(lib) }.fixedSize().help("Out of \(lib.placeWord), back to the piles")
            } else { WordTools() }
    }
}

/// Inside of something: the word to look for in there.
struct WordBox: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 14 * k) {
            if lib.similarTo != nil, let i = lib.exploreRef { LikeThis(item: i) } else {
            TextField("", text: Binding(get: { lib.searchText }, set: { if ArchiveOrg.looksLikeLink($0) { desk.link = $0; lib.searchText = "" } else { lib.searchText = $0 } }),
                      prompt: Text("a word to find \(lib.placeWord == "this disc" ? "on" : "in") \(lib.placeWord)").foregroundStyle(Ink.faint))
                .textFieldStyle(.plain).ink(28, bold: true).focused($focused).onSubmit { focused = false }
            WordTools()
            }
        }
        .modifier(BoxLook()).onTapGesture { focused = true }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { _ in lib.similarTo = nil; DispatchQueue.main.async { focused = true } }
    }
}

private struct WordTools: View {
    @EnvironmentObject var lib: Library
    @ObservedObject private var kept = KeptStore.shared
    var body: some View {
        let word = lib.searchText.trimmingCharacters(in: .whitespaces)
        if !word.isEmpty {
            if !kept.isKept(word: word) { WordButton("KEEP WORD", size: 13) { kept.keep(word: word, from: "FIND") }.fixedSize().help("Put these words in Kept") }
            WordButton("CLEAR", size: 13) { lib.searchText = "" }.fixedSize()
        }
    }
}
private struct BoxLook: ViewModifier {
    @Environment(\.k) private var k
    func body(content: Content) -> some View {
        content.padding(.horizontal, 20 * k).frame(maxHeight: .infinity).background(Color.white).inkFrame(8).contentShape(Rectangle())
    }
}

extension Notification.Name { static let focusSearch = Notification.Name("clipdisc.focusSearch") }

@MainActor func toggle(_ v: String, in set: inout Set<String>) {
    if NSEvent.modifierFlags.contains(.command) {
        if set.contains(v) { set.remove(v) } else { set.insert(v) }
    } else {
        set = set == [v] ? [] : [v]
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
        let sign = "\(key)|\(lib.stamp)|\(digger.finds.count)|\(digger.finds.first?.item.id ?? "")|\(digger.busy)|\(digger.goal)|\(lib.exploreWords?.joined() ?? "-")"
        if let m = order.made, m.sign == sign { return m.slots }
        let out = lay(disc, key, typed)
        order.made = (sign, out)
        return out
    }

    private func lay(_ disc: [ClipItem], _ key: String, _ typed: String) -> [Slot] {
        func places(_ l: [ClipItem]) -> [Slot] { l.enumerated().map { Slot(id: $1.id, item: $1, at: $0) } }
        func room(_ n: Int) -> Slot { Slot(id: "waiting \(n)", dug: n) }
        if lib.similarTo != nil {       // what is known already, the best first, and then whatever is dug up for it
            let first = lib.filtered, have = Set(first.map(\.id) + [lib.similarTo!]), looks = first.prefix(100).compactMap { digger.all[$0.id]?.look }
            let dug = lib.exploreWords == nil ? [] : digger.finds.filter { f in !have.contains(f.item.id) && !(f.look.map { l in looks.contains { Dig.same($0, l) } } ?? false) }.map(\.item)
            let fresh = Set(dug.map(\.id))
            var out = places(order.arrange(key, first + dug)), n = 0
            for i in out.indices where fresh.contains(out[i].id) { out[i].dug = n; n += 1 }
            if lib.exploreWords == nil { return out + (0..<4).map { room($0) } }
            if digger.busy { let end = out.count; out += (0..<max(4, digger.goal - digger.finds.count)).map { Slot(id: "waiting \(end + $0)", dug: digger.finds.count + $0) } }
            return out
        }
        var word: String?
        if let f = lib.meaningFocus, let w = digger.words, w.count > 1 {
            if let c = lib.meaningQuery?.concepts, f < c.count { word = c[f].label.lowercased() } else if f < w.count { word = w[f] }
        }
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
                 : lib.searchText.isEmpty ? digger.inside ? "There are no pictures in it the app can read." : "This disc has no pictures the app can read." : "Try another word, or fewer. CLEAR shows everything again.").ink(16.5)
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
    /// Any picture can lead to others. Only without search by meaning it has to be on the open disc, and there are no opposites.
    func canExplore(_ item: ClipItem, _ mode: Explore) -> Bool {
        meaningInstalled || (itemsByID[item.id] != nil && mode == .looksLike)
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
            VStack(alignment: .leading, spacing: 3 * k) {
                Text("Got your own?").ink(16.5, bold: true)
                Text("Drop a disc, a folder or a file anywhere in this window.").ink(16.5).fixedSize(horizontal: false, vertical: true)
            }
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
                about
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
                HStack(spacing: 22 * k) {
                    ForEach(Explore.allCases) { mode in
                        let on = lib.similarTo == item.id && lib.exploreMode == mode
                        WordButton(mode.title.uppercased(), on: on) { if on { lib.similarTo = nil } else { lib.explore(from: item, mode) } }
                            .disabled(!lib.canExplore(item, mode)).help(mode.help)
                    }
                    if let p = item.page {
                        if p.cut != nil { WordButton("WHOLE PAGE") { lib.selection = Digger.shared.add(p.turned(by: 0)).id } }
                        else { WordButton("CUT A PIECE") { cutting = true }.help("Take just one picture from the page") }
                    }
                }
                .lineLimit(1)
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

    /// One line: where it comes from, with the way in. Or, when you are in there already, what it shows.
    @ViewBuilder private var about: some View {
        if let p = item.page {
            from((p.year.map { "\($0), " } ?? "") + "page \(p.leaf + 1)", item.container, "Leaf through every page of it") { openIssue() }
        } else if let d = desk.home(of: item, lib) {
            from((lib.home(of: item)?.disc).map(ArchiveOrg.isDisc) ?? true ? "On the disc \(d)" : "Part of \(d)", d, "Everything on this disc") { desk.lookInside(item, lib: lib) }
        } else if let r = lib.readings(item) {
            ViewThatFits(in: .horizontal) {
                ForEach([6, 5, 4, 3, 2, 1], id: \.self) { n in
                    HStack(spacing: 12 * k) {       // every word here is a search
                        ForEach(Array((r.shows + r.ideas).prefix(n)), id: \.self) { w in WordButton(w, size: 13) { lib.similarTo = nil; lib.searchText = w }.help("Search for “\(w)”") }
                    }
                    .fixedSize()
                }
            }
        } else {
            Text(item.id.hasPrefix("kept::") ? "Kept from \(item.container)" : item.container).ink(14).lineLimit(1).help(item.container)
        }
    }
    private func from(_ what: String, _ whole: String, _ help: String, _ go: @escaping () -> Void) -> some View {
        HStack(spacing: 12 * k) {
            Text(what).ink(14).lineLimit(1).help(whole)
            WordButton("LOOK INSIDE", action: go).fixedSize().help(help)
        }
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
