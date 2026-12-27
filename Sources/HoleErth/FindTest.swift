import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

extension SelfTest {
    /// Part of `--shell-test`: links, importing, file types, covers and GO BACK between them. Nothing here goes online.
    @MainActor static func findTest(_ check: (Bool, String) -> Void) {
        func spin(_ s: Double, until done: () -> Bool) { let end = Date().addingTimeInterval(s); while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }

        // Links
        typealias L = ArchiveOrg.Link
        check(ArchiveOrg.link("https://archive.org/details/html-clipart-CD") == L(id: "html-clipart-CD") && ArchiveOrg.link(" archive.org/details/zines ")?.id == "zines" && ArchiveOrg.link("www.archive.org/details/zines?tab=x")?.id == "zines", "links are understood, with or without https")
        check(ArchiveOrg.link("https://archive.org/details/some-zine/page/n5/mode/2up") == L(id: "some-zine", doc: nil, leaf: 5), "a link to a page knows which page")
        check(ArchiveOrg.link("https://archive.org/details/some-zine/Issue%2012/page/leaf7") == L(id: "some-zine", doc: "Issue 12", leaf: 7), "and in which issue")
        check(ArchiveOrg.link("https://archive.org/details/some-zine/page/12") == L(id: "some-zine"), "a printed page number opens the issue")
        check(ArchiveOrg.link("rabbit") == nil && ArchiveOrg.link("https://example.com/details/x1") == nil && ArchiveOrg.link("archive.org") == nil, "words and other sites are no links")
        check(ArchiveOrg.looksLikeLink("https://arch") && !ArchiveOrg.looksLikeLink("archive") && !ArchiveOrg.looksLikeLink("http error"), "half a link isn't searched for")

        damageTest(check)

        // Discs in every shape archive.org can't look into. Made here with macOS's own tools.
        let discs = AssetStore.baseDirectory.appendingPathComponent("disc shapes", isDirectory: true), src = discs.appendingPathComponent("src", isDirectory: true)
        try? FileManager.default.createDirectory(at: src.appendingPathComponent("Animals/Farm"), withIntermediateDirectories: true)
        var truth: [String: Data] = [:]
        for n in 0..<40 {
            let d = Data((0..<(700 + n * 311)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ n) }), p = n < 20 ? "PIC\(n).GIF" : n < 30 ? "Animals/COW\(n).BMP" : "Animals/Farm/HEN\(n).PCX"
            truth[p.uppercased()] = d; try? d.write(to: src.appendingPathComponent(p))
        }
        func run(_ a: [String]) -> Bool { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try? p.run(); p.waitUntilExit(); return p.terminationStatus == 0 }
        func same(_ u: URL) -> String {
            guard let d = try? Data(contentsOf: u), let i = try? DiscImage(url: u, bytes: { d.subdata(in: min($0.lowerBound, d.count)..<min($0.upperBound, d.count)) }) else { return "can't be opened" }
            var good = 0
            for f in i.files() {
                guard let t = truth[f.path.uppercased()], let s = i.file(f).slice, t.count == f.size else { continue }
                var got = Data()
                for k in stride(from: 0, to: s.runs.count, by: 2) { let r = Slice.span(s.runs[k], s.runs[k + 1], raw: s.raw); got += Slice.take(s.runs[k], s.runs[k + 1], raw: s.raw, from: d.subdata(in: r.lowerBound..<min(r.upperBound, d.count)), base: r.lowerBound) ?? Data() }
                if got == t { good += 1 }
            }
            return "\(good) of \(truth.count)"
        }
        let iso = discs.appendingPathComponent("cd.iso"), all = "\(truth.count) of \(truth.count)"
        try? FileManager.default.removeItem(at: iso)
        let isoMade = run(["makehybrid", "-iso", "-joliet", "-o", iso.path, src.path]), isoRead = same(iso)
        check(isoMade && isoRead == all, "a CD-ROM is read: \(isoRead)")
        if let d = try? Data(contentsOf: iso) {
            for (mode, skip) in [(UInt8(1), 16), (2, 24)] {
                var raw = Data()
                for n in 0..<(d.count / 2048) {
                    var s = Data([0] + [UInt8](repeating: 255, count: 10) + [0, 0, 2, UInt8(n % 75), mode]); s += Data(count: skip - 16)
                    s += d.subdata(in: (n * 2048)..<((n + 1) * 2048)); s += Data(count: 2352 - s.count); raw += s
                }
                let bin = discs.appendingPathComponent("raw\(mode).bin"); try? raw.write(to: bin)
                let got = same(bin); check(got == all, "a raw copy, kind \(mode): \(got)")
                let plain = try? DiscImage.plain(bin)
                check(plain.flatMap { try? Data(contentsOf: $0) } == d, "and becomes an ordinary disc image on this Mac")
                if let plain { try? FileManager.default.removeItem(at: plain) }
            }
        }
        // Packed discs, as SAVE ON THIS MAC gets them
        for ext in ["zip", "7z"] {
            let dir = discs.appendingPathComponent("packed " + ext, isDirectory: true), pack = dir.appendingPathComponent("disc." + ext)
            try? FileManager.default.removeItem(at: dir); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            p.arguments = ["-c", "--format", ext == "zip" ? "zip" : "7zip", "-f", pack.path, "-C", discs.path, "cd.iso"]; try? p.run(); p.waitUntilExit()
            let out = (try? Library.unpack([pack], in: dir)) ?? []
            check(out.map(\.lastPathComponent) == ["cd.iso"] && same(out[0]) == all, "a disc packed as \(ext) is unpacked: \(out.map(\.lastPathComponent))")
        }
        // Two ZIPs for one folder: a link in the first must not lead the second out of it
        let trap = discs.appendingPathComponent("trap", isDirectory: true), target = trap.appendingPathComponent("target", isDirectory: true), beside = trap.appendingPathComponent("beside", isDirectory: true)
        let first = trap.appendingPathComponent("first", isDirectory: true), second = trap.appendingPathComponent("second", isDirectory: true)
        try? FileManager.default.removeItem(at: trap)
        for d in [target, beside, first, second.appendingPathComponent("out")] { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        try? FileManager.default.createSymbolicLink(atPath: first.appendingPathComponent("out").path, withDestinationPath: "../beside")
        try? Data("x".utf8).write(to: second.appendingPathComponent("out/escape.txt"))
        for (n, from) in [("1.zip", first), ("2.zip", second)] {
            let pack = target.appendingPathComponent(n), p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            p.arguments = ["-c", "--format", "zip", "-f", pack.path, "-C", from.path, "out"]; try? p.run(); p.waitUntilExit()
            _ = try? Library.unpack([pack], in: target)
        }
        check(FileManager.default.fileExists(atPath: target.appendingPathComponent("out/escape.txt").path) && !FileManager.default.fileExists(atPath: beside.appendingPathComponent("escape.txt").path), "a link in one ZIP doesn't lead the next one out of the folder")
        for (name, kind) in [("mac", ["-fs", "HFS+", "-layout", "SPUD"]), ("floppy", ["-fs", "MS-DOS FAT12", "-layout", "NONE"])] {
            let out = discs.appendingPathComponent(name + ".dmg"); try? FileManager.default.removeItem(at: out)
            let ok = run(["create", "-size", name == "mac" ? "4m" : "1440k", "-format", "UDTO", "-srcfolder", src.path, "-volname", "X", "-ov"] + kind + [out.path]), at = [out, discs.appendingPathComponent(name + ".dmg.cdr")].first { FileManager.default.fileExists(atPath: $0.path) }
            let got = at.map(same) ?? "not made"; check(ok && got == all, "a \(name) disc: \(got)")
        }

        // Opposites: known words only
        let known = Set(MeaningVocabulary.shows + MeaningVocabulary.ideas), opp = MeaningVocabulary.opposites
        let without = (MeaningVocabulary.shows + MeaningVocabulary.ideas).filter { opp[$0] == nil }
        check(opp.allSatisfy { known.contains($0.key) && $0.value.allSatisfy(known.contains) && !$0.value.contains($0.key) } && opp["angel"] == ["devil"], "opposites are known words; \(opp.count) of \(known.count) have one, not: \(without.prefix(12))")

        // An Illustrator drawing from an old Macintosh: a black square at the top left
        let ai = Data("%!PS-Adobe-2.0 EPSF-1.2\r%%Creator: Adobe Illustrator 88(TM) 1.9\r%%BoundingBox:0 0 100 100\r%%EndProlog\r%%EndSetup\r0 g\r0 50 m\r50 50 L\r50 100 L\r0 100 L\r0 50 L\rf\r%%Trailer\r".utf8)
        let macArt = EPSPreview.preview(ai)
        check(macArt != nil && EPSPreview.isEPS(ai), "an old Macintosh drawing is drawn")

        // File types: one of each, the way macOS writes them
        let dir = AssetStore.baseDirectory.appendingPathComponent("own things", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func file(_ n: String) -> URL { dir.appendingPathComponent(n) }
        let c = CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 60, height: 40)); c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 20, width: 30, height: 20))   // red at the top left
        let art = c.makeImage()!
        func write(_ n: String, _ type: String, _ props: [CFString: Any] = [:]) -> Bool {
            guard let d = CGImageDestinationCreateWithURL(file(n) as CFURL, type as CFString, 1, nil) else { return false }
            CGImageDestinationAddImage(d, art, props as CFDictionary); return CGImageDestinationFinalize(d)
        }
        let made = [write("a.psd", "com.adobe.photoshop-image"), write("b.heic", "public.heic"), write("turned.jpg", "public.jpeg", [kCGImagePropertyOrientation: 6])]
        try? Data(##"<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" width="60" height="40"><rect width="30" height="20" fill="#f00"/></svg>"##.utf8).write(to: file("c.svg"))
        try? Data(base64Encoded: "UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA")!.write(to: file("d.webp"))
        var box = CGRect(x: 0, y: 0, width: 60, height: 40)
        let pdf = CGContext(file("zine.pdf") as CFURL, mediaBox: &box, nil)!
        for n in 0..<3 { pdf.beginPDFPage(nil); pdf.setFillColor(CGColor(red: n == 0 ? 1 : 0, green: n == 1 ? 1 : 0, blue: n == 2 ? 1 : 0, alpha: 1)); pdf.fill(CGRect(x: 0, y: 20, width: 30, height: 20)); pdf.endPDFPage() }
        pdf.closePDF()
        try? Data("just words".utf8).write(to: file("letter.txt"))
        func topLeft(_ i: CGImage) -> [Int] {
            var p = [UInt8](repeating: 0, count: 4)
            let one = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            one.draw(i, in: CGRect(x: -Double(i.width) * 0.1, y: -Double(i.height) * 0.9 + 1, width: Double(i.width), height: Double(i.height)))
            return p.map(Int.init)
        }
        func red(_ i: CGImage?) -> Bool { i.map { let p = topLeft($0); return p[0] > 180 && p[1] < 90 && p[2] < 90 } ?? false }
        let r = DiscScanner.scan(root: dir) { _, _ in }
        func item(_ n: String) -> ClipItem? { r.items.first { $0.name == n } }
        func drawn(_ n: String) -> CGImage? { item(n).flatMap { i in (try? i.loadData()).flatMap(i.decode) } }
        check(made.allSatisfy { $0 } && r.items.count == 8, "every kind of file is read: \(r.items.map(\.name).sorted())")
        check(item("A.PSD")?.format == .psd && red(drawn("A.PSD")), "Photoshop files")
        check(item("B.HEIC")?.format == .heic && item("B.HEIC")?.frames == 1 && red(drawn("B.HEIC")), "HEIC photos")
        check(item("C.SVG")?.format == .svg && item("C.SVG")?.width == 60 && red(drawn("C.SVG")) && (drawn("C.SVG")?.width ?? 0) == 1600, "SVG drawings, large")
        check(item("D.WEBP")?.format == .webp && drawn("D.WEBP") != nil, "WebP pictures")
        check(item("TURNED.JPG")?.width == 40 && item("TURNED.JPG")?.height == 60 && drawn("TURNED.JPG")?.height == 60, "a photo taken upright stands upright")
        let two = drawn("ZINE P2.PDF").map(topLeft) ?? [0, 0, 0]
        check(red(drawn("ZINE P1.PDF")) && two[1] > 180 && two[0] < 90, "every page of a PDF is a picture of its own: \(two)")
        check((try? item("ZINE P2.PDF")!.loadData()).flatMap { Paper.size($0) } == CGSize(width: 60, height: 40), "and can be saved as one page")
        check(ImageFormat.sniff(Data("%!PS-Adobe-3.0 EPSF-3.0 and what follows".utf8), ext: "eps") == .eps && !ImageFormat.candidateExtensions.contains("pdf"), "old formats stay what they were")

        // Importing
        let lib = Library(), studio = Studio(projects: ProjectStore()), desk = Desk(remembers: false), dg = Digger.shared
        dg.remembers = false; dg.clipArtOnline = false; dg.only(["zines"])
        func open() -> Bool { spin(15) { !lib.isScanning }; return !lib.isScanning }
        func step(_ change: () -> Void) { let a = desk.spot(lib); change(); let b = desk.spot(lib); if a != b { desk.moved(from: a, to: b) } }
        desk.place = .find
        step { desk.receive([file("c.svg")], lib: lib, studio: studio) }
        check(open() && lib.items.count == 1 && lib.selection == lib.items.first?.id && desk.inside && dg.usesDisc && dg.digging.isEmpty, "one picture dropped is alone on the wall, and picked")
        step { desk.receive([file("a.psd"), file("zine.pdf"), file("letter.txt")], lib: lib, studio: studio) }
        check(open() && lib.items.count == 4 && lib.discTitle == "2 files", "several come in together, what can't be read stays out: \(lib.discTitle) \(lib.items.count)")
        let was = lib.opened
        step { desk.receive([file("letter.txt")], lib: lib, studio: studio) }
        check(lib.opened == was && lib.errorMessage != nil && lib.items.count == 4, "a file it can't read changes nothing and says so"); lib.errorMessage = nil
        check(UserDefaults.standard.stringArray(forKey: "lastFiles")?.count == 2 && UserDefaults.standard.string(forKey: "lastRoot") == nil, "they are remembered for tomorrow")
        step { desk.goBack(lib) }
        check(open() && lib.items.count == 1 && desk.inside, "GO BACK opens the picture from before again")
        check(lib.placeName == "FILE" && lib.wayOut == "Close" && lib.facts == "A file on this Mac.", "its card says FILE, the way out is CLOSE")
        step { desk.bring([dir], lib: lib) }; check(open() && lib.items.count == 8 && lib.discTitle == "own things" && lib.placeName == "FOLDER" && lib.ownFile == dir, "a folder")
        let tomorrow = Library(), next = Desk(remembers: false); next.begin(tomorrow); spin(15) { !tomorrow.isScanning && !tomorrow.items.isEmpty }
        check(tomorrow.items.count == 8 && next.inside && next.trail.isEmpty, "and it is there after a restart"); dg.inside = desk.inside
        step { desk.goOut(lib) }; check(!dg.usesDisc && lib.opened == nil && lib.items.isEmpty && !desk.inside, "CLOSE: closed, and back to the ticked piles")
        step { lib.searchText = "owl" }
        step { desk.show(covers: true, lib) }; check(dg.resting && !desk.inside && lib.similarTo == nil, "whole issues on the wall: no digging for pictures")
        let n = desk.trail.count
        step { desk.goBack(lib) }; check(!desk.covers && lib.searchText == "owl" && desk.trail.count == n - 1, "GO BACK from the whole issues to the pictures")
        step { desk.goBack(lib) }; step { desk.goBack(lib) }; check(open() && desk.inside && lib.opened == .place(dir) && lib.items.count == 8, "and further, inside the folder")
        step { desk.show(covers: true, lib) }; check(lib.opened == nil, "whole issues are chosen from outside"); desk.find(["moon"], lib: lib); check(!desk.covers && !desk.inside && lib.searchText == "moon", "a word from Kept is looked for everywhere")
        desk.lookInside("https://example.com/x", lib: lib); check(lib.errorMessage != nil && desk.fetching == nil, "a link to another site is refused"); lib.errorMessage = nil
        lib.closeDisc(); check(lib.opened == nil && UserDefaults.standard.stringArray(forKey: "lastFiles") == nil, "closing forgets it")

        check(Cover(id: "x", title: "X", year: "1995", what: "DISC", kind: .discs).sentence == "A disc from 1995." && Cover(id: "x", title: "X", year: nil, what: "ISSUE", kind: .pages).sentence == "An issue.", "covers say what they are")
        check(DiscScanner.commonFolder([URL(fileURLWithPath: "/a/b/c.png"), URL(fileURLWithPath: "/a/d/e.png")]).path == "/a", "files from two folders")
        dg.stop()

        // Links in the box
        desk.goOut(lib); desk.link = "https://archive.org/details/some-disc"
        check(desk.waiting(lib) && !desk.inside && desk.fetching == nil, "a link in the box waits")
        desk.goOut(lib); check(desk.link == nil, "and goes when you clear it")

        // Dropping on the page
        print("        AVIF, JPEG 2000 written:", write("d.avif", "public.avif"), write("e.jp2", "public.jpeg-2000"))
        studio.newComposition()
        let drops = ["a.psd", "b.heic", "c.svg", "d.webp", "turned.jpg", "zine.pdf", "d.avif", "e.jp2"].filter { FileManager.default.fileExists(atPath: file($0).path) }
        PageDrop.files(drops.map { NSItemProvider(object: file($0) as NSURL) }, lib: lib, studio: studio)
        spin(8) { studio.comp.layers.count >= drops.count }
        check(studio.comp.layers.count == drops.count && drops.count >= 7, "files dropped on the page are on it: \(studio.comp.layers.count) of \(drops)")
        let raw = NSItemProvider(); raw.suggestedName = "from a browser"
        raw.registerDataRepresentation(forTypeIdentifier: "public.jpeg", visibility: .all) { done in done(try? Data(contentsOf: file("turned.jpg")), nil); return nil }
        PageDrop.files([raw], lib: lib, studio: studio); spin(5) { studio.comp.layers.count > drops.count }
        check(studio.comp.layers.count == drops.count + 1, "so is a picture dragged from another app")
        StudioActions.addFile(file("letter.txt"), lib: lib, studio: studio); check(lib.errorMessage != nil, "what isn't a picture is said"); lib.errorMessage = nil
    }

    /// `--look-test <scratch>`: opens a disc, an issue, one page, a collection and something that isn't there, and fetches covers. Goes online.
    @MainActor static func lookTest(base: String) {
        AssetStore.overrideBase = URL(fileURLWithPath: base, isDirectory: true)
        _ = NSApplication.shared
        setvbuf(stdout, nil, _IOLBF, 0)
        let keys = ["lastRoot", "lastRemote", "lastFiles"], saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        var bad = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ok    " : "  FAIL  ", what); if !ok { bad += 1 } }
        func spin(_ s: Double, until done: () -> Bool) { let end = Date().addingTimeInterval(s); while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        let lib = Library(), desk = Desk(remembers: false), dg = Digger.shared, co = Covers.shared
        dg.remembers = false; dg.only([])
        func go(_ l: String) -> Double { let t = Date(); desk.lookInside(l, lib: lib); spin(40) { desk.fetching == nil && !lib.isScanning }; return Date().timeIntervalSince(t) }
        var t = go("https://archive.org/details/html-clipart-CD")
        check(desk.inside && desk.link == "https://archive.org/details/html-clipart-CD" && !desk.waiting(lib), "the link stays in the box")
        check(desk.inside && lib.items.count > 100, String(format: "a disc: %@, %d pictures in %.1f s", lib.discTitle, lib.items.count, t))
        t = go("archive.org/details/pyongyang_times_2021.08.21")
        check(desk.large?.issue == true && desk.large?.item.page?.leaf == 0 && lib.opened == .archive("html-clipart-CD"), String(format: "an issue opens over what was there, %.1f s", t)); desk.large = nil
        t = go("https://archive.org/details/pyongyang_times_2021.08.21/page/n3/mode/2up")
        check(desk.large?.issue == false && desk.large?.item.page?.leaf == 3, "a link to a page opens that page"); desk.large = nil
        t = go("https://archive.org/details/zines")
        check(desk.pile?.collections == ["zines"] && desk.pile?.kind == .pages, String(format: "a collection becomes a pile: %@ %.1f s", desk.pile?.name ?? "-", t)); desk.pile = nil
        t = go("https://archive.org/details/photoclipart"); check(desk.pile?.kind == .discs, "a collection of discs, a pile of discs: \(desk.pile?.name ?? "-")"); desk.pile = nil
        t = go("https://archive.org/details/nosuchitem-zzqx"); check(lib.errorMessage != nil, "what isn't there is said: \(lib.errorMessage ?? "-")"); lib.errorMessage = nil
        func covers(_ p: [String], _ w: [String]) -> Double { let t = Date(); co.look(dg.piles.filter { p.contains($0.id) }, w, delay: 0); spin(40) { !co.busy }; return Date().timeIntervalSince(t) }
        t = covers(["clipart", "zines", "magazines", "catalogues"], [])
        check(co.list.count > 25 && Set(co.list.map(\.what)).count == 4, String(format: "%d covers in %.1f s, taking turns: %@", co.list.count, t, co.list.prefix(9).map(\.line).joined(separator: " | ")))
        let n = co.list.count; co.next(); spin(40) { !co.busy }; check(co.list.count > n && Set(co.list.map(\.id)).count == co.list.count, "scrolling brings more, none twice: \(co.list.count)")
        t = covers(["clipart", "zines"], ["punk", "corel gallery"]); check(!co.list.isEmpty, "with words: \(co.list.prefix(5).map(\.title))")
        _ = covers(["zines"], ["qqzzxxyy"]); check(co.list.isEmpty && co.note != nil, "nothing found is said: \(co.note ?? "-")")
        _ = covers([], []); check(co.note == "Tick where to look.", "no pile ticked")
        for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } }
        print(bad == 0 ? "all fine" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
    }

    /// Part of `--shell-test`: broken and lying files, made here. Each must be refused, and none may stop the app or fill its memory.
    static func damageTest(_ check: (Bool, String) -> Void) {
        let fm = FileManager.default, dir = AssetStore.baseDirectory.appendingPathComponent("damage", isDirectory: true)
        try? fm.removeItem(at: dir); try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> min(63, 8 * $0)) } }
        /// Numbers in a row, each as so many bytes: [value, bytes, value, bytes…].
        func row(_ n: [Int]) -> [UInt8] { stride(from: 0, to: n.count, by: 2).flatMap { le(n[$0], n[$0 + 1]) } }
        func deflated(_ d: Data) -> Data { ((try? (d as NSData).compressed(using: .zlib)) ?? NSData()) as Data }

        // ZIPs
        func zip(_ name: String, _ body: Data, method: Int = 8, claims: Int, large: Bool = false) -> URL {
            let n = Array("A.GIF".utf8), max32 = 0xFFFF_FFFF
            var z = Data(row([0x04034B50, 4, 20, 2, 0, 2, method, 2, 0, 8, body.count, 4, large ? max32 : claims, 4, n.count, 2, 0, 2]))
            z += n; z += body
            let start = z.count, extra: [UInt8] = large ? row([1, 2, 24, 2, claims, 8, body.count, 8, 0, 8]) : []
            z += row([0x02014B50, 4, 20, 2, 20, 2, 0, 2, method, 2, 0, 8, large ? max32 : body.count, 4, large ? max32 : claims, 4])
            z += row([n.count, 2, extra.count, 2, 0, 10, large ? max32 : 0, 4]); z += n; z += extra
            let size = z.count - start, at = z.count
            if large {
                z += row([0x06064B50, 4, 44, 8, 45, 2, 45, 2, 0, 8, 1, 8, 1, 8, size, 8, start, 8])
                z += row([0x07064B50, 4, 0, 4, at, 8, 1, 4])
            }
            z += row([0x06054B50, 4, 0, 4, large ? 0xFFFF : 1, 2, large ? 0xFFFF : 1, 2, large ? max32 : size, 4, large ? max32 : start, 4, 0, 2])
            let u = dir.appendingPathComponent(name); try? z.write(to: u); return u
        }
        func opened(_ u: URL, prefix: Int? = nil) -> Data? {
            guard let (e, shift) = try? ZipArchive.entries(at: u), e.count == 1 else { return nil }
            return try? ZipArchive.extract(e[0], shift: shift, from: u, prefix: prefix)
        }
        let words = Data((0..<5000).map { UInt8($0 % 50) }), tight = deflated(words)
        check(opened(zip("good.zip", tight, claims: 5000)) == words && opened(zip("stored.zip", words, method: 0, claims: 5000)) == words, "ordinary ZIPs open")
        check(opened(zip("good.zip", tight, claims: 5000), prefix: 100) == words.prefix(100), "and only their first bytes, when that is enough")
        check(opened(zip("large.zip", tight, claims: 5000, large: true)) == words, "so do ZIPs written the way large ones are (ZIP64)")
        check(opened(zip("liar.zip", tight, claims: 200_000_000)) == nil && opened(zip("giant.zip", Data(count: 400_000), claims: 400_000_000)) == nil, "a ZIP that claims to hold far too much is refused")

        // Packed text
        func gz(_ body: Data, _ claims: Int) -> Data { var d = Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3]); d += body; d += row([0, 4, claims, 4]); return d }
        check(Scans.gunzip(gz(tight, 5000)) == words && Scans.gunzip(gz(tight, 100_000_000)) == nil && Scans.gunzip(gz(tight, 0xFFFF_FFFF)) == nil, "packed text opens, unless its size is a lie")

        // Old pictures
        func pcx(_ w: Int, _ h: Int, bits: Int = 8, planes: Int = 1, line: Int) -> Data {
            var d = [UInt8](repeating: 1, count: 128 + 64); d[0] = 10; d[1] = 5; d[2] = 1; d[3] = UInt8(bits); d.replaceSubrange(4..<12, with: row([0, 4, w - 1, 2, h - 1, 2])); d[65] = UInt8(planes); d.replaceSubrange(66..<68, with: le(line, 2)); return Data(d)
        }
        check(PCXDecoder.decode(pcx(8, 8, line: 8))?.width == 8 && PCXDecoder.decode(pcx(8, 8, planes: 3, line: 8)) != nil, "PCX pictures open")
        check([pcx(8, 8, planes: 255, line: 8), pcx(8, 8, bits: 0, line: 8), pcx(8000, 8000, planes: 4, line: 65535)].allSatisfy { PCXDecoder.info($0) == nil && PCXDecoder.decode($0) == nil }, "but not with an impossible header")
        func film(_ w: Int, _ h: Int, _ chunk: [UInt8]) -> Data {
            var d = [UInt8](repeating: 0, count: 128); d[4] = 0x12; d[5] = 0xAF; d[6] = 1; d.replaceSubrange(8..<12, with: row([w, 2, h, 2]))
            d += row([22 + chunk.count, 4, 0xF1FA, 2, 1, 2, 0, 8, 6 + chunk.count, 4, 7, 2]); d += chunk
            return Data(d)
        }
        check(FlicDecoder.info(film(65535, 65535, [])) == nil && FlicDecoder(data: film(65535, 65535, [])) == nil, "a film that claims four billion points is refused")
        check(FlicDecoder(data: film(8, 8, [1, 0, 1, 0x80]))?.nextFrame() != nil, "a film that was cut off shows what there is")
        func wmf(_ kind: Int, _ body: [UInt8]) -> Data {
            Data(row([0x9AC6CDD7, 4, 0, 2, 0, 4, 100, 2, 100, 2, 96, 2, 0, 6, 1, 2, 9, 2, 0x300, 2, 0, 12, 3 + body.count / 2, 4, kind, 2]) + body)
        }
        check([wmf(0x02FB, [10, 0]), wmf(0x02FA, []), wmf(0x02FC, [0, 0]), wmf(0x0209, []), wmf(0x0F43, [0, 0]), wmf(0x0538, [255, 255])].allSatisfy { WMFRenderer.rasterize($0) != nil }, "drawings that were cut off show what there is")
        func eps(_ s: String) -> Data { Data(("%!PS-Adobe-2.0 EPSF-1.2\n" + s).utf8) }
        check(EPSPreview.epsi(eps("%%BeginPreview: 8 1 1 1\n% FF\n%%EndPreview\n")) != nil, "an EPS shows its small preview")
        check(["9223372036854775807 2 8 1", "4611686018427387904 4 8 1", "16000 16000 8 1"].allSatisfy { EPSPreview.epsi(eps("%%BeginPreview: \($0)\n% FF\n%%EndPreview\n")) == nil }, "but not one larger than any screen")
        func drawing(_ box: String, _ steps: String) -> CGImage? { IllustratorFile.draw(eps("%%Creator: Adobe Illustrator 88\n%%BoundingBox: \(box)\n%%EndSetup\n\(steps)\n0 0 m 50 50 L 0 50 L f\n%%Trailer\n")) }
        check(["nan nan nan nan", "0 0 inf inf", "0 0 1e300 1"].allSatisfy { drawing($0, "") == nil } && drawing("0 0 100 100", "1e300 J nan j inf w 1e300 1e300 m") != nil, "nor a drawing whose size is no number")
        check(SVGPicture.size(Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="1e30" height="1e30"/>"#.utf8)).map { $0.width < 1_000_000 } ?? true, "nor one the size of a planet")
        check(ICODecoder.decode(Data(row([0, 2, 1, 2, 1, 2, 16, 1, 16, 1, 0, 2, 1, 2, 8, 2, 1, 4, 22, 4, 0x89, 1]))) == nil, "nor an icon of one byte")

        // Discs
        func disc(_ d: Data) -> [DiscImage.File]? { (try? DiscImage(url: dir, bytes: { d.subdata(in: min($0.lowerBound, d.count)..<min($0.upperBound, d.count)) }))?.files() }
        var mac = Data(count: 80_000); mac.replaceSubrange(1024..<1026, with: [0x48, 0x2B]); mac.replaceSubrange(1064..<1068, with: [255, 255, 255, 255]); mac.replaceSubrange(1312..<1320, with: [UInt8](repeating: 255, count: 8))
        check(disc(mac)?.isEmpty == true, "a Macintosh disc with impossible numbers is empty")
        var floppy = Data(count: 100 * 512); floppy.replaceSubrange(11..<24, with: row([512, 2, 1, 1, 1, 2, 1, 1, 16, 2, 100, 2, 0xF0, 1, 1, 2]))
        var inside: [UInt8] = []
        for n in 0..<16 { inside += Array("LOOP\(n)      ".utf8.prefix(11)); inside += row([0x10, 1, 0, 14, 2, 2, 0, 4]) }
        for at in [1024, 1536] { floppy.replaceSubrange(at..<(at + 512), with: inside) }        // the first folder, and the one it leads to, which leads to itself
        floppy.replaceSubrange(515..<518, with: [0xFF, 0x0F, 0])
        check(disc(floppy)?.isEmpty == true, "a floppy with a folder inside itself comes to an end")

        // Addresses
        let ok = ["https://archive.org/x", "https://ia800.us.archive.org/1/items/x"], not = ["http://archive.org/x", "https://archive.org.example.com/", "https://evilarchive.org/", "https://me:you@ia1.archive.org/", "https://ia1.archive.org:8080/", "file:///etc/hosts"]
        check(ok.allSatisfy { ArchiveOrg.trusted(URL(string: $0)) } && !not.contains { ArchiveOrg.trusted(URL(string: $0)) } && !ArchiveOrg.trusted(nil), "only archive.org itself is trusted")
        let rows = ArchiveOrg.parseListing(["//archive.org/download/a/b.iso/C.GIF", "https://example.com/D.GIF", "http://127.0.0.1/E.GIF"].map { "<tr><td><a href=\"\($0)\">\(($0 as NSString).lastPathComponent)</a><td><td>1994-01-01 10:00<td id=\"size\">12</tr>" }.joined())
        check(rows.map(\.path) == ["C.GIF"], "a disc's list leads nowhere else: \(rows.map(\.path))")

        // Saving two discs with one title
        func save(_ id: String, _ title: String) -> String { let u = Library.home(for: RemoteDisc(identifier: id, title: title), in: dir); return u.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL ? u.lastPathComponent : "outside" }
        check(save("one", "Clip Art") == "Clip Art" && save("two", "Clip Art") == "Clip Art (two)" && save("one", "Clip Art") == "Clip Art" && save("two", "Clip Art") == "Clip Art (two)", "two discs with one title get a folder each, and find it again")
        check(save("dots", "../..") == "-.." && save("none", "..") == "none", "a title can't lead out of Downloads")
        var raw = Data()
        for n in 0..<4 { raw += row([0, 1, -1, 10, 0, 2, 2, 1, n, 1, 1, 1]); raw += Data(repeating: UInt8(n), count: 2048); raw += Data(count: 288) }
        let bin = dir.appendingPathComponent("disc.bin"), iso = dir.appendingPathComponent("disc.iso"); try? raw.write(to: bin); try? words.write(to: iso)
        let plain = try? DiscImage.plain(bin)
        check(plain?.lastPathComponent == "disc 2.iso" && (try? Data(contentsOf: iso)) == words && plain.flatMap { try? Data(contentsOf: $0) }?.count == 4 * 2048
              && !((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).contains { $0.hasSuffix(".part") }, "a raw copy leaves the disc image beside it alone, and nothing half done")
        check((try? DiscImage.plain(bin))?.lastPathComponent == "disc 2.iso" && !fm.fileExists(atPath: dir.appendingPathComponent("disc 3.iso").path), "the same disc again makes no second copy")
    }

    /// `--disc-test <scratch> <archive.org item> <word>`: opens a disc online, checks that its pictures can be read, looks through it and searches it. Goes online.
    @MainActor static func discTest(base: String, id: String, word: String) {
        AssetStore.overrideBase = URL(fileURLWithPath: base, isDirectory: true)
        _ = NSApplication.shared
        setvbuf(stdout, nil, _IOLBF, 0)
        let keys = ["lastRoot", "lastRemote", "lastFiles"], saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        func spin(_ s: Double, until done: () -> Bool) { let end = Date().addingTimeInterval(s); while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        let lib = Library(), desk = Desk(remembers: false), t = Date()
        func at() -> String { String(format: "%5.1f s ", Date().timeIntervalSince(t)) }
        Digger.shared.remembers = false; Digger.shared.only([])
        desk.lookInside("https://archive.org/details/" + id, lib: lib)
        spin(60) { desk.fetching == nil && (lib.remote != nil || lib.errorMessage != nil) && !lib.isScanning }
        guard let d = lib.remote else { print(at(), "FAIL  ", lib.errorMessage ?? "nothing opened"); exit(1) }
        print(at(), "“\(d.title)”: \(lib.items.count) pictures, \(d.inside) files on the disc, sealed \(d.sealed), kinds \(Dictionary(grouping: lib.items, by: \.format.rawValue).mapValues(\.count)), zips \(d.entries.filter { $0.path.lowercased().hasSuffix(".zip") }.count)")
        print("        ", d.entries.filter { $0.container != nil }.prefix(4).map(\.path))
        print(at(), lib.filtered.count * 10 >= lib.items.count * 8 ? "ok    " : "FAIL  ", "the wall opens with \(lib.filtered.count) of \(lib.items.count), \(lib.sidebar), link \(desk.link ?? "-")")
        lib.lookThrough()
        spin(2) { lib.looking != nil }
        spin(45) { lib.looking == nil }
        print(at(), "looked through:", lib.looking ?? "all of it")
        let there = lib.items.filter(\.isLocal), some = there.shuffled().prefix(40)
        let good = some.filter { i in (try? i.loadData()).flatMap(i.decode) != nil }.count
        print(at(), good * 10 >= some.count * 8 && !some.isEmpty ? "ok    " : "FAIL  ", "\(there.count) are here; \(good) of \(some.count) open as pictures")
        spin(5) { lib.isAnalyzing }; spin(40) { !lib.isAnalyzing && lib.meaningReady }
        lib.sidebar = .all; lib.searchText = word; spin(4) { lib.meaningQuery?.text == word }; spin(0.5) { false }
        print(at(), lib.filtered.isEmpty ? "FAIL  " : "ok    ", "“\(word)”: \(lib.filtered.count) pictures, \(lib.filtered.prefix(8).map(\.name))")
        if let i = lib.filtered.first {
            print("        ", i.name, lib.readings(i)?.shows ?? [], lib.readings(i)?.ideas ?? [], "opposite:", lib.opposite(i))
            // What the wall shows, to look at.
            for turn in 0..<2 {
            if turn == 1 { lib.explore(from: i, .oppositeOf); spin(0.5) { false }; print("         opposite of \(i.name):", lib.filtered.prefix(8).map { "\($0.name) \(lib.readings($0)?.shows.first ?? "")" }) }
            let out = URL(fileURLWithPath: base).appendingPathComponent("\(id)\(turn).png"), list = Array(lib.filtered.prefix(24)), side = 150
            let c = CGContext(data: nil, width: side * 8, height: side * 3, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: side * 8, height: side * 3))
            for (n, i) in list.enumerated() {
                guard let g = (try? i.loadData()).flatMap(i.decode) else { continue }
                let f = min(140 / Double(g.width), 140 / Double(g.height)), w = Double(g.width) * f, h = Double(g.height) * f
                c.draw(g, in: CGRect(x: Double(n % 8 * side) + (150 - w) / 2, y: Double((2 - n / 8) * side) + (150 - h) / 2, width: w, height: h))
            }
            if let g = c.makeImage(), let o = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil) { CGImageDestinationAddImage(o, g, nil); CGImageDestinationFinalize(o) }
            }
        }
        for (k, v) in zip(keys, saved) { if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) } }
        exit(0)
    }
}
