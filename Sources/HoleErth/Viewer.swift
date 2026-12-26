import SwiftUI
import AppKit

// The big preview: one picture, or a whole zine to leaf through.

/// Keys that work wherever the keyboard is in this window, except while you write.
struct Keys: NSViewRepresentable {
    static let space: UInt16 = 49, left: UInt16 = 123, right: UInt16 = 124
    let press: (UInt16) -> Bool         // true: the key was used
    final class V: NSView {
        var press: (UInt16) -> Bool = { _ in false }
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, let w = self.window, e.window === w, w.attachedSheet == nil, !(w.firstResponder is NSText),
                      e.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return e }
                return self.press(e.keyCode) ? nil : e
            }
        }
        deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.press = press; return v }
    func updateNSView(_ v: V, context: Context) { v.press = press }
}

/// Lies over a picture bigger than its window: hold and drag to move around, like a hand on paper.
struct Hand: NSViewRepresentable {
    final class V: NSView {
        private var last: NSPoint?
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) { last = e.locationInWindow; NSCursor.closedHand.set() }
        override func mouseUp(with e: NSEvent) { last = nil; NSCursor.openHand.set() }
        override func mouseDragged(with e: NSEvent) {
            guard let from = last, let scroll = enclosingScrollView, let doc = scroll.documentView else { return }
            let now = e.locationInWindow, clip = scroll.contentView
            last = now
            var o = clip.bounds.origin
            o.x -= now.x - from.x
            o.y += (now.y - from.y) * (doc.isFlipped ? 1 : -1)
            o.x = max(0, min(o.x, max(0, doc.frame.width - clip.bounds.width)))
            o.y = max(0, min(o.y, max(0, doc.frame.height - clip.bounds.height)))
            clip.scroll(to: o); scroll.reflectScrolledClipView(clip)
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}

/// What the big preview opens with.
struct Big: Identifiable {
    let item: ClipItem
    var issue = false       // all pages at once
    var new = false         // from a link or a cover: the page you stop at becomes the picture in the close look
    var id: String { item.id + (issue ? " all" : "") }
}

struct LargeViewer: View {
    let first: ClipItem
    private let new: Bool
    /// Told which page you stopped at.
    var closed: (ClipItem) -> Void = { _ in }
    @StateObject private var model = PreviewModel()
    @State private var item: ClipItem
    @State private var all: Bool
    @State private var zoom: CGFloat? = nil
    @State private var pages: Int?
    @State private var issue: Issue?
    @State private var turned = false       // a page was looked at, not only the wall of them
    @Environment(\.dismiss) private var dismiss

    init(item: ClipItem, issue: Bool = false, new: Bool = false, closed: @escaping (ClipItem) -> Void = { _ in }) {
        first = item; self.new = new; self.closed = closed
        _item = State(initialValue: item); _all = State(initialValue: issue && item.page != nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Text(item.page?.title ?? item.name).ink(22, bold: true).lineLimit(1).help(item.container)
                if let p = item.page {
                    Text(all ? pages.map { "\($0) pages" } ?? "" : "page \(p.leaf + 1)" + (pages.map { " of \($0)" } ?? "")).ink(15).fixedSize()
                } else if let i = model.image { Text("\(i.width) × \(i.height)").ink(15).fixedSize() }
                Spacer(minLength: 0)
                Group {
                    PlaybackControls(model: model)
                    if let p = item.page {
                        if p.cut != nil && !all { WordButton("WHOLE PAGE") { go(p.leaf) } }
                        if let i = issue, i.docs.count > 1 {
                            WordMenu(title: "OTHER ISSUES") { ForEach(i.docs, id: \.name) { d in Button(i.ref(d, 0).title) { item = i.ref(d, 0).item; all = true }.disabled(d.name == p.doc) } }
                        }
                        WordButton("WHOLE ISSUE", on: all) { all.toggle() }.help("Every page at once")
                    }
                    if !all {
                        ForEach([nil, 1, 2, 4] as [CGFloat?], id: \.self) { z in
                            WordButton(z.map { "\(Int($0))×" } ?? "FIT", on: zoom == z) { zoom = z }.help(z == nil ? "The whole picture" : "Hold and drag to move around")
                        }
                    }
                    SolidButton(title: "CLOSE", size: 15, height: 36, fill: false) { dismiss() }.keyboardShortcut(.cancelAction).help("Space or Esc")
                }
                .fixedSize()
            }
            .padding(18)
            Rule(width: 4)
            if all, let p = item.page {
                IssueWall(page: p, pages: pages) { go($0) }
            } else {
                Group {
                    if let zoom {
                        ScrollView([.horizontal, .vertical]) {
                            PreviewImage(model: model, zoom: zoom).padding(20).overlay(Hand())
                        }
                    } else {
                        PreviewImage(model: model, page: item.page != nil).padding(20)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let p = item.page {
                    Rule()
                    HStack {
                        WordButton("PAGE BEFORE") { go(p.leaf - 1) }.disabled(p.leaf == 0).help("←")
                        Spacer()
                        WordButton("PAGE AFTER") { go(p.leaf + 1) }.disabled(isLast(p)).help("→")
                    }
                    .padding(.horizontal, 18).padding(.vertical, 10)
                }
            }
        }
        .foregroundStyle(.black).background(Color.white).environment(\.colorScheme, .light)
        .frame(minWidth: 720, idealWidth: 960, minHeight: 540, idealHeight: 760)
        .background(Keys { k in
            switch k {
            case Keys.space: dismiss(); return true
            case Keys.right: if let p = item.page, !all, !isLast(p) { go(p.leaf + 1); return true }
            case Keys.left: if let p = item.page, !all, p.leaf > 0 { go(p.leaf - 1); return true }
            default: break
            }
            return false
        })
        .task(id: item.id) { await model.load(item) }
        .task(id: item.page?.doc) {
            guard let p = item.page else { return }
            pages = nil
            issue = Scans.known(p.issue)
            pages = await Task.detached(priority: .userInitiated) { Scans.count(p) }.value
        }
        .onDisappear { model.stop(); if turned || (new && !all) { closed(item) } }
    }

    private func isLast(_ p: PageRef) -> Bool { pages.map { p.leaf + 1 >= $0 } ?? false }
    private func go(_ leaf: Int) {
        guard let p = item.page, leaf >= 0 else { return }
        item = p.turned(by: leaf - p.leaf).item
        all = false; turned = true
    }
}

/// Every page of an issue, small. The one you came from has the thick frame.
struct IssueWall: View {
    let page: PageRef
    let pages: Int?
    let open: (Int) -> Void
    /// Until the number of pages is known, some room; pages that don't exist stay empty.
    private var count: Int { max(pages ?? 0, pages == nil ? page.leaf + 24 : page.leaf + 1) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 128, maximum: 190), spacing: 14)], spacing: 14) {
                    ForEach(0..<count, id: \.self) { n in
                        Button { open(n) } label: {
                            VStack(spacing: 5) {
                                NetPicture(file: page.turned(by: n - page.leaf).file(width: 200)).padding(6).frame(height: 180)
                                    .frame(maxWidth: .infinity).background(Color.white).inkFrame(n == page.leaf ? 7 : 1.6)
                                Text("\(n + 1)").ink(13, bold: n == page.leaf)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Page \(n + 1)").id(n)
                    }
                }
                .padding(18)
            }
            .onAppear { proxy.scrollTo(page.leaf, anchor: .center) }
        }
    }
}

/// A small picture straight from archive.org, fetched when it is its turn.
struct NetPicture: View {
    let file: RemoteFile
    /// Shown until the better one is here, and if it never comes.
    var first: RemoteFile?
    @State private var image: CGImage?
    @State private var failed = false
    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(maxWidth: CGFloat(image.width) * 2.2, maxHeight: CGFloat(image.height) * 2.2)
            } else if failed { Text("?").ink(24, bold: true).foregroundStyle(Ink.faint) } else { Color.white }
        }
        .task(id: file) {
            image = nil; failed = false
            if let first, first != file, let i = await Self.fetch(first), !Task.isCancelled { image = i }
            let i = await Self.fetch(file)
            guard !Task.isCancelled else { return }
            if let i { image = i }
            failed = image == nil
        }
    }
    private static func fetch(_ file: RemoteFile) async -> CGImage? {
        let job = BlockOperation()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<CGImage?, Never>) in
                let box = Once(c)
                job.addExecutionBlock { box.give(job.isCancelled ? nil : (try? ArchiveOrg.data(file)).flatMap(PageRef.decode)) }
                job.completionBlock = { box.give(nil) }         // scrolled past before its turn
                queue.addOperation(job)
            }
        } onCancel: { job.cancel() }
    }
    private final class Once: @unchecked Sendable {
        private var c: CheckedContinuation<CGImage?, Never>?
        private let lock = NSLock()
        init(_ c: CheckedContinuation<CGImage?, Never>) { self.c = c }
        func give(_ i: CGImage?) { lock.lock(); let x = c; c = nil; lock.unlock(); x?.resume(returning: i) }
    }
    private static let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 6; q.qualityOfService = .userInitiated; return q }()
}

// MARK: - Digging

/// A shovel at work, for places where something is still on its way. Stands still when motion is turned off.
struct Digging: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: still)) { t in
            Canvas { c, size in Self.draw(&c, size, still ? 0.2 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.5) / 1.5) }
        }
        .frame(width: 84, height: 64)
        .opacity(0.5)       // half black: it is only waiting, the pictures matter more
        .accessibilityLabel("Digging")
    }

    /// `t` runs 0…1: the blade goes in, lifts, and throws the earth over its shoulder.
    static func draw(_ c: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        func ease(_ a: Double, _ b: Double) -> Double { let x = min(1, max(0, (t - a) / (b - a))); return x * x * (3 - 2 * x) }
        let ground = size.height - 8, hole = CGPoint(x: 26, y: ground)
        let push = ease(0, 0.22) - ease(0.3, 0.5), lift = ease(0.3, 0.55) - ease(0.75, 1)
        // The ground, with the hole and the heap.
        var g = Path()
        g.move(to: CGPoint(x: 0, y: ground)); g.addLine(to: CGPoint(x: 14, y: ground))
        g.addQuadCurve(to: CGPoint(x: 40, y: ground), control: CGPoint(x: 26, y: ground + 13))
        g.addLine(to: CGPoint(x: 50, y: ground))
        g.addQuadCurve(to: CGPoint(x: 80, y: ground), control: CGPoint(x: 65, y: ground - 20))
        g.addLine(to: CGPoint(x: 84, y: ground))
        c.stroke(g, with: .color(.black), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        var s = c
        s.translateBy(x: hole.x + lift * 5, y: hole.y - 3 + push * 6 - lift * 15)
        s.rotate(by: .degrees(18 + lift * 34))
        var blade = Path()
        blade.move(to: CGPoint(x: -7, y: -15)); blade.addLine(to: CGPoint(x: 7, y: -15)); blade.addLine(to: CGPoint(x: 6, y: -4))
        blade.addQuadCurve(to: CGPoint(x: -6, y: -4), control: CGPoint(x: 0, y: 7)); blade.closeSubpath()
        s.fill(blade, with: .color(.black))
        var handle = Path()
        handle.move(to: CGPoint(x: 0, y: -14)); handle.addLine(to: CGPoint(x: 0, y: -42))
        handle.move(to: CGPoint(x: -6, y: -42)); handle.addLine(to: CGPoint(x: 6, y: -42))
        s.stroke(handle, with: .color(.black), style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
        // Three clods on their way to the heap.
        let f = (t - 0.5) / 0.36
        if f > 0 && f < 1 {
            for (i, r) in [3.4, 2.4, 2.8].enumerated() {
                let d = Double(i) * 5, x = hole.x + 10 + f * (29 + d) , y = ground - 22 - sin(f * .pi) * (18 + d) + f * 12
                c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.black))
            }
        }
    }
}
