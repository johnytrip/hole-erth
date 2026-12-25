import SwiftUI
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - Colors

struct RGBA: Codable, Hashable {
    var r, g, b: Double
    var a: Double = 1
    var cg: CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    var hex: String { String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255)) }
    var luminance: Double { r * 0.3 + g * 0.59 + b * 0.11 }
    init(r: Double, g: Double, b: Double, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    init(_ c: Color) {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
        r = n.redComponent; g = n.greenComponent; b = n.blueComponent; a = n.alphaComponent
    }
    init?(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard s.count == 6, let v = Int(s, radix: 16) else { return nil }
        r = Double(v >> 16 & 255) / 255; g = Double(v >> 8 & 255) / 255; b = Double(v & 255) / 255
    }
    static func hex(_ s: String) -> RGBA { RGBA(hex: s) ?? .white }
    static let paper = RGBA(r: 0.96, g: 0.94, b: 0.89)
    static let white = RGBA(r: 1, g: 1, b: 1)
    static let swatches: [RGBA] = [
        .paper, .white, .hex("#1C1C1E"), .hex("#ED5C45"), .hex("#FAC845"), .hex("#5C9E80"), .hex("#406BB8"), .hex("#F5B8C2"), .hex("#8C6B9E"),
    ]
}

/// A two-colour print look: dark parts become `ink`, light parts become `paper`.
/// Black-and-white line art (most 1990s clipart) recolours perfectly this way.
struct Duotone: Codable, Hashable {
    var ink: RGBA
    var paper: RGBA
}

struct EraLook: Identifiable, Hashable {
    let id: String
    let tone: Duotone
    let background: RGBA
    static let all: [EraLook] = [
        EraLook(id: "Antique", tone: Duotone(ink: .hex("#3B2A1A"), paper: .hex("#EFE3C8")), background: .hex("#E8DCC0")),
        EraLook(id: "50s", tone: Duotone(ink: .hex("#1F5F6B"), paper: .hex("#F7E1D7")), background: .hex("#F3D3C8")),
        EraLook(id: "60s", tone: Duotone(ink: .hex("#D7263D"), paper: .hex("#FFE66D")), background: .hex("#FFF4C2")),
        EraLook(id: "70s", tone: Duotone(ink: .hex("#5A3420"), paper: .hex("#E9A23B")), background: .hex("#F1D8A6")),
        EraLook(id: "80s", tone: Duotone(ink: .hex("#FF2E88"), paper: .hex("#1B1B3A")), background: .hex("#10102A")),
        EraLook(id: "90s", tone: Duotone(ink: .hex("#3A0CA3"), paper: .hex("#4CC9F0")), background: .hex("#E6F7FD")),
    ]
}

// MARK: - Paper

struct PaperSize: Identifiable, Hashable {
    let id: String
    let width: Double   // mm, portrait
    let height: Double
    static let all: [PaperSize] = [
        PaperSize(id: "A6", width: 105, height: 148), PaperSize(id: "A5", width: 148, height: 210),
        PaperSize(id: "A4", width: 210, height: 297), PaperSize(id: "A3", width: 297, height: 420),
        PaperSize(id: "A2", width: 420, height: 594), PaperSize(id: "A1", width: 594, height: 841),
        PaperSize(id: "B5", width: 176, height: 250), PaperSize(id: "B4", width: 250, height: 353),
        PaperSize(id: "Letter", width: 215.9, height: 279.4), PaperSize(id: "Legal", width: 215.9, height: 355.6),
        PaperSize(id: "Tabloid", width: 279.4, height: 431.8),
    ]
    static func named(_ id: String) -> PaperSize { all.first { $0.id == id } ?? all[2] }
    var label: String {
        let fmt: (Double) -> String = { $0.rounded() == $0 ? String(Int($0)) : String(format: "%.1f", $0) }
        return "\(id) · \(fmt(width)) × \(fmt(height)) mm"
    }
}

// MARK: - Model

/// A cell rectangle in the 3×3 guide grid.
struct GridRect: Codable, Hashable {
    var col, row, w, h: Int
    static func cell(_ c: Int, _ r: Int) -> GridRect { GridRect(col: c, row: r, w: 1, h: 1) }
}

struct AssetRef: Codable, Hashable {
    var key: String            // "<discKey>|<item id>" or "file|<path>"
    var name: String
    var itemID: String?
}

/// A picture on the page. Position and size are in millimetres; layers can overlap freely.
struct Layer: Codable, Identifiable, Hashable {
    var id = UUID()
    var asset: AssetRef
    var frame: CGRect          // mm, before rotation
    var rotation: Double = 0   // degrees clockwise
    var flipH = false
    var flipV = false
    var opacity: Double = 1
    var knockout = true        // make the white page behind old clipart transparent
    var trim = true
    var tone: Duotone?
    var locked = false
    var text: String?          // a slogan: words instead of a picture, moved and turned like one
    var font: String?          // its font, by PostScript name; none is the usual heavy condensed one

    var isText: Bool { text != nil }
    static func slogan(_ t: String, frame: CGRect) -> Layer { Layer(asset: AssetRef(key: "text", name: t, itemID: nil), frame: frame, text: t) }

    var cacheKey: String { "\(asset.key)|\(knockout)|\(trim)|\(tone.map { $0.ink.hex + $0.paper.hex } ?? "-")" }
}

struct Composition: Codable, Identifiable {
    var id = UUID()
    var name = "Untitled"
    var created = Date()
    var modified = Date()
    var paper = "A4"
    var landscape = false
    var background = RGBA.paper
    var margin = 12.0          // mm
    var gap = 4.0              // mm between grid cells
    var showGrid = true
    var snap = true
    var crisp = true
    private var slogan: String?        // pages made before slogans were layers had one, along the bottom
    var layers: [Layer] = []   // drawing order: last is on top
    var assets: [String: Data] = [:]   // embedded PNG of every picture used (originals stay untouched)
    var preview: Data?

    var size: CGSize {
        let p = PaperSize.named(paper)
        return landscape ? CGSize(width: p.height, height: p.width) : CGSize(width: p.width, height: p.height)
    }
    var usedKeys: Set<String> { Set(layers.map(\.asset.key)) }
    /// The slogans on the page, bottom to top.
    var slogans: [String] { layers.compactMap(\.text) }

    /// Room for a new slogan: as wide as the margins allow, at the bottom, or above the slogans already there.
    func sloganRect(_ t: String, at point: CGPoint? = nil) -> CGRect {
        let e = CompositionRenderer.extent(t), s = size
        let em = min((s.width - 2 * margin) / max(0.01, e.width), s.height * 0.16), w = e.width * em, h = (e.up + e.down) * em
        if let p = point { return CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h) }
        var r = CGRect(x: (s.width - w) / 2, y: s.height - margin - h, width: w, height: h)
        while let hit = layers.first(where: { $0.isText && $0.frame.insetBy(dx: 0, dy: 0.5).intersects(r) }) {
            r.origin.y = hit.frame.minY - h
            if r.minY < margin { return CGRect(x: r.minX, y: (s.height - h) / 2, width: w, height: h) }      // the page is full of words
        }
        return r
    }
    /// The one slogan of an older page becomes a layer, right where it was.
    var upgraded: Composition {
        guard let t = slogan?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return self }
        var c = self
        c.slogan = nil
        c.layers.append(.slogan(t, frame: c.sloganRect(t)))
        return c
    }
    var usedItemIDs: [String] { layers.compactMap(\.asset.itemID) }
    var isEmpty: Bool { layers.isEmpty }
    func index(_ id: UUID) -> Int? { layers.firstIndex { $0.id == id } }

    /// What the page looked like before its paper last changed, and right after.
    private struct Turned: Codable {
        var paper: String, landscape: Bool, shrunk: Double?
        var before: [UUID: CGRect], after: [UUID: CGRect]
    }
    private var turned: Turned?
    private var shrunk: Double?        // how much smaller than its own size the arrangement is, to fit this paper

    /// Another paper, or the same one turned. The arrangement moves as one piece, so nothing in it shifts.
    /// It gets smaller only when it wouldn't fit, and going back brings back exactly what was there.
    mutating func change(paper id: String, landscape wide: Bool) {
        let before = Dictionary(uniqueKeysWithValues: layers.map { ($0.id, $0.frame) }), old = size
        let left = (paper, landscape, shrunk)
        paper = id; landscape = wide
        if let t = turned, t.paper == id, t.landscape == wide, t.after == before {
            for i in layers.indices { layers[i].frame = t.before[layers[i].id]! }
            shrunk = t.shrunk
        } else {
            let page = CGRect(origin: .zero, size: old), new = size
            let grow = ((new.width * new.height) / (old.width * old.height)).squareRoot()      // A4 to A3: 1.41, turned: 1
            var k = grow / (shrunk ?? 1)
            // The part you can see has to stay on the page, and as far from the edge as it was.
            var seen = CGRect.null
            for l in layers {
                let a = l.rotation * .pi / 180, f = l.frame
                let w = abs(f.width * cos(a)) + abs(f.height * sin(a)), h = abs(f.width * sin(a)) + abs(f.height * cos(a))
                let r = CGRect(x: f.midX - w / 2, y: f.midY - h / 2, width: w, height: h).intersection(page)
                if !r.isNull { seen = seen.union(r) }
            }
            var dx = 0.0, dy = 0.0
            if !seen.isNull, seen.width > 0, seen.height > 0 {
                let edge = max(0, min(margin, seen.minX, seen.minY, old.width - seen.maxX, old.height - seen.maxY)) * grow
                k = min(k, (new.width - 2 * edge) / seen.width, (new.height - 2 * edge) / seen.height)
                func push(_ lo: Double, _ hi: Double, _ from: Double, _ to: Double) -> Double {
                    let a = to / 2 + (lo - from / 2) * k, b = to / 2 + (hi - from / 2) * k
                    return a < edge ? edge - a : b > to - edge ? to - edge - b : 0
                }
                dx = push(seen.minX, seen.maxX, old.width, new.width); dy = push(seen.minY, seen.maxY, old.height, new.height)
            }
            for i in layers.indices {
                let f = layers[i].frame
                layers[i].frame = CGRect(x: new.width / 2 + (f.minX - old.width / 2) * k + dx, y: new.height / 2 + (f.minY - old.height / 2) * k + dy,
                                         width: f.width * k, height: f.height * k)
            }
            shrunk = (shrunk ?? 1) * k / grow
        }
        turned = Turned(paper: left.0, landscape: left.1, shrunk: left.2, before: before, after: Dictionary(uniqueKeysWithValues: layers.map { ($0.id, $0.frame) }))
    }

    // Grid geometry (mm)
    func cellRect(_ r: GridRect) -> CGRect {
        let s = size
        let cw = (s.width - 2 * margin - 2 * gap) / 3, ch = (s.height - 2 * margin - 2 * gap) / 3
        return CGRect(x: margin + Double(r.col) * (cw + gap), y: margin + Double(r.row) * (ch + gap),
                      width: Double(r.w) * cw + Double(r.w - 1) * gap, height: Double(r.h) * ch + Double(r.h - 1) * gap)
    }
    func cell(at p: CGPoint) -> GridRect? {
        for r in 0..<3 { for c in 0..<3 where cellRect(.cell(c, r)).contains(p) { return .cell(c, r) } }
        return nil
    }
    /// Lines pictures snap to: page edges, margins, cell edges and centres.
    var snapLinesX: [Double] {
        var v: [Double] = [0, size.width, size.width / 2]
        for c in 0..<3 { let r = cellRect(.cell(c, 0)); v += [r.minX, r.maxX, r.midX] }
        return v
    }
    var snapLinesY: [Double] {
        var v: [Double] = [0, size.height, size.height / 2]
        for r in 0..<3 { let c = cellRect(.cell(0, r)); v += [c.minY, c.maxY, c.midY] }
        return v
    }
}

/// Picture size fitted inside a rectangle, keeping its proportions.
func fitted(_ image: CGSize, in r: CGRect, inset: Double = 0.94) -> CGRect {
    guard image.width > 0, image.height > 0 else { return r }
    let s = min(r.width / image.width, r.height / image.height) * inset
    let w = image.width * s, h = image.height * s
    return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
}

enum LayoutPreset: String, CaseIterable, Identifiable {
    case grid = "3 × 3 Grid", hero = "Hero + 5", bigTop = "Big Top + 3", columns = "3 Columns", rows = "3 Rows", single = "One Big"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .grid: return "square.grid.3x3"
        case .hero: return "square.grid.3x1.below.line.grid.1x2"
        case .bigTop: return "rectangle.split.1x2"
        case .columns: return "rectangle.split.3x1"
        case .rows: return "rectangle.split.1x2"
        case .single: return "square"
        }
    }
    var regions: [GridRect] {
        switch self {
        case .grid: return (0..<3).flatMap { r in (0..<3).map { GridRect.cell($0, r) } }
        case .hero: return [GridRect(col: 0, row: 0, w: 2, h: 2), .cell(2, 0), .cell(2, 1), .cell(0, 2), .cell(1, 2), .cell(2, 2)]
        case .bigTop: return [GridRect(col: 0, row: 0, w: 3, h: 2), .cell(0, 2), .cell(1, 2), .cell(2, 2)]
        case .columns: return (0..<3).map { GridRect(col: $0, row: 0, w: 1, h: 3) }
        case .rows: return (0..<3).map { GridRect(col: 0, row: $0, w: 3, h: 1) }
        case .single: return [GridRect(col: 0, row: 0, w: 3, h: 3)]
        }
    }
}

// MARK: - Processed pictures

/// Decoded, processed pictures (background removed, trimmed, recoloured), cached in memory.
final class CompositionImages: @unchecked Sendable {
    static let shared = CompositionImages()
    private let cache = NSCache<NSString, Box>()
    final class Box { let image: CGImage; var vector: VectorArt??; init(_ i: CGImage) { image = i } }

    private func box(_ l: Layer, _ comp: Composition) -> Box? {
        let k = l.cacheKey as NSString
        if let c = cache.object(forKey: k) { return c }
        guard let data = comp.assets[l.asset.key], let src = CGImageSourceCreateWithData(data as CFData, nil),
              var img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        if l.knockout { img = Imaging.knockout(img) }
        if l.trim { img = Imaging.trimmed(img) }
        if let t = l.tone { img = Imaging.duotone(img, ink: t.ink, paper: t.paper) }
        let b = Box(img)
        cache.setObject(b, forKey: k)
        return b
    }

    func image(_ l: Layer, in comp: Composition) -> CGImage? { box(l, comp)?.image }
    func nsImage(_ l: Layer, in comp: Composition) -> NSImage? {
        guard let cg = image(l, in: comp) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
    /// Exact pixel-for-pixel vector version, when the picture has few enough colours.
    func vector(_ l: Layer, in comp: Composition) -> VectorArt? {
        guard let b = box(l, comp) else { return nil }
        if let v = b.vector { return v }
        let v = VectorArt(b.image)
        b.vector = .some(v)
        return v
    }
}

/// Turns a low-colour bitmap into filled rectangles: every pixel stays exactly where it was,
/// but the result is true vector art that prints sharp at any size.
struct VectorArt {
    let width: Int, height: Int
    let shapes: [(color: RGBA, rects: [CGRect])]

    init?(_ img: CGImage, maxColors: Int = 32, maxRects: Int = 80_000) {
        guard let (px, w, h) = Self.rgba(img) else { return nil }
        width = w; height = h
        var colorIndex: [UInt32: Int] = [:]
        var colors: [RGBA] = []
        var rects: [[CGRect]] = []
        var open: [Int: (Int, Int, Int, Int)] = [:]   // key x0<<16|x1 per colour → (colorIdx, x0, x1, y0)
        var total = 0
        func close(_ run: (Int, Int, Int, Int), _ y: Int) {
            rects[run.0].append(CGRect(x: run.1, y: run.3, width: run.2 - run.1, height: y - run.3)); total += 1
        }
        for y in 0..<h {
            var current: [Int: (Int, Int, Int, Int)] = [:]
            var x = 0
            while x < w {
                let o = (y * w + x) * 4
                guard px[o + 3] >= 128 else { x += 1; continue }
                let key = UInt32(px[o]) << 16 | UInt32(px[o + 1]) << 8 | UInt32(px[o + 2])
                var x1 = x + 1
                while x1 < w {
                    let q = (y * w + x1) * 4
                    if px[q + 3] < 128 || (UInt32(px[q]) << 16 | UInt32(px[q + 1]) << 8 | UInt32(px[q + 2])) != key { break }
                    x1 += 1
                }
                let ci: Int
                if let c = colorIndex[key] { ci = c } else {
                    guard colors.count < maxColors else { return nil }
                    ci = colors.count; colorIndex[key] = ci
                    colors.append(RGBA(r: Double(px[o]) / 255, g: Double(px[o + 1]) / 255, b: Double(px[o + 2]) / 255)); rects.append([])
                }
                let runKey = ci << 40 | x << 20 | x1
                if let prev = open[runKey] { current[runKey] = prev; open[runKey] = nil }   // extend downwards
                else { current[runKey] = (ci, x, x1, y) }
                x = x1
            }
            for (_, run) in open { close(run, y) }
            open = current
            if total > maxRects { return nil }
        }
        for (_, run) in open { close(run, h) }
        shapes = colors.indices.map { (colors[$0], rects[$0]) }
    }

    private static func rgba(_ img: CGImage) -> ([UInt8], Int, Int)? {
        let w = img.width, h = img.height
        guard w * h <= 6_000_000, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let p = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // CGBitmapContext memory is top row first, matching our top-left coordinates.
        var buf = [UInt8](UnsafeBufferPointer(start: p, count: w * h * 4))
        for i in stride(from: 0, to: buf.count, by: 4) where buf[i + 3] > 0 && buf[i + 3] < 255 {   // un-premultiply
            let a = Double(buf[i + 3]) / 255
            buf[i] = UInt8(min(255, Double(buf[i]) / a)); buf[i + 1] = UInt8(min(255, Double(buf[i + 1]) / a)); buf[i + 2] = UInt8(min(255, Double(buf[i + 2]) / a))
        }
        return (buf, w, h)
    }

    var rectCount: Int { shapes.reduce(0) { $0 + $1.rects.count } }
}

// MARK: - Rendering & export

enum CompositionRenderer {
    static let pointsPerMM = 72.0 / 25.4

    /// Draws the page into a top-left-origin context where 1 unit = 1 mm.
    /// `vectors`: draw low-colour pictures as exact vector shapes (PDF).
    static func draw(_ comp: Composition, in ctx: CGContext, vectors: Bool = false) {
        ctx.setFillColor(comp.background.cg)
        ctx.fill(CGRect(origin: .zero, size: comp.size))
        ctx.interpolationQuality = comp.crisp ? .none : .high
        for l in comp.layers { drawLayer(l, comp, in: ctx, vectors: vectors) }
    }

    /// One picture, in the same top-left millimetre space as `draw`.
    static func drawLayer(_ l: Layer, _ comp: Composition, in ctx: CGContext, vectors: Bool = false, opacity: Bool = true) {
        if let t = l.text { drawText(t, l, comp, in: ctx, opacity: opacity); return }
        do {
            guard let img = CompositionImages.shared.image(l, in: comp) else { return }
            let f = l.frame
            ctx.saveGState()
            ctx.translateBy(x: f.midX, y: f.midY)
            ctx.rotate(by: l.rotation * .pi / 180)
            ctx.scaleBy(x: l.flipH ? -1 : 1, y: l.flipV ? -1 : 1)
            ctx.setAlpha(opacity ? l.opacity : 1)
            // Square pixels are for enlarging. A scan made smaller by skipping pixels would only turn ragged.
            let t = ctx.ctm, perMM = hypot(t.a, t.b)
            if comp.crisp, f.width * perMM < Double(img.width) { ctx.interpolationQuality = .high }
            if vectors, let v = CompositionImages.shared.vector(l, in: comp) {
                ctx.translateBy(x: -f.width / 2, y: -f.height / 2)
                ctx.scaleBy(x: f.width / Double(v.width), y: f.height / Double(v.height))
                for s in v.shapes {
                    ctx.setFillColor(s.color.cg)
                    ctx.fill(s.rects)
                }
            } else {
                ctx.scaleBy(x: 1, y: -1)   // images draw bottom-up
                ctx.draw(img, in: CGRect(x: -f.width / 2, y: -f.height / 2, width: f.width, height: f.height))
            }
            ctx.restoreGState()
        }
    }

    // MARK: Slogans

    static let sloganFonts = ["HelveticaNeue-CondensedBlack", "Impact", "Helvetica-Bold"]
    private struct Cut { let font: CTFont, up: Double, down: Double }
    private static var cuts: [String: Cut] = [:]
    private static let cutsLock = NSLock()
    /// A font at size 100 and its height over and under the baseline, looked up once.
    private static func cut(_ name: String?) -> Cut {
        cutsLock.lock(); defer { cutsLock.unlock() }
        if let c = cuts[name ?? ""] { return c }
        func exact(_ n: String) -> CTFont? { let f = CTFontCreateWithName(n as CFString, 100, nil); return (CTFontCopyPostScriptName(f) as String) == n ? f : nil }
        let c: Cut
        if let name, let f = exact(name) {
            // Fonts claim very different amounts of air. The box follows the letters themselves, the same for any words.
            let r = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(NSAttributedString(string: "HXbdfgjpqy", attributes: [.font: f])), .useGlyphPathBounds)
            c = r.isNull || r.height < 5 ? Cut(font: f, up: CTFontGetAscent(f) / 100, down: CTFontGetDescent(f) / 100) : Cut(font: f, up: r.maxY / 100 + 0.03, down: max(0, -r.minY / 100) + 0.03)
        } else {        // none chosen, or it isn't on this Mac
            let f = sloganFonts.lazy.compactMap(exact).first ?? CTFontCreateWithName("Helvetica-Bold" as CFString, 100, nil)
            c = Cut(font: f, up: CTFontGetAscent(f) / 100, down: CTFontGetDescent(f) / 100)
        }
        cuts[name ?? ""] = c
        return c
    }
    static func sloganFont(_ size: Double, _ name: String? = nil) -> CTFont { CTFontCreateCopyWithAttributes(cut(name).font, size, nil, nil) }
    static func sloganFontName(_ name: String? = nil) -> String { CTFontCopyPostScriptName(cut(name).font) as String }

    /// How big a line of words is at font size 1: its width, and its height over and under the baseline.
    static func extent(_ t: String, _ name: String? = nil) -> (width: Double, up: Double, down: Double) {
        let c = cut(name)
        return (CTLineGetTypographicBounds(line(t, size: 100, name), nil, nil, nil) / 100, c.up, c.down)
    }
    /// The font size of a slogan, from the height of its box. Millimetres.
    static func fontSize(_ l: Layer) -> Double { let e = extent(l.text ?? "", l.font); return l.frame.height / (e.up + e.down) }

    static func sloganColor(_ comp: Composition) -> CGColor {
        comp.background.luminance > 0.5 ? CGColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    }

    static func line(_ t: String, size: Double, _ name: String? = nil, color: CGColor? = nil) -> CTLine {
        var attrs: [NSAttributedString.Key: Any] = [.font: sloganFont(size, name)]
        if let color { attrs[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = color }
        return CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: attrs))
    }

    private static func drawText(_ t: String, _ l: Layer, _ comp: Composition, in ctx: CGContext, opacity: Bool) {
        let f = l.frame, size = fontSize(l), up = extent(t, l.font).up * size
        ctx.saveGState()
        ctx.translateBy(x: f.midX, y: f.midY)
        ctx.rotate(by: l.rotation * .pi / 180)
        ctx.scaleBy(x: l.flipH ? -1 : 1, y: l.flipV ? -1 : 1)
        ctx.setAlpha(opacity ? l.opacity : 1)
        ctx.translateBy(x: -f.width / 2, y: -f.height / 2 + up)
        ctx.scaleBy(x: 1, y: -1)   // text draws bottom-up
        ctx.textPosition = .zero
        CTLineDraw(line(t, size: size, l.font, color: sloganColor(comp)), ctx)
        ctx.restoreGState()
    }

    static func bitmap(_ comp: Composition, dpi: Double) -> CGImage? {
        let pxPerMM = dpi / 25.4
        let w = Int((comp.size.width * pxPerMM).rounded()), h = Int((comp.size.height * pxPerMM).rounded())
        guard w > 0, h > 0, w * h < 400_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: pxPerMM, y: -pxPerMM)
        draw(comp, in: ctx)
        return ctx.makeImage()
    }

    static func png(_ comp: Composition, dpi: Double) -> Data? {
        guard let img = bitmap(comp, dpi: dpi) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// Small preview for project lists.
    static func thumbnail(_ comp: Composition, longSide: Double = 240) -> Data? {
        png(comp, dpi: longSide / max(comp.size.width, comp.size.height) * 25.4)
    }

    /// PDF at the real paper size, low-colour pictures as vector shapes.
    static func pdf(_ comp: Composition) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: comp.size.width * pointsPerMM, height: comp.size.height * pointsPerMM)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, [kCGPDFContextTitle as String: comp.name] as CFDictionary) else { return Data() }
        ctx.beginPDFPage(nil)
        ctx.translateBy(x: 0, y: box.height); ctx.scaleBy(x: pointsPerMM, y: -pointsPerMM)
        draw(comp, in: ctx, vectors: true)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    /// SVG in millimetres. Low-colour pictures become vector paths; others are embedded PNGs.
    static func svg(_ comp: Composition) -> String {
        let s = comp.size
        func n(_ v: Double) -> String { String(format: "%.3f", v).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression) }
        var defs: [String] = [], body: [String] = []
        var images: [String: String] = [:]
        body.append("<rect width=\"\(n(s.width))\" height=\"\(n(s.height))\" fill=\"\(comp.background.hex)\"/>")
        func esc(_ t: String) -> String { t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        for l in comp.layers {
            if let t = l.text, let c = sloganColor(comp).components {
                let f = l.frame, size = fontSize(l), hex = RGBA(r: c[0], g: c.count > 2 ? c[1] : c[0], b: c.count > 2 ? c[2] : c[0]).hex
                body.append("<text transform=\"translate(\(n(f.midX)) \(n(f.midY))) rotate(\(n(l.rotation))) scale(\(l.flipH ? -1 : 1) \(l.flipV ? -1 : 1))\" y=\"\(n(-f.height / 2 + extent(t, l.font).up * size))\" "
                            + "text-anchor=\"middle\" opacity=\"\(n(l.opacity))\" font-family=\"\(sloganFontName(l.font)), \(CTFontCopyFamilyName(sloganFont(12, l.font)) as String), Impact, sans-serif\" font-size=\"\(n(size))\" fill=\"\(hex)\">\(esc(t))</text>")
                continue
            }
            guard let img = CompositionImages.shared.image(l, in: comp) else { continue }
            let f = l.frame
            let outer = "translate(\(n(f.midX)) \(n(f.midY))) rotate(\(n(l.rotation))) scale(\(l.flipH ? -1 : 1) \(l.flipV ? -1 : 1))"
            if let v = CompositionImages.shared.vector(l, in: comp) {
                let inner = "translate(\(n(-f.width / 2)) \(n(-f.height / 2))) scale(\(n(f.width / Double(v.width))) \(n(f.height / Double(v.height))))"
                var paths: [String] = []
                for shape in v.shapes {
                    let d = shape.rects.map { "M\(Int($0.minX)) \(Int($0.minY))h\(Int($0.width))v\(Int($0.height))h-\(Int($0.width))z" }.joined()
                    paths.append("<path fill=\"\(shape.color.hex)\" d=\"\(d)\"/>")
                }
                body.append("<g transform=\"\(outer) \(inner)\" opacity=\"\(n(l.opacity))\" shape-rendering=\"crispEdges\">\(paths.joined())</g>")
            } else {
                if images[l.cacheKey] == nil, let png = Imaging.pngData(img) {
                    let id = "img\(images.count)"
                    images[l.cacheKey] = id
                    defs.append("<image id=\"\(id)\" width=\"\(img.width)\" height=\"\(img.height)\" preserveAspectRatio=\"none\" "
                                + "style=\"image-rendering:\(comp.crisp ? "pixelated" : "auto")\" href=\"data:image/png;base64,\(png.base64EncodedString())\"/>")
                }
                guard let id = images[l.cacheKey] else { continue }
                let inner = "translate(\(n(-f.width / 2)) \(n(-f.height / 2))) scale(\(n(f.width / Double(img.width))) \(n(f.height / Double(img.height))))"
                body.append("<use href=\"#\(id)\" transform=\"\(outer) \(inner)\" opacity=\"\(n(l.opacity))\"/>")
            }
        }
        let title = esc(comp.name)
        return """
        <svg xmlns="http://www.w3.org/2000/svg" width="\(n(s.width))mm" height="\(n(s.height))mm" viewBox="0 0 \(n(s.width)) \(n(s.height))">
        <title>\(title)</title>
        <defs>\(defs.joined(separator: "\n"))</defs>
        \(body.joined(separator: "\n"))
        </svg>
        """
    }
}

// MARK: - Project files

extension UTType {
    static let clipComposition = UTType(exportedAs: "local.clipdisc.composition", conformingTo: .json)
    static let clipAsset = UTType(exportedAs: "local.clipdisc.asset", conformingTo: .data)
}

/// Reads compositions saved by the previous (slot-based) version of the app.
private struct LegacyComposition: Decodable {
    struct Rect: Decodable { var col, row, w, h: Int }
    struct Placement: Decodable { var asset: AssetRef; var rotation: Double?; var flipH: Bool?; var flipV: Bool?; var knockout: Bool?; var trim: Bool?; var opacity: Double? }
    struct Block: Decodable { var rect: Rect; var content: Placement? }
    var id: UUID; var name: String; var created: Date; var modified: Date
    var blocks: [Block]; var background: RGBA; var assets: [String: Data]

    func upgraded() -> Composition {
        var c = Composition()
        c.id = id; c.name = name; c.created = created; c.modified = modified; c.background = background; c.assets = assets
        for b in blocks {
            guard let p = b.content, let data = assets[p.asset.key], let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
            let cell = c.cellRect(GridRect(col: b.rect.col, row: b.rect.row, w: b.rect.w, h: b.rect.h))
            var l = Layer(asset: p.asset, frame: fitted(CGSize(width: img.width, height: img.height), in: cell, inset: 0.86))
            l.rotation = p.rotation ?? 0; l.flipH = p.flipH ?? false; l.flipV = p.flipV ?? false
            l.knockout = p.knockout ?? true; l.trim = p.trim ?? true; l.opacity = p.opacity ?? 1
            if let t = CompositionImages.shared.image(l, in: c) { l.frame = fitted(CGSize(width: t.width, height: t.height), in: cell, inset: 0.86) }
            c.layers.append(l)
        }
        return c
    }
}

@MainActor
final class ProjectStore: ObservableObject {
    @Published private(set) var projects: [Composition] = []
    let directory = AssetStore.baseDirectory.appendingPathComponent("Projects", isDirectory: true)

    nonisolated static func decode(_ d: Data) -> Composition? {
        if let c = try? JSONDecoder().decode(Composition.self, from: d) { return c.upgraded }
        return (try? JSONDecoder().decode(LegacyComposition.self, from: d))?.upgraded()
    }

    init() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        projects = files.filter { $0.pathExtension == "clipcomp" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap(Self.decode) }
            .sorted { $0.modified > $1.modified }
    }

    func url(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".clipcomp") }

    func save(_ c: Composition) {
        var c = c
        let used = c.usedKeys
        c.assets = c.assets.filter { used.contains($0.key) }
        if let i = projects.firstIndex(where: { $0.id == c.id }) { projects[i] = c } else { projects.insert(c, at: 0) }
        if let d = try? JSONEncoder().encode(c) { try? d.write(to: url(c.id), options: .atomic) }
    }

    func delete(_ id: UUID) {
        projects.removeAll { $0.id == id }
        try? FileManager.default.trashItem(at: url(id), resultingItemURL: nil)
    }

    func duplicate(_ c: Composition) -> Composition {
        var n = c
        n.id = UUID(); n.name = c.name + " copy"; n.created = Date(); n.modified = Date()
        save(n)
        return n
    }

    func importFile(_ u: URL) -> Composition? {
        guard let d = try? Data(contentsOf: u), var c = Self.decode(d) else { return nil }
        if projects.contains(where: { $0.id == c.id }) { c.id = UUID() }
        c.modified = Date()
        save(c)
        return c
    }
}

// MARK: - Studio (the moodboard being edited)

@MainActor
final class Studio: ObservableObject {
    @Published private(set) var comp: Composition
    @Published var selection: Set<UUID> = []
    /// The slogan that was double-clicked on the page: its words are ready to be typed over.
    @Published var writing: UUID?
    @Published var inspecting: InspectTarget = .page
    /// Page zoom in points per millimetre; nil = fit the window.
    @Published var zoom: Double?
    var fitScale = 2.0
    /// Which half of the window has the keyboard (menu shortcuts like ⌘+ follow it).
    @Published var focusArea: FocusArea = .library
    @Published var showExport = false
    @Published var infoRequest = 0
    weak var undoManager: UndoManager?
    let projects: ProjectStore
    private var liveStart: Composition?
    private var saveTask: Task<Void, Never>?

    init(projects: ProjectStore) {
        self.projects = projects
        if let id = UserDefaults.standard.string(forKey: "currentComposition").flatMap(UUID.init),
           let c = projects.projects.first(where: { $0.id == id }) {
            comp = c
        } else if let c = projects.projects.first {
            comp = c
        } else {
            comp = Composition()
        }
    }

    var selectedLayers: [Layer] { comp.layers.filter { selection.contains($0.id) } }
    var primary: Layer? { selectedLayers.count == 1 ? selectedLayers[0] : nil }

    // Editing with undo
    func edit(_ name: String, _ f: (inout Composition) -> Void) {
        let old = liveStart ?? comp
        liveStart = nil
        f(&comp)
        comp.modified = Date()
        registerUndo(old, name)
        scheduleSave()
    }

    /// For continuous gestures and sliders: one undo step for the whole drag.
    func live(_ f: (inout Composition) -> Void) {
        if liveStart == nil { liveStart = comp }
        f(&comp)
    }
    func endLive(_ name: String) {
        guard let old = liveStart else { return }
        liveStart = nil
        comp.modified = Date()
        registerUndo(old, name)
        scheduleSave()
    }

    private func registerUndo(_ old: Composition, _ name: String) {
        guard let um = undoManager else { return }
        um.registerUndo(withTarget: self) { s in
            let cur = s.comp
            s.comp = old
            s.selection = s.selection.filter { id in old.layers.contains { $0.id == id } }
            s.registerUndo(cur, name)
            s.scheduleSave()
        }
        um.setActionName(name)
    }

    func editSelected(_ name: String, _ f: (inout Layer) -> Void) {
        let ids = selection
        edit(name) { c in for i in c.layers.indices where ids.contains(c.layers[i].id) { f(&c.layers[i]) } }
    }
    func liveSelected(_ f: (inout Layer) -> Void) {
        let ids = selection
        live { c in for i in c.layers.indices where ids.contains(c.layers[i].id) { f(&c.layers[i]) } }
    }

    // Persistence
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, !Task.isCancelled else { return }
            self.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        var c = comp
        c.preview = CompositionRenderer.thumbnail(c)
        projects.save(c)
        comp.preview = c.preview
        UserDefaults.standard.set(c.id.uuidString, forKey: "currentComposition")
    }

    func open(_ c: Composition) {
        if !comp.isEmpty || projects.projects.contains(where: { $0.id == comp.id }) { saveNow() }
        comp = c; selection = []; liveStart = nil
        undoManager?.removeAllActions(withTarget: self)
        UserDefaults.standard.set(c.id.uuidString, forKey: "currentComposition")
    }

    func newComposition() {
        var c = Composition()
        c.paper = comp.paper; c.landscape = comp.landscape; c.background = comp.background
        c.margin = comp.margin; c.gap = comp.gap
        c.name = "Page \(projects.projects.count + 1)"
        open(c)
        saveNow()
    }

    // Placing pictures

    /// Adds a picture: into a grid cell (fitted), at a point, or into the first empty cell.
    func place(_ ref: AssetRef, png: Data, cell: GridRect? = nil, at point: CGPoint? = nil, knockout: Bool = true) {
        guard let src = CGImageSourceCreateWithData(png as CFData, nil), let raw = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        var layer = Layer(asset: ref, frame: .zero)
        layer.knockout = knockout
        var probe = comp
        probe.assets[ref.key] = png
        let processed = CompositionImages.shared.image(layer, in: probe) ?? raw
        let size = CGSize(width: processed.width, height: processed.height)
        if let cell {
            layer.frame = fitted(size, in: comp.cellRect(cell), inset: 0.9)
        } else if let point {
            let side = min(comp.size.width, comp.size.height) / 3
            layer.frame = fitted(size, in: CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side), inset: 1)
        } else {
            layer.frame = fitted(size, in: comp.cellRect(firstEmptyCell() ?? .cell(1, 1)), inset: 0.9)
        }
        edit("Add Picture") { c in
            c.assets[ref.key] = c.assets[ref.key] ?? png
            c.layers.append(layer)
        }
        selection = [layer.id]
    }

    /// Puts words on the page: along the bottom, above the ones already there, or at a point. As many as you like.
    func addSlogan(_ text: String, at point: CGPoint? = nil) {
        let t = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !t.isEmpty else { return }
        let l = Layer.slogan(t, frame: comp.sloganRect(t, at: point))
        edit("Add Slogan") { $0.layers.append(l) }
        selection = [l.id]; inspecting = .layer
    }

    /// New words in the same size and place; only a line that outgrows the page gets smaller.
    func rewrite(_ id: UUID, _ text: String, from start: Layer? = nil) {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        live { c in
            guard let i = c.index(id), c.layers[i].isText else { return }
            // Measured from how it was before the typing began, so taking letters out brings the size back.
            let was = start ?? c.layers[i], f = was.frame, e = CompositionRenderer.extent(text, was.font)
            let size = min(CompositionRenderer.fontSize(was), max(f.width, c.size.width - 2 * c.margin) / max(0.01, e.width))
            let w = e.width * size, h = (e.up + e.down) * size
            c.layers[i].text = text; c.layers[i].asset.name = text
            c.layers[i].frame = CGRect(x: f.midX - w / 2, y: f.midY - h / 2, width: w, height: h)
        }
    }

    /// Another font for a slogan. It stays where it is and as wide as it was; only a very narrow font has to stay smaller.
    /// Walking through a hundred fonts measures from the first one every time, so nothing creeps, and is one step to undo.
    func setFont(_ ps: String, of id: UUID) {
        guard let l = comp.layers.first(where: { $0.id == id }), l.isText, let t = l.text, l.font != ps else { return }
        if trying?.now != l { trying = (l, l) }
        let was = trying!.from.frame, e = CompositionRenderer.extent(t, ps)
        let em = min(was.width / max(0.01, e.width), max(was.height * 1.6, comp.size.height * 0.2) / (e.up + e.down))
        let w = e.width * em, h = (e.up + e.down) * em
        live { c in
            guard let i = c.index(id) else { return }
            c.layers[i].font = ps
            c.layers[i].frame = CGRect(x: was.midX - w / 2, y: was.midY - h / 2, width: w, height: h)
        }
        trying?.now = comp.layers.first { $0.id == id }!
        settle?.cancel()
        let page = comp.id, s = DispatchWorkItem { [weak self] in if self?.comp.id == page { self?.endLive("Change Font") } }
        settle = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: s)
    }
    private var trying: (from: Layer, now: Layer)?
    private var settle: DispatchWorkItem?

    func firstEmptyCell() -> GridRect? {
        for r in 0..<3 {
            for c in 0..<3 {
                let rect = comp.cellRect(.cell(c, r))
                if !comp.layers.contains(where: { !$0.isText && rect.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }) { return .cell(c, r) }
            }
        }
        return nil
    }

    /// Replaces the picture of a layer, keeping its place and treatment.
    func replace(_ id: UUID, with ref: AssetRef, png: Data) {
        guard let src = CGImageSourceCreateWithData(png as CFData, nil), let raw = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        edit("Replace Picture") { c in
            c.assets[ref.key] = c.assets[ref.key] ?? png
            guard let i = c.index(id) else { return }
            let old = c.layers[i].frame
            c.layers[i].asset = ref
            let img = CompositionImages.shared.image(c.layers[i], in: c) ?? raw
            c.layers[i].frame = fitted(CGSize(width: img.width, height: img.height), in: old, inset: 1)
        }
    }

    func deleteSelected() {
        let ids = selection
        edit("Delete") { c in c.layers.removeAll { ids.contains($0.id) && !$0.locked } }
        selection = []
    }

    func duplicateSelected() {
        var new: [Layer] = []
        edit("Duplicate") { c in
            for l in c.layers where selection.contains(l.id) {
                var n = l; n.id = UUID(); n.frame = l.frame.offsetBy(dx: 6, dy: 6); n.locked = false
                c.layers.append(n); new.append(n)
            }
        }
        selection = Set(new.map(\.id))
    }

    func bringToFront() {
        let ids = selection
        edit("Bring to Front") { c in let moving = c.layers.filter { ids.contains($0.id) }; c.layers.removeAll { ids.contains($0.id) }; c.layers += moving }
    }
    func sendToBack() {
        let ids = selection
        edit("Send to Back") { c in let moving = c.layers.filter { ids.contains($0.id) }; c.layers.removeAll { ids.contains($0.id) }; c.layers = moving + c.layers }
    }

    func bringForward() {
        let ids = selection
        edit("Bring Forward") { c in
            for i in stride(from: c.layers.count - 2, through: 0, by: -1) where ids.contains(c.layers[i].id) && !ids.contains(c.layers[i + 1].id) {
                c.layers.swapAt(i, i + 1)
            }
        }
    }
    func sendBackward() {
        let ids = selection
        edit("Send Backward") { c in
            for i in 1..<max(1, c.layers.count) where ids.contains(c.layers[i].id) && !ids.contains(c.layers[i - 1].id) {
                c.layers.swapAt(i, i - 1)
            }
        }
    }

    enum Edge { case left, right, top, bottom, hCenter, vCenter }
    /// Several pictures align to each other; a single one aligns to the page margins.
    func align(_ edge: Edge) {
        let sel = selectedLayers.filter { !$0.locked }
        guard !sel.isEmpty else { return }
        let box = sel.count > 1 ? sel.map(\.frame).reduce(sel[0].frame) { $0.union($1) } : comp.cellRect(GridRect(col: 0, row: 0, w: 3, h: 3))
        let ids = Set(sel.map(\.id))
        edit("Align") { c in
            for i in c.layers.indices where ids.contains(c.layers[i].id) {
                var f = c.layers[i].frame
                switch edge {
                case .left: f.origin.x = box.minX
                case .right: f.origin.x = box.maxX - f.width
                case .top: f.origin.y = box.minY
                case .bottom: f.origin.y = box.maxY - f.height
                case .hCenter: f.origin.x = box.midX - f.width / 2
                case .vCenter: f.origin.y = box.midY - f.height / 2
                }
                c.layers[i].frame = f
            }
        }
    }

    // Zoom (points per mm)
    func zoomIn() { zoom = min(12, (zoom ?? fitScale) * 1.25) }
    func zoomOut() { zoom = max(0.3, (zoom ?? fitScale) / 1.25) }
    func zoomToFit() { zoom = nil }
    func actualSize() { zoom = 72 / 25.4 }

    // Clipboard: pictures copied on the page can be pasted into any moodboard; images from other apps paste as new pictures.
    private static var copied: (layers: [Layer], assets: [String: Data], changeCount: Int)?

    func copySelected() {
        let layers = comp.layers.filter { selection.contains($0.id) }
        guard !layers.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        if let first = layers.first, let img = CompositionImages.shared.nsImage(first, in: comp) { pb.writeObjects([img]) }
        else if let t = layers.first?.text { pb.setString(t, forType: .string) }
        Self.copied = (layers, comp.assets.filter { k, _ in layers.contains { $0.asset.key == k } }, pb.changeCount)
    }

    func cutSelected() { copySelected(); deleteSelected() }

    func paste() {
        let pb = NSPasteboard.general
        if let c = Self.copied, c.changeCount == pb.changeCount {
            var new: [Layer] = []
            edit("Paste") { comp in
                for (k, v) in c.assets where comp.assets[k] == nil { comp.assets[k] = v }
                for l in c.layers {
                    var n = l; n.id = UUID(); n.locked = false
                    if comp.layers.contains(where: { $0.frame == l.frame }) { n.frame = l.frame.offsetBy(dx: 6, dy: 6) }
                    comp.layers.append(n); new.append(n)
                }
            }
            selection = Set(new.map(\.id)); inspecting = .layer
        } else if let img = NSImage(pasteboard: pb), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil), let png = Imaging.pngData(cg) {
            place(AssetRef(key: "paste|" + UUID().uuidString, name: "Pasted Image", itemID: nil), png: png)
            inspecting = .layer
        } else { NSSound.beep() }
    }

    func nudge(_ dx: Double, _ dy: Double) { editSelected("Move") { if !$0.locked { $0.frame = $0.frame.offsetBy(dx: dx, dy: dy) } } }

    /// Puts the pictures into a layout's regions, in reading order.
    func arrange(_ preset: LayoutPreset) {
        edit("Arrange: \(preset.rawValue)") { c in
            let order = c.layers.indices.filter { !c.layers[$0].locked && !c.layers[$0].isText }
                .sorted { (c.layers[$0].frame.midY.rounded() / 30, c.layers[$0].frame.midX) < (c.layers[$1].frame.midY.rounded() / 30, c.layers[$1].frame.midX) }
            for (region, i) in zip(preset.regions, order) {
                c.layers[i].rotation = 0
                c.layers[i].frame = fitted(c.layers[i].frame.size, in: c.cellRect(region), inset: 0.9)
            }
        }
    }

    func applyEra(_ era: EraLook?, toAll: Bool) {
        let ids = toAll ? Set(comp.layers.map(\.id)) : selection
        edit(era.map { "\($0.id) Look" } ?? "Original Colors") { c in
            for i in c.layers.indices where ids.contains(c.layers[i].id) { c.layers[i].tone = era?.tone }
            if toAll, let era { c.background = era.background }
        }
    }

    func rename(_ name: String) { edit("Rename") { $0.name = name } }

    func setPaper(_ id: String, landscape: Bool) {
        guard id != comp.paper || landscape != comp.landscape else { return }
        edit("Paper Size") { $0.change(paper: id, landscape: landscape) }
    }
}
