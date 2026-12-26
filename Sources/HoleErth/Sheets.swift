import SwiftUI
import AppKit

// The brainstorming sheets. They hold only your own words and drawings; the app never fills them in.

enum SheetKind: String, Codable, CaseIterable, Identifiable {
    case chain, star, nouns, bridge, collision, cutup, blot, atlas, vary, cards, autopsy
    var id: String { rawValue }
    var title: String { self == .cutup ? "CUT-UP" : rawValue.uppercased() }
    /// The ones you can fill in here so far; the others are on paper.
    var isReady: Bool { [.nouns, .collision, .cutup].contains(self) }

    var minutes: Int {
        switch self {
        case .chain, .star: return 5
        case .nouns, .bridge, .collision, .cards: return 10
        case .cutup, .blot, .vary, .autopsy: return 15
        case .atlas: return 20
        }
    }
    var when: String {
        switch self {
        case .chain: return "Your head is empty."
        case .star: return "One theme, many ways in."
        case .nouns: return "Ideas that are really yours."
        case .bridge: return "Two things have to meet."
        case .collision: return "Fine but boring? Crash it."
        case .cutup: return "You need a slogan."
        case .blot: return "Scared of the blank page."
        case .atlas: return "A pile and no direction."
        case .vary: return "Find its best shape."
        case .cards: return "Stuck in the middle of a job."
        case .autopsy: return "It worked. Why?"
        }
    }
    var steps: [(String, String)] {
        switch self {
        case .nouns: return [("List 12 nouns, fast.", "Left side only."), ("Go back. Why did", "each one show up?"), ("Circle the one that", "won’t leave you alone.")]
        case .collision: return [("Put in two things that", "don’t belong together."), ("Draw the first five", "images you see."), ("Ugly is fine.", "Don’t fix anything.")]
        case .cutup: return [("A few words per strip:", "yours, stolen, overheard."), ("Cut on the dashes.", "Shuffle. Lay in rows."), ("Cross out the duds.", "Tape the rest below.")]
        default: return []
        }
    }
    static let groups: [(String, [SheetKind])] = [
        ("START FROM NOTHING", [.chain, .star, .nouns]), ("MIX THINGS", [.bridge, .collision, .cutup]),
        ("WORK WITH IMAGES", [.blot, .atlas, .vary]), ("GET UNSTUCK", [.cards, .autopsy]),
    ]
    /// How many places to write there are, and how many notes next to them.
    var slots: (words: Int, notes: Int) {
        switch self {
        case .nouns: return (12, 12)
        case .collision: return (7, 0)      // THIS, THAT, then the five images
        case .cutup: return (20, 0)
        default: return (0, 0)
        }
    }
}

/// One filled-in sheet.
struct SheetPage: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: SheetKind
    var created = Date()
    var words: [String]
    var notes: [String]
    var circled: Set<Int> = []
    /// Pen lines, as x, y, x, y… from 0 to 1 across the box.
    var lines: [[Double]] = []
    /// CUT-UP: the strips in shuffled order once they're cut.
    var order: [Int]?
    var crossed: Set<Int> = []
    var taped: [Int] = []

    init(kind: SheetKind) {
        self.kind = kind
        words = Array(repeating: "", count: kind.slots.words)
        notes = Array(repeating: "", count: kind.slots.notes)
    }
    var isBlank: Bool { lines.isEmpty && (words + notes).allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
    func word(_ i: Int) -> String { words[i].trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The taped strips as one line.
    var tapedLine: String { taped.map(word).joined(separator: " ") }
}

/// All sheets ever filled in. Nothing is erased: a new sheet goes on top of the old ones.
@MainActor
final class SheetStore: ObservableObject {
    static let shared = SheetStore()
    @Published private(set) var pages: [SheetPage] = []
    /// Which sheet of each kind is on the table (its place among the ones of that kind).
    @Published private var showing: [SheetKind: Int] = [:]
    private var saveTask: Task<Void, Never>?
    private var url: URL { AssetStore.baseDirectory.appendingPathComponent("sheets.json") }

    init() {
        if let d = try? Data(contentsOf: url) {
            if let p = try? JSONDecoder().decode([SheetPage].self, from: d) {
                pages = p.filter { $0.words.count == $0.kind.slots.words && $0.notes.count == $0.kind.slots.notes }
            } else {        // unreadable: put it aside instead of writing over it
                try? FileManager.default.copyItem(at: url, to: url.deletingPathExtension().appendingPathExtension("old.json"))
            }
        }
    }

    func all(_ kind: SheetKind) -> [SheetPage] { pages.filter { $0.kind == kind } }
    func position(_ kind: SheetKind) -> Int { min(showing[kind] ?? .max, max(0, all(kind).count - 1)) }
    func current(_ kind: SheetKind) -> SheetPage? { let l = all(kind); return l.isEmpty ? nil : l[position(kind)] }

    /// Makes sure there is a sheet of this kind to write on.
    func open(_ kind: SheetKind) { if all(kind).isEmpty { pages.append(SheetPage(kind: kind)) } }

    func newSheet(_ kind: SheetKind) {
        if let last = all(kind).last, last.isBlank { showing[kind] = all(kind).count - 1; return }
        pages.append(SheetPage(kind: kind))
        showing[kind] = all(kind).count - 1
        save()
    }
    func turn(_ kind: SheetKind, by d: Int) { showing[kind] = min(max(0, position(kind) + d), max(0, all(kind).count - 1)) }

    func update(_ id: UUID, _ f: (inout SheetPage) -> Void) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        var p = pages[i]; f(&p)
        if p != pages[i] { pages[i] = p; save() }
    }

    func write(_ text: String, at i: Int, on id: UUID) {
        guard let p = pages.first(where: { $0.id == id }), p.words[i] != text else { return }
        let old = p.word(i), new = text.trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) { p in
            p.words[i] = text
            if new.isEmpty { p.circled.remove(i) }
        }
        if p.circled.contains(i) { KeptStore.shared.rename(word: old, to: text) }
    }

    func uncircle(_ word: String) {
        for p in pages where p.circled.contains(where: { p.word($0).lowercased() == word.lowercased() }) {
            update(p.id) { q in q.circled = q.circled.filter { q.word($0).lowercased() != word.lowercased() } }
        }
    }

    /// Circling a word keeps it; taking the circle off takes it out again.
    func circle(_ i: Int, on id: UUID) {
        guard let p = pages.first(where: { $0.id == id }), !p.word(i).isEmpty else { return }
        let on = !p.circled.contains(i)
        update(id) { if on { $0.circled.insert(i) } else { $0.circled.remove(i) } }
        if on { KeptStore.shared.keep(word: p.word(i), from: p.kind.title) } else { KeptStore.shared.remove(word: p.word(i)) }
    }

    // CUT-UP

    func cut(_ id: UUID) {
        update(id) { p in
            let filled = p.words.indices.filter { !p.word($0).isEmpty }
            var s = filled.shuffled()
            if filled.count > 2 { while s == filled || s == p.order { s = filled.shuffled() } }
            p.order = s
            p.crossed = p.crossed.intersection(filled); p.taped = p.taped.filter(filled.contains)
        }
    }
    func tape(_ i: Int, on id: UUID) {
        update(id) { p in
            if let k = p.taped.firstIndex(of: i) { p.taped.remove(at: k) } else { p.crossed.remove(i); p.taped.append(i) }
        }
    }
    func cross(_ i: Int, on id: UUID) {
        update(id) { p in
            if p.crossed.contains(i) { p.crossed.remove(i) } else { p.crossed.insert(i); p.taped.removeAll { $0 == i } }
        }
    }

    private func save() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }
    func saveNow() {
        saveTask?.cancel()
        let filled = pages.filter { !$0.isBlank }
        guard !filled.isEmpty || FileManager.default.fileExists(atPath: url.path) else { return }
        if let d = try? JSONEncoder().encode(filled) { try? d.write(to: url, options: .atomic) }
    }
}

// MARK: - THINK

struct ThinkView: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        switch desk.sheet {
        case .nouns: SheetView(kind: .nouns) { NounsSheet(page: $0) }
        case .collision: SheetView(kind: .collision) { CollisionSheet(page: $0) }
        case .cutup: SheetView(kind: .cutup) { CutUpSheet(page: $0) }
        default: SheetIndex()
        }
    }
}

/// The guide: all eleven sheets by what they're good for.
struct SheetIndex: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    var body: some View {
        VStack(alignment: .leading, spacing: 30 * k) {
            SheetHead(title: "THINK", steps: [("Pick one sheet.", "One is enough."), ("Write until", "the time is up."), ("Circle a word.", "It goes to Kept.")]) { EmptyView() }
            HStack(alignment: .top, spacing: 20 * k) {
                ForEach(SheetKind.groups, id: \.0) { name, kinds in
                    VStack(alignment: .leading, spacing: 0) {
                        Rule(width: 5)
                        Text(name).ink(14, bold: true).padding(.top, 10 * k).padding(.bottom, 14 * k)
                        ForEach(kinds) { s in
                            IndexCell(kind: s) { desk.sheet = s }
                            if s != kinds.last { Rule().padding(.bottom, 14 * k) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct IndexCell: View {
    @Environment(\.k) private var k
    @State private var over = false
    let kind: SheetKind
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6 * k) {
                Text(kind.title).font(.custom("Arial-BoldMT", fixedSize: 46 * k)).lineLimit(1)
                    .underline(over && kind.isReady, pattern: .solid)
                Text(kind.when).ink(16.5)
                Text(kind.isReady ? "\(kind.minutes) min" : "\(kind.minutes) min, on paper for now").ink(14, bold: true)
            }
            .opacity(kind.isReady ? 1 : 0.3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 16 * k)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!kind.isReady).onHover { over = $0 }
        .help(kind.isReady ? "Open \(kind.title)" : "\(kind.title) comes to the app later. Use the paper sheet.")
    }
}

/// The frame around any sheet: its head, the clock, and the older ones underneath.
struct SheetView<Content: View>: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var store = SheetStore.shared
    let kind: SheetKind
    @ViewBuilder let content: (SheetPage) -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 26 * k) {
            SheetHead(title: kind.title, steps: kind.steps) {
                VStack(alignment: .trailing, spacing: 4 * k) {
                    clock
                    HStack(spacing: 16 * k) {
                        let n = store.all(kind).count, at = store.position(kind)
                        if at > 0 { WordButton("OLDER", size: 13) { leave(); store.turn(kind, by: -1) } }
                        if at < n - 1 { WordButton("NEWER", size: 13) { leave(); store.turn(kind, by: 1) } }
                        WordButton("NEW SHEET", size: 13) { leave(); store.newSheet(kind) }.disabled(store.current(kind)?.isBlank ?? true)
                        WordButton("ALL SHEETS", size: 13) { leave(); desk.sheet = nil }
                    }
                }
            }
            if let p = store.current(kind) { content(p).id(p.id) }
        }
        .onAppear { store.open(kind) }
        .onChange(of: store.current(kind)) { old, new in       // the clock starts with your first word or line
            if let old, let new, old.id == new.id, old.isBlank, !new.isBlank { desk.startClock(new) }
        }
    }

    private func leave() { NSApp.keyWindow?.makeFirstResponder(nil) }

    @ViewBuilder private var clock: some View {
        if let p = store.current(kind), let end = desk.ends[p.id] {
            TimelineView(.periodic(from: .now, by: 1)) { t in
                Text(Desk.clock(until: end, now: t.date)).ink(16.5, bold: true).monospacedDigit()
            }
        } else if let p = store.current(kind), !p.isBlank {
            Text(p.created.formatted(.dateTime.day().month(.wide))).ink(16.5, bold: true)
        } else {
            Text("\(kind.minutes) min").ink(16.5, bold: true)
        }
    }
}

/// A place to write a word, with a pen ring around it once it's circled.
struct WordField: View {
    @Environment(\.k) private var k
    @ObservedObject private var store = SheetStore.shared
    let page: SheetPage
    let index: Int
    var size: CGFloat = 25
    var alignment: TextAlignment = .leading
    var prompt = ""
    var canCircle = true
    var focus: FocusState<Int?>.Binding
    var next: () -> Void = {}
    @State private var over = false

    var body: some View {
        let ringed = page.circled.contains(index), word = page.word(index)
        HStack(spacing: 10 * k) {
            if alignment == .trailing { circleButton(ringed, word) }
            TextField("", text: Binding(get: { page.words[index] }, set: { store.write($0, at: index, on: page.id) }),
                      prompt: Text(prompt).foregroundStyle(Ink.faint))
                .textFieldStyle(.plain).ink(size, bold: true).multilineTextAlignment(alignment)
                .focused(focus, equals: index).onSubmit(next)
                .overlay(alignment: alignment == .trailing ? .trailing : alignment == .center ? .center : .leading) {
                    if ringed {
                        Text(word).ink(size, bold: true).lineLimit(1).hidden()
                            .padding(.horizontal, 20 * k).padding(.vertical, 9 * k)
                            .overlay(Ellipse().stroke(.black, lineWidth: 5.5 * k).rotationEffect(.degrees(-2)))
                            .padding(.horizontal, alignment == .center ? 0 : -20 * k)
                            .allowsHitTesting(false)
                    }
                }
            if alignment != .trailing { circleButton(ringed, word) }
        }
        .contentShape(Rectangle())
        .onHover { over = $0 }
    }

    @ViewBuilder private func circleButton(_ ringed: Bool, _ word: String) -> some View {
        if canCircle && !word.isEmpty && (over || focus.wrappedValue == index) {
            WordButton(ringed ? "UNCIRCLE" : "CIRCLE", size: 12) { store.circle(index, on: page.id) }
                .help(ringed ? "Take the ring off, and the word out of Kept" : "Put a ring around it. It goes to Kept.")
        }
    }
}

// MARK: - NOUNS

struct NounsSheet: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var store = SheetStore.shared
    let page: SheetPage
    @FocusState private var focus: Int?          // 0…11 nouns, 100… their whys

    var body: some View {
        HStack(spacing: 0) {
            column(0)
            Rectangle().fill(.black).frame(width: 4 * k)
            column(6)
        }
        .inkFrame(3.4)
        .onAppear { if page.isBlank { focus = 0 } }
    }

    private func column(_ first: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(first..<first + 6, id: \.self) { i in
                if i > first { Rule() }
                row(i)
            }
        }
    }

    private func row(_ i: Int) -> some View {
        HStack(spacing: 0) {
            WordField(page: page, index: i, focus: $focus) { focus = i < 11 ? i + 1 : 100 }
                .padding(.leading, 50 * k).padding(.trailing, 10 * k)
                .frame(width: 270 * k).frame(maxHeight: .infinity)
                .overlay(alignment: .topLeading) { Text("\(i + 1)").ink(13, bold: true).padding(.leading, 14 * k).padding(.top, 10 * k) }
                .contentShape(Rectangle()).onTapGesture { focus = i }       // the whole box, not just the line of writing
                .zIndex(1)
            Rectangle().fill(.black).frame(width: 3 * k)
            HStack(spacing: 10 * k) {
                TextField("", text: Binding(get: { page.notes[i] }, set: { v in store.update(page.id) { $0.notes[i] = v } }))
                    .textFieldStyle(.plain).ink(18).focused($focus, equals: 100 + i)
                    .onSubmit { focus = i < 11 ? 101 + i : nil }
                if page.circled.contains(i) {
                    SolidButton(title: "FIND " + page.word(i).uppercased(), size: 17, height: 44, fill: false) { desk.find([page.word(i)], lib: lib) }
                        .frame(maxWidth: 220 * k, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, 16 * k)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) { if i % 6 == 0 { Text("WHY?").ink(12, bold: true).padding(.leading, 16 * k).padding(.top, 10 * k) } }
            .contentShape(Rectangle()).onTapGesture { focus = 100 + i }
        }
        .frame(maxHeight: .infinity)
    }
}

// MARK: - COLLISION

struct CollisionSheet: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var store = SheetStore.shared
    let page: SheetPage
    @FocusState private var focus: Int?
    @State private var pen: [CGPoint] = []

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let hit = CGPoint(x: w / 2, y: h * 0.272)
            ZStack(alignment: .topLeading) {
                Color.white
                Path { p in         // the crash, as on the paper sheet
                    for e in [(0.5, 0.0), (0.0, 0.221), (1.0, 0.221), (0.0, 0.607), (1.0, 0.607), (0.272, 1.0), (0.73, 1.0)] {
                        p.move(to: hit); p.addLine(to: CGPoint(x: w * e.0, y: h * e.1))
                    }
                }
                .stroke(.black, lineWidth: 3.4 * k)
                Path { p in
                    for l in page.lines { Self.add(l.pairs.map { CGPoint(x: $0.0 * w, y: $0.1 * h) }, to: &p) }
                    Self.add(pen, to: &p)
                }
                .stroke(.black, style: StrokeStyle(lineWidth: 3 * k, lineCap: .round, lineJoin: .round))
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            if pen.isEmpty { focus = nil }
                            pen.append(CGPoint(x: min(max(0, v.location.x), w), y: min(max(0, v.location.y), h)))
                        }
                        .onEnded { _ in
                            let line = pen.count == 1 ? pen + [CGPoint(x: pen[0].x + 0.5, y: pen[0].y)] : pen
                            store.update(page.id) { $0.lines.append(line.flatMap { [Double($0.x / w), Double($0.y / h)] }) }
                            pen = []
                        })
                // Five images: draw them, or write what they are.
                caption(2, .leading).frame(width: w * 0.2).offset(x: 16 * k, y: h * 0.27)
                caption(3, .leading).frame(width: w * 0.24).offset(x: 16 * k, y: h - 40 * k)
                caption(4, .center).frame(width: w * 0.26).offset(x: w * 0.37, y: h - 40 * k)
                caption(5, .trailing).frame(width: w * 0.24).offset(x: w * 0.76 - 16 * k, y: h - 40 * k)
                caption(6, .trailing).frame(width: w * 0.2).offset(x: w * 0.8 - 16 * k, y: h * 0.27)
                HStack(alignment: .top, spacing: 60 * k) {
                    thing(0, "THIS", .leading)
                    thing(1, "THAT", .trailing)
                }
                .padding(.horizontal, 18 * k).padding(.top, 14 * k)
                if !page.word(0).isEmpty && !page.word(1).isEmpty {
                    SolidButton(title: "FIND BOTH", size: 20, height: 50, fill: false) { desk.find([page.word(0), page.word(1)], lib: lib) }
                        .help("Search “\(page.word(0))” and “\(page.word(1))” together")
                        .position(hit)
                }
            }
            .inkFrame(3.4)
        }
        .onAppear { if page.isBlank { focus = 0 } }
    }

    private func thing(_ i: Int, _ label: String, _ a: TextAlignment) -> some View {
        VStack(alignment: a == .leading ? .leading : .trailing, spacing: 10 * k) {
            Text(label).ink(16, bold: true)
            WordField(page: page, index: i, size: 34, alignment: a, focus: $focus) { focus = i == 0 ? 1 : nil }
        }
        .frame(maxWidth: .infinity)
    }

    private func caption(_ i: Int, _ a: TextAlignment) -> some View {
        HStack(spacing: 8 * k) {
            if a != .trailing { Text("\(i - 1)").ink(13, bold: true) }
            WordField(page: page, index: i, size: 17, alignment: a == .center ? .leading : a, prompt: i == 2 && page.isBlank ? "draw it, or write it" : "", focus: $focus) { focus = i < 6 ? i + 1 : nil }
            if a == .trailing { Text("\(i - 1)").ink(13, bold: true) }
        }
    }

    private static func add(_ pts: [CGPoint], to p: inout Path) {
        guard let f = pts.first else { return }
        p.move(to: f)
        for q in pts.dropFirst() { p.addLine(to: q) }
    }
}

private extension Array where Element == Double {
    var pairs: [(Double, Double)] { stride(from: 0, to: count - 1, by: 2).map { (self[$0], self[$0 + 1]) } }
}

// MARK: - CUT-UP

struct CutUpSheet: View {
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    @ObservedObject private var store = SheetStore.shared
    @ObservedObject private var kept = KeptStore.shared
    let page: SheetPage
    @FocusState private var focus: Int?
    /// Where each row is cut, as on the paper sheet.
    private static let cuts: [CGFloat] = [0.43, 0.59, 0.375, 0.52, 0.64, 0.455, 0.57, 0.36, 0.5, 0.605]

    var body: some View {
        VStack(spacing: 18 * k) {
            strips.padding(.horizontal, -40 * k)
            table.frame(height: 150 * k)
        }
        .onAppear { if page.isBlank { focus = 0 } }
    }

    private var strips: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                ForEach(0..<10, id: \.self) { r in
                    Dashes()
                    HStack(spacing: 0) {
                        strip(r * 2).frame(width: g.size.width * Self.cuts[r])
                        Dashes(vertical: true)
                        strip(r * 2 + 1).frame(maxWidth: .infinity)
                    }
                    .frame(maxHeight: .infinity)
                }
                Dashes()
            }
        }
    }

    @ViewBuilder private func strip(_ slot: Int) -> some View {
        let lead = slot % 2 == 0 ? 53 * k : 20 * k
        if let order = page.order {
            if slot < order.count {
                CutStrip(text: page.word(order[slot]), crossed: page.crossed.contains(order[slot]), taped: page.taped.contains(order[slot]), lead: lead,
                         tape: { store.tape(order[slot], on: page.id) }, cross: { store.cross(order[slot], on: page.id) })
            } else { Color.clear }
        } else {
            WordField(page: page, index: slot, size: 19, canCircle: false, focus: $focus) { focus = slot < 19 ? slot + 1 : nil }
                .padding(.leading, lead).padding(.trailing, 12 * k)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle()).onTapGesture { focus = slot }
        }
    }

    private var table: some View {
        ZStack {
            Color.white
            if page.order == nil {
                let n = page.words.indices.filter { !page.word($0).isEmpty }.count
                VStack(spacing: 10 * k) {
                    SolidButton(title: "CUT AND SHUFFLE", size: 24, height: 58, fill: false) { focus = nil; store.cut(page.id) }.disabled(n < 3)
                    Text(n < 3 ? "Fill at least three strips." : "\(n) strips so far.").ink(14.5)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if page.taped.isEmpty {
                        Text("Click a strip to tape it here.").ink(18).foregroundStyle(Ink.faint)
                    } else {
                        FlowLayout(spacing: 12 * k) {
                            ForEach(page.taped, id: \.self) { i in
                                Text(page.word(i)).ink(30, bold: true)
                                    .onTapGesture { store.tape(i, on: page.id) }.help("Click to take it off again")
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 20 * k) {
                        WordButton("SHUFFLE AGAIN") { store.cut(page.id) }
                        WordButton("BACK TO WRITING") { store.update(page.id) { $0.order = nil } }
                        Spacer()
                        let line = page.tapedLine
                        FrameButton(title: kept.isKept(word: line) && !line.isEmpty ? "KEPT" : "KEEP THE LINE", size: 15, height: 38, fill: false) { kept.keep(word: line, from: "CUT-UP") }
                            .disabled(line.isEmpty || kept.isKept(word: line))
                        SolidButton(title: "PUT IT ON THE PAGE", size: 15, height: 38, fill: false) {
                            kept.keep(word: line, from: "CUT-UP"); desk.slogan(line, studio: studio)
                        }
                        .disabled(line.isEmpty)
                    }
                }
                .padding(16 * k)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .inkFrame(3.4)
    }
}

private struct CutStrip: View {
    @Environment(\.k) private var k
    @State private var over = false
    let text: String
    let crossed: Bool
    let taped: Bool
    let lead: CGFloat
    let tape: () -> Void
    let cross: () -> Void
    var body: some View {
        HStack(spacing: 12 * k) {
            Text(text).ink(19, bold: true).lineLimit(1)
                .overlay { if crossed { Rectangle().frame(height: max(2, 4 * k)).padding(.horizontal, -5 * k) } }
                .opacity(taped ? 0.2 : 1)
            Spacer(minLength: 0)
            if over && !taped { WordButton(crossed ? "NOT A DUD" : "CROSS OUT", size: 12, action: cross) }
        }
        .padding(.leading, lead).padding(.trailing, 16 * k)
        .frame(maxHeight: .infinity)
        .background(over && !crossed ? Color.black.opacity(0.06) : .clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: tape)
        .onHover { over = $0 }
        .help(taped ? "Take it off the line" : "Tape it to the line below")
    }
}

/// A line to cut along.
struct Dashes: View {
    @Environment(\.k) private var k
    var vertical = false
    var body: some View {
        GeometryReader { g in
            Path { p in p.move(to: .zero); p.addLine(to: vertical ? CGPoint(x: 0, y: g.size.height) : CGPoint(x: g.size.width, y: 0)) }
                .stroke(.black, style: StrokeStyle(lineWidth: max(1, 1.6 * k), dash: [8 * k, 5 * k]))
        }
        .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}
