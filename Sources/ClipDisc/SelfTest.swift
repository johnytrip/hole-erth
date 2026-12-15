import Foundation
import CoreGraphics
import ImageIO
import AppKit
import SwiftUI

/// `ClipDisc --selftest <disc> <outdir>`: scans a disc, prints stats, renders samples. Used for development.
enum SelfTest {
    static func runIfRequested() {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--remote-lib"), a.count > i + 1 { MainActor.assumeIsolated { libraryRemoteTest(a[i + 1]) }; exit(0) }
        if a.contains("--search") { searchTest(); exit(0) }
        if let i = a.firstIndex(of: "--giftest") { gifTest(Array(a[(i + 1)...])); exit(0) }
        if let i = a.firstIndex(of: "--render-search"), a.count > i + 1 { MainActor.assumeIsolated { renderSearch(to: a[i + 1], words: a.count > i + 2 ? a[i + 2] : "") }; exit(0) }
        if let i = a.firstIndex(of: "--remote"), a.count > i + 1 { remoteTest(a[i + 1], fetch: a.count > i + 2 ? Int(a[i + 2]) ?? 6 : 6); exit(0) }
        guard let i = a.firstIndex(of: "--selftest"), a.count > i + 2 else { return }
        let root = URL(fileURLWithPath: a[i + 1]), out = URL(fileURLWithPath: a[i + 2])
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let t0 = Date()
        let r = DiscScanner.scan(root: root) { _, _ in }
        print("scan: \(r.items.count) images, \(r.archiveCount) zips, \(String(format: "%.2f", Date().timeIntervalSince(t0)))s")
        for ar in r.areas { print("  area \(ar.id): \(ar.count) – \(ar.description ?? "-")") }
        var fm: [String: Int] = [:], subj: [String: Int] = [:]
        for it in r.items { fm[it.format.rawValue, default: 0] += 1; subj[it.subject ?? "Other", default: 0] += 1 }
        print("  formats: \(fm.sorted { $0.key < $1.key })")
        print("  subjects: \(subj.sorted { $0.value > $1.value })")
        print("  unclassified clipart: \(r.items.filter { $0.area == "CLIPARTS" && $0.subject == nil }.map(\.baseName))")
        var perFormat: [ImageFormat: Int] = [:]
        var fails = 0
        let t1 = Date()
        for it in r.items {
            guard let d = try? it.loadData(), let cg = ImageDecoder.decode(d, format: it.format) else {
                fails += 1; print("  DECODE FAIL \(it.id) \(it.format)"); continue
            }
            if perFormat[it.format, default: 0] < 4 {
                perFormat[it.format, default: 0] += 1
                let th = Imaging.thumbnail(cg, maxSide: 320, trim: true)
                try? Imaging.pngData(th)?.write(to: out.appendingPathComponent("\(it.format.rawValue)-\(it.baseName).png"))
                if it.format.isAnimationFormat, let f = FlicDecoder(data: d) {
                    var last: CGImage?
                    for _ in 0..<min(f.frameCount, 40) { last = f.nextFrame() }
                    if let last { try? Imaging.pngData(last)?.write(to: out.appendingPathComponent("\(it.format.rawValue)-\(it.baseName)-f40.png")) }
                }
            }
        }
        print("decode all: \(fails) failures, \(String(format: "%.2f", Date().timeIntervalSince(t1)))s")
        if a.contains("--analyze") { analyze(r.items, out: out) }
        exit(0)
    }

    static func analyze(_ items: [ClipItem], out: URL) {
        let t0 = Date()
        let results = Atomic<[String: VisualAnalyzer.Output]>([:])
        DispatchQueue.concurrentPerform(iterations: items.count) { k in
            let it = items[k]
            autoreleasepool {
                guard let d = try? it.loadData(), let cg = ImageDecoder.decode(d, format: it.format) else { return }
                let o = VisualAnalyzer.analyze(cg, item: it)
                var m = results.get(); m[it.id] = o; results.set(m)
            }
        }
        let res = results.get()
        print("analyze: \(res.count) in \(String(format: "%.1f", Date().timeIntervalSince(t0)))s, features: \(res.values.filter { $0.feature != nil }.count)")
        var cats: [String: Int] = [:], vibes: [String: Int] = [:], labels: [String: Int] = [:]
        for (_, o) in res {
            cats[o.analysis.category, default: 0] += 1
            for (k, v) in o.analysis.vibes where v >= 0.45 { vibes[k, default: 0] += 1 }
            for (k, v) in o.analysis.labels where v >= 0.3 { labels[k, default: 0] += 1 }
        }
        print("  categories: \(cats.sorted { $0.value > $1.value })")
        print("  vibes≥0.45: \(vibes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
        print("  top labels: \(labels.sorted { $0.value > $1.value }.prefix(60).map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
        let byArea = Dictionary(grouping: items, by: \.area)
        for (area, list) in byArea.sorted(by: { $0.key < $1.key }) {
            var c: [String: Int] = [:]
            for i in list { c[res[i.id]?.analysis.category ?? "-", default: 0] += 1 }
            print("  \(area): \(c.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
        }
        let sim = SimilarityIndex(features: res.compactMapValues { $0.feature }, ids: items.map(\.id))
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let groups = DuplicateFinder.groups(res.mapValues(\.analysis), sizes: byID.mapValues { ($0.width, $0.height) }, similarity: sim)
        print("  duplicate groups: \(groups.count), items: \(groups.map(\.count).reduce(0, +))")
        for g in groups.prefix(8) { print("    " + g.map { byID[$0]!.name }.joined(separator: " = ")) }
        for name in ["BEAGLE.GIF", "SIAMESE.GIF", "OWL.GIF", "SNOOZE.GIF"] {
            guard let it = items.first(where: { $0.name == name }) else { continue }
            let nb = sim.neighbors(of: it.id, limit: 6).map { "\(byID[$0.0]!.baseName)(\(String(format: "%.2f", $0.1)))" }
            let a = res[it.id]!.analysis
            print("  \(name): cat=\(a.category) vs=\(a.visionSubject ?? "-") labels=\(a.labels.sorted { $0.value > $1.value }.prefix(5).map(\.key)) vibes=\(a.vibes.filter { $0.value >= 0.45 }.keys.sorted()) near=\(nb)")
        }
        // Dump per-vibe examples for eyeballing.
        for v in Vibe.all {
            let top = res.filter { ($0.value.analysis.vibes[v.id] ?? 0) >= 0.6 }.keys.compactMap { byID[$0]?.baseName }.sorted().prefix(10)
            print("  [\(v.id)] \(top.joined(separator: " "))")
        }
        // Contact sheets per vibe, plus raw measure percentiles.
        var meas: [String: [Float]] = [:]
        for it in items {
            guard let d = try? it.loadData(), let cg = ImageDecoder.decode(d, format: it.format),
                  let (px, w, h) = VisualAnalyzer.rgba(cg, maxSide: 1200) else { continue }
            let m = VisualAnalyzer.measure(px, w, h)
            meas["edge", default: []].append(m.edge); meas["dither", default: []].append(m.dither)
            meas["palette", default: []].append(Float(m.paletteCount)); meas["ink", default: []].append(m.inkCoverage)
            meas["sym", default: []].append(m.symmetry); meas["sat", default: []].append(m.saturation)
            meas["outline", default: []].append(m.outline); meas["lum", default: []].append(m.lumAll)
        }
        for (k, v) in meas.sorted(by: { $0.key < $1.key }) {
            let s = v.sorted(); func q(_ p: Double) -> String { String(format: "%.3f", s[Int(Double(s.count - 1) * p)]) }
            print("  \(k): p10=\(q(0.1)) p25=\(q(0.25)) p50=\(q(0.5)) p75=\(q(0.75)) p90=\(q(0.9))")
        }
        func sheet(_ ids: [String], _ name: String) {
            let cell = 150, cols = 6, rows = (ids.count + cols - 1) / cols
            guard rows > 0, let ctx = CGContext(data: nil, width: cell * cols, height: cell * rows, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.setFillColor(CGColor(gray: 0.8, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: cell * cols, height: cell * rows))
            for (n, id) in ids.enumerated() {
                guard let it = byID[id], let d = try? it.loadData(), let cg = ImageDecoder.decode(d, format: it.format) else { continue }
                let t = Imaging.thumbnail(cg, maxSide: cell - 6, trim: true)
                let x = (n % cols) * cell + 3, y = (rows - 1 - n / cols) * cell + 3
                ctx.draw(t, in: CGRect(x: x, y: y, width: t.width, height: t.height))
            }
            if let img = ctx.makeImage() { try? Imaging.pngData(img)?.write(to: out.appendingPathComponent("sheet-\(name).png")) }
        }
        var rng = SeededRandom(seed: 7)
        for v in Vibe.all {
            let ids = res.filter { ($0.value.analysis.vibes[v.id] ?? 0) >= 0.45 }.keys.shuffled(using: &rng).prefix(18)
            sheet(Array(ids), v.name.replacingOccurrences(of: " ", with: "_"))
        }
        // Test moodboard export: A4, pictures in cells, one big overlapping picture, era looks.
        var comp = Composition()
        let clips = items.filter { $0.area == "CLIPARTS" }.prefix(8)
        for (n, it) in clips.enumerated() {
            guard let d = try? it.loadData(), let cg = ImageDecoder.decode(d, format: it.format), let png = Imaging.pngData(cg) else { continue }
            let ref = AssetRef(key: "t|" + it.id, name: it.baseName, itemID: it.id)
            comp.assets[ref.key] = png
            var l = Layer(asset: ref, frame: .zero)
            let img = CompositionImages.shared.image(l, in: comp)!
            let cell = n == 0 ? GridRect(col: 0, row: 0, w: 2, h: 2) : GridRect.cell(n < 3 ? 2 : (n - 3) % 3, n < 3 ? n - 1 : 2)
            l.frame = fitted(CGSize(width: img.width, height: img.height), in: comp.cellRect(cell), inset: n == 0 ? 1.15 : 0.9)
            if n == 1 { l.rotation = 20 }
            if n == 2 { l.flipH = true; l.tone = EraLook.all[3].tone }
            if n >= 5 { l.tone = EraLook.all[2].tone }
            comp.layers.append(l)
        }
        comp.background = EraLook.all[2].background
        let tExport = Date()
        let vectors = comp.layers.filter { CompositionImages.shared.vector($0, in: comp) != nil }.count
        try? CompositionRenderer.png(comp, dpi: 150)?.write(to: out.appendingPathComponent("composition.png"))
        try? CompositionRenderer.pdf(comp).write(to: out.appendingPathComponent("composition.pdf"))
        try? CompositionRenderer.svg(comp).write(to: out.appendingPathComponent("composition.svg"), atomically: true, encoding: .utf8)
        print("  moodboard \(comp.paper) \(comp.size), \(comp.layers.count) layers, \(vectors) as vectors, exported in \(String(format: "%.2f", Date().timeIntervalSince(tExport)))s")
        if let d = try? JSONEncoder().encode(comp), let back = ProjectStore.decode(d) { print("  round trip layers: \(back.layers.count)") }
        MainActor.assumeIsolated { studioTest(comp) }
    }

    /// Exercises the page editing operations the canvas uses (without a window).
    @MainActor static func studioTest(_ source: Composition) {
        let projects = ProjectStore()
        let studio = Studio(projects: projects)
        let um = UndoManager(); um.groupsByEvent = false
        studio.undoManager = um
        var blank = Composition(); blank.name = "selftest"
        studio.open(blank)
        let refs = source.layers.prefix(4).map(\.asset)
        func step(_ f: () -> Void) { um.beginUndoGrouping(); f(); um.endUndoGrouping() }
        for r in refs { step { studio.place(r, png: source.assets[r.key]!) } }
        let cells = studio.comp.layers.map { l in studio.comp.cell(at: CGPoint(x: l.frame.midX, y: l.frame.midY)).map { "\($0.col),\($0.row)" } ?? "-" }
        print("  studio: placed \(studio.comp.layers.count) into cells \(cells)")
        step { studio.arrange(.hero) }
        let big = studio.comp.layers[0].frame
        print("  studio: hero layout first picture \(Int(big.width))×\(Int(big.height)) mm")
        step { studio.selection = [studio.comp.layers[1].id]; studio.duplicateSelected(); studio.bringToFront() }
        step { studio.setPaper("A3", landscape: true) }
        print("  studio: \(studio.comp.layers.count) layers on \(studio.comp.paper) landscape \(studio.comp.size); first now \(Int(studio.comp.layers[0].frame.width)) mm wide")
        step { studio.selection = [studio.comp.layers[0].id]; studio.live { $0.layers[0].frame.origin.x += 30 }; studio.live { $0.layers[0].frame.origin.x += 30 }; studio.endLive("Move") }
        let moved = studio.comp.layers[0].frame.minX
        um.undo()
        print("  studio: live move +60 then undo → \(Int(moved)) → \(Int(studio.comp.layers[0].frame.minX)) mm")
        um.undo(); um.undo()
        print("  studio: two more undos → \(studio.comp.paper), \(studio.comp.layers.count) layers")
        step { studio.applyEra(EraLook.all[4], toAll: true) }
        print("  studio: 80s look on \(studio.comp.layers.filter { $0.tone != nil }.count) layers, background \(studio.comp.background.hex)")
        let order = { studio.comp.layers.map { String($0.id.uuidString.prefix(2)) }.joined(separator: " ") }
        let before = order()
        step { studio.selection = [studio.comp.layers[0].id]; studio.bringForward() }
        let fwd = order()
        step { studio.sendBackward() }
        print("  studio: forward \(before) → \(fwd) → back \(order())")
        step { studio.selection = Set(studio.comp.layers.prefix(2).map(\.id)); studio.align(.left) }
        print("  studio: align left → x = \(studio.comp.layers.prefix(2).map { Int($0.frame.minX) })")
        step { studio.selection = [studio.comp.layers[3].id]; studio.align(.right) }
        print("  studio: single align right → maxX \(Int(studio.comp.layers[3].frame.maxX)) (page \(Int(studio.comp.size.width)) − margin \(Int(studio.comp.margin)))")
        projects.delete(studio.comp.id)
    }

    /// `ClipDisc --remote <archive.org link> [n]`: lists a remote disc, fetches n pictures and opens a few ZIPs.
    static func remoteTest(_ link: String, fetch: Int) {
        guard let id = ArchiveOrg.identifier(from: link) else { print("not an archive.org link"); return }
        let t0 = Date()
        do {
            let disc = try ArchiveOrg.loadDisc(id, refresh: true) { print("  …", $0) }
            print("disc: \(disc.title) (\(disc.year ?? "?")) id=\(id), \(disc.containers.count) images, \(disc.entries.count) entries, \(disc.catalogs.count) catalogs, download \(disc.downloadSize / 1_000_000) MB, \(String(format: "%.1f", Date().timeIntervalSince(t0)))s")
            if let t = disc.catalogs.first(where: { $0.key.hasSuffix("#TITLE") }) { print("  disc title file:", t.value) }
            let r = RemoteScanner.scan(disc)
            print("items: \(r.items.count), areas: \(r.areas.map { "\($0.id)=\($0.count)" }.prefix(8).joined(separator: " ")), zips: \(r.zipTotal) (\(r.zips.count) to open)")
            print("  described: \(r.items.filter { !$0.description.isEmpty }.count)")
            let t1 = Date()
            var ok = 0
            for item in r.items.prefix(fetch) {
                if let d = try? item.loadData(), let f = ImageFormat.sniff(d, ext: (item.name as NSString).pathExtension.lowercased()), ImageDecoder.decode(d, format: f) != nil { ok += 1 }
                else { print("  failed:", item.id) }
            }
            print("fetched+decoded \(ok)/\(min(fetch, r.items.count)) in \(String(format: "%.1f", Date().timeIntervalSince(t1)))s; second read cached: \(r.items.first.map(\.isLocal) ?? false)")
            let lists = RemoteScanner.catalogLists(disc)
            print("  first ZIPs to open: \(r.zips.prefix(6).map(\.path).joined(separator: ", "))")
            print("  ZIPs described: \(r.zips.filter { !RemoteScanner.describe($0, disc, lists: lists).isEmpty }.count)")
            for z in r.zips.prefix(3) {
                let t2 = Date()
                let inside = RemoteScanner.expand(z, disc: disc, lists: lists)
                print("  zip \(z.path) (\(z.file.size / 1000) KB): \(inside.count) pictures, \(String(format: "%.1f", Date().timeIntervalSince(t2)))s — \(inside.prefix(3).map(\.name).joined(separator: ", "))")
            }
            let again = Date(); _ = try ArchiveOrg.loadDisc(id) { _ in }
            print("reopen from cache: \(String(format: "%.3f", Date().timeIntervalSince(again)))s")
        } catch { print("error:", error.localizedDescription) }
    }

    /// Drives the real Library with a remote disc, as the app would.
    @MainActor static func libraryRemoteTest(_ link: String) {
        let lib = Library()
        let t0 = Date()
        func spin(_ seconds: Double, until done: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.25)) }
        }
        func t() -> String { String(format: "%5.1fs", Date().timeIntervalSince(t0)) }
        lib.openArchive(link)
        spin(60) { !lib.isScanning }
        if let e = lib.errorMessage { print("error:", e); return }
        print("\(t()) opened “\(lib.discTitle)”: \(lib.items.count) pictures, areas \(lib.areas.map(\.id).prefix(6)), view: \(lib.sidebar), note: \(lib.remoteNote ?? "-")")
        spin(240) { lib.remoteNote == nil || lib.remoteNote!.hasPrefix("Showing") }
        print("\(t()) after archives: \(lib.items.count) pictures, view: \(lib.sidebar), shown: \(lib.filtered.count), note: \(lib.remoteNote ?? "-")")
        // “Look at” the first 16 shown pictures, as the grid would.
        let look = Array(lib.filtered.prefix(16))
        var thumbs = 0
        Task { for i in look { if await ThumbnailCache.shared.thumbnail(for: i, trim: true) != nil { thumbs += 1 } } }
        spin(120) { thumbs == look.count }
        print("\(t()) thumbnails: \(thumbs)/\(look.count), local now: \(look.filter { lib.itemsByID[$0.id]?.isLocal ?? false }.count)")
        spin(30) { look.allSatisfy { lib.analysis($0.id) != nil } && !lib.isAnalyzing }
        let sized = look.filter { (lib.itemsByID[$0.id]?.width ?? 0) > 0 }.count
        print("\(t()) sized: \(sized)/\(look.count), analysed: \(look.filter { lib.analysis($0.id) != nil }.count), categories: \(lib.categoryCounts.prefix(5).map { "\($0.0) \($0.1)" })")
        if let first = look.first, let item = lib.itemsByID[first.id] { print("  e.g. \(item.name) \(item.width)×\(item.height) \(item.format.rawValue) “\(item.description)” saved \(item.savedDate ?? "?") → \(lib.category(item))") }
    }

    /// `--search`: exercises archive.org search across collections, filters, sorting and paging.
    static func searchTest() {
        func show(_ label: String, _ q: String, _ scope: ArchiveScope, decade: Int? = nil, sort: ArchiveSort = .best, page: Int = 1) -> [ArchiveHit] {
            let t = Date()
            do {
                let r = try ArchiveOrg.search(q, scope: scope, decade: decade, sort: sort, page: page)
                let browsable = r.hits.filter(\.browsable).count
                print("\(label): \(r.total) found, \(r.hits.count) on page \(page), \(browsable) browsable, \(String(format: "%.2f", Date().timeIntervalSince(t))) s")
                for h in r.hits.prefix(3) { print("   \(h.id) | \(h.title) | \(h.year ?? "-") | \(h.sizeText ?? "-") | \(h.browsable ? "ISO/ZIP" : "download only")") }
                return r.hits
            } catch { print("\(label): ERROR \(error.localizedDescription)"); return [] }
        }
        _ = show("clipart, popular", "", .clipart)
        let p2 = show("clipart, page 2", "", .clipart, page: 2)
        let p1 = (try? ArchiveOrg.search("", scope: .clipart, decade: nil, sort: .popular, page: 1).hits) ?? []
        print("   pages overlap: \(Set(p1.map(\.id)).intersection(p2.map(\.id)).count)")
        let ninetys = show("clipart 1990s, oldest", "", .clipart, decade: 1990, sort: .oldest)
        print("   years in range: \(ninetys.allSatisfy { ($0.year.flatMap(Int.init) ?? 0) / 10 == 199 })")
        _ = show("clipart words \"animals\"", "animals", .clipart)
        let bbs = show("shareware \"dr cd-rom premium\"", "dr cd-rom premium", .shareware)
        print("   finds your disc: \(bbs.contains { $0.id == "drcdrompremium" })")
        _ = show("all CD-ROMs \"clip art\"", "clip art", .allDiscs, sort: .newest)
        _ = show("odd input", "\"unclosed (( AND", .clipart)
        _ = show("odd input 2", "cats OR -  dogs) title:x*", .clipart)
        print("   cleaned: [\(ArchiveOrg.cleanQuery("\"unclosed (( AND"))] [\(ArchiveOrg.cleanQuery("\"clip art\" NOT dogs"))]")
        let opened = ArchiveOrg.openedDiscs()
        print("opened before: \(opened.count): \(opened.map(\.id).joined(separator: ", "))")
    }

    /// `--render-search <png> [words]`: draws the archive.org window offscreen once results and covers load.
    @MainActor static func renderSearch(to path: String, words: String) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)
        let lib = Library()
        let view = ArchiveSheet(initialText: words).environmentObject(lib).frame(width: 860, height: 640)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 860, height: 640)
        let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        win.contentView = host
        win.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(9))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { print("no bitmap"); return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print("wrote \(path)")
    }

    /// `--giftest <files or a disc>`: times every step a dropped picture goes through.
    static func gifTest(_ args: [String]) {
        var inputs: [(String, Data, String)] = []
        for p in args {
            let u = URL(fileURLWithPath: p)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue {
                let r = DiscScanner.scan(root: u) { _, _ in }
                for item in r.items where item.format == .gif {
                    if let d = try? item.loadData() { inputs.append((item.name, d, "gif")) }
                }
            } else if let d = try? Data(contentsOf: u) { inputs.append((u.lastPathComponent, d, u.pathExtension.lowercased())) }
        }
        print("\(inputs.count) pictures")
        var worst: [(Double, String)] = []
        for (name, data, ext) in inputs {
            let t0 = Date()
            var cg: CGImage?
            if let f = ImageFormat.sniff(data, ext: ext) { cg = ImageDecoder.decode(data, format: f) }
            if cg == nil, let src = CGImageSourceCreateWithData(data as CFData, nil) { cg = CGImageSourceCreateImageAtIndex(src, 0, nil) }
            guard let cg, let png = Imaging.pngData(cg) else { print("  \(name): DECODE FAILED"); continue }
            let t1 = Date()
            var comp = Composition()
            let ref = AssetRef(key: "t|" + name, name: name, itemID: nil)
            comp.assets[ref.key] = png
            let layer = Layer(asset: ref, frame: .zero)
            let processed = CompositionImages.shared.image(layer, in: comp)
            let t2 = Date()
            let v = CompositionImages.shared.vector(layer, in: comp)
            let t3 = Date()
            let total = t3.timeIntervalSince(t0)
            worst.append((total, name))
            if total > 0.3 || processed == nil || (processed?.width ?? 0) < 2 {
                print(String(format: "  %@ %dx%d: decode %.2f s, prepare %.2f s, vector %.2f s (%@), result %dx%d", name, cg.width, cg.height,
                             t1.timeIntervalSince(t0), t2.timeIntervalSince(t1), t3.timeIntervalSince(t2),
                             v == nil ? "none" : "\(v!.shapes.reduce(0) { $0 + $1.rects.count }) rects", processed?.width ?? -1, processed?.height ?? -1))
            }
        }
        worst.sort { $0.0 > $1.0 }
        print("slowest:", worst.prefix(5).map { String(format: "%@ %.2f s", $0.1, $0.0) }.joined(separator: ", "))
    }
}
