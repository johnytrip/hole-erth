import SwiftUI
import AppKit

extension SelfTest {
    /// `--dig-test <pile,pile> <word> <how many> <picture file>`: digs, prints times and draws what was found.
    static func digTest(_ ids: String, _ word: String, _ n: Int, _ out: String) {
        setvbuf(stdout, nil, _IOLBF, 0)
        let piles = ids.split(separator: ",").compactMap { i in (Pile.builtIn + [.clipArtDiscs, .clipArtImages]).first { $0.id == i } ?? (try? Data(contentsOf: URL(fileURLWithPath: String(i)))).flatMap { try? JSONDecoder().decode(Pile.self, from: $0) } }
        let t0 = Date(), lock = NSLock(), done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var all: [Dig.Find] = []
        let d = Dig(piles: piles, words: word.split(separator: ",").map(String.init), wanted: n, onFind: { f in
            lock.lock(); all += f; let c = all.count; lock.unlock()
            print(String(format: "%5.1f s  %d", Date().timeIntervalSince(t0), c))
            if c >= n { done.signal() }
        }, onEnd: { o in print("end, online:", o); done.signal() })
        d.log = { print($0) }
        // `KEEP=folder` saves every judged picture and its meaning, to tune the matching with.
        if let keep = ProcessInfo.processInfo.environment["KEEP"] {
            let dir = URL(fileURLWithPath: keep), kl = NSLock()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            nonisolated(unsafe) var n = 0
            d.seenPicture = { img, v, what in
                kl.lock(); n += 1; let i = n; kl.unlock()
                let s = min(1, 220 / Double(max(img.width, img.height))), w = max(1, Int(Double(img.width) * s)), h = max(1, Int(Double(img.height) * s))
                guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                c.interpolationQuality = .high; c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                if let o = c.makeImage(), let p = Imaging.pngData(o) { try? p.write(to: dir.appendingPathComponent("\(i).png")) }
                try? JSONSerialization.data(withJSONObject: ["what": what, "v": v.map(Double.init)]).write(to: dir.appendingPathComponent("\(i).json"))
            }
        }
        d.start()
        _ = done.wait(timeout: .now() + 45)
        d.stop()
        lock.lock(); let got = all; lock.unlock()
        let cw = 260, ch = 200, cols = 6, rows = max(1, (got.count + cols - 1) / cols)
        let ctx = CGContext(data: nil, width: cw * cols, height: ch * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        for (i, f) in got.enumerated() {
            let plain: CGImage? = f.item.page == nil ? (try? f.item.loadData()).flatMap(f.item.decode) : nil
            guard let g: CGImage = f.item.page?.small() ?? plain else { continue }
            let s = min(Double(cw - 12) / Double(g.width), Double(ch - 12) / Double(g.height)), w = Double(g.width) * s, h = Double(g.height) * s
            ctx.draw(g, in: CGRect(x: Double(i % cols * cw) + (Double(cw) - w) / 2, y: Double((rows - 1 - i / cols) * ch) + (Double(ch) - h) / 2, width: w, height: h))
        }
        if let c = ctx.makeImage(), let p = Imaging.pngData(c) { try? p.write(to: URL(fileURLWithPath: out)) }
        for f in got { print(f.item.name, f.item.byteSize.map { "\($0 / 1000) KB" } ?? "-", "|", f.item.container, "|", f.pile, String(format: "%.3f", f.score)) }
    }
}

extension SelfTest {
    /// `--render-piles <disc or -> <scratch> <folder>`: FIND with the piles, live from archive.org, as PNGs. `WORD` sets the search.
    @MainActor static func renderPiles(disc: String, base: String, out: String) {
        setvbuf(stdout, nil, _IOLBF, 0)
        AssetStore.overrideBase = URL(fileURLWithPath: base, isDirectory: true)
        let keys = ["lastRoot", "lastRemote", "lastFiles", "currentComposition", "thumbnailSize"], saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } } }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let env = ProcessInfo.processInfo.environment, word = env["WORD"] ?? "rabbit"
        let size = NSSize(width: Double(env["W"] ?? "") ?? 1440, height: Double(env["H"] ?? "") ?? 900)
        let lib = Library(), projects = ProjectStore(), studio = Studio(projects: projects), desk = Desk(remembers: false), digger = Digger.shared
        digger.remembers = false
        digger.only(env["PILES"].map { Set($0.split(separator: ",").map(String.init)) } ?? (disc == "-" ? ["zines", "magazines"] : ["zines", "magazines", "clipart"]))
        func spin(_ seconds: Double, until done: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        win.titlebarAppearsTransparent = true
        win.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        func show<V: View>(_ view: V, _ s: NSSize) {
            let host = NSHostingView(rootView: view.environmentObject(lib).environmentObject(studio).environmentObject(projects).environmentObject(desk))
            win.setContentSize(s); win.contentView = host; win.orderFrontRegardless()
        }
        func shot(_ name: String) {
            guard let host = win.contentView, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
            print("drew", name)
        }
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        if disc != "-" { lib.open(URL(fileURLWithPath: disc)); spin(60) { !lib.isScanning && !lib.isAnalyzing && (!lib.meaningInstalled || lib.meaningReady) } }
        desk.place = .find
        lib.searchText = word
        show(ShellView(), size)
        let t0 = Date()
        spin(4); shot("piles-start")
        spin(45) { digger.finds.count >= 10 }
        print(String(format: "%d finds after %.1f s, goal %d", digger.finds.count, Date().timeIntervalSince(t0), digger.goal))
        spin(4); shot("piles")
        if disc != "-" { let z = lib.filtered.map { lib.meaningScores[$0.id] ?? 0 }; print("scores:", z.count, "over 2, 2.5, 3, 3.5:", [2, 2.5, 3, 3.5].map { t in z.filter { $0 >= t }.count }, zip(lib.filtered, z).prefix(40).map { "\($0.baseName) \(String(format: "%.1f", $1))" }) }
        if env["PILES"] != nil { return }
        guard let f = digger.finds.first(where: { $0.item.page?.cut != nil }) ?? digger.finds.first, let p = f.item.page else { print("no scanned finds"); return }
        lib.selection = f.item.id; spin(8); shot("piles-look")
        let whole = digger.add(p.with(cut: nil)); lib.selection = whole.id; spin(4); shot("piles-page")
        show(LargeViewer(item: f.item, issue: true), NSSize(width: 960, height: 740)); spin(9); shot("issue")
        show(LargeViewer(item: whole), NSSize(width: 960, height: 740)); spin(4); shot("big")
        show(HStack(spacing: 20) { ForEach([5, 15, 26, 40], id: \.self) { n in Image(decorative: Digging.frame(n)!, scale: 1) }; Digging(); Digging(scale: 0.5) }.padding(20).background(Color.white), NSSize(width: 700, height: 112)); spin(0.5); shot("digging")
        let full = (try? whole.loadData()).flatMap(PageRef.decode)
        print("whole page:", full.map { "\($0.width)×\($0.height)" } ?? "failed", "|", whole.container, "|", p.link)
        let c0 = Date(), found = p.preview().map { PictureFinder.find($0) }
        print(String(format: "pictures on the page: %d, found in %.2f s", found?.cuts.count ?? -1, Date().timeIntervalSince(c0)))
        show(CutSheet(page: p.with(cut: nil), image: p.preview()) { _ in }, NSSize(width: 980, height: 700)); spin(5); shot("piles-cut")
        show(PileSheet(pile: Pile(name: "LUCHA", collections: [], subjects: ["wrestling", "lucha libre"], leaveOut: ["olympic"])), NSSize(width: 860, height: 640)); spin(5); shot("piles-own")
        // Kept and put on the page, like any other picture.
        lib.toggleKeep(f.item); spin(8) { lib.isKept(f.item) }
        print("kept:", lib.isKept(f.item), KeptStore.shared.entries.first.map { "\($0.file) | \($0.discTitle) | \($0.link ?? "-")" } ?? "")
        StudioActions.add(f.item, lib: lib, studio: studio); StudioActions.add(whole, lib: lib, studio: studio)
        spin(10) { studio.comp.layers.count >= 2 }
        print("on the page:", studio.comp.layers.map { "\($0.asset.name), cut out: \($0.knockout)" })
        desk.place = .page; show(ShellView(), size); spin(2); shot("piles-onpage")
    }
}

extension SelfTest {
    /// `--explore-test <scratch> <folder>`: LOOKS LIKE, OPPOSITE OF, LOOK INSIDE and the ways back, from a picture dug up on archive.org. Off screen, goes online. `WORD` and `PILES` as above.
    @MainActor static func exploreTest(base: String, out: String) {
        setvbuf(stdout, nil, _IOLBF, 0)
        AssetStore.overrideBase = URL(fileURLWithPath: base, isDirectory: true)
        let keys = ["lastRoot", "lastRemote", "lastFiles", "currentComposition", "thumbnailSize"], saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        for k in keys.prefix(3) { UserDefaults.standard.removeObject(forKey: k) }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let env = ProcessInfo.processInfo.environment, word = env["WORD"] ?? "owl", size = NSSize(width: Double(env["W"] ?? "") ?? 1440, height: Double(env["H"] ?? "") ?? 900)
        let lib = Library(), projects = ProjectStore(), studio = Studio(projects: projects), desk = Desk(remembers: false), dg = Digger.shared
        dg.remembers = false; dg.only(Set((env["PILES"] ?? "clipart").split(separator: ",").map(String.init)))
        var bad = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ok    " : "  FAIL  ", what); if !ok { bad += 1 } }
        func spin(_ s: Double, until done: () -> Bool = { false }) { let end = Date().addingTimeInterval(s); while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        win.titlebarAppearsTransparent = true; win.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        let host = NSHostingView(rootView: ShellView().environmentObject(lib).environmentObject(studio).environmentObject(projects).environmentObject(desk))
        desk.place = .find; lib.searchText = word
        win.setContentSize(size); win.contentView = host; win.orderFrontRegardless()
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        func shot(_ name: String) {
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
        }
        spin(25) { dg.finds.count >= 8 }
        // The most ordinary one: closest to all the others.
        let list = dg.finds, some = list.filter { desk.home(of: $0.item, lib) != nil }
        func fit(_ x: Dig.Find) -> Float { list.reduce(0) { $0 + ($1.look.flatMap { a in x.look.map { MeaningModel.dot(a, $0) } } ?? 0) } }
        guard let f = (some.isEmpty ? list : some).map({ ($0, fit($0)) }).max(by: { $0.1 < $1.1 })?.0 else { print("  FAIL   nothing found for", word); exit(1) }
        let before = dg.finds.map(\.item.id)
        lib.selection = f.item.id; spin(2); shot("1-find")
        check(lib.itemsByID[f.item.id] == nil && Explore.allCases.allSatisfy { lib.canExplore(f.item, $0) }, "\(f.item.name) is on no open disc, and both buttons work")
        lib.explore(from: f.item, .looksLike); spin(8) { lib.exploreWords != nil }; spin(22) { dg.finds.count >= 6 }; spin(1)
        check(!(lib.exploreWords ?? []).isEmpty && lib.filtered.count + dg.finds.count > 3, "LOOKS LIKE: \(lib.exploreWords ?? []), \(lib.filtered.count) known and \(dg.finds.count) dug up"); shot("2-like")
        lib.explore(from: f.item, .oppositeOf); spin(8) { lib.exploreWords != nil }; spin(22) { dg.finds.count >= 6 }; spin(1)
        check(!(lib.exploreWords ?? []).isEmpty && lib.filtered.count + dg.finds.count > 0, "OPPOSITE OF: \(lib.exploreWords ?? []), \(lib.filtered.count) known and \(dg.finds.count) dug up"); shot("3-opposite")
        lib.similarTo = nil; spin(0.5)
        check(Array(dg.finds.map(\.item.id).prefix(before.count)) == before && lib.searchText == word, "BACK: the search is there as it was, \(dg.finds.count) pictures")
        if let h = desk.home(of: f.item, lib) {
            desk.lookInside(f.item, lib: lib); spin(20) { !lib.isScanning && !lib.items.isEmpty }; spin(3)
            check(desk.inside && lib.selectedItem != nil && lib.items.count > 1 && desk.link != nil, "LOOK INSIDE \(h): \(lib.items.count) pictures, \(lib.selectedItem?.name ?? "none") picked, \(desk.link ?? "no link")"); shot("4-inside")
            desk.goBack(lib); spin(1)
            check(!desk.inside && lib.opened == nil && lib.searchText == word && Array(dg.finds.map(\.item.id).prefix(before.count)) == before, "GO BACK: the search again, with \(dg.finds.count) pictures"); shot("5-back")
        } else { check(f.item.page != nil, "no LOOK INSIDE for \(f.item.id)") }
        dg.stop()
        for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } }
        print(bad == 0 ? "all fine" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }
}
