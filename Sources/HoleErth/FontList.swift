import SwiftUI

/// The slogan you picked, in every font that can write it. Click one, or walk with the arrow keys: the page changes as you go.
struct FontList: View {
    @EnvironmentObject var studio: Studio
    @ObservedObject private var book = FontBook.shared
    @Environment(\.k) private var k
    @FocusState private var focused: Bool
    let layer: Layer

    private var now: String { CompositionRenderer.sloganFontName(layer.font) }

    var body: some View {
        let text = layer.text ?? "", now = now
        let rows = book.rows(book.shelf, for: text, current: now)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14 * k) {
                Text("FONT").ink(14, bold: true)
                Spacer()
                if !book.families.isEmpty { Text(book.shelf == .yours && rows.isEmpty ? "" : "\(rows.count) can write this").ink(13).monospacedDigit() }
                WordButton("DONE", size: 13) { studio.selection = []; studio.inspecting = .page }.help("Back to your pages")
            }
            shelves.padding(.top, 10 * k).padding(.bottom, 9 * k)
            Rule(width: 4)
            if book.families.isEmpty { Digging().frame(width: 90 * k, height: 60 * k).frame(maxWidth: .infinity).padding(.top, 40 * k) }
            else if rows.isEmpty { empty.padding(.top, 22 * k) }
            else { list(rows, text, now) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { book.load() }
    }

    private var shelves: some View {
        HStack(spacing: 0) {
            shelf("YOURS", .yours); Spacer(minLength: 4)
            shelf("ALL", .all)
            ForEach(FontKind.allCases, id: \.self) { s in Spacer(minLength: 4); shelf(s.title, .kind(s)) }
        }
        .frame(height: 24 * k)
    }
    private func shelf(_ t: String, _ s: FontBook.Shelf) -> some View {
        WordButton(t, on: book.shelf == s, size: 12.5) { book.shelf = s; focused = true }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6 * k) {
            Text(book.shelf == .yours && book.kept.isEmpty ? "Nothing yet." : "None of these\ncan write it.").ink(20, bold: true)
            if book.shelf == .yours && book.kept.isEmpty { Text("KEEP the fonts you like. They wait here.").ink(15) }
        }
    }

    private func list(_ rows: [FontBook.Row], _ text: String, _ now: String) -> some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { r in
                        FontRow(row: r, text: text, on: r.face.ps == now, kept: book.kept.contains(r.face.ps),
                                pick: { pick($0) }, keep: { book.keep(r.face.ps) })
                            .id(r.id)
                    }
                }
                .padding(.trailing, 14 * k)
            }
            .scrollIndicators(.visible)
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { key in
                switch key.key {
                case .upArrow: step(-1, rows, now, scroller)
                case .downArrow: step(1, rows, now, scroller)
                case .leftArrow: weigh(-1, now)
                default: weigh(1, now)
                }
                return .handled
            }
            .onKeyPress(characters: CharacterSet(charactersIn: "kK")) { _ in book.keep(now); return .handled }
            .onKeyPress(.escape) { studio.selection = []; studio.inspecting = .page; return .handled }
            .onAppear { show(rows, now, scroller) }
            .onChange(of: book.shelf) { _, _ in DispatchQueue.main.async { show(book.rows(book.shelf, for: text, current: now), now, scroller) } }
            .onChange(of: layer.id) { _, _ in show(rows, now, scroller) }
        }
    }

    private func pick(_ ps: String) { studio.setFont(ps, of: layer.id); focused = true }
    private func show(_ rows: [FontBook.Row], _ now: String, _ s: ScrollViewProxy) { if let r = rows.first(where: { $0.face.ps == now }) { s.scrollTo(r.id, anchor: .center) } else if let r = rows.first { s.scrollTo(r.id, anchor: .top) } }

    /// The next font up or down. When the slogan's font isn't on this shelf, it starts at the top.
    private func step(_ d: Int, _ rows: [FontBook.Row], _ now: String, _ s: ScrollViewProxy) {
        guard !rows.isEmpty else { return }
        let i = rows.firstIndex { $0.face.ps == now }.map { min(max($0 + d, 0), rows.count - 1) } ?? 0
        pick(rows[i].face.ps); s.scrollTo(rows[i].id, anchor: .center)
    }
    /// Lighter or heavier, in the same font.
    private func weigh(_ d: Int, _ now: String) {
        guard let f = book.byFace[now], let i = f.faces.firstIndex(where: { $0.ps == now }), f.faces.indices.contains(i + d) else { return }
        pick(f.faces[i + d].ps)
    }
}

private struct FontRow: View {
    @Environment(\.k) private var k
    @State private var over = false
    let row: FontBook.Row, text: String, on: Bool, kept: Bool
    let pick: (String) -> Void, keep: () -> Void
    var body: some View {
        let e = CompositionRenderer.extent(text, row.face.ps)
        let size = min(34 * k / (e.up + e.down), 262 * k / max(0.01, e.width))
        HStack(spacing: 10 * k) {
            VStack(alignment: .leading, spacing: 3 * k) {
                Words(text: text, font: row.face.ps, size: size).frame(height: 36 * k)
                HStack(spacing: 8 * k) {
                    Text(on ? row.family.name : [row.family.name, row.face.style == "Regular" ? "" : row.face.style].filter { !$0.isEmpty }.joined(separator: " ") + ", " + row.family.kind.name).ink(12).lineLimit(1)
                    if on, row.family.faces.count > 1 {
                        WordMenu(title: row.face.style.isEmpty ? "WEIGHT" : row.face.style.uppercased(), size: 11.5) {
                            ForEach(row.family.faces, id: \.self) { f in Button(f.style.isEmpty ? f.ps : f.style) { pick(f.ps) } }
                        }
                        .help("Its other weights. Or press ← →")
                    }
                }
                .frame(height: 17 * k)
            }
            Spacer(minLength: 0)
            WordButton(kept ? "KEPT" : "KEEP", on: kept, size: 12.5, action: keep).help(kept ? "Take it off YOURS" : "Put it on YOURS. K")
        }
        .padding(.horizontal, 12 * k).frame(height: 70 * k)
        .background(over && !on ? Color.black.opacity(0.001) : .white)
        .overlay(alignment: .bottom) { if !on { Rule(width: over ? 3 : 1.4) } }
        .overlay { if on { Rectangle().strokeBorder(.black, lineWidth: 6 * k).allowsHitTesting(false) } }
        .contentShape(Rectangle())
        .onTapGesture { pick(row.face.ps) }
        .onHover { over = $0 }
        .clipped()
    }
}
