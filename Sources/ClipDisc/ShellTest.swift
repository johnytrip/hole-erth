import SwiftUI
import AppKit

extension SelfTest {
    /// `--shell-test <scratch>`: words travelling from a sheet to Kept, FIND and the page, and staying on disk.
    @MainActor static func shellTest(base: String) {
        AssetStore.overrideBase = URL(fileURLWithPath: base, isDirectory: true)
        _ = NSApplication.shared
        var bad = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ok    " : "  FAIL  ", what); if !ok { bad += 1 } }
        let s = SheetStore(), kept = KeptStore.shared
        let desk = Desk(remembers: false), lib = Library(), studio = Studio(projects: ProjectStore())

        s.open(.nouns)
        let n = s.current(.nouns)!.id
        check(s.current(.nouns)!.isBlank, "a new sheet is blank")
        s.write("Rabbit", at: 6, on: n); s.write("  ", at: 0, on: n)
        s.circle(0, on: n); check(s.current(.nouns)!.circled.isEmpty, "an empty line can't be circled")
        s.circle(6, on: n); check(kept.words.map(\.text) == ["Rabbit"], "a circled word is kept")
        s.write("Rabbits ", at: 6, on: n); check(kept.words.map(\.text) == ["Rabbits"], "correcting it corrects Kept")
        kept.keep(word: "rabbits", from: "FIND"); check(kept.words.count == 1, "the same word is kept once")
        s.write("", at: 6, on: n); check(kept.words.isEmpty && s.current(.nouns)!.circled.isEmpty, "rubbing it out removes it")
        s.write("Rabbit", at: 6, on: n); s.circle(6, on: n)
        s.uncircle("rabbit"); check(s.current(.nouns)!.circled.isEmpty && s.current(.nouns)!.word(6) == "Rabbit", "taken out of Kept, a word loses its circle but stays on the sheet")
        s.circle(6, on: n)

        s.newSheet(.nouns); check(s.all(.nouns).count == 2 && s.current(.nouns)!.isBlank, "a new sheet goes on top")
        s.newSheet(.nouns); check(s.all(.nouns).count == 2, "no second blank sheet")
        s.turn(.nouns, by: -1); check(s.current(.nouns)!.id == n, "the older sheet is still there")

        s.open(.cutup)
        let c = s.current(.cutup)!.id
        for (i, w) in ["night", "shift", "rabbit", "teeth", "for hire"].enumerated() { s.write(w, at: i * 3, on: c) }
        s.cut(c)
        check(s.current(.cutup)!.order!.sorted() == [0, 3, 6, 9, 12] && s.current(.cutup)!.order != [0, 3, 6, 9, 12], "cutting shuffles only the filled strips")
        s.tape(6, on: c); s.tape(9, on: c); s.tape(12, on: c); s.cross(9, on: c)
        check(s.current(.cutup)!.tapedLine == "rabbit for hire", "crossing out a strip takes it off the line")
        desk.slogan(s.current(.cutup)!.tapedLine, studio: studio)
        check(desk.place == .page && studio.comp.slogans == ["rabbit for hire"], "the line goes on the page")

        s.open(.collision)
        let x = s.current(.collision)!.id
        s.update(x) { $0.lines.append([0.1, 0.5, 0.2, 0.6]) }
        check(!s.current(.collision)!.isBlank, "a drawing counts as writing")
        desk.find(["rabbit ", "", "telephone"], lib: lib)
        check(desk.place == .find && lib.searchText == "rabbit, telephone", "two words are searched together")
        check(MeaningQuery.concepts(in: lib.searchText) == ["rabbit", "telephone"], "as two separate things")

        let t = Date()
        check(Desk.clock(until: t.addingTimeInterval(252), now: t) == "4:12 left", "clock")
        check(Desk.clock(until: t, now: t) == "Time’s up", "time's up")

        // Slogans: as many as you like, each a layer
        studio.open(Composition())
        for t in ["ONE", " TWO  WORDS ", "", "THREE"] { studio.addSlogan(t) }
        check(studio.comp.slogans == ["ONE", "TWO WORDS", "THREE"], "every slogan stays, blanks don't: \(studio.comp.slogans)")
        let boxes = studio.comp.layers.map(\.frame)
        check((0..<3).allSatisfy { a in (0..<3).allSatisfy { a == $0 || !boxes[a].insetBy(dx: 0, dy: 0.5).intersects(boxes[$0]) } }, "none lies on another")
        studio.addSlogan("HERE", at: CGPoint(x: 100, y: 60)); check(abs(studio.comp.layers[3].frame.midX - 100) < 0.01 && abs(studio.comp.layers[3].frame.midY - 60) < 0.01, "a dropped one lands where you let go")
        let l0 = studio.comp.layers[0]
        studio.rewrite(l0.id, "ONE MORE TIME, WITH FEELING, PLEASE"); studio.endLive("Change Slogan")
        check(studio.comp.layers[0].frame.width <= max(l0.frame.width, studio.comp.size.width) && abs(studio.comp.layers[0].frame.midX - l0.frame.midX) < 0.01, "longer words stay on the page")
        studio.rewrite(l0.id, "  "); check(studio.comp.slogans[0].hasPrefix("ONE MORE"), "words can't be emptied by accident")
        studio.selection = [studio.comp.layers[1].id]; studio.editSelected("Turn") { $0.rotation = 20 }
        check(Ship.liveSlogans(studio.comp).map(\.text) == ["THREE", "HERE"], "a turned slogan, and the one it covers, are sent as pictures, the others as text")
        if let d = try? JSONEncoder().encode(Composition()), var j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            j["slogan"] = "OLD ONE"
            let o = (try? JSONSerialization.data(withJSONObject: j)).flatMap(ProjectStore.decode)
            check(o?.slogans == ["OLD ONE"] && (o?.layers[0].frame.maxY ?? 0) > 280, "an older page keeps its slogan at the bottom")
            let twice = o.flatMap { try? JSONEncoder().encode($0) }.flatMap(ProjectStore.decode); check(twice?.slogans.count == 1, "and only once")
        }

        // Piles
        let d = Digger.shared
        d.remembers = false; d.only(["zines"])
        var mine = Pile(name: "LUCHA", subjects: ["wrestling"], leaveOut: ["olympic"])
        check(!mine.query.contains("-(\"") && mine.query.contains("AND NOT \"olympic\""), "one word to leave out is written so archive.org understands it")
        check(Pile(name: "X").isEmpty && !mine.isEmpty, "a pile needs somewhere to dig")
        d.save(mine)
        check(d.own == [mine] && d.ticked == ["zines", mine.id], "a saved pile is there and ticked")
        mine.name = "MASKS"; d.save(mine); check(d.own.map(\.name) == ["MASKS"], "changing it changes it, no copy")
        let handed = AssetStore.baseDirectory.appendingPathComponent("handed.pile")
        try? Digger.encoded(mine)?.write(to: handed)
        check(d.take(handed)?.id == mine.id && d.own.count == 1, "opening a pile you have doesn't double it")
        d.throwOut(mine); check(d.own.isEmpty && d.ticked == ["zines"], "a thrown-out pile is gone")
        let got = d.take(handed); check(got?.name == "MASKS" && got?.id != mine.id && d.own.count == 1, "someone else's pile file opens as your own")
        try? Data("{}".utf8).write(to: handed); check(d.take(handed) == nil, "a broken pile file is refused")
        check(Digger.words(in: " Rabbit, telephone ,,") == ["rabbit", "telephone"], "words with a comma are dug for one by one")
        d.stop()
        // A picture has to stand out for the word, not just score.
        let m = Dig.Match(want: [1, 0, 0, 0], others: [[0, 1, 0, 0], [0, 0.9, 0.1, 0], [0, 0, 1, 0], [0, 0.1, 0.9, 0]])
        check(m.shows([0.9, 0.1, 0.1, 0]) && !m.shows([0.3, 0.9, 0.2, 0]) && !m.shows([0.1, 0, 0, 0.9]), "a picture must look more like the word than like other things")
        // Fonts
        let book = FontBook.shared
        book.load(); let until = Date().addingTimeInterval(15)
        while book.families.isEmpty && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        func ps(_ family: String) -> String { book.families.first { $0.name == family }?.main.ps ?? "-" }
        check(book.families.first { $0.name == "Georgia" }?.kind == .serif && book.families.first { $0.name == "Verdana" }?.kind == .sans && book.families.first { $0.name == "Chalkduster" }?.kind == .display && book.families.first { $0.name == "Academy Engraved LET" }?.kind == .ornamental, "fonts are sorted")
        check(!book.families.contains { ["Wingdings", "Webdings", "Zapf Dingbats", "Apple Color Emoji"].contains($0.name) }, "symbols are not fonts for slogans")
        let en = Set(book.able("Rabbit").map(\.name)), sk = Set(book.able("Šťastný králik ľúbi žížaly").map(\.name))
        check(sk.isSubset(of: en) && sk.count < en.count && sk.contains("Georgia"), "only fonts with all the letters are offered: \(en.count), in Slovak \(sk.count)")
        check(!en.contains("Kannada MN") && book.able("ಮೊಲ").contains { $0.name == "Kannada MN" }, "fonts for other alphabets show up for those")
        studio.open(Composition()); studio.addSlogan("RABBIT"); studio.addSlogan("BITE")
        let r0 = studio.comp.layers[0], b0 = studio.comp.layers[1]
        for f in ["Georgia", "Zapfino", "Impact", "Verdana"] { studio.setFont(ps(f), of: r0.id) }
        let r1 = studio.comp.layers[0]
        check(r1.font == ps("Verdana") && studio.comp.layers[1] == b0, "each slogan has its own font")
        check(abs(r1.frame.width - r0.frame.width) < 0.5 && abs(r1.frame.midX - r0.frame.midX) < 0.01 && abs(r1.frame.midY - r0.frame.midY) < 0.01, "it stays in place and as wide")
        studio.setFont(ps("Georgia"), of: r0.id); let g1 = studio.comp.layers[0].frame
        studio.setFont(ps("Zapfino"), of: r0.id); studio.setFont(ps("Georgia"), of: r0.id)
        check(studio.comp.layers[0].frame == g1, "walking through fonts and back changes nothing")
        studio.rewrite(r0.id, "RABBITS"); check(studio.comp.layers[0].font == ps("Georgia"), "new words keep the font"); studio.endLive("x")
        check(CompositionRenderer.svg(studio.comp).contains(ps("Georgia")), "SVG names the font")
        check((try? JSONEncoder().encode(studio.comp)).flatMap(ProjectStore.decode)?.layers[0].font == ps("Georgia"), "the font is saved with the page")
        var gone = studio.comp.layers[0]; gone.font = "NoSuchFont-Bold"; check(CompositionRenderer.fontSize(gone) > 0 && CompositionRenderer.sloganFontName("NoSuchFont-Bold") == CompositionRenderer.sloganFontName(), "a font that isn't on this Mac falls back")
        // What is drawn stays in its box, for every font, or nearly.
        var out: [String] = []
        for f in book.able("Hbdfgjpqy") {
            let e = CompositionRenderer.extent("Hbdfgjpqy", f.main.ps), r = CTLineGetBoundsWithOptions(CompositionRenderer.line("Hbdfgjpqy", size: 100, f.main.ps), .useGlyphPathBounds)
            if r.maxY > e.up * 100 + 8 || -r.minY > e.down * 100 + 8 { out.append(f.name) }
        }
        check(out.isEmpty, "every font fits its box: \(out)")
        book.keep(ps("Georgia")); check(book.rows(.yours, for: "RABBIT", current: nil).map(\.face.ps) == [ps("Georgia")] && FontBook().kept == [ps("Georgia")], "a kept font is on YOURS, also tomorrow")
        book.keep(ps("Georgia")); check(book.kept.isEmpty, "and off again")

        // UPRIGHT and SIDEWAYS don't damage the composition.
        func on(_ fs: [CGRect]) -> Composition { var c = Composition(); c.layers = fs.map { Layer.slogan("X", frame: $0) }; return c }
        func near(_ a: Composition, _ b: [CGRect], _ e: Double = 0.01) -> Bool { zip(a.layers, b).allSatisfy { abs($0.frame.minX - $1.minX) < e && abs($0.frame.minY - $1.minY) < e && abs($0.frame.width - $1.width) < e && abs($0.frame.height - $1.height) < e } }
        let full = [CGRect(x: -20, y: 12, width: 190, height: 160), CGRect(x: 40, y: 150, width: 120, height: 60), CGRect(x: 12, y: 245, width: 186, height: 40)]
        var tc = on(full)
        for _ in 0..<10 { tc.change(paper: "A4", landscape: true); tc.change(paper: "A4", landscape: false) }
        check(near(tc, full), "turning the page ten times changes nothing")
        tc.change(paper: "A4", landscape: true)
        let f0 = tc.layers[0].frame, f1 = tc.layers[1].frame, f2 = tc.layers[2].frame, tk = f0.width / 190
        check(abs(f1.width / 120 - tk) < 0.001 && abs((f1.minX - f0.minX) / 60 - tk) < 0.001 && abs((f2.minY - f1.minY) / 95 - tk) < 0.001 && f2.maxY <= 210.01, "sideways, the arrangement stays together and on the page")
        tc.layers[1].frame.origin.x += 3
        for _ in 0..<10 { tc.change(paper: "A4", landscape: false); tc.change(paper: "A4", landscape: true) }
        check(abs(tc.layers[1].frame.width - f1.width) < 0.01, "nor does it shrink after you moved something: \(tc.layers[1].frame.width) of \(f1.width)")
        let small = [CGRect(x: 60, y: 220, width: 80, height: 60)]
        tc = on(small); tc.change(paper: "A4", landscape: true)
        check(abs(tc.layers[0].frame.width - 80) < 0.01 && tc.layers[0].frame.maxY <= 210, "what fits keeps its size")
        tc = on(small); for p in ["A3", "A5", "A2", "A4"] { tc.change(paper: p, landscape: false) }
        check(abs(tc.layers[0].frame.width - 80) < 1, "through other papers and back: \(tc.layers[0].frame.width)")
        let turnedBack = (try? JSONEncoder().encode(tc)).flatMap(ProjectStore.decode)
        check(turnedBack?.layers.count == 1, "a turned page saves and opens")

        // The round handle is always in sight.
        let view = CGRect(x: -12, y: -12, width: 324, height: 424)
        func spot(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double = 0) -> CGPoint { SelectionHandles.spot(w, h, rotation: r, center: CGPoint(x: x, y: y), visible: view, sheet: CGSize(width: 300, height: 400)) }
        check(spot(150, 200, 100, 60) == CGPoint(x: 0, y: -52) && spot(150, 20, 100, 40) == CGPoint(x: 0, y: 42) && spot(100, 200, 100, 400) == CGPoint(x: 72, y: 0), "the round handle goes above, else below, else beside")
        check(SelectionHandles.spot(100, 40, rotation: 0, center: CGPoint(x: 150, y: 24), visible: CGRect(x: -200, y: -100, width: 800, height: 700), sheet: CGSize(width: 300, height: 400)) == CGPoint(x: 0, y: 42), "at the top edge it goes below, also when there is room above the sheet")
        check(stride(from: -180.0, to: 180, by: 15).allSatisfy { r in [(150.0, 20.0, 100.0, 40.0), (150, 200, 300, 400), (150, 200, 900, 900), (290, 5, 60, 30), (0, 400, 200, 200)].allSatisfy { b in
            let p = spot(b.0, b.1, b.2, b.3, r), a = r * .pi / 180
            return view.contains(CGPoint(x: b.0 + p.x * cos(a) - p.y * sin(a), y: b.1 + p.x * sin(a) + p.y * cos(a))) } }, "the round handle is never out of sight")

        // The wall: small files first, and what you look at doesn't move when more comes in.
        func pic(_ n: Int) -> ClipItem { ClipItem(id: "\(n)", area: "", source: .remote(RemoteFile(url: URL(string: "https://x.org/\(n)")!, size: n, date: nil)), name: "\(n)", container: "", description: "", format: .gif, width: 0, height: 0, colors: nil, frames: 1, subject: nil) }
        let wo = WallOrder()
        check(wo.arrange("a", [10, 20, 30, 40].map(pic)).map(\.id) == ["10", "20", "30", "40"], "small ones first")
        wo.visible = ["10", "20"]
        check(wo.arrange("a", [5, 10, 20, 25, 30, 40].map(pic)).map(\.id) == ["10", "20", "5", "25", "30", "40"], "new ones go below what you see")
        wo.visible = ["5"]
        check(wo.arrange("a", [1, 5, 10, 20, 25, 30].map(pic)).map(\.id) == ["10", "20", "5", "1", "25", "30"], "also after scrolling")
        check(wo.arrange("b", [1, 5].map(pic)).map(\.id) == ["1", "5"], "another word starts over")
        check(wo.size(PageRef(issue: "z", doc: "z", leaf: 0, title: "Z", year: nil).item) > wo.size(pic(90_000_000)), "scanned pages come last")
        let owl = Dig.Named("owls")
        check(["OWL2.PCX", "OWLS.GIF", "S_OWL_2.PCX"].allSatisfy(owl.exactly) && !owl.exactly("BOWL.PCX") && !owl.exactly("BARNOWL.GIF"), "OWL2 is an owl by name, BOWL isn't")
        check(owl.maybe("BARNOWL.GIF", loose: true) && !owl.maybe("BOWL.PCX", loose: false) && Dig.Named("telephone").exactly("TELEPHON.PCX") && Dig.Named("elephant").maybe("ELEPHNT1.GIF", loose: false), "short old file names are understood")
        let page = PageRef(issue: "some-zine", doc: "some zine", leaf: 4, title: "Some Zine", year: nil, cut: nil)
        let whole = d.add(page), piece = d.add(page.with(cut: .init(x: 0.1, y: 0.1, w: 0.4, h: 0.3)))
        check(whole.id != piece.id && whole.isWholePage && !piece.isWholePage && d.item(piece.id)?.page == piece.page, "a page and a piece of it are two pictures")
        check(lib.keptKey(piece) == "archive.org" && piece.link?.host == "archive.org", "a scan is kept with its own source, not the disc's")
        check(!Prep.Options.current(for: whole).cutout, "a whole page keeps its paper")
        check(page.turned(by: -9).leaf == 0 && page.turned(by: 1).leaf == 5, "pages turn, but not past the first")

        check(PageRef(id: piece.id)?.id == piece.id && PageRef(id: whole.id)?.leaf == 4 && PageRef(id: "kept::x") == nil, "a kept scan's name leads back to its page")

        // Go back
        let back = Desk(remembers: false)
        func step(_ change: () -> Void) { let a = back.spot(lib); change(); let b = back.spot(lib); if a != b { back.moved(from: a, to: b) } }
        lib.searchText = ""; lib.selection = nil
        step { back.sheet = .nouns }; step { back.place = .find }
        for w in ["c", "ca", "cat"] { step { lib.searchText = w } }
        step { lib.selection = "one" }; step { lib.selection = "two" }
        step { back.place = .page }
        check(back.trail.count == 4, "typing a word is one step, walking the wall none: \(back.trail.count)")
        step { back.goBack(lib) }; check(back.place == .find && lib.searchText == "cat" && lib.selection == "two", "GO BACK returns to the search and the picture")
        step { back.goBack(lib) }; check(back.place == .find && lib.searchText == "", "then to before the search")
        step { back.goBack(lib) }; check(back.place == .think && back.sheet == .nouns, "then to the sheet")
        step { back.goBack(lib) }; check(back.sheet == nil && back.trail.isEmpty, "then to the start")

        let places = ["lastRoot", "lastRemote", "lastFiles"], before = places.map { UserDefaults.standard.object(forKey: $0) }
        findTest(check)
        for (k, v) in zip(places, before) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } }

        s.saveNow()
        let again = SheetStore(), keptAgain = KeptStore()
        check(again.pages.count == 3 && again.all(.nouns).count == 1, "filled sheets are on disk, blank ones aren't")
        check(again.all(.collision).first?.lines == [[0.1, 0.5, 0.2, 0.6]], "drawings too")
        check(keptAgain.words.map(\.text) == ["Rabbit"], "kept words too")
        print(bad == 0 ? "all fine" : "\(bad) FAILED")
        exit(bad == 0 ? 0 : 1)
    }

    /// `--render-shell <disc> <scratch> <folder>`: every screen as a PNG, offscreen, with made-up words.
    @MainActor static func renderShell(disc: String, base: String, out: String) {
        AssetStore.overrideBase = URL(fileURLWithPath: base, isDirectory: true)
        let keys = ["lastRoot", "lastRemote", "lastFiles", "currentComposition", "thumbnailSize"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } } }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let env = ProcessInfo.processInfo.environment
        let size = NSSize(width: Double(env["W"] ?? "") ?? 1440, height: Double(env["H"] ?? "") ?? 900)
        let only = env["ONLY"]?.split(separator: ",").map(String.init)
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let lib = Library(), projects = ProjectStore(), studio = Studio(projects: projects), desk = Desk(remembers: false)
        func spin(_ seconds: Double, until done: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        win.titlebarAppearsTransparent = true
        win.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        func shot<V: View>(_ name: String, _ view: V, size s: NSSize? = nil, wait: Double = 1) {
            if let only, !only.contains(name) { return }
            let host = NSHostingView(rootView: view.environmentObject(lib).environmentObject(studio).environmentObject(projects).environmentObject(desk))
            host.frame = NSRect(origin: .zero, size: s ?? size)
            win.setContentSize(s ?? size)
            win.contentView = host
            win.orderFrontRegardless()
            spin(wait)
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
            print("drew", name)
        }
        Digger.shared.clipArtOnline = false; Digger.shared.remembers = false; Digger.shared.only(["clipart"])      // the piles have their own test
        desk.place = .find
        shot("empty", ShellView())
        lib.open(URL(fileURLWithPath: disc))
        spin(600) { !lib.isScanning && !lib.isAnalyzing && (!lib.meaningInstalled || lib.meaningReady && !lib.subjectWord.isEmpty) }
        func pick(_ n: String) -> ClipItem? { lib.items.first { $0.name == n } }
        let kept = KeptStore.shared
        for n in ["HARE.GIF", "SHARK08.GIF", "BUNNY1.GIF"] { if let i = pick(n), !lib.isKept(i) { lib.toggleKeep(i); spin(5) { lib.isKept(i) } } }
        kept.keep(word: "NIGHT SHIFT", from: "CUT-UP"); kept.keep(word: "Rabbit", from: "NOUNS")
        spin(3) { kept.items.count >= 3 }

        desk.place = .think
        shot("think", ShellView())
        let s = SheetStore.shared
        if s.all(.nouns).isEmpty {
            s.open(.nouns); let n = s.current(.nouns)!.id
            for (i, w) in ["Ladder", "Milk", "Tooth", "Radio", "Fog", "Key", "Rabbit", "Lift", "Soap", "Moth"].enumerated() { s.write(w, at: i, on: n) }
            for (i, w) in ["Dad on the roof", "always sour at school", "still have it in a box", "", "first drive alone", "", "the one that bit me"].enumerated() { s.update(n) { $0.notes[i] = w } }
            s.circle(6, on: n)
            s.open(.collision); let x = s.current(.collision)!.id
            s.write("Rabbit", at: 0, on: x); s.write("Telephone", at: 1, on: x); s.write("ears as handset", at: 2, on: x)
            s.update(x) { $0.lines = [stride(from: 0.0, to: 6.4, by: 0.2).flatMap { [0.5 + 0.05 * cos($0), 0.72 + 0.11 * sin($0)] }, [0.47, 0.62, 0.45, 0.45, 0.48, 0.61], [0.53, 0.62, 0.56, 0.45, 0.52, 0.61]] }
            s.open(.cutup); let c = s.current(.cutup)!.id
            for (i, w) in ["night shift", "never bite", "the hand", "lucky", "please hold", "rabbit season", "for hire", "no returns", "my dentist said", "bite"].enumerated() { s.write(w, at: i + (i > 5 ? 3 : 0), on: c) }
        }
        for (k, n) in [(SheetKind.nouns, "nouns"), (.collision, "collision"), (.cutup, "cutup-write")] { desk.sheet = k; shot(n, ShellView()) }
        let c = s.current(.cutup)!.id
        s.cut(c); if s.current(.cutup)!.taped.isEmpty { s.tape(3, on: c); s.tape(12, on: c); s.cross(1, on: c) }
        shot("cutup-cut", ShellView())
        desk.sheet = nil

        lib.sidebar = .all
        desk.place = .find; desk.inside = true; lib.searchText = "rabbit"; spin(10) { lib.meaningQuery?.text == "rabbit" || !lib.meaningReady }
        shot("find", ShellView(), wait: 4)
        lib.selection = pick("BUNNY1.GIF")?.id
        shot("find-look", ShellView(), wait: 5)
        lib.selection = nil; lib.searchText = "rabbit, telephone"; spin(10) { lib.meaningQuery?.text == "rabbit, telephone" || !lib.meaningReady }
        shot("find-both", ShellView(), wait: 4)
        print("rabbit + telephone, first ten:", lib.filtered.prefix(10).map(\.name))

        desk.place = .page
        if studio.comp.isEmpty {
            shot("page-empty", ShellView())
            studio.edit("White") { $0.background = .white }
            for (n, p) in [("SHARK08.GIF", CGPoint(x: 105, y: 160)), ("BUNNY1.GIF", CGPoint(x: 105, y: 90))] {
                if let i = pick(n) { StudioActions.add(i, lib: lib, studio: studio, at: p); studio.editSelected("Bigger") { $0.frame = $0.frame.insetBy(dx: -$0.frame.width / 2, dy: -$0.frame.height / 2) } }
            }
            studio.addSlogan("LUCKY BITE"); studio.addSlogan("OR NOT")
            studio.saveNow()
        }
        studio.selection = studio.comp.layers.last.map { [$0.id] } ?? []
        shot("page", ShellView(), wait: 2)
        shot("export", ExportSheet(), size: NSSize(width: 760, height: 700))
        desk.place = .find; lib.selection = nil; lib.searchText = ""; desk.inside = true
        shot("inside", ShellView(), wait: 2)
        desk.link = "https://archive.org/details/kerst1000xm"; shot("link", ShellView(), wait: 2); desk.link = nil
        Digger.shared.only(["clipart", "zines", "magazines", "catalogues"]); desk.covers = true
        shot("covers", ShellView(), wait: 9)
        Covers.shared.picked = Covers.shared.list.first { $0.kind == .pages }?.id
        shot("cover-look", ShellView(), wait: 7)
        Covers.shared.picked = Covers.shared.list.first { $0.kind == .discs }?.id
        shot("cover-disc", ShellView(), wait: 5)
        desk.covers = false; Digger.shared.only(["clipart"])
        if let i = pick("BUNNY1.GIF") {
            shot("details", PictureInfo(item: i), size: NSSize(width: 360, height: 460))
            shot("choices", PrepBar(model: PreviewModel(), item: i).choices, size: NSSize(width: 260, height: 220))
            shot("large", LargeViewer(item: i), size: NSSize(width: 960, height: 760), wait: 2)
        }
    }
}

extension SelfTest {
    /// `--click-test <disc> <scratch> <folder>`: the way from a first word to a page, with real mouse and key events in an offscreen window.
    @MainActor static func clickTest(disc: String, base: String, out: String) {
        AssetStore.overrideBase = URL(fileURLWithPath: base, isDirectory: true)
        let keys = ["lastRoot", "lastRemote", "lastFiles", "currentComposition", "thumbnailSize"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let lib = Library(), projects = ProjectStore(), studio = Studio(projects: projects), desk = Desk(remembers: false)
        let store = SheetStore.shared, kept = KeptStore.shared
        var bad = 0
        setvbuf(stdout, nil, _IOLBF, 0)
        alarm(100)          // never hang
        func spin(_ seconds: Double, until done: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end && !done() {
                if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
            }
        }
        final class KeyWindow: NSWindow { override var canBecomeKey: Bool { true }; override var isKeyWindow: Bool { true } }
        let win = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        win.titlebarAppearsTransparent = true
        // The test never becomes the active app, and macOS ignores plain taps and drags in inactive windows unless told otherwise.
        let shell = ShellView().environmentObject(lib).environmentObject(studio).environmentObject(projects).environmentObject(desk)
        let host: NSView
        if #available(macOS 15, *) { host = NSHostingView(rootView: shell.allowsWindowActivationEvents(true)) } else { host = NSHostingView(rootView: shell) }
        win.contentView = host
        win.setContentSize(NSSize(width: 1440, height: 900))
        win.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        win.orderFrontRegardless()
        func shot(_ name: String) {
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("click-\(name).png"))
        }
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ok    " : "  FAIL  ", what); if !ok { bad += 1; shot("fail\(bad)") } }
        var number = 0
        func mouse(_ t: NSEvent.EventType, _ x: Double, _ y: Double, clicks: Int = 1) {
            number += 1
            let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: 900 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: win.windowNumber, context: nil, eventNumber: number, clickCount: clicks, pressure: t == .leftMouseUp ? 0 : 1)!
            NSApp.postEvent(e, atStart: false)     // up follows down at once: text fields wait for it
        }
        func click(_ x: Double, _ y: Double) { mouse(.leftMouseDown, x, y); mouse(.leftMouseUp, x, y); spin(0.45) }
        /// At a hand's pace, for things that aren't text fields.
        func tap(_ x: Double, _ y: Double) { mouse(.leftMouseDown, x, y); spin(0.08); mouse(.leftMouseUp, x, y); spin(0.45) }
        func drag(_ a: (Double, Double), _ b: (Double, Double)) {
            mouse(.leftMouseDown, a.0, a.1); spin(0.05)
            for i in 1...10 { let t = Double(i) / 10; mouse(.leftMouseDragged, a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t); spin(0.03) }
            mouse(.leftMouseUp, b.0, b.1); spin(0.4)
        }
        func type(_ s: String) {
            for c in s {
                let code: UInt16 = c == "\r" ? 36 : c == "k" ? 40 : 0
                for t in [NSEvent.EventType.keyDown, .keyUp] {
                    win.sendEvent(NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
                                                   context: nil, characters: String(c), charactersIgnoringModifiers: String(c), isARepeat: false, keyCode: code)!)
                }
                spin(0.03)
            }
            spin(0.3)
        }
        Digger.shared.clipArtOnline = false; Digger.shared.remembers = false; Digger.shared.only(["clipart"])
        lib.open(URL(fileURLWithPath: disc))
        spin(60) { !lib.items.isEmpty && !lib.isScanning && !lib.isAnalyzing && (!lib.meaningInstalled || lib.meaningReady) }

        func slogansOnPage() {
        do { let n = studio.comp.layers.count - 1, was = studio.comp.layers[n]
            click(1330, 292); type("s now"); let one = studio.comp.layers[n]
            check(one.text == "Lucky bites now", "WORDS can be changed: \(one.text ?? "-")")
            check(abs(one.frame.midX - was.frame.midX) < 1 && abs(one.frame.midY - was.frame.midY) < 1, "and stay in place")
            for _ in 0..<5 { type("\u{7F}") }
            check(studio.comp.layers.indices.contains(n) && studio.comp.layers[n].text == "Lucky bite" && abs(studio.comp.layers[n].frame.height - was.frame.height) < 0.5, "deleting letters brings the size back: \(studio.comp.layers.last?.text ?? "-") \(Int(studio.comp.layers.last?.frame.height ?? 0)) of \(Int(was.frame.height)) mm")
            shot("words"); type("\r"); check(studio.comp.layers.count == n + 1 && studio.comp.layers[n].text == "Lucky bite", "Return finishes")
            let s = studio.fitScale, px = 720 - studio.comp.size.width * s / 2, py = 484 - studio.comp.size.height * s / 2, x = px + was.frame.midX * s, y = py + was.frame.midY * s
            studio.selection = []; spin(0.3)
            mouse(.leftMouseDown, x, y); spin(0.04); mouse(.leftMouseUp, x, y); spin(0.04); mouse(.leftMouseDown, x, y, clicks: 2); spin(0.04); mouse(.leftMouseUp, x, y, clicks: 2); spin(0.6)
            type("No"); check(studio.comp.layers[n].text == "No", "double-click a slogan and type over it: \(studio.comp.layers[n].text ?? "-")")
            type("\r"); studio.live { $0.layers[n] = was }; studio.endLive("Change Slogan"); spin(0.3) }
        do { let n = studio.comp.layers.count - 1, was = studio.comp.layers[n], s = studio.fitScale, px = 720 - studio.comp.size.width * s / 2, py = 484 - studio.comp.size.height * s / 2
            studio.live { $0.layers[n].frame.origin.y = 1 }; studio.endLive("Move Slogan"); spin(0.4)
            let b = studio.comp.layers[n].frame, x = px + b.midX * s, y = py + b.maxY * s + 22
            shot("handle-top")
            drag((x, y), (x - 60, y)); let r = studio.comp.layers[n].rotation
            check(r > 20 && r < 80, "at the top of the page the round handle is below, and turns: \(Int(r))°")
            shot("handle-turned")
            studio.live { $0.layers[n] = was }; studio.endLive("Move Slogan"); spin(0.3) }
        }
        /// Something dragged over the window and let go, as macOS reports it.
        final class FakeDrag: NSObject, NSDraggingInfo {
            let window: NSWindow, board: NSPasteboard; var at: NSPoint
            init(_ w: NSWindow, _ b: NSPasteboard, _ p: NSPoint) { window = w; board = b; at = p }
            var draggingDestinationWindow: NSWindow? { window }
            var draggingSourceOperationMask: NSDragOperation { [.copy, .generic, .move] }
            var draggingLocation: NSPoint { at }
            var draggedImageLocation: NSPoint { at }
            var draggedImage: NSImage? { nil }
            var draggingPasteboard: NSPasteboard { board }
            var draggingSource: Any? { nil }
            var draggingSequenceNumber: Int { 77 }
            func slideDraggedImage(to p: NSPoint) {}
            var draggingFormation: NSDraggingFormation = .default
            var animatesToDestination = false
            var numberOfValidItemsForDrop = 1
            func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
            var springLoadingHighlight: NSSpringLoadingHighlight { .none }
            func resetSpringLoading() {}
        }
        func drop(_ text: String, _ x: Double, _ y: Double, type: NSPasteboard.PasteboardType = .string) -> String {
            let b = NSPasteboard(name: .init("clipdisc.test")); b.clearContents(); let it = NSPasteboardItem(); it.setData(Data(text.utf8), forType: type); b.writeObjects([it])
            let p = NSPoint(x: x, y: 900 - y), d = FakeDrag(win, b, p)
            // The innermost place under the pointer that takes drops.
            var v: NSView?, log = ""
            func look(_ q: NSView) { if !q.registeredDraggedTypes.isEmpty, q.convert(q.bounds, to: nil).contains(p) { v = q }; q.subviews.forEach(look) }
            win.contentView.map(look)
            guard let t = v else { return "nothing there takes drops" }
            log = "\(t.convert(t.bounds, to: nil))"
            let e = t.draggingEntered(d); spin(0.1); let o = t.draggingUpdated(d); spin(0.1)
            guard o != [] else { t.draggingExited(d); return log + " entered \(e.rawValue) refused" }
            let ok = t.prepareForDragOperation(d) && t.performDragOperation(d); t.concludeDragOperation(d); spin(1)
            return log + " dropped \(ok)"
        }
        // WHOLE ISSUES, links and importing, by hand. Goes online.
        if ProcessInfo.processInfo.environment["PART"] == "find" {
            desk.place = .find; spin(1); let dg = Digger.shared, co = Covers.shared
            func paste(_ t: String) { (win.firstResponder as? NSTextView)?.insertText(t, replacementRange: NSRange(location: NSNotFound, length: 0)); spin(0.3) }
            func ready() { spin(25) { desk.fetching == nil && !lib.isScanning }; spin(0.8) }
            click(200, 328); spin(25) { !co.busy && !co.list.isEmpty }; spin(2)
            check(desk.covers && co.list.contains { $0.before }, "WHOLE ISSUES shows whole things, the discs opened before first: \(co.list.count)")
            tap(131, 397); check(co.picked == co.list.first?.id, "a click picks one"); shot("covers")
            guard let first = co.list.first else { print("no whole issues, stopping"); exit(1) }
            click(1195, 680); ready()
            check(desk.inside && !desk.covers && lib.opened == .archive(first.id) && !lib.items.isEmpty, "LOOK INSIDE opens the disc: \(lib.discTitle), \(lib.items.count) pictures"); shot("inside-disc")
            click(90, 841); spin(1); check(desk.covers && !desk.inside, "GO BACK returns to the whole issues")
            click(680, 260); spin(25) { !co.busy }; spin(1); check(co.list.isEmpty == false && dg.ticked.contains("zines"), "ticking ZINES brings zines: \(co.list.prefix(4).map(\.what))")
            if let z = co.list.firstIndex(where: { $0.kind == .pages }), z < 10 {
                tap(131 + Double(z % 5) * 185, z < 5 ? 397 : 542); check(co.cover?.kind == .pages, "a zine is picked"); click(1195, 680); ready(); spin(3)
                check(desk.large?.issue == true && win.attachedSheet != nil, "LOOK INSIDE shows all its pages")
                desk.large = nil; spin(2) { win.attachedSheet == nil }; spin(0.4)
            } else { check(false, "no zine among the first ten") }
            click(84, 328); check(!desk.covers, "PICTURES goes back to pictures")
            dg.only(["clipart"]); spin(0.3)
            click(250, 273); paste("https://archive.org/details/html-clipart-CD"); spin(1)
            check(!desk.inside && desk.fetching == nil && desk.waiting(lib) && desk.link != nil, "a pasted link stays in the box and waits"); shot("link")
            type("\r"); ready()
            check(desk.inside && lib.opened == .archive("html-clipart-CD") && desk.link == "https://archive.org/details/html-clipart-CD" && !desk.waiting(lib) && lib.searchText.isEmpty, "the link opens with Return, and stays in the box")
            click(250, 273); paste("https://archive.org/details/clipart-cornucopia"); type("\r"); ready()
            check(lib.remote?.sealed == true && desk.inside, "a packed disc says only its cover can be seen"); shot("sealed")
            click(250, 273); paste("https://archive.org/details/html-clipart-CD"); type("\r"); ready()
            // LOOK INSIDE by a picture
            if let p = lib.items.first(where: { $0.isLocal }) ?? lib.items.first {
                check(desk.home(of: p, lib) == nil, "inside its disc a picture offers no LOOK INSIDE")
                desk.inside = false; spin(0.3); lib.selection = p.id; spin(1.5)
                check(desk.home(of: p, lib) == lib.discTitle, "outside it does: \(desk.home(of: p, lib) ?? "-")"); shot("picture-from-disc")
                desk.lookInside(p, lib: lib); spin(1); check(desk.inside && lib.selection == p.id, "and shows the disc with the picture still picked"); lib.selection = nil
            }
            click(900, 270); type("star"); spin(1.2); check(lib.searchText == "star" && desk.inside, "a word in the box on the right is looked for in here"); lib.searchText = ""; spin(0.5)
            click(250, 273); type("archive.org/details/zine"); check(desk.link == "archive.org/details/zine" && desk.fetching == nil && lib.searchText.isEmpty, "a typed one waits: \(desk.link ?? "-"), search “\(lib.searchText)”")
            type("s\r"); ready(); check(desk.pile?.collections == ["zines"], "until Return, and a collection offers a pile"); shot("pile-from-link"); desk.pile = nil; spin(4) { win.attachedSheet == nil }; spin(1.5)
            click(900, 270); type("cat"); spin(1.2); check(lib.searchText == "cat" && desk.inside, "also after a pile was offered: \(lib.searchText), \(desk.inside), \(win.attachedSheet != nil)"); lib.searchText = ""
            // Dropped from Finder
            let own = AssetStore.baseDirectory.appendingPathComponent("drop.svg")
            try? Data(##"<svg xmlns="http://www.w3.org/2000/svg" width="60" height="40"><circle cx="30" cy="20" r="18" fill="#000"/></svg>"##.utf8).write(to: own)
            let how = drop(own.absoluteString, 400, 500, type: .fileURL); spin(10) { lib.items.count == 1 && !lib.isScanning }; spin(1)
            check(lib.items.count == 1 && lib.selectedItem?.name == "DROP.SVG" && desk.inside, "a file dropped on the wall is there: \(how)"); shot("dropped")
            let link = drop("https://archive.org/details/html-clipart-CD", 400, 500, type: .URL); ready(); check(lib.opened == .archive("html-clipart-CD"), "a dropped link opens too: \(link)")
            click(90, 841); spin(10) { lib.items.count == 1 }; check(lib.items.count == 1, "GO BACK, and the file is there again")
            for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } }
            print(bad == 0 ? "all fine" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
        }
        // A picture file from Finder: on the sheet, beside it, over PAGE in the corner, and over what is kept.
        if ProcessInfo.processInfo.environment["PART"] == "filedrop" {
            let png = AssetStore.baseDirectory.appendingPathComponent("My picture é.png")
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 60, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            for x in 0..<60 { for y in 0..<40 { rep.setColor(x > 10 && x < 40 ? .black : .white, atX: x, y: y) } }
            try? rep.representation(using: .png, properties: [:])?.write(to: png)
            let finder = (png as NSURL).fileReferenceURL()?.absoluteString ?? "-"       // what Finder really hands over
            desk.place = .page; spin(1)
            for (n, x, y) in [("on the sheet", 720.0, 450.0), ("beside the sheet", 420.0, 300.0), ("on a tool", 180.0, 500.0), ("over what is kept", 700.0, 841.0), ("on PAGE in the corner", 1370.0, 55.0)] {
                for (k, u) in [("path", png.absoluteString), ("Finder", finder)] {
                    let was = studio.comp.layers.count; lib.errorMessage = nil
                    let how = drop(u, x, y, type: .fileURL); spin(2) { studio.comp.layers.count > was }
                    check(studio.comp.layers.count == was + 1, "a file dropped \(n) (\(k)): \(how) \(lib.errorMessage ?? "")")
                }
            }
            shot("filedrop")
            let wmf = AssetStore.baseDirectory.appendingPathComponent("old.wmf")
            if let old = lib.items.first(where: { $0.format.rawValue.lowercased() == "wmf" }), (try? old.loadData().write(to: wmf)) != nil {
                let was = studio.comp.layers.count; lib.errorMessage = nil
                let how = drop(wmf.absoluteString, 720, 450, type: .fileURL); spin(2) { studio.comp.layers.count > was }
                check(studio.comp.layers.count == was + 1, "an old WMF dropped on the sheet: \(how) \(lib.errorMessage ?? "")")
            } else { check(false, "no WMF on the test disc") }
            desk.place = .find; spin(1)
            let was = studio.comp.layers.count, how = drop(finder, 1370, 55, type: .fileURL); spin(2) { studio.comp.layers.count > was }
            check(desk.place == .page && studio.comp.layers.count == was + 1, "from FIND, a file let go on PAGE goes on the page: \(how)")
            desk.place = .find; spin(1)
            let folder = AssetStore.baseDirectory.appendingPathComponent("My folder", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); for n in 1...3 { try? FileManager.default.copyItem(at: png, to: folder.appendingPathComponent("p\(n).png")) }
            let into = drop(folder.absoluteString, 400, 500, type: .fileURL); spin(8) { lib.items.count == 3 && !lib.isScanning }
            check(desk.inside && lib.items.count == 3, "a folder dropped on the wall opens: \(into), \(lib.items.count)")
            for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } }
            print(bad == 0 ? "all fine" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["PART"] == "fonts" {
            desk.place = .page; spin(0.5); studio.addSlogan("Rabbit"); studio.addSlogan("Lucky bite"); spin(3) { !FontBook.shared.families.isEmpty }; spin(1)
            shot("fonts-open")
            let book = FontBook.shared, l = { studio.comp.layers.last! }
            tap(180, 560); let first = l().font; check(first != nil && studio.comp.layers[0].font == nil, "clicking a font changes the slogan: \(first ?? "-")")
            func key(_ code: UInt16, _ c: Int) {
                let s = String(UnicodeScalar(c)!)
                for t in [NSEvent.EventType.keyDown, .keyUp] { win.sendEvent(NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [.numericPad, .function], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!) }
                spin(0.15)
            }
            for _ in 0..<12 { key(125, NSDownArrowFunctionKey) }
            let all = book.rows(.all, for: "Lucky bite", current: l().font), at = all.firstIndex { $0.face.ps == l().font } ?? -1
            check(at == (all.firstIndex { $0.face.ps == first } ?? -9) + 12, "the down arrow walks the list: \(l().font ?? "-")")
            shot("fonts-walked"); type("k"); check(book.kept == [l().font ?? ""], "K keeps the font")
            tap(60, 407); check(book.shelf == .yours, "YOURS opens"); shot("fonts-yours")
            tap(376, 407); check(book.shelf == .kind(.ornamental), "ORNAMENTAL opens"); spin(0.4); shot("fonts-ornamental")
            tap(180, 560); key(124, NSRightArrowFunctionKey); shot("fonts-picked")
            tap(401, 375); check(studio.selection.isEmpty, "DONE goes back to your pages"); shot("fonts-done")
            for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } }
            print(bad == 0 ? "all fine" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["PART"] == "kept" {
            kept.keep(word: "Rabbit", from: "NOUNS"); kept.keep(word: "Shark", from: "NOUNS"); desk.place = .page; spin(1)
            tap(374, 841); check(studio.comp.slogans == ["Shark"], "a kept word goes on the page: \(studio.comp.slogans)")
            // Exactly what a drag from KEPT carries.
            var carried = ""
            AssetDrop.provider(forWord: "Rabbit").loadDataRepresentation(forTypeIdentifier: "local.clipdisc.asset") { d, _ in carried = String(decoding: d ?? Data(), as: UTF8.self) }
            spin(2) { !carried.isEmpty }
            let how = drop(carried, 720, 350, type: .init("local.clipdisc.asset"))
            let f = studio.comp.layers.last?.frame ?? .zero, s = studio.fitScale, y = (350 - (484 - studio.comp.size.height * s / 2)) / s
            check(studio.comp.slogans == ["Shark", "Rabbit"] && abs(f.midY - y) < 3, "another one is dropped where you let go: \(studio.comp.slogans), \(how)")
            _ = drop(lib.items[0].id, 720, 350, type: .init("local.clipdisc.asset")); check(studio.comp.layers.contains { !$0.isText }, "a picture too")
            tap(374, 841); check(studio.comp.slogans == ["Shark", "Rabbit", "Shark"], "the same word can go on twice")
            shot("kept")
            for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } }
            print(bad == 0 ? "all fine" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
        }
        if ProcessInfo.processInfo.environment["PART"] == "slogans" {
            desk.place = .page; spin(0.5); studio.addSlogan("Rabbit"); studio.addSlogan("Lucky bite"); spin(0.8)
            slogansOnPage()
            for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } }
            print(bad == 0 ? "all fine" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
        }

        click(120, 575); check(desk.sheet == .nouns, "clicking NOUNS opens it")
        spin(0.5)
        type("Rabbit\rShark\r")
        check(store.current(.nouns)?.word(0) == "Rabbit" && store.current(.nouns)?.word(1) == "Shark", "typing fills the lines, Return goes to the next: \(store.current(.nouns)?.words.prefix(3) ?? [])")
        check(store.current(.nouns).map { desk.ends[$0.id] != nil } ?? false, "the clock starts with the first letter")
        click(150, 290); shot("nouns")
        click(282, 292); check(kept.words.map(\.text) == ["Rabbit"], "clicking CIRCLE keeps the word")
        click(300, 335); type("x"); check(store.current(.nouns)?.word(0) == "Rabbit" && (store.current(.nouns)?.word(1) ?? "").contains("x"), "a click at the edge of a box writes in it: \(store.current(.nouns)?.word(1) ?? "-")")
        click(660, 290); check(desk.place == .find && lib.searchText == "Rabbit", "FIND RABBIT opens FIND with the word searched")
        // A word from THINK is looked for everywhere, so the disc is out. It goes back in for the rest, with the piles in sight.
        check(!desk.inside, "and it looks everywhere, not only in the last disc")
        lib.open(URL(fileURLWithPath: disc)); spin(20) { !lib.items.isEmpty && !lib.isScanning && !lib.isAnalyzing && (!lib.meaningInstalled || lib.meaningReady) }
        desk.inside = false; lib.searchText = "Rabbit"
        spin(5) { lib.filtered.count < 400 && !lib.filtered.isEmpty }; spin(1)
        click(130, 367); check(lib.selection != nil && lib.selection == lib.filtered.filter { !lib.onlyMaybe($0) }.min { ($0.byteSize ?? 0) < ($1.byteSize ?? 0) }?.id, "clicking a picture shows it close")
        type("k"); spin(3) { !kept.items.isEmpty }; check(kept.items.count == 1, "K keeps it")
        spin(1); shot("find")
        func space(_ w: NSWindow) {
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                     context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
            NSApp.postEvent(e, atStart: false); spin(1)
        }
        space(win); check(win.attachedSheet != nil, "Space opens the big preview")
        if let sh = win.attachedSheet { space(sh) }; check(win.attachedSheet == nil, "and Space closes it")
        // Piles: a box to tick, your own pile, and cutting a piece from a page.
        let dg = Digger.shared
        func esc() {
            guard let sh = win.attachedSheet else { return }
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sh.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
            if !sh.performKeyEquivalent(with: e) { sh.sendEvent(e) }
            spin(2) { win.attachedSheet == nil }; spin(0.4)
        }
        click(892, 260); check(dg.ticked == ["clipart", "comics"], "clicking COMICS ticks it: \(dg.ticked.sorted())")
        click(892, 260); check(dg.ticked == ["clipart"], "and clears it")
        click(824, 293); spin(1); check(win.attachedSheet != nil, "+ NEW PILE opens")
        esc(); check(win.attachedSheet == nil, "and Esc puts it away")
        let was = lib.selection
        let zine = PageRef(issue: "pyongyang_times_2021.08.21", doc: "pyongyang_times_2021.08.21", leaf: 2, title: "Pyongyang Times", year: nil, cut: nil)
        if zine.preview() != nil {
            lib.selection = dg.add(zine).id; spin(3)
            click(1250, 700); spin(1); check(win.attachedSheet != nil, "CUT A PIECE opens the page big"); shot("before-cut")
            esc(); check(win.attachedSheet == nil, "Esc puts it away")
            // The cutting itself, in a window of its own: sheets of an inactive app don't take clicks.
            var cut: PageRef.Cut?, times = 0
            let table = CutSheet(page: zine, image: zine.preview()) { cut = $0; times += 1 }
            let w2 = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 700), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            if #available(macOS 15, *) { w2.contentView = NSHostingView(rootView: table.allowsWindowActivationEvents(true)) } else { w2.contentView = NSHostingView(rootView: table) }
            w2.setContentSize(NSSize(width: 980, height: 700)); w2.setFrameOrigin(NSPoint(x: -30000, y: -30000)); w2.orderFrontRegardless(); spin(2.5)
            func at(_ t: NSEvent.EventType, _ x: Double, _ y: Double) {
                number += 1
                NSApp.postEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: 700 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w2.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: 1)!, atStart: false)
                spin(0.06)
            }
            at(.leftMouseDown, 370, 200); at(.leftMouseUp, 370, 200); spin(0.4)
            check(cut.map { $0.w > 0.5 && $0.h > 0.2 && $0.h < 0.6 } ?? false, "a click on the photographs cuts them out: \(cut.map { "\($0)" } ?? "nothing")")
            cut = nil
            at(.leftMouseDown, 200, 400); for i in 1...8 { at(.leftMouseDragged, 200 + Double(i) * 20, 400 + Double(i) * 15) }; at(.leftMouseUp, 360, 520); spin(0.4)
            check(cut.map { abs($0.w - 160.0 / 449) < 0.03 && abs($0.h - 120.0 / 636) < 0.03 } ?? false, "a box you draw cuts exactly that: \(cut.map { "\($0)" } ?? "nothing")")
            w2.orderOut(nil)
        } else { print("  skip   cutting a piece (offline)") }
        lib.selection = was; spin(1)
        click(1292, 657); spin(3) { !studio.comp.isEmpty }; check(studio.comp.layers.count == 1, "PUT ON PAGE puts it there")
        click(1370, 55); check(desk.place == .page, "PAGE in the corner opens the page")
        tap(374, 841); check(studio.comp.slogans == ["Rabbit"] && studio.primary?.text == "Rabbit", "a kept word goes on the page")
        click(200, 298); type("Lucky bite\r"); check(studio.comp.slogans == ["Rabbit", "Lucky bite"], "a second slogan goes on the page: \(studio.comp.slogans)")
        if let a = studio.comp.layers.first(where: { $0.text == "Rabbit" })?.frame, let b = studio.comp.layers.last?.frame { check(!a.insetBy(dx: 0, dy: 0.5).intersects(b) && b.maxY <= a.minY + 0.5, "above the first, not on it") }
        do { let was = studio.comp.layers.last!.frame, s = studio.fitScale, px = 720 - studio.comp.size.width * s / 2, py = 484 - studio.comp.size.height * s / 2
            drag((px + was.midX * s, py + was.midY * s), (px + was.midX * s, py + was.midY * s - 90)); check((studio.comp.layers.last?.frame.midY ?? 0) < was.midY - 10 && studio.primary?.text == "Lucky bite", "a slogan is dragged like a picture") }
        slogansOnPage()
        let before = studio.comp.layers[0].frame
        let s = studio.fitScale, px = 720 - studio.comp.size.width * s / 2, py = 484 - studio.comp.size.height * s / 2
        drag((px + before.midX * s, py + before.midY * s), (px + before.midX * s + 90, py + before.midY * s + 130))
        check(studio.comp.layers[0].frame.midY > before.midY + 20, "dragging moves the picture")
        check(studio.selection.count == 1, "and selects it")
        shot("page")
        click(519, 841); spin(2) { studio.comp.layers.count == 4 }; check(studio.comp.layers.count == 4, "a click on a kept picture adds it")
        let paper = studio.comp.paper; click(1104, 706); check(studio.comp.paper != paper || paper == "A3", "a paper size under SEND TO PIXELMATOR changes the page: \(paper) to \(studio.comp.paper)"); shot("paper")
        click(90, 841); check(desk.place == .find, "GO BACK goes from the page to FIND"); desk.place = .page; spin(0.4)
        click(1185, 55); check(desk.place == .think && desk.sheet == .nouns, "THINK returns to the sheet you were on")
        click(1185, 55); check(desk.sheet == nil, "a second click shows all sheets")
        click(500, 445); check(desk.sheet == .collision, "COLLISION opens")
        drag((600, 560), (700, 700)); check(store.current(.collision)?.lines.count == 1 && (store.current(.collision)?.lines[0].count ?? 0) > 8, "the pen draws")
        click(150, 310); type("Fish"); check(store.current(.collision)?.word(0) == "Fish", "and THIS can be written")
        click(1185, 55); click(470, 575); check(desk.sheet == .cutup, "CUT-UP opens")
        spin(0.4); type("lucky\rnight\rbite\r"); click(720, 672)
        check(store.current(.cutup)?.order?.count == 3, "CUT AND SHUFFLE cuts three strips")
        tap(80, 266); check(store.current(.cutup)?.taped.count == 1, "clicking a strip tapes it")
        click(1285, 721); check(desk.place == .page && ["lucky", "night", "bite"].contains(studio.comp.slogans.last ?? ""), "PUT IT ON THE PAGE does")
        do {       // the hand, in a window of its own
            let w3 = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            let big = NSImage(size: NSSize(width: 1200, height: 900))
            w3.contentView = NSHostingView(rootView: ScrollView([.horizontal, .vertical]) { Image(nsImage: big).frame(width: 1200, height: 900).overlay(Hand()) }.frame(width: 400, height: 300))
            w3.setFrameOrigin(NSPoint(x: -30000, y: -30000)); w3.orderFrontRegardless(); spin(0.5)
            func scroll(_ v: NSView?) -> NSScrollView? { guard let v else { return nil }; if let s = v as? NSScrollView { return s }; for x in v.subviews { if let s = scroll(x) { return s } }; return nil }
            let sc = scroll(w3.contentView), was = sc?.contentView.bounds.origin ?? .zero
            for (t, x, y) in [(NSEvent.EventType.leftMouseDown, 200.0, 150.0), (.leftMouseDragged, 150, 190), (.leftMouseDragged, 120, 210), (.leftMouseUp, 120, 210)] {
                number += 1
                NSApp.postEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w3.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: 1)!, atStart: false); spin(0.06)
            }
            let now = sc?.contentView.bounds.origin ?? .zero
            check(abs(now.x - was.x - 80) < 3 && abs(now.y - was.y - 60) < 3, "hold and drag moves around a big picture: \(Int(now.x - was.x)), \(Int(now.y - was.y))")
            w3.orderOut(nil)
        }
        print(bad == 0 ? "all fine" : "\(bad) FAILED")
        for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } }
        exit(bad == 0 ? 0 : 1)
    }
}
