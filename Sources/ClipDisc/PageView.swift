import SwiftUI
import AppKit

// PAGE: the paper in the middle, the slogan and your pages on the left, the picked picture and the way out on the right.

struct PageView: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.k) private var k
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHead(title: "PAGE", steps: [("Drag in what", "you kept."), ("Overlap it.", "Ugly is fine."), ("Send it on", "and finish there.")]) { EmptyView() }
            HStack(alignment: .top, spacing: 40 * k) {
                VStack(alignment: .leading, spacing: 26 * k) {
                    SloganField()
                    if studio.selection.count == 1, let l = studio.primary, l.isText { FontList(layer: l) } else { PagesList() }
                }
                .frame(width: 380 * k)
                VStack(spacing: 6 * k) {
                    PageCanvas()
                    zoomLine
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 18 * k) {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 8 * k) {
                            HStack(spacing: 18 * k) {
                                let picture = studio.inspecting == .layer && !studio.selection.isEmpty
                                WordButton(studio.selection.count > 1 ? "\(studio.selection.count) THINGS" : studio.primary?.isText == true ? "SLOGAN" : "PICTURE", on: picture) { studio.inspecting = .layer }
                                    .disabled(studio.selection.isEmpty).help("Click a picture or a slogan on the page")
                                WordButton("PAPER", on: !picture) { studio.inspecting = .page }
                            }
                            .frame(height: 20 * k)
                            if studio.inspecting == .layer && !studio.selection.isEmpty { PictureRows() } else { PaperRows() }
                        }
                    }
                    SendBox()
                }
                .frame(width: 380 * k)
            }
            .padding(.top, 22 * k)
        }
    }

    private var zoomLine: some View {
        let scale = studio.zoom ?? studio.fitScale
        return HStack(spacing: 16 * k) {
            WordButton("SMALLER", size: 12) { studio.zoomOut() }.help("⌘−")
            Text("\(Int((scale / (72 / 25.4) * 100).rounded()))%").ink(12, bold: true).monospacedDigit().frame(width: 44)
            WordButton("BIGGER", size: 12) { studio.zoomIn() }.help("⌘+")
            WordButton("FIT", size: 12) { studio.zoomToFit() }.help("⌘0").disabled(studio.zoom == nil)
        }
    }
}

/// Write one, put it on the page, write the next.
struct SloganField: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.k) private var k
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        let blank = text.trimmingCharacters(in: .whitespaces).isEmpty
        VStack(alignment: .leading, spacing: 10 * k) {
            HStack {
                Text("SLOGAN").ink(14, bold: true)
                Spacer()
                WordButton("PUT ON PAGE", size: 13, action: put).disabled(blank).help("Return. Put as many on the page as you like.")
            }
            TextField("", text: $text, prompt: Text("write one, press Return").foregroundStyle(Ink.faint))
                .textFieldStyle(.plain).ink(blank ? 20 : 28, bold: true).focused($focused)
                .padding(.horizontal, 18 * k).frame(height: 70 * k)
                .background(Color.white).inkFrame(8)
                .onSubmit(put)
        }
    }
    private func put() { studio.addSlogan(text); text = "" }
}

/// The words of the picked slogan, to change in place.
private struct WordsField: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.k) private var k
    let layer: Layer
    @State private var text = ""
    @State private var start: Layer?
    @FocusState private var focused: Bool
    var body: some View {
        TextField("", text: $text).textFieldStyle(.plain).ink(17, bold: true).focused($focused)
            .padding(.horizontal, 10 * k).frame(height: 36 * k).inkFrame(focused ? 4 : 2).padding(.vertical, 6 * k)
            .help("Or double-click the slogan on the page.")
            .onSubmit { focused = false }
            .onChange(of: text) { _, v in if focused && v != layer.text { studio.rewrite(layer.id, v, from: start) } }
            .onChange(of: focused) { _, f in
                if f { start = layer } else { start = nil; studio.endLive("Change Slogan"); text = layer.text ?? "" }
            }
            .onChange(of: layer.text) { _, v in if !focused { text = v ?? "" } }
            .onChange(of: studio.writing) { _, _ in take() }
            .onAppear { text = layer.text ?? ""; take() }
            .onDisappear { studio.endLive("Change Slogan") }
    }
    private func take() {
        guard studio.writing == layer.id else { return }
        DispatchQueue.main.async { focused = true; studio.writing = nil }
    }
}

/// Every page you made, the open one in a thick frame.
struct PagesList: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var projects: ProjectStore
    @Environment(\.k) private var k
    @State private var name = ""
    @FocusState private var naming: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12 * k) {
            VStack(alignment: .leading, spacing: 8 * k) {
                HStack {
                    Text("YOUR PAGES").ink(14, bold: true)
                    Spacer()
                    WordButton("NEW PAGE", size: 13) { studio.newComposition() }.help("⌘N")
                }
                Rule(width: 4)
            }
            HStack(spacing: 10 * k) {
                TextField("", text: $name, prompt: Text("name it").foregroundStyle(Ink.faint)).textFieldStyle(.plain).ink(16.5, bold: true).focused($naming)
                    .onSubmit { naming = false }
                    .onChange(of: naming) { _, f in if !f, !name.trimmingCharacters(in: .whitespaces).isEmpty, name != studio.comp.name { studio.rename(name) } }
                    .help("The name of the open page")
            }
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14 * k, alignment: .top), count: 3), alignment: .leading, spacing: 14 * k) {
                    ForEach(projects.projects) { c in
                        let on = c.id == studio.comp.id
                        VStack(alignment: .leading, spacing: 5 * k) {
                            ProjectThumb(data: on ? studio.comp.preview ?? c.preview : c.preview).inkFrame(on ? 6 : 2)
                            if !on { Text(c.name).ink(11).lineLimit(1) }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { if !on { studio.open(c) } }
                        .contextMenu {
                            Button("Duplicate") { if on { studio.saveNow() }; studio.open(projects.duplicate(on ? studio.comp : c)) }
                            Button("Export Project Folder…") { ProjectExporter.exportFolder(on ? studio.comp : c, lib: lib) }
                            Divider()
                            Button("Move to Trash") {
                                if on { studio.newComposition() }
                                projects.delete(c.id)
                            }
                        }
                    }
                }
                .padding(3 * k)
            }
        }
        .onAppear { name = studio.comp.name }
        .onChange(of: studio.comp.name) { _, n in if !naming { name = n } }
        .onChange(of: studio.comp.id) { _, _ in name = studio.comp.name }
    }
}

struct ProjectThumb: View {
    let data: Data?
    var body: some View {
        if let data, let img = NSImage(data: data) {
            Image(nsImage: img).resizable().interpolation(.medium).aspectRatio(contentMode: .fit)
        } else {
            Color.white.aspectRatio(0.707, contentMode: .fit)
        }
    }
}

/// One line of the right column: a small bold name, then what you can do.
private struct InkRow<Content: View>: View {
    @Environment(\.k) private var k
    let name: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16 * k) {
                Text(name).ink(13, bold: true).frame(width: 96 * k, alignment: .leading)
                content()
                Spacer(minLength: 0)
            }
            .frame(minHeight: 42 * k)
            Rule()
        }
    }
}

private struct PictureRows: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var desk: Desk
    @Environment(\.k) private var k
    var body: some View {
        let layers = studio.selectedLayers, first = layers.first
        VStack(alignment: .leading, spacing: 0) {
            Rule(width: 4)
            if let l = studio.primary, l.isText {
                InkRow(name: "WORDS") { WordsField(layer: l).id(l.id) }
            } else if layers.contains(where: { !$0.isText }) {
                InkRow(name: "CUT OUT") {
                    TickBox(title: first?.knockout ?? true ? "YES" : "NO", isOn: Binding(get: { first?.knockout ?? true }, set: { v in studio.editSelected("Cut Out") { $0.knockout = v } }), size: 13)
                }
            }
            if let l = studio.primary {
                InkRow(name: "SIZE") {
                    Text("\(Int(l.frame.width.rounded())) × \(Int(l.frame.height.rounded())) mm").ink(15).monospacedDigit()
                    WordButton("FILL PAGE", size: 13) {
                        let r = studio.comp.cellRect(GridRect(col: 0, row: 0, w: 3, h: 3))
                        studio.editSelected("Fill Page") { $0.rotation = 0; $0.frame = fitted($0.frame.size, in: r, inset: 1) }
                    }
                }
            }
            InkRow(name: "TURN") {
                WordButton("LEFT", size: 13) { turn(-90) }
                WordButton("RIGHT", size: 13) { turn(90) }
                WordButton("MIRROR", size: 13) { studio.editSelected("Mirror") { $0.flipH.toggle() } }
                if let r = first?.rotation, r != 0 { Text("\(Int(r.rounded()))°").ink(13) }
            }
            InkRow(name: "ORDER") {
                WordButton("TO FRONT", size: 13) { studio.bringToFront() }
                WordButton("TO BACK", size: 13) { studio.sendToBack() }
            }
            if let l = studio.primary, !l.isText {
                InkRow(name: "FROM") {
                    if let id = l.asset.itemID, let item = lib.anyItem(id) {
                        WordButton(l.asset.name, size: 13) { desk.look(item, lib: lib) }.help("Look at it in FIND")
                    } else { Text(l.asset.name).ink(15).lineLimit(1) }
                }
            }
            InkRow(name: "") {
                WordButton("COPY IT", size: 13) { studio.duplicateSelected() }.help("A second one on the page")
                WordButton(first?.locked == true ? "UNLOCK" : "LOCK", size: 13) { let v = first?.locked != true; studio.editSelected("Lock") { $0.locked = v } }
                WordButton("THROW OUT", size: 13) { studio.deleteSelected() }.help("⌫")
            }
        }
    }
    private func turn(_ d: Double) {
        studio.editSelected("Turn") { $0.rotation = ($0.rotation + d + 540).truncatingRemainder(dividingBy: 360) - 180 }
    }
}

private struct PaperRows: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.k) private var k
    var body: some View {
        let c = studio.comp
        VStack(alignment: .leading, spacing: 0) {
            Rule(width: 4)
            InkRow(name: "COLOUR") {
                HStack(spacing: 7 * k) {
                    ForEach(RGBA.swatches, id: \.self) { s in
                        Button { studio.edit("Paper Colour") { $0.background = s } } label: {
                            Rectangle().fill(s.color).frame(width: 20 * k, height: 20 * k).inkFrame(c.background == s ? 5 : 1.4)
                        }
                        .buttonStyle(.plain).help(s.hex)
                    }
                }
            }
            InkRow(name: "HELP LINES") {
                TickBox(title: "GRID", isOn: Binding(get: { c.showGrid }, set: { v in studio.edit("Grid") { $0.showGrid = v } }), size: 13)
                TickBox(title: "STICKY", isOn: Binding(get: { c.snap }, set: { v in studio.edit("Snap") { $0.snap = v } }), size: 13)
                    .help("Pictures stick to the lines. Hold ⌥ to move freely.")
            }
        }
    }
}

/// The size it is sent at, right under the button that sends it.
private struct PaperLine: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.k) private var k
    private let common = ["A5", "A4", "A3", "A2"]
    var body: some View {
        let c = studio.comp
        HStack(spacing: 13 * k) {
            ForEach(common, id: \.self) { p in WordButton(p, on: c.paper == p, size: 14) { studio.setPaper(p, landscape: c.landscape) } }
            WordMenu(title: common.contains(c.paper) ? "MORE" : c.paper.uppercased(), size: 14) {
                ForEach(PaperSize.all) { p in Button(p.label) { studio.setPaper(p.id, landscape: c.landscape) } }
            }
            Spacer(minLength: 0)
            WordButton("UPRIGHT", on: !c.landscape, size: 13) { studio.setPaper(c.paper, landscape: false) }
            WordButton("SIDEWAYS", on: c.landscape, size: 13) { studio.setPaper(c.paper, landscape: true) }
        }
        .frame(height: 24 * k)
    }
}

struct SendBox: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.k) private var k
    @State private var note: String?
    @State private var sending = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10 * k) {
            SolidButton(title: sending ? "SENDING" : "SEND TO PIXELMATOR", size: 27, height: 78) {
                NSApp.keyWindow?.makeFirstResponder(nil)
                sending = true
                Pixelmator.send(studio.comp) { n in sending = false; flash(n) }
                if !Pixelmator.isInstalled { sending = false }
            }
            .disabled(studio.comp.isEmpty || sending)
            .help(Pixelmator.isInstalled ? "300 dpi. A copy is kept in Pictures › HOLE ERTH." : "Pixelmator Pro isn’t installed. Export a layered PSD instead.")
            PaperLine()
            HStack(alignment: .top) {
                Text(note ?? arrives).ink(14)
                Spacer()
                WordButton("EXPORT", size: 13) { studio.showExport = true }.disabled(studio.comp.isEmpty).help("PDF, PNG, SVG or layered PSD (⌘E)")
            }
        }
    }
    /// Why the size matters: it is the size the document has in Pixelmator.
    private var arrives: String {
        let s = studio.comp.size, px = { (mm: Double) in Int((mm / 25.4 * 300).rounded()) }
        return "Opens as \(studio.comp.paper), \(px(s.width)) × \(px(s.height)) pixels.\nEvery picture and slogan on its own layer."
    }
    private func flash(_ s: String) {
        note = s
        Task { try? await Task.sleep(for: .seconds(4)); note = nil }
    }
}

// MARK: - Export

struct ExportSheet: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @AppStorage("exportFormat") private var format = "PDF"
    @AppStorage("exportDPI") private var dpi = 300.0
    private static let sizes: [(String, Double)] = [("SCREEN 72", 72), ("WEB 150", 150), ("PRINT 300", 300), ("BIG PRINT 600", 600)]

    var body: some View {
        let c = studio.comp
        VStack(alignment: .leading, spacing: 18) {
            SheetHead(title: "EXPORT", steps: [("Pick a kind.", "PDF for print."), ("Check what", "looks soft."), ("Save it.", "The page stays.")]) { EmptyView() }
            HStack(alignment: .top, spacing: 24) {
                ProjectThumb(data: CompositionRenderer.thumbnail(c, longSide: 300)).frame(width: 150, height: 200, alignment: .top)
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 18) {
                        ForEach(["PDF", "PNG", "SVG", "PSD"], id: \.self) { f in WordButton(f, on: format == f, size: 24) { format = f } }
                    }
                    if format == "PNG" {
                        HStack(spacing: 14) { ForEach(Self.sizes, id: \.1) { n, d in WordButton(n, on: dpi == d) { dpi = d } } }
                    }
                    Text(summary(c)).ink(17).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                InkSection("PICTURES")
                ScrollView {
                    VStack(spacing: 0) { ForEach(c.layers.filter { !$0.isText }) { l in PictureReportRow(layer: l, format: format); Rule() } }
                }
                .frame(minHeight: 110, maxHeight: 230)
            }
            HStack(spacing: 20) {
                WordButton("COPY AS PICTURE") { ProjectExporter.copy(c); dismiss() }
                WordButton("WHOLE FOLDER") { studio.saveNow(); dismiss(); ProjectExporter.exportFolder(studio.comp, lib: lib) }
                    .help("PDF, PNG and SVG of the page, the project file, every original picture and a list of sources")
                Spacer()
                FrameButton(title: "NOT NOW", fill: false) { dismiss() }.keyboardShortcut(.cancelAction)
                SolidButton(title: "SAVE \(format)", fill: false) {
                    dismiss()
                    if format == "PSD" { studio.saveNow(); Ship.savePSD(c) }
                    else { ProjectExporter.save(c, kind: format == "PDF" ? .pdf : format == "SVG" ? .svg : .png(dpi)) }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(30)
        .frame(width: 760)
        .environment(\.k, 0.82)
        .foregroundStyle(.black).background(Color.white)
    }

    private func summary(_ c: Composition) -> String {
        let s = c.size
        let size = "\(c.paper), \(Int(s.width.rounded())) × \(Int(s.height.rounded())) mm"
        switch format {
        case "PDF": return "\(size), real paper size. Black-and-white and low-colour pictures become sharp shapes."
        case "SVG": return "\(size). Low-colour pictures become shapes, others stay pictures. For Illustrator, Affinity, Figma or Inkscape."
        case "PSD": return "\(size) at 300 dpi. Paper, every picture and every slogan on their own layers. For Photoshop, Affinity or Photopea."
        default:
            let px = { (mm: Double) in Int((mm / 25.4 * dpi).rounded()) }
            return "\(size), \(px(s.width)) × \(px(s.height)) pixels."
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
        let (text, ok) = quality(comp)
        HStack(spacing: 12) {
            Group {
                if let img = CompositionImages.shared.nsImage(layer, in: comp) { Image(nsImage: img).resizable().interpolation(.medium).aspectRatio(contentMode: .fit) }
                else { Color.white }
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(layer.asset.name).ink(16, bold: true).lineLimit(1)
                Text(source(layer.asset.itemID.flatMap { lib.anyItem($0) })).ink(14).lineLimit(1)
            }
            Spacer()
            Text(text).ink(15, bold: !ok)
        }
        .padding(.vertical, 5)
    }

    private func source(_ item: ClipItem?) -> String {
        guard let item else { return layer.asset.key.hasPrefix("file|") ? String(layer.asset.key.dropFirst(5)) : "Pasted, or from another disc" }
        return [item.container, item.savedDate, "\(item.format.rawValue) \(item.width)×\(item.height)"].compactMap { $0 }.joined(separator: ", ")
    }

    /// How sharp the picture prints at its size on the page.
    private func quality(_ comp: Composition) -> (String, Bool) {
        if format == "PDF" || format == "SVG", CompositionImages.shared.vector(layer, in: comp) != nil { return ("sharp", true) }
        guard let img = CompositionImages.shared.image(layer, in: comp) else { return ("", true) }
        let dpi = Int(Double(img.width) / (layer.frame.width / 25.4))
        if comp.crisp && dpi < 150 { return ("\(dpi) dpi, square pixels", true) }
        return dpi < 150 ? ("\(dpi) dpi, SOFT", false) : ("\(dpi) dpi", true)
    }
}
