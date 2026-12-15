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
        studio.place(ref, png: png, cell: cell, at: point)
        studio.inspecting = .layer
        lib.noteUsed(item.id)
    }

    static func addFile(_ url: URL, studio: Studio, cell: GridRect?, at point: CGPoint?) {
        guard let data = try? Data(contentsOf: url) else { return }
        var cg: CGImage?
        if let f = ImageFormat.sniff(data, ext: url.pathExtension.lowercased()) { cg = ImageDecoder.decode(data, format: f) }
        if cg == nil, let src = CGImageSourceCreateWithData(data as CFData, nil) { cg = CGImageSourceCreateImageAtIndex(src, 0, nil) }
        guard let cg, let png = Imaging.pngData(cg) else { NSSound.beep(); return }
        studio.place(AssetRef(key: "file|" + url.path, name: url.deletingPathExtension().lastPathComponent, itemID: nil), png: png, cell: cell, at: point)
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
            if !studio.comp.layers.contains(where: { rect.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }) { cells.append(.cell(c, r)) }
        } }
        if cells.isEmpty {
            // Page is full: swap every unlocked picture for a new one instead.
            let used = Set(studio.comp.usedItemIDs)
            for l in studio.comp.layers where !l.locked {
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

// MARK: - Studio

struct StudioView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @Environment(\.undoManager) private var undoManager
    @State private var showBoards = false
    @State private var name = ""

    var body: some View {
        VStack(spacing: 0) {
            PageCanvas()
            Divider()
            SuggestionStrip()
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .inspector(isPresented: $studio.showInspector) {
            Inspector().inspectorColumnWidth(min: 260, ideal: 280, max: 360)
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                TextField("Moodboard name", text: $name)
                    .textFieldStyle(.plain).font(.headline).multilineTextAlignment(.center).frame(minWidth: 160, maxWidth: 260)
                    .onSubmit { if name != studio.comp.name { studio.rename(name) } }
            }
            ToolbarItemGroup {
                Button { showBoards.toggle() } label: { Label("Moodboards", systemImage: "square.stack") }
                    .help("Your moodboards")
                    .popover(isPresented: $showBoards, arrowEdge: .bottom) { BoardsPopover(close: { showBoards = false }) }
                Button { undoManager?.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .disabled(!(undoManager?.canUndo ?? false)).help("Undo (⌘Z)")
                Button { undoManager?.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                    .disabled(!(undoManager?.canRedo ?? false)).help("Redo (⇧⌘Z)")
                ExportMenu()
                Button { studio.showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }.help("Inspector (⌥T)")
            }
        }
        .sheet(isPresented: $studio.showExport) { ExportSheet() }
        .onAppear { studio.undoManager = undoManager; name = studio.comp.name }
        .onChange(of: undoManager) { _, u in studio.undoManager = u }
        .onChange(of: studio.comp.name) { _, n in name = n }
        .onChange(of: studio.comp.id) { _, _ in name = studio.comp.name }
    }
}

struct BoardsPopover: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var projects: ProjectStore
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Moodboards").font(.headline)
                Spacer()
                Button("Import…") { close(); ProjectExporter.importProject(studio: studio) }
                Button { close(); studio.newComposition() } label: { Label("New", systemImage: "plus") }.buttonStyle(.borderedProminent)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 12) {
                    ForEach(projects.projects) { c in
                        VStack(spacing: 4) {
                            ProjectThumb(data: c.preview).frame(height: 120)
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(c.id == studio.comp.id ? Color.accentColor : .clear, lineWidth: 2))
                            Text(c.name).font(.caption).lineLimit(1)
                            Text("\(c.paper) · \(c.layers.count) pictures").font(.caption2).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { studio.open(c); close() }
                        .contextMenu {
                            Button("Duplicate") { studio.open(projects.duplicate(c)); close() }
                            Button("Export Project Folder…") { close(); ProjectExporter.exportFolder(c, lib: lib) }
                            Divider()
                            Button("Move to Trash", role: .destructive) {
                                if c.id == studio.comp.id { studio.newComposition() }
                                projects.delete(c.id)
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 420, height: 380)
    }
}

struct ProjectThumb: View {
    let data: Data?
    var body: some View {
        if let data, let img = NSImage(data: data) {
            Image(nsImage: img).resizable().interpolation(.medium).aspectRatio(contentMode: .fit)
                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
        } else {
            RoundedRectangle(cornerRadius: 3).fill(.quaternary).aspectRatio(0.707, contentMode: .fit)
                .overlay(Image(systemName: "square.grid.3x3").foregroundStyle(.secondary))
        }
    }
}

struct ExportMenu: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        Button { studio.showExport = true } label: { Label("Export", systemImage: "square.and.arrow.up") }
            .disabled(studio.comp.isEmpty)
            .help("Export (⌘E)")
    }
}

// MARK: - Page canvas

struct PageCanvas: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @FocusState private var focused: Bool
    @State private var dropCell: GridRect?
    @State private var guides: (x: [Double], y: [Double]) = ([], [])
    @State private var pinchStart: Double?

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let comp = studio.comp
                let fit = max(0.2, min((geo.size.width - 56) / comp.size.width, (geo.size.height - 40) / comp.size.height))
                let scale = studio.zoom ?? fit
                let page = CGSize(width: comp.size.width * scale, height: comp.size.height * scale)
                ScrollView([.horizontal, .vertical]) {
                    pageView(comp: comp, scale: scale, page: page)
                        .frame(width: max(geo.size.width, page.width + 56), height: max(geo.size.height, page.height + 40))
                }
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
            ZoomBar()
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

    private func pageView(comp: Composition, scale: Double, page: CGSize) -> some View {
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
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
            // Snap guides and selection handles may extend past the sheet.
            ForEach(guides.x, id: \.self) { x in
                Rectangle().fill(Color.pink).frame(width: 1, height: page.height).position(x: x * scale, y: page.height / 2)
            }
            ForEach(guides.y, id: \.self) { y in
                Rectangle().fill(Color.pink).frame(width: page.width, height: 1).position(x: page.width / 2, y: y * scale)
            }
            ForEach(studio.selectedLayers) { l in SelectionHandles(layer: l, scale: scale, guides: $guides) }
            if comp.layers.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.down").font(.title)
                    Text("Drag pictures onto the page").font(.headline)
                    Text("Drop on a grid cell to fit it, or anywhere to place freely.").font(.callout)
                }
                .foregroundStyle(comp.background.luminance > 0.5 ? Color.black.opacity(0.4) : Color.white.opacity(0.6))
                .frame(width: page.width, height: page.height)
                .allowsHitTesting(false)
            }
        }
        .frame(width: page.width, height: page.height)
        .coordinateSpace(name: "page")
        .onDrop(of: [.clipAsset, .fileURL], delegate: PageDrop(lib: lib, studio: studio, scale: scale, cell: $dropCell))
    }
}

struct ZoomBar: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        let scale = studio.zoom ?? studio.fitScale
        HStack(spacing: 10) {
            Text("\(studio.comp.paper) \(studio.comp.landscape ? "landscape" : "portrait")").foregroundStyle(.secondary)
            Spacer()
            Button { studio.zoomOut() } label: { Image(systemName: "minus.magnifyingglass") }.help("Zoom Out (⌘−)")
            Menu("\(Int((scale / (72 / 25.4) * 100).rounded()))%") {
                Button("Zoom to Fit  ⌘0") { studio.zoomToFit() }
                Button("Actual Size  ⌥⌘0") { studio.actualSize() }
                Divider()
                ForEach([50, 100, 200, 400], id: \.self) { p in Button("\(p)%") { studio.zoom = Double(p) / 100 * 72 / 25.4 } }
            }
            .menuStyle(.borderlessButton).fixedSize()
            Button { studio.zoomIn() } label: { Image(systemName: "plus.magnifyingglass") }.help("Zoom In (⌘+)")
        }
        .buttonStyle(.borderless)
        .font(.caption)
        .padding(.horizontal, 12).padding(.vertical, 4)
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
                    .background(highlight == cell ? Color.accentColor.opacity(0.2) : .clear)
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
            if let img = CompositionImages.shared.nsImage(layer, in: comp) {
                Image(nsImage: img).resizable().interpolation(comp.crisp ? .none : .high)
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
            .onEnded { _ in start = nil; guides = ([], []); studio.endLive("Move Picture") })
        .contextMenu { LayerMenu(layer: layer) }
    }
}

/// Corner handles resize (keeping proportions); the round handle above rotates.
struct SelectionHandles: View {
    @EnvironmentObject var studio: Studio
    let layer: Layer
    let scale: Double
    @Binding var guides: (x: [Double], y: [Double])
    @State private var start: Layer?

    var body: some View {
        let f = layer.frame
        let c = CGPoint(x: f.midX * scale, y: f.midY * scale)
        let w = f.width * scale, h = f.height * scale
        ZStack {
            Rectangle().strokeBorder(Color.accentColor, lineWidth: 1.5)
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
                let top = rotated(CGPoint(x: 0, y: -h / 2 - 22), c)
                Circle().fill(.white).overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 1.5))
                    .overlay(Image(systemName: "arrow.clockwise").font(.system(size: 7, weight: .bold)).foregroundStyle(Color.accentColor))
                    .frame(width: 14, height: 14).position(top)
                    .gesture(rotate(center: c))
                    .help("Drag to rotate (⇧ for 15° steps)")
            } else if layer.locked {
                Image(systemName: "lock.fill").font(.caption).padding(4).background(.regularMaterial, in: Circle()).position(c)
            }
        }
    }

    private func rotated(_ p: CGPoint, _ c: CGPoint) -> CGPoint {
        let a = layer.rotation * .pi / 180
        return CGPoint(x: c.x + p.x * cos(a) - p.y * sin(a), y: c.y + p.x * sin(a) + p.y * cos(a))
    }

    private func handle(_ p: CGPoint) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(.white)
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.accentColor, lineWidth: 1.5))
            .frame(width: 10, height: 10)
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
                    let k = max(abs(mx - ax) / f.width, abs(my - ay) / f.height, 10 / min(f.width, f.height))
                    let w = f.width * k, h = f.height * k
                    nf = CGRect(x: corner.0 < 0 ? ax - w : ax, y: corner.1 < 0 ? ay - h : ay, width: w, height: h)
                } else {
                    // Rotated: scale around the centre.
                    let c0 = CGPoint(x: f.midX, y: f.midY)
                    let d0 = hypot(f.width / 2, f.height / 2), d = hypot(px - c0.x, py - c0.y)
                    let k = max(d / d0, 10 / min(f.width, f.height))
                    nf = CGRect(x: c0.x - f.width * k / 2, y: c0.y - f.height * k / 2, width: f.width * k, height: f.height * k)
                }
                let id = s.id
                studio.live { c in if let i = c.index(id) { c.layers[i].frame = nf } }
            }
            .onEnded { _ in start = nil; guides = ([], []); studio.endLive("Resize Picture") }
    }

    private func rotate(center: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("page"))
            .onChanged { v in
                var a = atan2(v.location.y - center.y, v.location.x - center.x) * 180 / .pi + 90
                if NSEvent.modifierFlags.contains(.shift) { a = (a / 15).rounded() * 15 }
                if a > 180 { a -= 360 }
                let id = layer.id
                studio.live { c in if let i = c.index(id) { c.layers[i].rotation = a } }
            }
            .onEnded { _ in studio.endLive("Rotate Picture") }
    }
}

struct LayerMenu: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    let layer: Layer
    var body: some View {
        if let i = lib.selectedItem {
            Button("Replace with “\(i.baseName)”") { StudioActions.replace(layer.id, with: i, lib: lib, studio: studio) }
        }
        Button("Duplicate") { studio.selection = [layer.id]; studio.duplicateSelected() }
        Button("Bring to Front") { studio.selection = [layer.id]; studio.bringToFront() }
        Button("Send to Back") { studio.selection = [layer.id]; studio.sendToBack() }
        Menu("Era Look") {
            Button("Original Colours") { studio.selection = [layer.id]; studio.applyEra(nil, toAll: false) }
            ForEach(EraLook.all) { e in Button(e.id) { studio.selection = [layer.id]; studio.applyEra(e, toAll: false) } }
        }
        if let id = layer.asset.itemID, lib.itemsByID[id] != nil {
            Button("Show in Library") { lib.selection = id }
            Button("More Like This") { lib.selection = id; lib.similarTo = id }
        }
        Divider()
        Button(layer.locked ? "Unlock" : "Lock") { studio.selection = [layer.id]; studio.editSelected("Lock") { $0.locked.toggle() } }
        Button("Delete", role: .destructive) { studio.selection = [layer.id]; studio.deleteSelected() }
    }
}

struct PageDrop: DropDelegate {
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
        if let p = info.itemProviders(for: [.clipAsset]).first {
            p.loadDataRepresentation(forTypeIdentifier: UTType.clipAsset.identifier) { data, _ in
                guard let data else { return }
                let id = String(decoding: data, as: UTF8.self)
                Task { @MainActor in
                    if let item = lib.itemsByID[id] { StudioActions.add(item, lib: lib, studio: studio, cell: target, at: target == nil ? point : nil) }
                }
            }
            return true
        }
        if let p = info.itemProviders(for: [.fileURL]).first {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in StudioActions.addFile(url, studio: studio, cell: target, at: target == nil ? point : nil) }
            }
            return true
        }
        return false
    }
}

// MARK: - Suggestions under the page

struct SuggestionStrip: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @State private var seed: UInt64 = 0
    @State private var list: [ClipItem] = []

    var body: some View {
        let used = studio.comp.usedItemIDs
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(used.isEmpty ? "Ideas" : "Goes well with this").font(.caption.bold())
                HStack(spacing: 6) {
                    Button { seed = UInt64.random(in: 1...UInt64.max) } label: { Image(systemName: "arrow.clockwise") }
                        .help("Other suggestions")
                    Button { StudioActions.shuffle(lib: lib, studio: studio) } label: { Label("Shuffle", systemImage: "dice") }
                        .help("Fill empty grid cells with random pictures from the library’s current selection")
                }
                .controlSize(.small)
            }
            .frame(width: 120, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(list) { item in
                        ThumbCell(item: item, size: 64, selected: false, favorite: false, trim: lib.trimWhitespace, showLabel: false)
                            .onTapGesture { StudioActions.add(item, lib: lib, studio: studio) }
                            .onDrag { AssetDrop.provider(for: item) }
                            .help("\(item.baseName) – click to add, or drag onto the page")
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(height: 92)
        .task(id: "\(used)|\(seed)|\(lib.analysisGeneration)|\(lib.items.count)") {
            list = lib.items.isEmpty ? [] : lib.complements(forUsed: used, limit: 14, jitter: seed)
        }
    }
}

// MARK: - Inspector (one panel, follows what was clicked last)

struct Inspector: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch studio.inspecting {
                case .layer where !studio.selection.isEmpty: LayerInspector()
                default: PageInspector()
                }
            }
            .padding(14)
        }
    }
}

struct PageInspector: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        let c = studio.comp
        VStack(alignment: .leading, spacing: 12) {
            Text("Page").font(.title3.bold())
            Picker("Paper", selection: Binding(get: { c.paper }, set: { studio.setPaper($0, landscape: c.landscape) })) {
                ForEach(PaperSize.all) { Text($0.label).tag($0.id) }
            }
            Picker("", selection: Binding(get: { c.landscape }, set: { studio.setPaper(c.paper, landscape: $0) })) {
                Label("Portrait", systemImage: "rectangle.portrait").tag(false)
                Label("Landscape", systemImage: "rectangle").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
            Text("Background").font(.callout).foregroundStyle(.secondary)
            SwatchRow(selected: c.background) { v in studio.edit("Background") { $0.background = v } }
            Divider()
            Text("Arrange pictures").font(.callout).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(LayoutPreset.allCases) { p in
                    Button { studio.arrange(p) } label: {
                        VStack(spacing: 2) { PresetIcon(preset: p).frame(width: 30, height: 40); Text(p.rawValue).font(.caption2).lineLimit(1) }
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).disabled(c.layers.isEmpty)
                }
            }
            Toggle("Show grid", isOn: Binding(get: { c.showGrid }, set: { v in studio.edit("Grid") { $0.showGrid = v } }))
            Toggle("Snap to grid", isOn: Binding(get: { c.snap }, set: { v in studio.edit("Snap") { $0.snap = v } }))
                .help("Hold ⌥ while dragging to place freely")
            LabeledSlider(title: "Margin", value: Binding(get: { studio.comp.margin }, set: { v in studio.live { $0.margin = v } }),
                          range: 0...40, format: { "\(Int($0)) mm" }) { studio.endLive("Margin") }
            LabeledSlider(title: "Gap", value: Binding(get: { studio.comp.gap }, set: { v in studio.live { $0.gap = v } }),
                          range: 0...20, format: { "\(Int($0)) mm" }) { studio.endLive("Gap") }
            Divider()
            Text("Era look for the whole page").font(.callout).foregroundStyle(.secondary)
            EraRow(current: nil) { studio.applyEra($0, toAll: true) }
                .disabled(c.layers.isEmpty)
            Toggle("Crisp pixels", isOn: Binding(get: { c.crisp }, set: { v in studio.edit("Crisp Pixels") { $0.crisp = v } }))
                .help("Keep the hard pixel edges of old bitmaps instead of smoothing them")
        }
    }
}

struct PresetIcon: View {
    let preset: LayoutPreset
    var body: some View {
        GeometryReader { g in
            let cw = g.size.width / 3, ch = g.size.height / 3
            ForEach(Array(preset.regions.enumerated()), id: \.offset) { _, r in
                RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.45))
                    .frame(width: CGFloat(r.w) * cw - 2, height: CGFloat(r.h) * ch - 2)
                    .position(x: (CGFloat(r.col) + CGFloat(r.w) / 2) * cw, y: (CGFloat(r.row) + CGFloat(r.h) / 2) * ch)
            }
        }
    }
}

struct LayerInspector: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    var body: some View {
        let layers = studio.selectedLayers
        VStack(alignment: .leading, spacing: 12) {
            if let l = studio.primary {
                HStack {
                    Text(l.asset.name).font(.title3.bold()).lineLimit(1)
                    Spacer()
                    Button { studio.deleteSelected() } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Delete (⌫)")
                }
                LabeledSlider(title: "Rotate", value: Binding(get: { studio.primary?.rotation ?? 0 }, set: { v in studio.liveSelected { $0.rotation = v } }),
                              range: -180...180, format: { "\(Int($0))°" }) { studio.endLive("Rotate") }
                HStack(spacing: 6) {
                    Button { studio.editSelected("Rotate") { $0.rotation = (($0.rotation - 90 + 180).truncatingRemainder(dividingBy: 360)) - 180 } } label: { Image(systemName: "rotate.left") }
                    Button { studio.editSelected("Rotate") { $0.rotation = (($0.rotation + 90 + 180).truncatingRemainder(dividingBy: 360)) - 180 } } label: { Image(systemName: "rotate.right") }
                    Button { studio.editSelected("Flip") { $0.flipH.toggle() } } label: { Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right") }.help("Flip horizontally")
                    Button { studio.editSelected("Flip") { $0.flipV.toggle() } } label: { Image(systemName: "arrow.up.and.down.righttriangle.up.righttriangle.down") }.help("Flip vertically")
                    Spacer()
                    Menu("Fit") {
                        ForEach(0..<9, id: \.self) { i in
                            Button("Cell \(i + 1)") {
                                let cell = studio.comp.cellRect(.cell(i % 3, i / 3))
                                studio.editSelected("Fit to Cell") { $0.rotation = 0; $0.frame = fitted($0.frame.size, in: cell, inset: 0.9) }
                            }
                        }
                        Divider()
                        Button("Whole Page") {
                            let r = studio.comp.cellRect(GridRect(col: 0, row: 0, w: 3, h: 3))
                            studio.editSelected("Fit to Page") { $0.rotation = 0; $0.frame = fitted($0.frame.size, in: r, inset: 1) }
                        }
                    }
                    .fixedSize().help("Fit into a grid cell")
                }
                .buttonStyle(.bordered)
            } else {
                Text("\(layers.count) Pictures").font(.title3.bold())
                Button("Delete", role: .destructive) { studio.deleteSelected() }
            }
            LabeledSlider(title: "Opacity", value: Binding(get: { studio.selectedLayers.first?.opacity ?? 1 }, set: { v in studio.liveSelected { $0.opacity = v } }),
                          range: 0.1...1, format: { "\(Int($0 * 100))%" }) { studio.endLive("Opacity") }
            Toggle("Remove white background", isOn: Binding(get: { layers.first?.knockout ?? true }, set: { v in studio.editSelected("Background Removal") { $0.knockout = v } }))
            Divider()
            Text("Era look").font(.callout).foregroundStyle(.secondary)
            EraRow(current: layers.first?.tone) { studio.applyEra($0, toAll: false) }
            if let t = layers.first?.tone {
                HStack {
                    ColorPicker("Ink", selection: Binding(get: { t.ink.color }, set: { c in studio.editSelected("Ink Colour") { $0.tone?.ink = RGBA(c) } }), supportsOpacity: false)
                    ColorPicker("Paper", selection: Binding(get: { t.paper.color }, set: { c in studio.editSelected("Paper Colour") { $0.tone?.paper = RGBA(c) } }), supportsOpacity: false)
                }
                .font(.callout)
            }
            Divider()
            HStack {
                Button("To Front") { studio.bringToFront() }
                Button("To Back") { studio.sendToBack() }
                Button("Duplicate") { studio.duplicateSelected() }
            }
            .controlSize(.small)
            Toggle("Lock", isOn: Binding(get: { layers.first?.locked ?? false }, set: { v in studio.editSelected("Lock") { $0.locked = v } }))
                .help("Locked pictures can’t be moved and stay when shuffling")
            if let id = studio.primary?.asset.itemID, lib.itemsByID[id] != nil {
                Button("Show in Library") { lib.selection = id }.buttonStyle(.link)
            }
        }
    }

}

struct EraRow: View {
    let current: Duotone?
    let set: (EraLook?) -> Void
    var body: some View {
        FlowLayout(spacing: 6) {
            Chip(title: "Original", on: current == nil, small: true) { set(nil) }
            ForEach(EraLook.all) { e in
                Button { set(e) } label: {
                    HStack(spacing: 4) {
                        Circle().fill(e.tone.ink.color).frame(width: 10, height: 10)
                            .overlay(Circle().fill(e.tone.paper.color).frame(width: 5, height: 5))
                        Text(e.id)
                    }
                    .font(.caption).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(current == e.tone ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
                    .foregroundStyle(current == e.tone ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String
    var onEnd: () -> Void = {}
    var body: some View {
        HStack {
            Text(title).font(.callout).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
            Slider(value: $value, in: range) { editing in if !editing { onEnd() } }
            Text(format(value)).font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
        }
    }
}

struct SwatchRow: View {
    let selected: RGBA
    let set: (RGBA) -> Void
    var body: some View {
        FlowLayout(spacing: 5) {
            ForEach(RGBA.swatches, id: \.self) { c in
                Button { set(c) } label: {
                    Circle().fill(c.color).frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(.black.opacity(0.15)))
                        .overlay(Circle().strokeBorder(selected == c ? Color.accentColor : .clear, lineWidth: 2).padding(-3))
                }.buttonStyle(.plain).help(c.hex)
            }
            ColorPicker("", selection: Binding(get: { selected.color }, set: { set(RGBA($0)) }), supportsOpacity: false)
                .labelsHidden().help("Custom colour")
        }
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
        var sources = ["\(c.name) — \(c.paper)\(c.landscape ? " landscape" : ""), \(c.layers.count) pictures"]
        if let r = lib.remote { sources.append("Pictures from archive.org: \(r.title)\(r.year.map { " (\($0))" } ?? "") — \(r.pageURL.absoluteString)\(r.rights.map { " — rights: \($0)" } ?? "")") }
        sources.append("")
        for l in c.layers {
            if let id = l.asset.itemID, let i = lib.itemsByID[id] {
                sources.append("\(i.name)\t\(i.container)\t\(i.area)\t\(i.savedDate ?? "")\t\(i.format.rawValue) \(i.width)×\(i.height)\t\(i.description)")
            } else { sources.append("\(l.asset.name)\t(imported)") }
        }
        try? sources.joined(separator: "\n").write(to: dir.appendingPathComponent("Sources.txt"), atomically: true, encoding: .utf8)
        var seen = Set<String>()
        for l in c.layers where !seen.contains(l.asset.key) {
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

// MARK: - Export sheet (the place for the technical details)

struct ExportSheet: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @AppStorage("exportFormat") private var format = "PDF"
    @AppStorage("exportDPI") private var dpi = 300.0

    var body: some View {
        let c = studio.comp
        VStack(alignment: .leading, spacing: 14) {
            Text("Export “\(c.name)”").font(.title3.bold())
            HStack(alignment: .top, spacing: 18) {
                ProjectThumb(data: CompositionRenderer.thumbnail(c, longSide: 200)).frame(width: 130, height: 170)
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Format", selection: $format) {
                        Text("PDF").tag("PDF"); Text("PNG").tag("PNG"); Text("SVG").tag("SVG")
                    }
                    .pickerStyle(.segmented).frame(width: 220)
                    if format == "PNG" {
                        Picker("Quality", selection: $dpi) {
                            Text("Screen · 72 dpi").tag(72.0); Text("Web · 150 dpi").tag(150.0)
                            Text("Print · 300 dpi").tag(300.0); Text("Large print · 600 dpi").tag(600.0)
                        }
                        .frame(width: 260)
                    }
                    Text(summary(c)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            Text("Pictures and print check").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(c.layers) { l in PictureReportRow(layer: l, format: format) }
                }
            }
            .frame(minHeight: 120, maxHeight: 260)
            HStack {
                Button("Copy as Image") { ProjectExporter.copy(c); dismiss() }
                Button("Project Folder…") { studio.saveNow(); dismiss(); ProjectExporter.exportFolder(studio.comp, lib: lib) }
                    .help("PDF, PNG and SVG of the page, the project file, every original picture and a list of sources")
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") {
                    dismiss()
                    ProjectExporter.save(c, kind: format == "PDF" ? .pdf : format == "SVG" ? .svg : .png(dpi))
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private func summary(_ c: Composition) -> String {
        let s = c.size
        let size = "\(c.paper) · \(Int(s.width.rounded())) × \(Int(s.height.rounded())) mm"
        switch format {
        case "PDF": return "\(size), real paper size. Black-and-white and low-colour pictures become sharp vector shapes."
        case "SVG": return "\(size). Low-colour pictures become vector shapes; others are embedded as images. Opens in Illustrator, Affinity, Figma, Inkscape."
        default:
            let px = { (mm: Double) in Int((mm / 25.4 * dpi).rounded()) }
            return "\(size) → \(px(s.width)) × \(px(s.height)) pixels."
        }
    }
}

struct PictureReportRow: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    let layer: Layer
    let format: String

    var body: some View {
        let comp = studio.comp
        let item = layer.asset.itemID.flatMap { lib.itemsByID[$0] }
        HStack(spacing: 10) {
            Group {
                if let img = CompositionImages.shared.nsImage(layer, in: comp) { Image(nsImage: img).resizable().interpolation(.medium).aspectRatio(contentMode: .fit) }
                else { Color.gray.opacity(0.2) }
            }
            .frame(width: 34, height: 34).background(Color.white, in: RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 1) {
                Text(layer.asset.name).font(.callout.bold())
                Text(source(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            let (text, ok) = quality(comp)
            Label(text, systemImage: ok ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.caption).foregroundStyle(ok ? Color.secondary : Color.orange)
        }
    }

    private func source(_ item: ClipItem?) -> String {
        guard let item else { return layer.asset.key.hasPrefix("file|") ? String(layer.asset.key.dropFirst(5)) : "Pasted" }
        return [item.name, item.container, item.savedDate, "\(item.format.rawValue) \(item.width)×\(item.height)",
                lib.remote.map { "archive.org/details/\($0.identifier)" }].compactMap { $0 }.joined(separator: " · ")
    }

    /// How sharp the picture prints at its size on the page.
    private func quality(_ comp: Composition) -> (String, Bool) {
        let mm = "\(Int(layer.frame.width.rounded()))×\(Int(layer.frame.height.rounded())) mm"
        if format != "PNG", CompositionImages.shared.vector(layer, in: comp) != nil { return ("\(mm) · vector, sharp", true) }
        guard let img = CompositionImages.shared.image(layer, in: comp) else { return (mm, true) }
        let dpi = Int(Double(img.width) / (layer.frame.width / 25.4))
        if comp.crisp && dpi < 150 { return ("\(mm) · \(dpi) dpi, pixels visible (crisp)", true) }
        return ("\(mm) · \(dpi) dpi" + (dpi < 150 ? ", may look soft" : ""), dpi >= 150)
    }
}
