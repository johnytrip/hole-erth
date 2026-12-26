import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Cutting a piece from a page

/// The page, big enough to cut from.
struct CutSheet: View {
    let page: PageRef
    let image: CGImage?
    let done: (PageRef.Cut?) -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 34) {
            CutTable(page: page, image: image, done: done).frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 0) {
                Text("CUT").ink(104, bold: true).fixedSize()
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(["Click a dashed box.", "Or draw your own around what you want.", "Keep the piece, or put it on the page."].enumerated()), id: \.offset) { n, t in
                        HStack(alignment: .firstTextBaseline, spacing: 12) { Text("\(n + 1)").ink(16.5, bold: true); Text(t).ink(16.5) }
                    }
                }
                .padding(.top, 10)
                Text(page.place).ink(13).foregroundStyle(Ink.faint).padding(.top, 26)
                Spacer(minLength: 0)
                FrameButton(title: "NOT NOW", fill: false) { done(nil) }.keyboardShortcut(.cancelAction)
            }
            .frame(width: 270, alignment: .leading)
        }
        .padding(32).frame(width: 980, height: 700)
        .foregroundStyle(.black).background(Color.white).environment(\.colorScheme, .light)
    }
}

/// The page on the cutting table: dashes around the pictures the app sees. Click one, or draw your own box.
struct CutTable: View {
    @Environment(\.k) private var k
    let page: PageRef
    let image: CGImage?
    let done: (PageRef.Cut?) -> Void
    @State private var seen: [PageRef.Cut] = []
    @State private var over: PageRef.Cut?
    @State private var box: CGRect?

    var body: some View {
            GeometryReader { g in
                if let image {
                    let s = min(g.size.width / CGFloat(image.width), g.size.height / CGFloat(image.height))
                    let w = CGFloat(image.width) * s, h = CGFloat(image.height) * s
                    ZStack(alignment: .topLeading) {
                        Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: w, height: h)
                        ForEach(seen, id: \.self) { c in
                            Dashed(on: over == c).frame(width: c.w * w, height: c.h * h).offset(x: c.x * w, y: c.y * h)
                        }
                        if let b = box { Dashed(on: true).frame(width: b.width, height: b.height).offset(x: b.minX, y: b.minY) }
                    }
                    .frame(width: w, height: h, alignment: .topLeading)
                    .overlay(Rectangle().stroke(.black, lineWidth: 1))
                    .contentShape(Rectangle())
                    .onContinuousHover { p in
                        if case .active(let at) = p { over = hit(at, w, h) } else { over = nil }
                    }
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            let a = v.startLocation, b = CGPoint(x: min(w, max(0, v.location.x)), y: min(h, max(0, v.location.y)))
                            if hypot(b.x - a.x, b.y - a.y) > 5 { box = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
                        }
                        .onEnded { v in
                            if let b = box, b.width > 8, b.height > 8 { done(.init(x: b.minX / w, y: b.minY / h, w: b.width / w, h: b.height / h)) }
                            else if box == nil, let c = hit(v.location, w, h) { done(c) }
                            box = nil
                        })
                    .frame(width: g.size.width, height: g.size.height)
                } else {
                    Text("Loading").ink(14).foregroundStyle(Ink.faint).frame(width: g.size.width, height: g.size.height)
                }
            }
        .task(id: page) {
            let p = page
            seen = await Task.detached(priority: .userInitiated) { p.preview().map { PictureFinder.find($0).cuts } ?? [] }.value
        }
    }

    /// The smallest box under the pointer.
    private func hit(_ p: CGPoint, _ w: CGFloat, _ h: CGFloat) -> PageRef.Cut? {
        seen.filter { CGRect(x: $0.x * w, y: $0.y * h, width: $0.w * w, height: $0.h * h).contains(p) }.min { $0.area < $1.area }
    }
}

private struct Dashed: View {
    @Environment(\.k) private var k
    let on: Bool
    var body: some View {
        ZStack {
            Rectangle().strokeBorder(.white, lineWidth: (on ? 5 : 3) * k)
            Rectangle().strokeBorder(.black, style: StrokeStyle(lineWidth: (on ? 5 : 2.4) * k, dash: [8 * k, 5 * k]))
        }
    }
}

// MARK: - Your own pile

/// Name it, say where to dig, save it or hand it to someone.
struct PileSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var digger = Digger.shared
    @State private var pile: Pile
    @State private var places: String
    @State private var subjects: String
    @State private var leaveOut: String
    @State private var count: String?
    private let isNew: Bool

    init(pile: Pile) {
        _pile = State(initialValue: pile)
        _places = State(initialValue: pile.collections.joined(separator: ", "))
        _subjects = State(initialValue: pile.subjects.joined(separator: ", "))
        _leaveOut = State(initialValue: pile.leaveOut.joined(separator: ", "))
        isNew = !Digger.shared.own.contains { $0.id == pile.id }
    }

    /// The pile as written now.
    private var written: Pile {
        func list(_ s: String) -> [String] { s.split(whereSeparator: { $0 == "," || $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        var p = pile
        p.name = String(pile.name.trimmingCharacters(in: .whitespaces).uppercased().prefix(24))
        p.collections = list(places).compactMap { ArchiveOrg.identifier(from: $0) }      // a pasted link works too
        p.subjects = list(subjects); p.leaveOut = list(leaveOut)
        return p
    }

    var body: some View {
        let p = written
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: "PILE", steps: [("Give it", "a name."), ("Say where to dig", "on archive.org."), ("Save it. Or hand it", "to someone.")]) { EmptyView() }
            VStack(alignment: .leading, spacing: 0) {
                line("NAME") { field($pile.name, "WRESTLING") }
                line("COLLECTIONS") { field($places, "a collection’s name or link, more with commas") }
                line("SUBJECTS") { field($subjects, "wrestling, lucha libre") }
                line("LEAVE OUT") { field($leaveOut, "words you don’t want to see") }
                line("WHAT IT IS") {
                    HStack(spacing: 20) {
                        ForEach([(Pile.Kind.pages, "SCANNED PAGES"), (.discs, "PICTURES ON DISCS"), (.images, "SINGLE IMAGES")], id: \.0) { kind, t in
                            WordButton(t, on: pile.kind == kind) { pile.kind = kind }
                        }
                    }
                }
            }
            .padding(.top, 24)
            Text(p.isEmpty ? "Write a collection, a subject, or both." : count ?? "Counting").ink(16.5).padding(.top, 16)
            Spacer(minLength: 0)
            HStack(spacing: 18) {
                WordButton("OPEN A PILE FILE") { openFile() }.help("A pile someone gave you")
                WordButton("HAND IT OVER") { handOver(p) }.disabled(p.isEmpty || p.name.isEmpty).help("Save it as a small file for someone else")
                if !isNew { WordButton("THROW IT OUT") { digger.throwOut(pile); dismiss() } }
                Spacer()
                FrameButton(title: "NOT NOW", fill: false) { dismiss() }.keyboardShortcut(.cancelAction)
                SolidButton(title: "SAVE THE PILE", fill: false) { digger.save(p); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(p.isEmpty || p.name.isEmpty)
            }
        }
        .padding(.top, 44).padding([.horizontal, .bottom], 32)
        .frame(width: 860, height: 640)
        .foregroundStyle(.black).background(Color.white).environment(\.colorScheme, .light)
        .task(id: p.query) {
            count = nil
            guard !p.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            let n = await Task.detached { try? ArchiveOrg.count(p) }.value
            guard !Task.isCancelled else { return }
            let what = p.kind == .pages ? "issues" : p.kind == .discs ? "discs" : "images"
            count = n.map { $0 == 0 ? "Nothing there. Check the spelling." : "\($0.formatted(.number.grouping(.automatic))) \(what) to dig in." } ?? "archive.org doesn’t answer. You can still save it."
        }
    }

    private func line<V: View>(_ name: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) { Text(name).ink(14, bold: true).frame(width: 150, alignment: .leading); content(); Spacer(minLength: 0) }.frame(height: 50)
            Rule(width: 1.6)
        }
    }
    private func field(_ t: Binding<String>, _ prompt: String) -> some View {
        TextField("", text: t, prompt: Text(prompt).foregroundStyle(Ink.faint)).textFieldStyle(.plain).ink(19, bold: true)
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "pile") ?? .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if digger.take(url) != nil { dismiss() } else { count = "That pile file can’t be read." }
    }
    private func handOver(_ p: Pile) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = p.name.replacingOccurrences(of: "/", with: "-") + ".pile"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? Digger.encoded(p)?.write(to: url, options: .atomic)
    }
}
