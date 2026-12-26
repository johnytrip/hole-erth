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
        if let i = a.firstIndex(of: "--ship-test"), a.count > i + 2 { shipTest(disc: a[i + 1], out: a[i + 2], base: a.count > i + 3 ? a[i + 3] : nil); exit(0) }
        if let i = a.firstIndex(of: "--prep-test"), a.count > i + 2 { prepTest(disc: a[i + 1], out: a[i + 2], names: Array(a[(i + 3)...])); exit(0) }
        if let i = a.firstIndex(of: "--font-test"), a.count > i + 1 { MainActor.assumeIsolated { fontTest(out: a[i + 1]) }; exit(0) }
        if let i = a.firstIndex(of: "--pixelmator-test"), a.count > i + 1 { MainActor.assumeIsolated { pixelmatorTest(out: a[i + 1], count: a.count > i + 2 ? Int(a[i + 2]) ?? 12 : 12) }; exit(0) }
        if a.contains("--meaning-setup") { meaningSetup(); exit(0) }
        if let i = a.firstIndex(of: "--scroll-test"), a.count > i + 2 { MainActor.assumeIsolated { scrollTest(link: a[i + 1], base: a[i + 2]) }; exit(0) }
        if let i = a.firstIndex(of: "--remote-timing"), a.count > i + 1 { remoteTiming(a[i + 1]); exit(0) }
        if let i = a.firstIndex(of: "--meaning-remote"), a.count > i + 3 { MainActor.assumeIsolated { meaningRemoteTest(link: a[i + 1], base: a[i + 2], query: a[i + 3]) }; exit(0) }
        if let i = a.firstIndex(of: "--disc-test"), a.count > i + 3 { MainActor.assumeIsolated { discTest(base: a[i + 1], id: a[i + 2], word: a[i + 3]) } }
        if let i = a.firstIndex(of: "--explore-test"), a.count > i + 2 { MainActor.assumeIsolated { exploreTest(base: a[i + 1], out: a[i + 2]) } }
        if let i = a.firstIndex(of: "--look-test"), a.count > i + 1 { MainActor.assumeIsolated { lookTest(base: a[i + 1]) } }
        if let i = a.firstIndex(of: "--shell-test"), a.count > i + 1 { MainActor.assumeIsolated { shellTest(base: a[i + 1]) } }
        if let i = a.firstIndex(of: "--click-test"), a.count > i + 3 { MainActor.assumeIsolated { clickTest(disc: a[i + 1], base: a[i + 2], out: a[i + 3]) } }
        if let i = a.firstIndex(of: "--embed-words"), a.count > i + 1, let m = MeaningModel.shared {      // reads words, one a line; writes their meanings
            let w = ((try? String(contentsOfFile: a[i + 1], encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            var out: [String: [Double]] = [:]; for x in w { out[x] = m.embed(concept: x)?.map(Double.init) }
            try? JSONSerialization.data(withJSONObject: out).write(to: URL(fileURLWithPath: a[i + 1] + ".json")); exit(0)
        }
        if let i = a.firstIndex(of: "--match-words"), a.count > i + 1, let m = MeaningModel.shared {     // word=folder ...: which saved pictures pass
            let t = Date(); _ = Dig.Match.of("warm up", m); print(String(format: "everyday things ready in %.2f s", Date().timeIntervalSince(t)))
            for x in a[(i + 1)...] {
                let p = x.split(separator: "=", maxSplits: 1).map(String.init)
                guard p.count == 2, let match = Dig.Match.of(p[0], m) else { continue }
                var yes: [Int] = [], all = 0
                for f in (try? FileManager.default.contentsOfDirectory(atPath: p[1])) ?? [] where f.hasSuffix(".json") {
                    guard let d = try? Data(contentsOf: URL(fileURLWithPath: p[1] + "/" + f)), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let v = o["v"] as? [Double] else { continue }
                    all += 1; if match.shows(v.map(Float.init)) { yes.append(Int(f.dropLast(5)) ?? 0) }
                }
                print(p[0], "passes", yes.count, "of", all, "| others:", match.others.count)
            }
            exit(0)
        }
        if let i = a.firstIndex(of: "--dig-test"), a.count > i + 4 { digTest(a[i + 1], a[i + 2], Int(a[i + 3]) ?? 18, a[i + 4]); exit(0) }
        if let i = a.firstIndex(of: "--render-piles"), a.count > i + 3 { MainActor.assumeIsolated { renderPiles(disc: a[i + 1], base: a[i + 2], out: a[i + 3]) }; exit(0) }
        if let i = a.firstIndex(of: "--render-shell"), a.count > i + 3 { MainActor.assumeIsolated { renderShell(disc: a[i + 1], base: a[i + 2], out: a[i + 3]) }; exit(0) }
        if let i = a.firstIndex(of: "--meaning-lib"), a.count > i + 2 { MainActor.assumeIsolated { meaningLibraryTest(disc: a[i + 1], base: a[i + 2], queries: Array(a[(i + 3)...])) }; exit(0) }
        if let i = a.firstIndex(of: "--meaning-test"), a.count > i + 2 { meaningTest(disc: a[i + 1], out: a[i + 2], queries: Array(a[(i + 3)...])); exit(0) }
        if let i = a.firstIndex(of: "--meaning-words") { meaningWords(Array(a[(i + 1)...])); exit(0) }
        if let i = a.firstIndex(of: "--giftest") { gifTest(Array(a[(i + 1)...])); exit(0) }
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

    /// `--meaning-setup`: downloads and prepares the meaning model through the app's own installer.
    static func meaningSetup() {
        let t0 = Date()
        let done = Atomic(false)
        let last = Atomic(-1)
        Task.detached {
            do {
                try await MeaningSetup.install { p, s in
                    let pct = Int(p * 100)
                    if pct / 10 != last.get() / 10 { last.set(pct); print("  \(pct)% \(s)") }
                }
                print("installed in \(String(format: "%.0f", Date().timeIntervalSince(t0))) s at \(MeaningSetup.directory.path)")
            } catch { print("INSTALL FAILED: \(error.localizedDescription)") }
            done.set(true)
        }
        while !done.get() { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
    }

    /// `--meaning-words a b …`: loads the model, tokenizes and embeds words, prints how they relate.
    static func meaningWords(_ words: [String]) {
        var t = Date()
        guard let m = MeaningModel.shared else { print("model not available"); return }
        print("loaded in \(String(format: "%.2f", Date().timeIntervalSince(t))) s, dim \(m.dim), image side \(m.side)")
        t = Date()
        let vs = words.map { m.embed(concept: $0) }
        print("embedded \(words.count) concepts in \(String(format: "%.2f", Date().timeIntervalSince(t))) s")
        for (i, a) in words.enumerated() {
            let row = words.enumerated().map { j, b in String(format: "%@ %.2f", b, (vs[i].flatMap { x in vs[j].map { MeaningModel.dot(x, $0) } }) ?? -9) }
            print("  \(a): " + row.joined(separator: "  "))
        }
    }

    /// `--meaning-test <disc> <outdir> [queries…]`: embeds a disc, prints readings, runs searches, draws contact sheets.
    static func meaningTest(disc: String, out: String, queries: [String]) {
        let outURL = URL(fileURLWithPath: out)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)
        var t = Date()
        let r = DiscScanner.scan(root: URL(fileURLWithPath: disc)) { _, _ in }
        let items = r.items
        print("scanned \(items.count) pictures in \(String(format: "%.1f", Date().timeIntervalSince(t))) s")
        guard let model = MeaningModel.shared else { print("no model"); return }
        let cache = outURL.appendingPathComponent("vectors.bin")
        var vectors = AssetStore.readFeatures(cache)
        let todo = items.filter { vectors[$0.id] == nil }
        if !todo.isEmpty {
            t = Date()
            let lock = NSLock(); let next = Atomic(0)
            var got: [String: [Float]] = [:]
            DispatchQueue.concurrentPerform(iterations: 6) { _ in
                while true {
                    let k = next.increment() - 1
                    guard k < todo.count else { break }
                    autoreleasepool {
                        guard let d = try? todo[k].loadData(), let cg = todo[k].decode(d), let v = model.embed(image: cg) else { return }
                        lock.lock(); got[todo[k].id] = v; lock.unlock()
                    }
                }
            }
            vectors.merge(got) { a, _ in a }
            AssetStore.writeFeatures(vectors, to: cache)
            print("embedded \(got.count) of \(todo.count) pictures in \(String(format: "%.1f", Date().timeIntervalSince(t))) s")
        }
        t = Date()
        WordSpace.shared.prepare()
        print("word space ready: \(WordSpace.shared.isReady) in \(String(format: "%.1f", Date().timeIntervalSince(t))) s (\(MeaningVocabulary.shows.count) shows, \(MeaningVocabulary.ideas.count) ideas)")
        let index = MeaningIndex(vectors: vectors, ids: items.map(\.id))
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var g = SeededRandom(seed: 7)
        let prior = WordSpace.shared.ideaPrior(index.matrix, count: index.count)
        print("\nREADINGS (prior: \(prior != nil))")
        let named = ["BAG_CAT.GIF", "MSWWAIT.ICO", "DOGFACE.GIF", "CHESHIRE.GIF", "SPIDERWE.GIF", "ANML046.GIF"]
        let sample = named.compactMap { n in index.ids.first { byID[$0]?.name == n } } + index.ids.shuffled(using: &g).prefix(14)
        for id in sample {
            guard let it = byID[id], let v = index.vector(id) else { continue }
            let rd = WordSpace.shared.readings(v, ideaPrior: prior)
            let shows = rd.shows.map { String(format: "%@ %.0f%%", $0.0, $0.1 * 100) }.joined(separator: ", ")
            let ideas = rd.ideas.map { String(format: "%@ %.0f%%", $0.0, $0.1 * 100) }.joined(separator: ", ")
            print("  \(it.name) [\(it.description.prefix(50))]\n      shows: \(shows)\n      means: \(ideas)")
        }
        for q in queries {
            t = Date()
            let labels = MeaningQuery.concepts(in: q)
            let zs = labels.compactMap { model.embed(concept: $0) }.map { MeaningIndex.zScores(index.scores($0)) }
            var best = [Float](repeating: -9, count: index.count)
            for z in zs { for i in 0..<index.count { best[i] = max(best[i], z[i]) } }
            let order = best.indices.sorted { best[$0] > best[$1] }
            let ms = Date().timeIntervalSince(t) * 1000
            let above = best.filter { $0 >= 2.0 }.count
            print("\nQUERY \"\(q)\" concepts \(labels) · \(String(format: "%.0f", ms)) ms · z≥2: \(above), z≥2.5: \(best.filter { $0 >= 2.5 }.count)")
            for i in order.prefix(12) { let it = byID[index.ids[i]]!; print(String(format: "   %.2f  %@  %@", best[i], it.name, String(it.description.prefix(60)))) }
            contactSheet(order.prefix(40).map { (byID[index.ids[$0]]!, best[$0]) }, to: outURL.appendingPathComponent("q-\(q.replacingOccurrences(of: " ", with: "_").prefix(30)).png"))
        }
    }

    static func contactSheet(_ list: [(ClipItem, Float)], to url: URL) {
        let cols = 8, cell = 150, rows = (list.count + cols - 1) / cols
        guard rows > 0, let ctx = CGContext(data: nil, width: cols * cell, height: rows * cell, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: cols * cell, height: rows * cell))
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
        for (k, (item, z)) in list.enumerated() {
            let x = (k % cols) * cell, y = (rows - 1 - k / cols) * cell
            if let d = try? item.loadData(), let cg = item.decode(d) {
                let s = min(Double(cell - 24) / Double(cg.width), Double(cell - 24) / Double(cg.height))
                let w = Double(cg.width) * s, h = Double(cg.height) * s
                ctx.interpolationQuality = s > 1 ? .none : .high
                ctx.draw(cg, in: CGRect(x: Double(x) + (Double(cell) - w) / 2, y: Double(y) + 18 + (Double(cell - 20) - h) / 2, width: w, height: h))
            }
            let label = String(format: "%d %.1f %@", k + 1, z, item.baseName) as NSString
            label.draw(at: NSPoint(x: x + 4, y: y + 3), withAttributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.darkGray])
            ctx.setStrokeColor(CGColor(gray: 0.85, alpha: 1)); ctx.stroke(CGRect(x: x, y: y, width: cell, height: cell))
        }
        NSGraphicsContext.restoreGraphicsState()
        if let img = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
        }
    }

    /// `--meaning-lib <disc> <scratch> [queries…]`: drives the real Library (with its data in a scratch folder):
    /// indexing, meaning search, concept chips, word chips, readings and the four directions.
    @MainActor static func meaningLibraryTest(disc: String, base: String, queries: [String]) {
        AssetStore.overrideBase = URL(fileURLWithPath: base, isDirectory: true)
        let keys = ["lastRoot", "lastRemote", "lastFiles"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } } }
        let lib = Library()
        let t0 = Date()
        func spin(_ seconds: Double, until done: () -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        }
        func t() -> String { String(format: "%5.1fs", Date().timeIntervalSince(t0)) }
        func names(_ list: [ClipItem], _ n: Int = 10) -> String { list.prefix(n).map(\.baseName).joined(separator: " ") }
        lib.open(URL(fileURLWithPath: disc))
        spin(30) { !lib.isScanning }
        print("\(t()) opened: \(lib.items.count) pictures, model installed: \(lib.meaningInstalled)")
        spin(600) { !lib.isAnalyzing && lib.meaningReady && !lib.subjectWord.isEmpty }
        print("\(t()) indexed: \(lib.meaningIndex?.count ?? 0) meaning vectors, subject words for \(lib.subjectWord.count)")
        lib.sidebar = .all
        let junk = lib.items.filter { lib.isJunk($0) }
        print("junk left out: \(junk.count) — \(junk.prefix(30).map { "\($0.baseName) \($0.width)×\($0.height)" }.joined(separator: ", "))")
        print("word chips (all): \(lib.wordChips.prefix(12).map { "\($0.0) \($0.1)" }.joined(separator: ", "))")
        for q in queries {
            let ts = Date()
            lib.searchText = q
            spin(15) { lib.meaningQuery?.text == q }
            let ms = Date().timeIntervalSince(ts) * 1000
            print("\n“\(q)” → \(lib.filtered.count) pictures in \(String(format: "%.0f", ms)) ms; concepts: \(lib.meaningQuery?.concepts.map(\.label) ?? [])")
            print("   top: \(names(lib.filtered, 14))")
            if (lib.meaningQuery?.concepts.count ?? 0) > 1 {
                for k in 1..<(lib.meaningQuery?.concepts.count ?? 1) {
                    lib.meaningFocus = k
                    print("   only “\(lib.meaningQuery!.concepts[k].label)”: \(lib.filtered.count) → \(names(lib.filtered, 8))")
                }
                lib.meaningFocus = nil
            }
            print("   chips here: \(lib.wordChips.prefix(8).map { "\($0.0) \($0.1)" }.joined(separator: ", "))")
        }
        lib.searchText = "secret"
        spin(10) { lib.meaningQuery?.text == "secret" }
        print("\nsearching “secret” → \(lib.filtered.count) pictures; directions below ignore it")
        for name in ["BAG_CAT.GIF", "CAT17.GIF", "MSWWAIT.ICO", "ANML046.GIF"] {
            guard let item = lib.items.first(where: { $0.name == name }) else { continue }
            let r = lib.readings(item)
            print("\n\(name): shows \(r?.shows ?? []) · could mean \(r?.ideas ?? [])")
            for mode in Explore.allCases {
                lib.explore(from: item, mode)
                print("   \(mode.title): \(lib.filtered.count) → \(names(lib.filtered, 9))")
                if mode == .oppositeOf { print("      (shows: \(lib.filtered.prefix(6).map { lib.readings($0)?.shows.first ?? "?" }.joined(separator: ", ")))") }
            }
            lib.similarTo = nil
        }
        print("\nback from directions → \(lib.filtered.count) pictures for “\(lib.searchText)”")
        if let item = lib.items.first(where: { $0.name == "BAG_CAT.GIF" }) {
            lib.explore(from: item, .oppositeOf)
            lib.searchText = "dog"
            spin(10) { lib.meaningQuery?.text == "dog" }
            print("typed “dog” while in Opposite Of → left it: \(lib.similarTo == nil), \(lib.filtered.count) pictures: \(names(lib.filtered, 8))")
        }
    }

    /// `--meaning-remote <link> <scratch> <query>`: an online disc where only a few pictures are downloaded.
    @MainActor static func meaningRemoteTest(link: String, base: String, query: String) {
        AssetStore.overrideBase = URL(fileURLWithPath: base, isDirectory: true)
        let lib = Library()
        let t0 = Date()
        func spin(_ seconds: Double, until done: () -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        }
        func t() -> String { String(format: "%5.1fs", Date().timeIntervalSince(t0)) }
        lib.openArchive(link)
        spin(90) { !lib.isScanning }
        spin(240) { lib.remoteNote == nil || lib.remoteNote!.hasPrefix("Showing") }
        lib.sidebar = .all
        print("\(t()) opened “\(lib.discTitle)”: \(lib.items.count) pictures, local \(lib.items.filter(\.isLocal).count), meaning ready: \(lib.meaningReady)")
        let look = Array(lib.filtered.filter { !$0.isLocal }.prefix(24))
        var done = 0
        Task { for i in look { _ = await ThumbnailCache.shared.thumbnail(for: i, trim: true); done += 1 } }
        spin(180) { done == look.count }
        spin(120) { lib.meaningSeen >= look.count && !lib.isAnalyzing }
        print("\(t()) looked at \(look.count): seen by the model \(lib.meaningSeen), index \(lib.meaningIndex?.count ?? 0), ready: \(lib.meaningReady)")
        lib.searchText = query
        spin(15) { lib.meaningQuery?.text == query || !lib.meaningReady }
        let shown = lib.filtered
        let indexed = shown.filter { lib.meaningIndex?.index[$0.id] != nil }
        print("“\(query)” → \(shown.count) shown: \(indexed.count) by meaning, \(shown.count - indexed.count) by name; note shown: \(lib.meaningSeen < lib.items.count * 9 / 10)")
        print("   by meaning: \(indexed.prefix(10).map(\.baseName).joined(separator: " "))")
        print("   by name: \(shown.filter { lib.meaningIndex?.index[$0.id] == nil }.prefix(10).map(\.baseName).joined(separator: " "))")
    }

    /// `--remote-timing <id>`: where time goes when opening an archive.org disc cold.
    static func remoteTiming(_ id: String) {
        URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0)      // honest timings: nothing from earlier runs
        let t0 = Date()
        func t() -> String { String(format: "%6.1fs", Date().timeIntervalSince(t0)) }
        final class Last: @unchecked Sendable { var v = "" }
        let last = Last()
        let disc: RemoteDisc
        do {
            disc = try ArchiveOrg.loadDisc(id, refresh: true) { msg in
                let head = String(msg.prefix(28))
                if head != last.v { print(String(format: "%6.1fs  ", Date().timeIntervalSince(t0)) + msg); last.v = head }
            }
        } catch { print("error:", error.localizedDescription); return }
        print("\(t())  listing done: \(disc.containers.count) images/zips, \(disc.entries.count) entries, \(disc.catalogs.count) catalogs")
        let r = RemoteScanner.scan(disc)
        let sizes = r.items.compactMap { i -> Int? in if case .remote(let f) = i.source { return f.size }; return nil }
        print("\(t())  scan: \(r.items.count) loose pictures, \(r.zipTotal) zips (\(r.zips.count) small enough)")
        let tiny = sizes.filter { $0 < 400 }.count, big = sizes.filter { $0 > 2_000_000 }.count
        print("        sizes: median \(sizes.sorted().dropFirst(sizes.count / 2).first ?? 0) B, tiny <400 B: \(tiny), over 2 MB: \(big), total \(sizes.reduce(0, +) / 1_000_000) MB")
        let exts = Dictionary(grouping: r.items, by: { ($0.name as NSString).pathExtension.uppercased() }).mapValues(\.count).sorted { $0.value > $1.value }.prefix(8)
        print("        formats: \(exts.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
        let first = Array(r.items.shuffled().prefix(40))
        let ts = Date()
        var bytes = 0
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: first.count) { k in
            if case .remote(let f) = first[k].source, let d = try? ArchiveOrg.data(f) { lock.lock(); bytes += d.count; lock.unlock() }
        }
        print("\(t())  40 random pictures fetched in \(String(format: "%.1f", Date().timeIntervalSince(ts))) s, \(bytes / 1024) KB")
        if let z = r.zips.first {
            let tz = Date()
            let items = RemoteScanner.expand(z, disc: disc, lists: RemoteScanner.catalogLists(disc))
            print("\(t())  first zip \(z.path) (\(z.file.size / 1024) KB) → \(items.count) pictures in \(String(format: "%.1f", Date().timeIntervalSince(tz))) s")
        }
    }

    /// `--scroll-test <link> <scratch>`: pages through an online disc like a person would: 24 pictures a screen, a 3 s look, next.
    @MainActor static func scrollTest(link: String, base: String) {
        URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0)
        AssetStore.overrideBase = URL(fileURLWithPath: base, isDirectory: true)
        let noPrefetch = ProcessInfo.processInfo.environment["NO_PREFETCH"] != nil
        let lib = Library()
        func spin(_ seconds: Double, until done: () -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }
        let t0 = Date()
        lib.openArchive(link)
        spin(120) { !lib.isScanning && !lib.items.isEmpty }
        lib.sidebar = .all
        print(String(format: "%.1fs opened: %d pictures (%d shown after junk)", Date().timeIntervalSince(t0), lib.items.count, lib.filtered.count))
        var times: [Double] = []
        for screen in 0..<6 {
            let cells = Array(lib.filtered.dropFirst(screen * 24).prefix(24))
            guard !cells.isEmpty else { break }
            let ts = Date()
            var done = 0
            for (n, c) in cells.enumerated() {
                if !noPrefetch { lib.cellAppeared(screen * 24 + n, of: lib.filtered) }
                Task { _ = await ThumbnailCache.shared.thumbnail(for: c, trim: true); done += 1 }
            }
            spin(120) { done == cells.count }
            let dt = Date().timeIntervalSince(ts)
            times.append(dt)
            print(String(format: "  screen %d: %.1fs until all 24 drawn", screen + 1, dt))
            spin(3) { false }
        }
        print(String(format: "  average %.1fs per screen (%@)", times.reduce(0, +) / Double(max(1, times.count)), noPrefetch ? "no prefetch" : "with prefetch"))
    }

    /// `--prep-test <disc> <outdir> [names…]`: cuts out and enlarges a sample of pictures, saves an
    /// animation's frames, and draws a before/after sheet (original on white, prepped on squares).
    static func prepTest(disc: String, out: String, names: [String]) {
        let outURL = URL(fileURLWithPath: out)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)
        let r = DiscScanner.scan(root: URL(fileURLWithPath: disc)) { _, _ in }
        let stills = r.items.filter { !$0.format.isAnimationFormat && !$0.format.isVector && $0.frames <= 1 }.sorted { $0.id < $1.id }
        var pick: [ClipItem] = names.isEmpty ? [] : r.items.filter { names.contains($0.baseName.uppercased()) }
        if pick.isEmpty { pick = stride(from: 7, to: stills.count, by: max(1, stills.count / 12)).map { stills[$0] } }
        var rows: [(CGImage, CGImage, String)] = []
        for it in pick.prefix(14) {
            guard let d = try? it.loadData(), let cg = it.decode(d) else { print("  \(it.name): can't decode"); continue }
            var t = Date()
            let cut = Prep.cutout(cg)
            let tc = Date().timeIntervalSince(t)
            t = Date()
            let a3 = Prep.process(cg, Prep.Options(cutout: true, size: .a3))
            let ta = Date().timeIntervalSince(t)
            let png = Prep.png(a3, Prep.Options(cutout: true, size: .a3))
            print(String(format: "  %@ %@ %dx%d → cut %dx%d (%.0f ms) → A3 %dx%d (%.0f ms, %.1f MB png)", it.name, it.format.rawValue, cg.width, cg.height,
                         cut.width, cut.height, tc * 1000, a3.width, a3.height, ta * 1000, Double(png?.count ?? 0) / 1e6))
            rows.append((cg, cut, it.name))
        }
        if let anim = r.items.first(where: { $0.format.isAnimationFormat }) ?? r.items.first(where: { $0.frames > 1 }) {
            let t = Date()
            let o = Prep.Options(cutout: true, size: .x2)
            let n = Prep.writeFrames(anim, into: outURL, o)
            let dir = outURL.appendingPathComponent(anim.baseName + " frames")
            let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            let sizes = Set(files.filter { $0.hasSuffix(".png") }.compactMap { f -> String? in
                guard let src = CGImageSourceCreateWithURL(dir.appendingPathComponent(f) as CFURL, nil),
                      let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
                return "\(p[kCGImagePropertyPixelWidth] ?? 0)x\(p[kCGImagePropertyPixelHeight] ?? 0)"
            })
            print(String(format: "  frames: %@ (%d frames) → %d PNGs, sizes %@, original kept: %@, %.1f s", anim.name, anim.frames, n,
                         sizes.sorted().joined(separator: ","), files.contains(anim.name) ? "yes" : "no", Date().timeIntervalSince(t)))
        }
        // Halo check: a smooth black disc on white. Count leftover opaque light pixels at the edge.
        if let c = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 800, space: CGColorSpaceCreateDeviceRGB(),
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
            c.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.3, alpha: 1)); c.fillEllipse(in: CGRect(x: 40, y: 40, width: 120, height: 120))
            if let flat = c.makeImage(), let jpg = { () -> Data? in
                let out = NSMutableData()
                guard let d = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
                CGImageDestinationAddImage(d, flat, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
                return CGImageDestinationFinalize(d) ? out as Data : nil }(),
               let src = CGImageSourceCreateWithData(jpg as CFData, nil), let disc = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                func halo(_ img: CGImage) -> (Int, Int) {
                    guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (0, 0) }
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
                    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
                    var light = 0, partial = 0
                    for i in 0..<(img.width * img.height) {
                        let a = Int(p[i * 4 + 3]); if a > 0 && a < 255 { partial += 1 }
                        if a == 255 && Int(p[i * 4 + 1]) > 120 { light += 1 }   // the disc's green is 26; light = mixed with white
                    }
                    return (light, partial)
                }
                let h = halo(Imaging.knockout(disc))
                print("  halo test (JPEG disc): \(h.0) opaque whitish edge pixels left, \(h.1) soft edge pixels")
                if let png = Imaging.pngData(Prep.enlarged(Imaging.knockout(disc), by: 3)) { try? png.write(to: outURL.appendingPathComponent("halo.png")) }
            }
        }
        // Before/after sheet.
        let cell = 220, W = cell * 2 + 30, H = rows.count * (cell + 26) + 10
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(CGColor(gray: 0.75, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        for (k, row) in rows.enumerated() {
            let y = H - (k + 1) * (cell + 26)
            for (j, img) in [row.0, row.1].enumerated() {
                let box = CGRect(x: 10 + j * (cell + 10), y: y, width: cell, height: cell)
                if j == 0 { ctx.setFillColor(.white); ctx.fill(box) } else {
                    for yy in stride(from: 0, to: cell, by: 10) { for xx in stride(from: 0, to: cell, by: 10) {
                        ctx.setFillColor(CGColor(gray: (xx / 10 + yy / 10) % 2 == 0 ? 1 : 0.55, alpha: 1))
                        ctx.fill(CGRect(x: box.minX + CGFloat(xx), y: box.minY + CGFloat(yy), width: 10, height: 10))
                    } }
                }
                let s = min(CGFloat(cell) / CGFloat(img.width), CGFloat(cell) / CGFloat(img.height))
                let w = CGFloat(img.width) * s, h = CGFloat(img.height) * s
                ctx.interpolationQuality = .none
                ctx.draw(img, in: CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h))
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            (row.2 as NSString).draw(at: CGPoint(x: 12, y: y + cell + 6), withAttributes: [.font: NSFont.systemFont(ofSize: 12)])
            NSGraphicsContext.restoreGraphicsState()
        }
        if let img = ctx.makeImage(), let d = Imaging.pngData(img) { try? d.write(to: outURL.appendingPathComponent("prep-sheet.png")) }
    }

    /// `--ship-test <disc> <outdir>`: a page with pictures and a slogan → layered PSD (both kinds), PNG and SVG.
    static func shipTest(disc: String, out: String, base: String?) {
        let outURL = URL(fileURLWithPath: out)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)
        let r = DiscScanner.scan(root: URL(fileURLWithPath: disc)) { _, _ in }
        let want = ["OWL2", "ELEPHNT1", "SHARKS", "G_HOPPER", "BUNNY3"]
        var comp = Composition()
        comp.name = "Ship test"
        comp.background = .hex("#FF6A1A")
        for (n, name) in want.enumerated() {
            guard let it = r.items.first(where: { $0.baseName.uppercased() == name }), let d = try? it.loadData(),
                  let cg = it.decode(d), let png = Imaging.pngData(cg) else { print("  missing \(name)"); continue }
            let ref = AssetRef(key: "t|" + it.id, name: it.name, itemID: it.id)
            comp.assets[ref.key] = png
            var l = Layer(asset: ref, frame: .zero)
            let img = CompositionImages.shared.image(l, in: comp)!
            let cell = n == 0 ? GridRect(col: 0, row: 0, w: 2, h: 2) : GridRect.cell(n < 3 ? 2 : (n - 3) % 3, n < 3 ? n - 1 : 2)
            l.frame = fitted(CGSize(width: img.width, height: img.height), in: comp.cellRect(cell), inset: n == 0 ? 1.1 : 0.9)
            if n == 1 { l.rotation = 15 }
            if n == 2 { l.flipH = true; l.opacity = 0.7 }
            comp.layers.append(l)
        }
        comp.layers.append(.slogan("TRUE WISDOM", frame: comp.sloganRect("TRUE WISDOM")))
        comp.layers.append(.slogan("sold by the pound", frame: comp.sloganRect("sold by the pound")))
        comp.layers[comp.layers.count - 1].rotation = -8
        var t = Date()
        let psd = Ship.psd(comp)
        print(String(format: "  PSD with slogan: %.1f MB in %.1f s", Double(psd?.count ?? 0) / 1e6, Date().timeIntervalSince(t)))
        try? psd?.write(to: outURL.appendingPathComponent("ship.psd"))
        t = Date()
        let psd2 = Ship.psd(comp, sloganAsPicture: false)
        print(String(format: "  PSD for Pixelmator (no slogan): %.1f MB in %.1f s", Double(psd2?.count ?? 0) / 1e6, Date().timeIntervalSince(t)))
        try? psd2?.write(to: outURL.appendingPathComponent("ship-pxm.psd"))
        try? CompositionRenderer.png(comp, dpi: 60)?.write(to: outURL.appendingPathComponent("page.png"))
        try? CompositionRenderer.svg(comp).write(to: outURL.appendingPathComponent("page.svg"), atomically: true, encoding: .utf8)
        for l in comp.layers where l.isText { print("  slogan “\(l.text!)” \(String(format: "%.1f", CompositionRenderer.fontSize(l))) mm, box \(l.frame), as text: \(Ship.liveSlogans(comp).contains(l))") }
        // Older projects without a slogan still open.
        if let d = try? JSONEncoder().encode(comp), var j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            j["slogan"] = nil
            if let d2 = try? JSONSerialization.data(withJSONObject: j) { print("  old project opens: \(ProjectStore.decode(d2) != nil)") }
        }
        // Read the composite back.
        if let src = CGImageSourceCreateWithURL(outURL.appendingPathComponent("ship.psd") as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            print("  ImageIO reads PSD: \(img.width)×\(img.height)")
        } else { print("  ImageIO can't read the PSD") }
        print("  Pixelmator installed: \(Pixelmator.isInstalled) (\(Pixelmator.appID ?? "-")), font \(CompositionRenderer.sloganFontName())")
        guard let base else { return }
        // The slogan bar and the page, drawn offscreen (scratch app data, so nothing of the user's changes).
        MainActor.assumeIsolated {
            AssetStore.overrideBase = URL(fileURLWithPath: base, isDirectory: true)
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.prohibited)
            let lib = Library(), projects = ProjectStore(), studio = Studio(projects: projects)
            studio.open(comp)
            lib.searchText = "true wisdom"
            let view = VStack(spacing: 0) { SloganField(); PageCanvas() }
                .environmentObject(lib).environmentObject(studio).environmentObject(projects)
                .frame(width: 760, height: 900).background(Color.white)
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(x: 0, y: 0, width: 760, height: 900)
            let win = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            win.setFrameOrigin(NSPoint(x: -30000, y: -30000)); win.contentView = host; win.orderFrontRegardless()
            let end = Date().addingTimeInterval(3)
            while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: outURL.appendingPathComponent("studio.png"))
                print("  wrote studio.png")
            }
        }
    }
}
