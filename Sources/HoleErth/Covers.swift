import SwiftUI
import AppKit

// WHOLE ISSUES: whole discs, zines and magazines on FIND's wall, to look inside of.

struct Cover: Identifiable, Hashable, Sendable {
    let id: String              // archive.org item
    let title: String
    let year: String?
    let what: String            // DISC, ZINE, MAGAZINE…
    let kind: Pile.Kind
    var before = false          // opened before

    var small: RemoteFile { RemoteFile(url: URL(string: "https://archive.org/services/img/\(id)")!, size: 0, date: nil) }
    /// Scans have a sharp one too.
    var big: RemoteFile? { kind == .pages ? RemoteFile(url: ArchiveOrg.downloadURL(id, "page/cover_w500.jpg"), size: 0, date: nil) : nil }
    var page: URL { URL(string: "https://archive.org/details/\(id)")! }
    var line: String { before ? "\(what), opened before" : [what, year].compactMap { $0 }.joined(separator: ", ") }
    /// "A disc from 1995."
    var sentence: String {
        let w = what.lowercased()
        return ("aeiou".contains(w.first ?? "x") ? "An " : "A ") + w + (year.map { " from \($0)." } ?? ".")
    }
}

extension Pile {
    /// What one thing from this pile is called.
    var one: String {
        switch id {
        case "zines": return "ZINE"
        case "magazines": return "MAGAZINE"
        case "comics": return "COMIC"
        case "catalogues": return "CATALOGUE"
        case "oddbooks": return "BOOK"
        default: return kind == .discs ? "DISC" : kind == .images ? "IMAGE" : "ISSUE"
        }
    }
}

extension ArchiveOrg {
    /// Whole things from a pile, by title and description. With no words, a random handful.
    static func covers(_ pile: Pile, words: [String], page: Int, rows: Int) throws -> [Cover] {
        var q = pile.query
        let w = words.map { cleanQuery($0.replacingOccurrences(of: "\"", with: " ")) }.filter { !$0.isEmpty }
        if !w.isEmpty { q += " AND (" + w.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " OR ") + ")" }
        return try catalogue(q, fields: ["identifier", "title", "year", "date"], rows: rows, page: page, sort: nil, handful: w.isEmpty).compactMap { d in
            guard let id = d["identifier"] as? String else { return nil }
            func text(_ k: String) -> String? { (d[k] as? String) ?? (d[k] as? [Any])?.first.map { "\($0)" } ?? (d[k] as? NSNumber)?.stringValue }
            let title = tidy(text("title") ?? id)
            return Cover(id: id, title: title, year: (text("year") ?? text("date")).map { String($0.prefix(4)) } ?? yearInTitle(title), what: pile.one, kind: pile.kind)
        }
    }
    static func tidy(_ t: String) -> String { t.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}

@MainActor
final class Covers: ObservableObject {
    static let shared = Covers()
    @Published private(set) var list: [Cover] = []
    @Published private(set) var busy = false
    @Published private(set) var note: String?
    @Published var picked: String?
    private var asked: (piles: [Pile], words: [String])?
    private var page = 0, dry = 0, run = 0, more = true
    private var task: Task<Void, Never>?

    var cover: Cover? { picked.flatMap { p in list.first { $0.id == p } } }

    func look(_ ticked: [Pile], _ words: [String], delay: Double = 0.7, again: Bool = false) {
        let piles = ticked.map { $0.id == Pile.clipArt.id ? Pile.clipArtDiscs : $0 }.filter { !$0.isEmpty }
        if !again, let a = asked, a.piles == piles, a.words == words { return }
        asked = (piles, words)
        task?.cancel(); run += 1
        list = []; picked = nil; page = 0; dry = 0; more = true
        note = piles.isEmpty ? "Tick where to look." : nil
        busy = !piles.isEmpty
        if busy { fetch(delay) }
    }

    /// The wall was scrolled to its end.
    func next() { if !busy, more, asked != nil { busy = true; fetch(0) } }

    private func fetch(_ delay: Double) {
        guard let (piles, words) = asked else { return }
        page += 1
        let me = run, page = page, rows = max(8, 40 / max(1, piles.count))
        task = Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, me == run else { return }
            let got = await Task.detached(priority: .userInitiated) { () -> (first: [Cover], piles: [[Cover]?]) in
                var out = [[Cover]?](repeating: nil, count: piles.count)
                let lock = NSLock()
                DispatchQueue.concurrentPerform(iterations: piles.count) { n in
                    let c = try? ArchiveOrg.covers(piles[n], words: words, page: page, rows: rows)
                    lock.lock(); out[n] = c; lock.unlock()
                }
                return (page == 1 && piles.contains { $0.id == Pile.clipArtDiscs.id } ? Self.opened(words) : [], out)
            }.value
            guard me == run else { return }
            // Discs you had open come first; then the piles take turns.
            var new = got.first
            let lists = got.piles.map { $0 ?? [] }
            for n in 0..<(lists.map(\.count).max() ?? 0) { for l in lists where n < l.count { new.append(l[n]) } }
            var have = Set(list.map(\.id))
            let fresh = new.filter { have.insert($0.id).inserted }
            list += fresh
            dry = fresh.isEmpty ? dry + 1 : 0
            let down = got.piles.allSatisfy { $0 == nil }
            more = !down && dry < 2 && (words.isEmpty || lists.contains { !$0.isEmpty })
            busy = false
            note = !list.isEmpty ? nil : down ? "archive.org doesn’t answer. Try again in a moment." : "Nothing here is called that."
        }
    }

    nonisolated private static func opened(_ words: [String]) -> [Cover] {
        ArchiveOrg.openedDiscs().filter { h in words.isEmpty || words.contains { "\(h.title) \(h.summary ?? "")".localizedCaseInsensitiveContains($0) } }
            .prefix(words.isEmpty ? 5 : 20).map { Cover(id: $0.id, title: ArchiveOrg.tidy($0.title), year: $0.year, what: "DISC", kind: .discs, before: true) }
    }
}

// MARK: - The wall

struct CoverWall: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var covers = Covers.shared
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { g in
            let cols = max(2, Int((g.size.width / (lib.thumbnailSize * 1.68)).rounded()))
            let h = g.size.width / CGFloat(cols) * 0.78
            ZStack {
                Color.white
                if covers.list.isEmpty {
                    if covers.busy { Digging(in: g.size, most: 2) } else {
                        VStack(alignment: .leading, spacing: 12 * k) {
                            Text("Nothing here.").ink(34, bold: true)
                            Text(covers.note ?? "Try another word, or tick another pile.").ink(16.5)
                        }
                    }
                } else { wall(cols, h) }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped().inkFrame(3.4)
        }
    }

    private func wall(_ cols: Int, _ h: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: cols), spacing: 0) {
                    ForEach(covers.list) { c in
                        cell(c, h).onAppear { if c.id == covers.list.suffix(cols * 2).first?.id || c.id == covers.list.last?.id { covers.next() } }
                    }
                    if covers.busy {
                        ForEach(0..<cols, id: \.self) { _ in Digging(in: CGSize(width: h / 0.78, height: h)).frame(maxWidth: .infinity).frame(height: h).overlay(Rectangle().stroke(.black, lineWidth: max(1, 3 * k))) }
                    }
                }
            }
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(.rightArrow) { move(1, proxy) }
            .onKeyPress(.leftArrow) { move(-1, proxy) }
            .onKeyPress(.downArrow) { move(cols, proxy) }
            .onKeyPress(.upArrow) { move(-cols, proxy) }
            .onKeyPress(.return) { if let c = covers.cover { desk.lookInside(c.id, lib: lib) }; return .handled }
        }
    }

    private func cell(_ c: Cover, _ h: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4 * k) {
            NetPicture(file: c.small).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 5 * k)
            Text(c.title).ink(13, bold: true).lineLimit(1)
            Text(c.line).ink(12).lineLimit(1)
        }
        .padding(.horizontal, 14 * k).padding(.vertical, 12 * k)
        .frame(maxWidth: .infinity).frame(height: h)
        .background(Color.white)
        .overlay(Rectangle().stroke(.black, lineWidth: max(1, 3 * k)))
        .overlay { if covers.picked == c.id { Rectangle().strokeBorder(.black, lineWidth: 9 * k) } }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { desk.lookInside(c.id, lib: lib) }
        .simultaneousGesture(TapGesture().onEnded { pick(c); focused = true })
        .contextMenu {
            Button("Look Inside") { desk.lookInside(c.id, lib: lib) }
            Button("See on archive.org") { NSWorkspace.shared.open(c.page) }
        }
        .help(c.title)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }

    private func pick(_ c: Cover) { lib.selection = nil; covers.picked = c.id }

    private func move(_ d: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !covers.list.isEmpty else { return .ignored }
        let i = covers.list.firstIndex { $0.id == covers.picked } ?? -d.signum()
        let c = covers.list[min(max(0, i + d), covers.list.count - 1)]
        pick(c); proxy.scrollTo(c.id)
        return .handled
    }
}

// MARK: - A close look at one

struct CoverLook: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    let cover: Cover

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NetPicture(file: cover.big ?? cover.small, first: cover.small)
                .padding(16 * k).frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle()).onTapGesture(count: 2) { desk.lookInside(cover.id, lib: lib) }
            Rule(width: 3)
            VStack(alignment: .leading, spacing: 8 * k) {
                Text(cover.title).ink(20, bold: true).lineLimit(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Text(cover.sentence).ink(15)
                Text(cover.kind == .pages ? "Leaf through it without downloading." : "Looks inside without downloading.").ink(15)
                SolidButton(title: "LOOK INSIDE", height: 50) { desk.lookInside(cover.id, lib: lib) }
                    .disabled(desk.fetching != nil).padding(.vertical, 8 * k)
                HStack(spacing: 18 * k) {
                    if cover.kind == .discs { WordButton("SAVE ON THIS MAC", size: 13) { desk.save(cover.id, lib: lib) }.disabled(lib.downloading != nil || desk.fetching != nil).help("Downloads the whole disc. It asks first and says how big it is.") }
                    WordButton("SEE ON ARCHIVE.ORG", size: 13) { NSWorkspace.shared.open(cover.page) }
                }
            }
            .padding(18 * k)
        }
        .background(Color.white).inkFrame(3.4)
    }
}

struct CoverHint: View {
    @Environment(\.k) private var k
    var body: some View {
        VStack(alignment: .leading, spacing: 14 * k) {
            Text("Click a disc or an issue.").ink(30, bold: true)
            ForEach([("RETURN", "look inside"), ("ARROWS", "walk the wall"), ("⌘ +  ⌘ −", "bigger, smaller"), ("GO BACK", "to the whole issues again")], id: \.0) { a, b in
                HStack(spacing: 0) { Text(a).ink(14.5, bold: true).frame(width: 110 * k, alignment: .leading); Text(b).ink(16.5) }
            }
            Spacer(minLength: 0)
        }
        .padding(20 * k)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .inkFrame(3.4)
    }
}
