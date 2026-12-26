import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ImageIO

// MARK: - Actions shared by menus, buttons and drops

@MainActor
enum StudioActions {
    /// Puts a library picture on the page: into a grid cell, at a point, or into the first empty cell.
    static func add(_ item: ClipItem, lib: Library, studio: Studio, cell: GridRect? = nil, at point: CGPoint? = nil) {
        if !item.isLocal {   // fetch from archive.org first, off the main thread — once; a failure is reported, not retried forever
            Task.detached {
                let ok = (try? item.loadData()) != nil
                await MainActor.run {
                    if ok, item.isLocal { add(item, lib: lib, studio: studio, cell: cell, at: point) }
                    else { lib.errorMessage = "“\(item.baseName)” couldn’t be downloaded from archive.org. Try again in a moment." }
                }
            }
            return
        }
        guard let (ref, png) = lib.assetPNG(item) else { NSSound.beep(); return }
        studio.place(ref, png: png, cell: cell, at: point, knockout: !item.isWholePage)
        studio.inspecting = .layer
        lib.noteUsed(item.id)
    }

    static func addFile(_ url: URL, lib: Library, studio: Studio, cell: GridRect? = nil, at point: CGPoint? = nil) {
        guard let data = try? Data(contentsOf: url) else { lib.errorMessage = "“\(url.lastPathComponent)” can’t be read."; return }
        addData(data, name: url.lastPathComponent, ext: url.pathExtension.lowercased(), key: url.path, lib: lib, studio: studio, cell: cell, at: point)
    }
    static func addData(_ data: Data, name: String, ext: String, key: String? = nil, lib: Library, studio: Studio, cell: GridRect? = nil, at point: CGPoint? = nil) {
        var cg: CGImage?
        if let f = ImageFormat.sniff(data, ext: ext) { cg = ImageDecoder.decode(data, format: f) }
        if cg == nil, let src = CGImageSourceCreateWithData(data as CFData, nil) { cg = CGImageSourceCreateImageAtIndex(src, 0, nil) }
        guard let cg, let png = Imaging.pngData(cg) else { lib.errorMessage = "“\(name)” isn’t a kind of picture HOLE ERTH can read."; return }
        studio.place(AssetRef(key: "file|" + (key ?? UUID().uuidString), name: (name as NSString).deletingPathExtension, itemID: nil), png: png, cell: cell, at: point)
        studio.inspecting = .layer
    }

    static func replace(_ layer: UUID, with item: ClipItem, lib: Library, studio: Studio) {
        guard let (ref, png) = lib.assetPNG(item) else { return }
        studio.replace(layer, with: ref, png: png)
        lib.noteUsed(item.id)
    }

    /// Fills empty grid cells (or adds a full set) with random pictures from what the library shows now.
    static func shuffle(lib: Library, studio: Studio) {
        var pool = lib.filtered
        if pool.isEmpty { pool = lib.items }
        guard !pool.isEmpty else { NSSound.beep(); return }
        var cells: [GridRect] = []
        for r in 0..<3 { for c in 0..<3 {
            let rect = studio.comp.cellRect(.cell(c, r))
            if !studio.comp.layers.contains(where: { !$0.isText && rect.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }) { cells.append(.cell(c, r)) }
        } }
        if cells.isEmpty {
            // Page is full: swap every unlocked picture for a new one instead.
            let used = Set(studio.comp.usedItemIDs)
            for l in studio.comp.layers where !l.locked && !l.isText {
                if let item = pool.filter({ !used.contains($0.id) }).randomElement() { replace(l.id, with: item, lib: lib, studio: studio) }
            }
            return
        }
        var used = Set(studio.comp.usedItemIDs)
        for cell in cells {
            guard let item = pool.filter({ !used.contains($0.id) }).randomElement() ?? pool.randomElement() else { break }
            used.insert(item.id)
            add(item, lib: lib, studio: studio, cell: cell)
        }
    }
}

/// What the single inspector shows: whatever was clicked last.
enum InspectTarget { case page, layer }
enum FocusArea { case library, page }

// MARK: - Page canvas

struct PageCanvas: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @FocusState private var focused: Bool
    @State private var dropCell: GridRect?
    @State private var guides: (x: [Double], y: [Double]) = ([], [])
    @State private var pinchStart: Double?

    var body: some View {
        Group {
            GeometryReader { geo in
                let comp = studio.comp
                let fit = max(0.2, min((geo.size.width - 24) / comp.size.width, (geo.size.height - 24) / comp.size.height))
                let scale = studio.zoom ?? fit
                let page = CGSize(width: comp.size.width * scale, height: comp.size.height * scale)
                ScrollView([.horizontal, .vertical]) {
                    pageView(comp: comp, scale: scale, page: page, room: geo.size)
                        .frame(width: max(geo.size.width, page.width + 24), height: max(geo.size.height, page.height + 24))
                }
                .coordinateSpace(name: "canvas")
                .scrollIndicators(studio.zoom == nil ? .hidden : .automatic)
                .onAppear { studio.fitScale = fit }
                .onChange(of: fit) { _, f in studio.fitScale = f }
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { v in
                        if pinchStart == nil { pinchStart = scale }
                        studio.zoom = min(12, max(0.3, pinchStart! * v.magnification))
                    }
                    .onEnded { _ in pinchStart = nil })
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onChange(of: focused) { _, f in if f { studio.focusArea = .page } }
        .onKeyPress(keys: [.delete, .deleteForward]) { k in
            guard !studio.selection.isEmpty else { return .ignored }
            if k.modifiers.contains(.shift) {   // ⇧⌫ as in Pixelmator Pro: remove background
                let on = !(studio.selectedLayers.first?.knockout ?? true)
                studio.editSelected("Remove Background") { $0.knockout = on }
            } else { studio.deleteSelected() }
            return .handled
        }
        .onKeyPress(.escape) { studio.selection = []; studio.inspecting = .page; return .handled }
        .onKeyPress(characters: .decimalDigits) { k in
            // Number keys set opacity, as in Pixelmator Pro: 1 = 10% … 9 = 90%, 0 = 100%.
            guard !studio.selection.isEmpty, k.modifiers.isEmpty, let d = Int(k.characters) else { return .ignored }
            studio.editSelected("Opacity") { $0.opacity = d == 0 ? 1 : Double(d) / 10 }
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { k in
            guard !studio.selection.isEmpty, !k.modifiers.contains(.command) else { return .ignored }
            let step = k.modifiers.contains(.shift) ? 10.0 : 1.0
            switch k.key {
            case .leftArrow: studio.nudge(-step, 0)
            case .rightArrow: studio.nudge(step, 0)
            case .upArrow: studio.nudge(0, -step)
            default: studio.nudge(0, step)
            }
            return .handled
        }
    }

    private func pageView(comp: Composition, scale: Double, page: CGSize, room: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            // Paper, grid guides and pictures, clipped to the sheet like a print.
            ZStack(alignment: .topLeading) {
                Rectangle().fill(comp.background.color)
                    .onTapGesture { studio.selection = []; studio.inspecting = .page; focused = true }
                if comp.showGrid || dropCell != nil { GridGuides(comp: comp, scale: scale, highlight: dropCell) }
                ForEach(comp.layers) { l in LayerView(layer: l, scale: scale, guides: $guides, focus: { focused = true }) }
            }
            .frame(width: page.width, height: page.height)
            .clipped()
            .overlay(Rectangle().stroke(.black, lineWidth: 4).allowsHitTesting(false))
            // Snap guides and selection handles may extend past the sheet.
            ForEach(guides.x, id: \.self) { x in
                Rectangle().fill(Color.black).frame(width: 1, height: page.height).position(x: x * scale, y: page.height / 2)
            }
            ForEach(guides.y, id: \.self) { y in
                Rectangle().fill(Color.black).frame(width: page.width, height: 1).position(x: page.width / 2, y: y * scale)
            }
            GeometryReader { g in
                let o = g.frame(in: .named("canvas")).origin
                ForEach(studio.selectedLayers) { l in
                    SelectionHandles(layer: l, scale: scale, visible: CGRect(x: -o.x, y: -o.y, width: room.width, height: room.height), sheet: page, guides: $guides)
                }
            }
            if comp.layers.isEmpty {
                VStack(spacing: 8) {
                    Text("Drop it here.").ink(26, bold: true)
                    Text("Or click something kept below.").ink(15)
                }
                .foregroundStyle(comp.background.luminance > 0.5 ? Color.black : Color.white)
                .frame(width: page.width, height: page.height)
                .allowsHitTesting(false)
            }
        }
        .frame(width: page.width, height: page.height)
        .coordinateSpace(name: "page")
        .onDrop(of: PageDrop.kinds, delegate: PageDrop(lib: lib, studio: studio, scale: scale, cell: $dropCell))
    }
}

struct GridGuides: View {
    let comp: Composition
    let scale: Double
    let highlight: GridRect?
    var body: some View {
        let ink: Color = comp.background.luminance > 0.5 ? .black : .white
        ZStack(alignment: .topLeading) {
            ForEach(0..<9, id: \.self) { i in
                let cell = GridRect.cell(i % 3, i / 3)
                let r = comp.cellRect(cell)
                Rectangle()
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(ink.opacity(0.18))
                    .background(highlight == cell ? Color.black.opacity(0.12) : .clear)
                    .frame(width: r.width * scale, height: r.height * scale)
                    .position(x: r.midX * scale, y: r.midY * scale)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Snapping during moves and resizes: edges and centres stick to grid and page lines.
@MainActor
enum Snapper {
    static func snap(_ value: Double, to lines: [Double], tolerance: Double) -> (Double, Double?) {
        guard let best = lines.min(by: { abs($0 - value) < abs($1 - value) }), abs(best - value) <= tolerance else { return (value, nil) }
        return (best, best)
    }

    /// Moves a frame so its nearest edge/centre lines up with a guide.
    static func snapMove(_ f: CGRect, comp: Composition, tolerance: Double) -> (CGRect, [Double], [Double]) {
        var f = f, gx: [Double] = [], gy: [Double] = []
        var bestX: (Double, Double)?
        for v in [f.minX, f.midX, f.maxX] {
            let (s, line) = snap(v, to: comp.snapLinesX, tolerance: tolerance)
            if let line, bestX == nil || abs(s - v) < abs(bestX!.0) { bestX = (s - v, line) }
        }
        if let (d, line) = bestX { f.origin.x += d; gx = [line] }
        var bestY: (Double, Double)?
        for v in [f.minY, f.midY, f.maxY] {
            let (s, line) = snap(v, to: comp.snapLinesY, tolerance: tolerance)
            if let line, bestY == nil || abs(s - v) < abs(bestY!.0) { bestY = (s - v, line) }
        }
        if let (d, line) = bestY { f.origin.y += d; gy = [line] }
        return (f, gx, gy)
    }
}

/// Words drawn exactly as they are printed. Swashes may lean out of the box.
struct Words: View {
    let text: String, font: String?, size: Double
    var color = CGColor(gray: 0, alpha: 1)
    var body: some View {
        let e = CompositionRenderer.extent(text, font), w = e.width * size, h = (e.up + e.down) * size, air = h * 0.7
        Canvas { c, _ in
            c.withCGContext { g in
                g.translateBy(x: air, y: air + e.up * size); g.scaleBy(x: 1, y: -1)
                g.textMatrix = .identity; g.textPosition = .zero
                CTLineDraw(CompositionRenderer.line(text, size: size, font, color: color), g)
            }
        }
        .frame(width: w + 2 * air, height: h + 2 * air)
        .padding(-air)
        .accessibilityLabel(text)
    }
}

struct LayerView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    let layer: Layer
    let scale: Double
    @Binding var guides: (x: [Double], y: [Double])
    let focus: () -> Void
    @State private var start: CGRect?

    var body: some View {
        let comp = studio.comp
        let f = layer.frame
        Group {
            if let t = layer.text {
                Words(text: t, font: layer.font, size: CompositionRenderer.fontSize(layer) * scale, color: CompositionRenderer.sloganColor(comp))
            } else if let img = CompositionImages.shared.nsImage(layer, in: comp) {
                Image(nsImage: img).resizable().interpolation(comp.crisp && f.width * scale * 2 >= img.size.width ? .none : .high)
            } else {
                Rectangle().fill(.gray.opacity(0.3))
            }
        }
        .frame(width: max(1, f.width * scale), height: max(1, f.height * scale))
        .scaleEffect(x: layer.flipH ? -1 : 1, y: layer.flipV ? -1 : 1)
        .contentShape(Rectangle())
        .rotationEffect(.degrees(layer.rotation))
        .opacity(layer.opacity)
        .position(x: f.midX * scale, y: f.midY * scale)
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.shift) {
                if studio.selection.contains(layer.id) { studio.selection.remove(layer.id) } else { studio.selection.insert(layer.id) }
            } else { studio.selection = [layer.id] }
            studio.inspecting = .layer
            focus()
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            guard layer.isText else { return }
            studio.selection = [layer.id]; studio.inspecting = .layer; studio.writing = layer.id
        })
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("page"))
            .onChanged { v in
                guard !layer.locked else { return }
                if start == nil {
                    start = layer.frame
                    if !studio.selection.contains(layer.id) { studio.selection = [layer.id] }
                    studio.inspecting = .layer
                }
                var nf = start!.offsetBy(dx: v.translation.width / scale, dy: v.translation.height / scale)
                if comp.snap && !NSEvent.modifierFlags.contains(.option) {
                    let (s, gx, gy) = Snapper.snapMove(nf, comp: comp, tolerance: 6 / scale)
                    nf = s; guides = (gx, gy)
                }
                let id = layer.id
                studio.live { c in if let i = c.index(id) { c.layers[i].frame = nf } }
            }
            .onEnded { _ in start = nil; guides = ([], []); studio.endLive(layer.isText ? "Move Slogan" : "Move Picture") })
        .contextMenu { LayerMenu(layer: layer) }
    }
}

/// Corner handles resize (keeping proportions); the round handle rotates.
struct SelectionHandles: View {
    @EnvironmentObject var studio: Studio
    let layer: Layer
    let scale: Double
    let visible: CGRect
    let sheet: CGSize
    @Binding var guides: (x: [Double], y: [Double])
    @State private var start: Layer?
    @State private var spin: (rotation: Double, angle: Double, spot: CGPoint)?

    var body: some View {
        let f = layer.frame
        let c = CGPoint(x: f.midX * scale, y: f.midY * scale)
        let w = f.width * scale, h = f.height * scale
        ZStack {
            Rectangle().strokeBorder(Color.black, lineWidth: 1.5)
                .frame(width: w + 2, height: h + 2)
                .rotationEffect(.degrees(layer.rotation))
                .position(c)
                .allowsHitTesting(false)
            if !layer.locked && studio.selection.count == 1 {
                ForEach(0..<4, id: \.self) { i in
                    let sx: Double = i % 2 == 0 ? -1 : 1, sy: Double = i < 2 ? -1 : 1
                    handle(rotated(CGPoint(x: sx * w / 2, y: sy * h / 2), c))
                        .gesture(resize(corner: (sx, sy)))
                }
                let p = spin?.spot ?? Self.spot(w, h, rotation: layer.rotation, center: c, visible: visible, sheet: sheet)
                Circle().fill(.white).overlay(Circle().strokeBorder(Color.black, lineWidth: 1.5))
                    .overlay(Image(systemName: "arrow.clockwise").font(.system(size: 7, weight: .bold)).foregroundStyle(Color.black))
                    .frame(width: 14, height: 14).contentShape(Circle().inset(by: -5)).position(rotated(p, c))
                    .gesture(rotate(center: c, from: p))
                    .help("Drag to rotate (⇧ for 15° steps)")
            } else if layer.locked {
                Text("LOCKED").ink(12, bold: true).foregroundStyle(.white).padding(4).background(.black).position(c).allowsHitTesting(false)
            }
        }
    }

    private func rotated(_ p: CGPoint, _ c: CGPoint) -> CGPoint {
        let a = layer.rotation * .pi / 180
        return CGPoint(x: c.x + p.x * cos(a) - p.y * sin(a), y: c.y + p.x * sin(a) + p.y * cos(a))
    }

    private func handle(_ p: CGPoint) -> some View {
        Rectangle().fill(.black).overlay(Rectangle().strokeBorder(.white, lineWidth: 1))
            .frame(width: 11, height: 11)
            .contentShape(Rectangle().inset(by: -5))
            .position(p)
    }

    private func resize(corner: (Double, Double)) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("page"))
            .onChanged { v in
                if start == nil { start = layer }
                guard let s = start else { return }
                let f = s.frame
                let comp = studio.comp
                let smallest = min(1, (s.isText ? 4 : 10) / min(f.width, f.height))
                var nf: CGRect
                let px = v.location.x / scale, py = v.location.y / scale
                if s.rotation.truncatingRemainder(dividingBy: 360) == 0 {
                    // Opposite corner stays put.
                    let ax = corner.0 < 0 ? f.maxX : f.minX, ay = corner.1 < 0 ? f.maxY : f.minY
                    var mx = px, my = py
                    if comp.snap && !NSEvent.modifierFlags.contains(.option) {
                        let (sx, lx) = Snapper.snap(mx, to: comp.snapLinesX, tolerance: 6 / scale)
                        let (sy, ly) = Snapper.snap(my, to: comp.snapLinesY, tolerance: 6 / scale)
                        mx = sx; my = sy
                        guides = (lx.map { [$0] } ?? [], ly.map { [$0] } ?? [])
                    }
                    let k = max(abs(mx - ax) / f.width, abs(my - ay) / f.height, smallest)
                    let w = f.width * k, h = f.height * k
                    nf = CGRect(x: corner.0 < 0 ? ax - w : ax, y: corner.1 < 0 ? ay - h : ay, width: w, height: h)
                } else {
                    // Rotated: scale around the centre.
                    let c0 = CGPoint(x: f.midX, y: f.midY)
                    let d0 = hypot(f.width / 2, f.height / 2), d = hypot(px - c0.x, py - c0.y)
                    let k = max(d / d0, smallest)
                    nf = CGRect(x: c0.x - f.width * k / 2, y: c0.y - f.height * k / 2, width: f.width * k, height: f.height * k)
                }
                let id = s.id
                studio.live { c in if let i = c.index(id) { c.layers[i].frame = nf } }
            }
            .onEnded { _ in start = nil; guides = ([], []); studio.endLive("Resize Picture") }
    }

    /// Where the round handle goes, seen from the middle of the box before it is turned:
    /// above it, or, when that is off the sheet, below, right or left of it. With no room on the sheet it may stand beside the sheet, or else inside the box.
    static func spot(_ w: Double, _ h: Double, rotation: Double, center c: CGPoint, visible: CGRect, sheet: CGSize) -> CGPoint {
        let a = rotation * .pi / 180, room = visible.insetBy(dx: 9, dy: 9)
        func turned(_ p: CGPoint) -> CGPoint { CGPoint(x: c.x + p.x * cos(a) - p.y * sin(a), y: c.y + p.x * sin(a) + p.y * cos(a)) }
        let sides = [CGPoint(x: 0, y: -h / 2 - 22), CGPoint(x: 0, y: h / 2 + 22), CGPoint(x: w / 2 + 22, y: 0), CGPoint(x: -w / 2 - 22, y: 0)]
        let on = room.intersection(CGRect(origin: .zero, size: sheet).insetBy(dx: 7, dy: 7))
        if let p = sides.first(where: { on.contains(turned($0)) }) ?? sides.first(where: { room.contains(turned($0)) }) { return p }
        guard room.width > 0, room.height > 0 else { return sides[0] }
        let t = turned(sides[0]), x = min(max(t.x, room.minX), room.maxX) - c.x, y = min(max(t.y, room.minY + 14), room.maxY) - c.y
        return CGPoint(x: x * cos(a) + y * sin(a), y: -x * sin(a) + y * cos(a))
    }

    private func rotate(center: CGPoint, from p: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("page"))
            .onChanged { v in
                func angle(_ q: CGPoint) -> Double { atan2(q.y - center.y, q.x - center.x) * 180 / .pi }
                if spin == nil { spin = (layer.rotation, angle(v.startLocation), p) }
                var a = spin!.rotation + angle(v.location) - spin!.angle
                if NSEvent.modifierFlags.contains(.shift) { a = (a / 15).rounded() * 15 }
                a = a.remainder(dividingBy: 360)
                let id = layer.id
                studio.live { c in if let i = c.index(id) { c.layers[i].rotation = a } }
            }
            .onEnded { _ in spin = nil; studio.endLive("Rotate Picture") }
    }
}

struct LayerMenu: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    let layer: Layer
    var body: some View {
        if !layer.isText, let i = lib.selectedItem {
            Button("Replace with “\(i.baseName)”") { StudioActions.replace(layer.id, with: i, lib: lib, studio: studio) }
        }
        Button("Duplicate") { studio.selection = [layer.id]; studio.duplicateSelected() }
        Button("Bring to Front") { studio.selection = [layer.id]; studio.bringToFront() }
        Button("Send to Back") { studio.selection = [layer.id]; studio.sendToBack() }
        if !layer.isText { Menu("Era Look") {
            Button("Original Colours") { studio.selection = [layer.id]; studio.applyEra(nil, toAll: false) }
            ForEach(EraLook.all) { e in Button(e.id) { studio.selection = [layer.id]; studio.applyEra(e, toAll: false) } }
        } }
        if let id = layer.asset.itemID, lib.itemsByID[id] != nil {
            Button("Show in Library") { lib.selection = id }
            if let item = lib.itemsByID[id] { ExploreMenu(item: item) }
        }
        Divider()
        Button(layer.locked ? "Unlock" : "Lock") { studio.selection = [layer.id]; studio.editSelected("Lock") { $0.locked.toggle() } }
        Button("Delete", role: .destructive) { studio.selection = [layer.id]; studio.deleteSelected() }
    }
}

struct PageDrop: DropDelegate {
    static let kinds: [UTType] = [.clipAsset, .fileURL, .image, .url, .plainText, .item]

    /// macOS often hands over a dropped file as what is in it (a PNG, a folder), not as its address.
    private static func content(_ p: NSItemProvider) -> String? { p.registeredTypeIdentifiers.first { UTType($0).map { $0.conforms(to: .item) && !$0.conforms(to: .url) } ?? false } }
    static func hasFile(_ p: NSItemProvider) -> Bool { p.canLoadObject(ofClass: URL.self) || content(p) != nil }

    /// Where a dropped file or link is. A file that has no place of its own is copied to a temporary one.
    static func url(of p: NSItemProvider) async -> URL? {
        if p.canLoadObject(ofClass: URL.self) {
            return await withCheckedContinuation { c in _ = p.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u) } }
        }
        guard let t = content(p) else { return nil }
        return await withCheckedContinuation { c in
            p.loadInPlaceFileRepresentation(forTypeIdentifier: t) { u, inPlace, _ in
                guard let u, !inPlace else { c.resume(returning: u); return }
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Dropped-" + UUID().uuidString, isDirectory: true), to = dir.appendingPathComponent(u.lastPathComponent)
                do {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: u, to: to); c.resume(returning: to)
                } catch { c.resume(returning: nil) }
            }
        }
    }

    /// Files from Finder, and pictures dragged out of other apps. Several land beside each other.
    @discardableResult static func files(_ all: [NSItemProvider], lib: Library, studio: Studio, cell: GridRect? = nil, at point: CGPoint? = nil) -> Bool {
        var n = 0
        for p in all where !p.hasItemConformingToTypeIdentifier(UTType.clipAsset.identifier) {
            let k = Double(n), spot = point.map { CGPoint(x: $0.x + k * 12, y: $0.y + k * 12) }, place = n == 0 ? cell : nil
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in StudioActions.addFile(url, lib: lib, studio: studio, cell: place, at: spot) }
                }
                n += 1
            } else if let t = p.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) {
                let name = p.suggestedName ?? "Picture", ext = UTType(t)?.preferredFilenameExtension ?? ""
                p.loadDataRepresentation(forTypeIdentifier: t) { d, _ in
                    guard let d else { return }
                    Task { @MainActor in StudioActions.addData(d, name: name, ext: ext, lib: lib, studio: studio, cell: place, at: spot) }
                }
                n += 1
            } else if !p.canLoadObject(ofClass: String.self), content(p) != nil {       // old formats macOS doesn't call pictures, like WMF
                Task { @MainActor in if let u = await url(of: p) { StudioActions.addFile(u, lib: lib, studio: studio, cell: place, at: spot) } }
                n += 1
            }
        }
        return n > 0
    }

    let lib: Library
    let studio: Studio
    let scale: Double
    @Binding var cell: GridRect?

    private func mm(_ info: DropInfo) -> CGPoint { CGPoint(x: info.location.x / scale, y: info.location.y / scale) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        cell = MainActor.assumeIsolated { studio.comp.cell(at: mm(info)) }
        return DropProposal(operation: .copy)
    }
    func dropExited(info: DropInfo) { cell = nil }

    func performDrop(info: DropInfo) -> Bool {
        let point = mm(info)
        let target = cell
        cell = nil
        return Self.take(info.itemProviders(for: Self.kinds), lib: lib, studio: studio, cell: target, at: point)
    }

    /// Whatever can go on the page: our own pictures and words, files, pictures and text from other apps.
    static func take(_ all: [NSItemProvider], lib: Library, studio: Studio, cell target: GridRect? = nil, at point: CGPoint? = nil) -> Bool {
        // macOS also offers Finder's files when asked for our own pictures, so look at what each one really carries.
        if let p = all.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.clipAsset.identifier) }) {
            p.loadDataRepresentation(forTypeIdentifier: UTType.clipAsset.identifier) { data, _ in
                guard let data else { return }
                let id = String(decoding: data, as: UTF8.self)
                Task { @MainActor in
                    if let word = AssetDrop.word(id) { studio.addSlogan(word, at: point); return }
                    if let item = lib.anyItem(id) { StudioActions.add(item, lib: lib, studio: studio, cell: target, at: target == nil ? point : nil) }
                }
            }
            return true
        }
        if files(all, lib: lib, studio: studio, cell: target, at: target == nil ? point : nil) { return true }
        if let p = all.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }) {        // words from another app
            _ = p.loadObject(ofClass: String.self) { t, _ in
                guard let t else { return }
                Task { @MainActor in studio.addSlogan(String(t.prefix(200)), at: point) }
            }
            return true
        }
        return false
    }
}

// MARK: - Export

@MainActor
enum ProjectExporter {
    enum Kind { case png(Double), pdf, svg }

    static func save(_ c: Composition, kind: Kind) {
        let panel = NSSavePanel()
        let base = c.name.replacingOccurrences(of: "/", with: "-")
        switch kind {
        case .png: panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = base + ".png"
        case .pdf: panel.allowedContentTypes = [.pdf]; panel.nameFieldStringValue = base + ".pdf"
        case .svg: panel.allowedContentTypes = [.svg]; panel.nameFieldStringValue = base + ".svg"
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data: Data?
        switch kind {
        case .png(let dpi): data = CompositionRenderer.png(c, dpi: dpi)
        case .pdf: data = CompositionRenderer.pdf(c)
        case .svg: data = Data(CompositionRenderer.svg(c).utf8)
        }
        do { try data?.write(to: url) } catch { NSSound.beep() }
    }

    static func copy(_ c: Composition) {
        guard let img = CompositionRenderer.bitmap(c, dpi: 150) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))])
    }

    /// Folder with the moodboard (PDF, PNG, SVG), its project file, and every picture used in original + PNG form.
    static func exportFolder(_ c: Composition, lib: Library) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = "Export Here"; panel.message = "A folder named “\(c.name)” will be created here."
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let fm = FileManager.default
        let safe = c.name.replacingOccurrences(of: "/", with: "-")
        var dir = parent.appendingPathComponent(safe, isDirectory: true)
        var k = 2
        while fm.fileExists(atPath: dir.path) { dir = parent.appendingPathComponent("\(safe) \(k)", isDirectory: true); k += 1 }
        let assets = dir.appendingPathComponent("Pictures", isDirectory: true)
        try? fm.createDirectory(at: assets, withIntermediateDirectories: true)
        try? CompositionRenderer.pdf(c).write(to: dir.appendingPathComponent("\(safe).pdf"))
        try? CompositionRenderer.png(c, dpi: 300)?.write(to: dir.appendingPathComponent("\(safe).png"))
        try? CompositionRenderer.svg(c).write(to: dir.appendingPathComponent("\(safe).svg"), atomically: true, encoding: .utf8)
        if let d = try? JSONEncoder().encode(c) { try? d.write(to: dir.appendingPathComponent("\(safe).clipcomp")) }
        // Where every picture came from: the disc's own records.
        var sources = ["\(c.name) — \(c.paper)\(c.landscape ? " landscape" : ""), \(c.layers.filter { !$0.isText }.count) pictures"]
        if let r = lib.remote { sources.append("Pictures from archive.org: \(r.title)\(r.year.map { " (\($0))" } ?? "") — \(r.pageURL.absoluteString)\(r.rights.map { " — rights: \($0)" } ?? "")") }
        sources.append("")
        for l in c.layers {
            if let t = l.text { sources.append("“\(t)”\t(slogan)") }
            else if let id = l.asset.itemID, let i = lib.itemsByID[id] {
                sources.append("\(i.name)\t\(i.container)\t\(i.area)\t\(i.savedDate ?? "")\t\(i.format.rawValue) \(i.width)×\(i.height)\t\(i.description)")
            } else { sources.append("\(l.asset.name)\t(imported)") }
        }
        try? sources.joined(separator: "\n").write(to: dir.appendingPathComponent("Sources.txt"), atomically: true, encoding: .utf8)
        var seen = Set<String>()
        for l in c.layers where !l.isText && !seen.contains(l.asset.key) {
            seen.insert(l.asset.key)
            if let id = l.asset.itemID, let item = lib.itemsByID[id] {
                try? Exporter.write(item, to: assets.appendingPathComponent(item.name), asPNG: false)
            }
            try? c.assets[l.asset.key]?.write(to: assets.appendingPathComponent(l.asset.name + ".png"))
        }
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    static func importProject(studio: Studio) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.clipComposition, .json]
        guard panel.runModal() == .OK, let u = panel.url, let c = studio.projects.importFile(u) else { return }
        studio.open(c)
    }
}

