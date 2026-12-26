import Foundation
import CoreText
import CoreGraphics

// The fonts on this Mac, sorted for slogans: what each one looks like, which can write the words, which you kept.

enum FontKind: String, CaseIterable, Codable {
    case serif, sans, display, ornamental
    var title: String { self == .sans ? "SANS SERIF" : rawValue.uppercased() }
    var name: String { self == .sans ? "sans serif" : rawValue }
}

struct FontFace: Hashable, Sendable {
    let ps: String              // PostScript name, what pages and Pixelmator use
    let style: String           // "Bold", "Condensed Black"
    let weight: Double          // 0 thin … 10 black
    let slanted: Bool
}

struct FontFamily: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let kind: FontKind
    let faces: [FontFace]       // light to heavy, upright before slanted
    let main: FontFace          // the one the list shows: the heaviest upright one, as posters want it
    let letters: CharacterSet
    let foreign: Bool           // made for another alphabet; its English letters are borrowed from a font you have anyway
}

@MainActor
final class FontBook: ObservableObject {
    static let shared = FontBook()
    enum Shelf: Hashable { case yours, all, kind(FontKind) }

    @Published private(set) var families: [FontFamily] = []
    @Published private(set) var kept: [String] = []         // PostScript names, in the order you kept them
    @Published var shelf: Shelf = .all
    private(set) var byFace: [String: FontFamily] = [:]
    private var started = false

    private var url: URL { AssetStore.baseDirectory.appendingPathComponent("fonts.json") }

    init() { if let d = try? Data(contentsOf: url), let k = try? JSONDecoder().decode([String].self, from: d) { kept = k } }

    /// Reads the fonts once, off the main thread. Installing a font brings it in the next time the list opens.
    func load() {
        let names = CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []
        guard !started || names.count != known else { return }
        started = true; known = names.count
        Task.detached(priority: .userInitiated) {
            let f = FontSort.families(names)
            await MainActor.run {
                self.byFace = Dictionary(f.flatMap { x in x.faces.map { ($0.ps, x) } }, uniquingKeysWith: { a, _ in a })
                self.families = f
            }
        }
    }
    private var known = 0

    struct Row: Identifiable, Equatable {
        var id: String { family.name + "|" + (single ? face.ps : "") }
        let family: FontFamily, face: FontFace
        var single = false          // on YOURS every kept face has its own line
        static func == (a: Row, b: Row) -> Bool { a.id == b.id && a.face == b.face }
    }

    /// The fonts of a shelf that can write these words. `current`: the face the slogan has now.
    func rows(_ shelf: Shelf, for text: String, current: String?) -> [Row] {
        let able = able(text)
        if shelf == .yours {
            let ok = Set(able.map(\.name))
            return kept.compactMap { ps in
                guard let f = byFace[ps], ok.contains(f.name), let face = f.faces.first(where: { $0.ps == ps }) else { return nil }
                return Row(family: f, face: face, single: true)
            }
        }
        return able.filter { f in if case .kind(let k) = shelf { return f.kind == k }; return true }.map { f in
            Row(family: f, face: f.faces.first { $0.ps == current } ?? f.faces.first { kept.contains($0.ps) } ?? f.main)
        }
    }

    func able(_ text: String) -> [FontFamily] {
        let need = CharacterSet(charactersIn: text).subtracting(.whitespacesAndNewlines)
        let english = text.unicodeScalars.allSatisfy { $0.value < 0x250 || (0x2000..<0x2070).contains($0.value) }
        return families.filter { $0.letters.isSuperset(of: need) && !(english && $0.foreign) }
    }

    func keep(_ ps: String) {
        if let i = kept.firstIndex(of: ps) { kept.remove(at: i) } else { kept.append(ps) }
        try? FileManager.default.createDirectory(at: AssetStore.baseDirectory, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(kept) { try? d.write(to: url, options: .atomic) }
    }
}

/// Sorting the fonts is the app's job. Known names come from a list made by eye; the rest by what the font says
/// about itself, and when it says nothing, by the shapes of its letters.
enum FontSort {
    static func families(_ names: [String]) -> [FontFamily] {
        let names = names.filter { !$0.hasPrefix(".") }, all = Set(names)
        // Some families are cut up by weight ("Montserrat Black"). They belong together.
        var groups: [String: [String]] = [:]
        for n in names { groups[home(n, in: all), default: []].append(n) }
        return groups.compactMap { name, parts in family(name, parts.sorted()) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static let weights: [(String, Double)] = [
        ("hairline", 0.5), ("extralight", 2), ("extra light", 2), ("ultralight", 2), ("ultra light", 2), ("exlight", 2), ("thin", 1), ("light", 3),
        ("semibold", 7), ("semi bold", 7), ("demibold", 7), ("demi", 7), ("extrabold", 9), ("extra bold", 9), ("ultrabold", 9), ("ultra bold", 9),
        ("extrablack", 10.5), ("extra black", 10.5), ("black", 10), ("heavy", 9.5), ("ultra", 9.5), ("bold", 8), ("medium", 6), ("book", 4.5), ("regular", 5), ("roman", 5)]

    static func home(_ n: String, in all: Set<String>) -> String {
        let l = n.lowercased()
        for (w, _) in weights where l.hasSuffix(" " + w) {
            let base = String(n.dropLast(w.count + 1))
            if all.contains(base) { return base }
        }
        return n
    }

    private static func family(_ name: String, _ parts: [String]) -> FontFamily? {
        guard !unusable.contains(name), !name.hasPrefix("Chartwell"), !name.lowercased().contains("icon") else { return nil }
        var faces: [FontFace] = [], fonts: [String: CTFont] = [:]
        for part in parts {
            let d = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: part] as CFDictionary)
            for m in CTFontDescriptorCreateMatchingFontDescriptors(d, nil) as? [CTFontDescriptor] ?? [] {
                guard let ps = CTFontDescriptorCopyAttribute(m, kCTFontNameAttribute) as? String, !ps.hasPrefix("."), fonts[ps] == nil else { continue }
                let f = CTFontCreateWithFontDescriptor(m, 100, nil)
                var style = CTFontDescriptorCopyAttribute(m, kCTFontStyleNameAttribute) as? String ?? ""
                if part != name { let w = part.dropFirst(name.count).trimmingCharacters(in: .whitespaces); if !style.lowercased().contains(w.lowercased()) { style = style == "Regular" || style.isEmpty ? w : w + " " + style } }
                let traits = CTFontCopyTraits(f) as? [CFString: Any], n = style.lowercased()
                let said = weights.first { n.contains($0.0) }?.1
                let w = said ?? 5 + (traits?[kCTFontWeightTrait] as? Double ?? 0) * 7
                let t = CTFontGetSymbolicTraits(f)
                faces.append(FontFace(ps: ps, style: style, weight: w, slanted: t.contains(.traitItalic) || n.contains("italic") || n.contains("oblique")))
                fonts[ps] = f
            }
        }
        faces.sort { ($0.slanted ? 1 : 0, $0.weight, $0.style.count, $0.style) < ($1.slanted ? 1 : 0, $1.weight, $1.style.count, $1.style) }
        let up = faces.filter { !$0.slanted }, pool = up.isEmpty ? faces : up
        guard let top = pool.map(\.weight).max(), let main = pool.first(where: { $0.weight == top }), let font = fonts[main.ps] else { return nil }
        let letters = CTFontCopyCharacterSet(font) as CharacterSet
        guard letters.isSuperset(of: CharacterSet(charactersIn: "abeinorstABEINORST")) else { return nil }
        guard let kind = known[name] ?? (isSymbols(font) ? nil : declared(font, name) ?? shape(font)) else { return nil }
        return FontFamily(name: name, kind: kind, faces: faces, main: main, letters: letters, foreign: foreign(name))
    }

    /// Symbols, or letters that only pretend to be there.
    private static let unusable: Set<String> = ["Apocalypse Now", "Aero Font One Swash", "Apple Symbols", "Apple Color Emoji", "Apple Braille", "GB18030 Bitmap", "LastResort"]

    private static func foreign(_ n: String) -> Bool {
        if n.hasSuffix(" MN") && n != "Windsor MN" || n.hasSuffix(" MT") && n.contains("Devanagari") { return true }
        return ["Adobe Arabic", "Adobe Devanagari", "Adobe Fan Heiti", "Adobe Fangsong", "Adobe Gothic Std", "Adobe Hebrew", "Adobe Heiti", "Adobe Kaiti", "Adobe Ming", "Adobe Myungjo", "Adobe Naskh",
                "Adobe Song", "Apple SD Gothic", "AppleGothic", "AppleMyungjo", "Ayuthaya", "Euphemia", "Heiti", "Hiragino", "InaiMathi", "Kefa", "Kohinoor", "Kozuka", "Krungthep", "Mukta", "Myriad Arabic", "Myriad Hebrew",
                "Noto Sans ", "Noto Serif ", "PingFang", "Plantagenet", "STSong", "STHeiti", "STFangsong", "STKaiti", "Sathu", "Shree Devanagari", "Silom", "Songti", "Kaiti", "Sukhumvit", "Thonburi", "STIX Two Math", "Arial Unicode"]
            .contains { n.hasPrefix($0) }
    }

    // Looked at one by one: fonts that say nothing about themselves, or something wrong.
    private static let known: [String: FontKind] = {
        var d: [String: FontKind] = [:]
        func put(_ k: FontKind, _ s: String) { for n in s.components(separatedBy: ", ") { d[n] = k } }
        put(.serif, "Acta, Belwe, Bodoni Moda, Flange BQ, Friz, Granjon, Inknut Antiqua, ITC Quorum Std, ITC Serif Gothic Std, Klarissa, Klarissa Contour, Libre Baskerville, Museo, Nueva Std, OPTINaval, Rosan, Windsor MN, Ziggurat, Charlemagne Std, Trajan Pro, Copperplate, Luminari")
        put(.sans, "Arkiv, Attila Sans Classic, Attila Sans Sharp, BPreplay, BS Gates, Chivo, Cooper Hewitt, Favorit Bold Expanded, Geogrotesque, Geogrotesque Comp, Geogrotesque Cond, Geometry Soft Pro, Montserrat, Montserrat Alternates, Museo Sans, OPTIUniversSixtySeven, PT Mono, Porpora, Radiant Bold Condensed, Syne, Syne Mono Diakritika SK, OCR A Std")
        put(.display, "AT Computer Std, Aero Font One, AquilineTwo, BONES, BOOTLE, BellBottom.Laser, Birch Std, Bundy Yellow, Chalkduster, Coca Cola ii, Cornered, Cowboy Hippie Pro, Diarrhea G, Faltura Alien, Faster One, Floydian, Furore, FuturaPress, Germania One, Giant Head OT, Giant Head Two OT, Gorillaz1, GreatLakesNF, Gremlins, Hangover Brush Demo, Herculanum, Hobo Std, Jersey M54, Korga, Lady Starlight, Lithos Pro, MATRIX, Matrix Code NFI, Metal Lord, Milkshake, Molot, My Font, Oasis, Omen, Onyx, Papyrus, Party LET, Pastor of Muppets, Peignot, Phosphate, Poplar Std, Ribes, Savoye LET, Shrikhand, Spin Cycle OT, Stencil Std, Tekton Pro, Terminator Real NFI, Wizard Of The Moon, YEEZY TSTAR")
        put(.ornamental, "Academy Engraved LET, Blackoak Std, CCOverbyteOff, Carousel, Davison Americana CG, Griffin, Gunmetal, Helena, KJV1611, Klarissa Shadow, Mesquite Std, Mutlu, NewRocker, Rosewood Std, Spin Cycle 3D OT, Sportrop, Squealer Embossed, oakland hills 1991, Bodoni Ornaments")
        d["Bodoni Ornaments"] = nil
        return d
    }()

    /// What the font says about itself. Symbols are turned away by returning a kind only for letters.
    private static func declared(_ f: CTFont, _ name: String) -> FontKind? {
        let n = name.lowercased()
        if ["shadow", "outline", "inline", "engraved", "ornament", "fraktur", "blackletter", "embossed", "3d"].contains(where: n.contains) { return .ornamental }
        if ["script", "brush", "handwrit", "graffiti", "stencil"].contains(where: n.contains) { return .display }
        switch CTFontGetSymbolicTraits(f).rawValue >> 28 {
        case 1, 2, 3, 4, 5, 7: return .serif
        case 8: return .sans
        case 9, 10: return .display
        default: break
        }
        guard let t = CTFontCopyTable(f, CTFontTableTag(kCTFontTableOS2), []) as Data?, t.count > 42 else { return nil }
        let p = Array(t[(t.startIndex + 32)..<(t.startIndex + 42)])
        switch (p[0], p[1]) {
        case (2, 2...10): return .serif
        case (2, 11...15): return .sans
        case (3, _), (4, _): return .display
        default: return nil
        }
    }

    /// How often the shape rule agrees with the fonts whose kind we know. For the test.
    static func shapeScore(_ fs: [FontFamily]) -> (right: Int, of: Int, wrong: [String]) {
        var ok = 0, wrong: [String] = []
        for f in fs where !f.foreign { let g = shape(CTFontCreateWithName(f.main.ps as CFString, 100, nil)); if g == f.kind { ok += 1 } else { wrong.append("\(f.name): \(f.kind.name), guessed \(g?.name ?? "none")") } }
        return (ok, ok + wrong.count, wrong)
    }

    static func isSymbols(_ f: CTFont) -> Bool { CTFontGetSymbolicTraits(f).rawValue >> 28 == 12 }

    /// The letters themselves: outlined or many-pieced ones are ornamental, capitals only or slanted uneven ones display,
    /// and feet on the capital I make a serif.
    static func shape(_ f: CTFont) -> FontKind? {
        if isSymbols(f) { return nil }
        func path(_ c: Character) -> CGPath? {
            var u = Array(String(c).utf16), g = [CGGlyph](repeating: 0, count: 1)
            guard CTFontGetGlyphsForCharacters(f, &u, &g, 1) else { return nil }
            return CTFontCreatePathForGlyph(f, g[0], nil)
        }
        func pieces(_ p: CGPath) -> (Int, Int) { var m = 0, e = 0; p.applyWithBlock { e += 1; if $0.pointee.type == .moveToPoint { m += 1 } }; return (m, e) }
        guard let H = path("H"), let n = path("n"), !H.isEmpty, !n.isEmpty else { return .display }
        let a = pieces(H), b = pieces(n)
        if a.0 > 1 && b.0 > 1 { return .ornamental }
        if let x = path("a"), let X = path("A"), a.1 < 40, abs(x.boundingBox.height - X.boundingBox.height) < X.boundingBox.height * 0.08 { return .display }
        // How wide the left leg of the H is at its foot and its head, against a bit higher up.
        func leg(_ at: Double) -> Double {
            let r = H.boundingBox, y = r.minY + r.height * at
            var lo: Double?, hi = 0.0
            for i in 0...160 {
                let x = r.minX + r.width * Double(i) / 160
                if H.contains(CGPoint(x: x, y: y)) { if lo == nil { lo = x }; hi = x } else if lo != nil { break }
            }
            return lo.map { hi - $0 + r.width / 160 } ?? 0
        }
        let mid = leg(0.25), foot = max(leg(0.01), leg(0.03)), head = max(leg(0.99), leg(0.97))
        if foot > mid * 1.25 && head > mid * 1.25 && a.1 < 150 { return .serif }
        return a.1 > 40 || b.1 > 60 || CTFontGetSlantAngle(f) < -8 ? .display : .sans
    }
}
