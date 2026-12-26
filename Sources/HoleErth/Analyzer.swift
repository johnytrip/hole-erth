import Foundation
import CoreGraphics
import CryptoKit
import Vision
import Accelerate

/// Looks at a picture and describes it: content labels (on-device Vision), measured visual
/// features, and from those a category plus tone / style / era scores. Nothing leaves the Mac.
enum VisualAnalyzer {
    struct Output { var analysis: Analysis; var feature: [Float]? }

    static func analyze(_ image: CGImage, item: ClipItem) -> Output {
        var a = Analysis()
        guard let (px, w, h) = rgba(image, maxSide: 1200) else { return Output(analysis: a, feature: nil) }
        let m = measure(px, w, h)
        a.inkCoverage = m.inkCoverage; a.colorfulness = m.colorfulness; a.brightness = m.lumAll
        a.detail = m.edge; a.symmetry = m.symmetry
        a.palette = m.palette.map(\.hex); a.paletteHSB = m.palette.map { [$0.h, $0.s, $0.b] }
        a.pixelHash = Insecure.SHA1.hash(data: Data(px) + Data("\(w)x\(h)".utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
        // The measures ran on a copy at most 1200 px wide; scale the content box back to the original's pixels.
        let k = Double(image.width) / Double(max(1, w))
        let content = CGRect(x: m.contentRect.minX * k, y: m.contentRect.minY * k, width: m.contentRect.width * k, height: m.contentRect.height * k)
            .integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        a.dHash = dHash(image, crop: content)

        var feature: [Float]?
        if let vimg = visionImage(image, crop: content) {
            let handler = VNImageRequestHandler(cgImage: vimg, options: [:])
            let classify = VNClassifyImageRequest()
            let print = VNGenerateImageFeaturePrintRequest()
            try? handler.perform([classify, print])
            for o in (classify.results ?? []).prefix(40) where o.confidence >= 0.12 {
                a.labels[o.identifier] = o.confidence
            }
            if let fp = print.results?.first, fp.elementType == .float {
                var v = fp.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(fp.elementCount)) }
                var norm: Float = 0
                vDSP_svesq(v, 1, &norm, vDSP_Length(v.count))
                norm = sqrt(norm)
                if norm > 0 { var inv = 1 / norm; vDSP_vsmul(v, 1, &inv, &v, 1, vDSP_Length(v.count)) }
                feature = v
            }
        }
        a.vibes = vibes(m, item: item, labels: a.labels)
        a.visionSubject = item.subject == nil ? visionSubject(a.labels) : nil
        a.category = category(item: item, m: m, labels: a.labels, vibes: a.vibes, visionSubject: a.visionSubject)
        return Output(analysis: a, feature: feature)
    }

    // MARK: Pixels

    static func rgba(_ img: CGImage, maxSide: Int) -> ([UInt8], Int, Int)? {
        var w = img.width, h = img.height
        if max(w, h) > maxSide { let s = Double(maxSide) / Double(max(w, h)); w = max(1, Int(Double(w) * s)); h = max(1, Int(Double(h) * s)) }
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let p = ctx.data else { return nil }
        return ([UInt8](UnsafeBufferPointer(start: p.assumingMemoryBound(to: UInt8.self), count: w * h * 4)), w, h)
    }

    struct Swatch { var hex: String; var h, s, b: Float; var share: Float }

    struct Measures {
        var w = 0, h = 0
        var contentRect = CGRect.zero        // top-left pixel coords
        var inkCoverage: Float = 0           // within content box
        var colorfulness: Float = 0          // Hasler–Süsstrunk, ink only
        var saturation: Float = 0            // mean HSV saturation of ink
        var inkLum: Float = 0, lumAll: Float = 0
        var edge: Float = 0                  // share of pixels on a strong edge
        var dither: Float = 0
        var outline: Float = 0               // share of ink that is near-black
        var symmetry: Float = 0              // left/right mirror agreement of ink
        var ringInk: Float = 0, centerInk: Float = 0
        var paletteCount = 0
        var palette: [Swatch] = []
        var warm: Float = 0
        var pastelShare: Float = 0, warmMutedShare: Float = 0, vividHueFamilies = 0
    }

    static func measure(_ px: [UInt8], _ w: Int, _ h: Int) -> Measures {
        var m = Measures(); m.w = w; m.h = h
        func at(_ x: Int, _ y: Int) -> (Int, Int, Int) { let o = (y * w + x) * 4; return (Int(px[o]), Int(px[o + 1]), Int(px[o + 2])) }
        func lum(_ x: Int, _ y: Int) -> Int { let c = at(x, y); return (c.0 * 299 + c.1 * 587 + c.2 * 114) / 1000 }
        let corners = [at(0, 0), at(w - 1, 0), at(0, h - 1), at(w - 1, h - 1)]
        var bg = corners[0]
        var bestVotes = 0
        for c in corners {
            let votes = corners.filter { abs($0.0 - c.0) + abs($0.1 - c.1) + abs($0.2 - c.2) < 30 }.count
            if votes > bestVotes { bestVotes = votes; bg = c }
        }
        func isInk(_ c: (Int, Int, Int)) -> Bool { abs(c.0 - bg.0) + abs(c.1 - bg.1) + abs(c.2 - bg.2) > 48 }

        let step = max(1, max(w, h) / 320)
        var minX = w, minY = h, maxX = -1, maxY = -1
        var ringInk = 0, ringN = 0, centerInk = 0, centerN = 0, lumSum = 0, n = 0
        let rx = max(1, w * 12 / 100), ry = max(1, h * 12 / 100)
        for y in stride(from: 0, to: h, by: step) {
            for x in stride(from: 0, to: w, by: step) {
                let c = at(x, y)
                lumSum += (c.0 * 299 + c.1 * 587 + c.2 * 114) / 1000; n += 1
                let ink = isInk(c)
                if ink { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
                if x < rx || x >= w - rx || y < ry || y >= h - ry { ringN += 1; if ink { ringInk += 1 } }
                else if x > w / 4 && x < w * 3 / 4 && y > h / 4 && y < h * 3 / 4 { centerN += 1; if ink { centerInk += 1 } }
            }
        }
        m.lumAll = Float(lumSum) / Float(max(1, n)) / 255
        m.ringInk = Float(ringInk) / Float(max(1, ringN)); m.centerInk = Float(centerInk) / Float(max(1, centerN))
        guard maxX >= minX else { m.contentRect = CGRect(x: 0, y: 0, width: w, height: h); return m }
        m.contentRect = CGRect(x: minX, y: minY, width: min(w, maxX + step) - minX, height: min(h, maxY + step) - minY)

        var ink = 0, total = 0, satSum: Float = 0, inkLumSum = 0, outline = 0, edges = 0, dith = 0
        var rgs: [Float] = [], ybs: [Float] = []
        var buckets: [Int: (Int, Int, Int, Int)] = [:]
        var warm = 0, cool = 0, symMis = 0, symInk = 0
        let cx0 = Int(m.contentRect.minX), cx1 = Int(m.contentRect.maxX) - 1
        for y in stride(from: Int(m.contentRect.minY), to: Int(m.contentRect.maxY), by: step) {
            for x in stride(from: cx0, through: cx1, by: step) {
                total += 1
                let c = at(x, y)
                let l = (c.0 * 299 + c.1 * 587 + c.2 * 114) / 1000
                if x + 1 < w, y + 1 < h {
                    let g = abs(l - lum(x + 1, y)) + abs(l - lum(x, y + 1))
                    if g > 90 { edges += 1 }
                    if x > 0, y > 0 {
                        let lx0 = lum(x - 1, y), lx1 = lum(x + 1, y), ly0 = lum(x, y - 1), ly1 = lum(x, y + 1)
                        if abs(lx0 - lx1) < 20, abs(ly0 - ly1) < 20, abs(lx0 - ly0) < 20, abs(l - lx0) > 70 { dith += 1 }
                    }
                }
                let mx = cx1 - (x - cx0)
                let mirrorInk = isInk(at(min(max(0, mx), w - 1), y))
                let thisInk = isInk(c)
                if thisInk || mirrorInk { symInk += 1; if thisInk != mirrorInk { symMis += 1 } }
                guard thisInk else { continue }
                ink += 1
                let r = Float(c.0) / 255, g = Float(c.1) / 255, b = Float(c.2) / 255
                let mxc = max(r, g, b), mnc = min(r, g, b)
                let sat = mxc > 0 ? (mxc - mnc) / mxc : 0
                satSum += sat; inkLumSum += l
                if l < 60 { outline += 1 }
                rgs.append(Float(c.0 - c.1)); ybs.append(0.5 * Float(c.0 + c.1) - Float(c.2))
                if sat > 0.25 { if c.0 > c.2 { warm += 1 } else { cool += 1 } }
                let key = (c.0 >> 4) << 8 | (c.1 >> 4) << 4 | (c.2 >> 4)
                let e = buckets[key] ?? (0, 0, 0, 0)
                buckets[key] = (e.0 + 1, e.1 + c.0, e.2 + c.1, e.3 + c.2)
            }
        }
        m.inkCoverage = Float(ink) / Float(max(1, total))
        m.edge = Float(edges) / Float(max(1, total))
        m.dither = Float(dith) / Float(max(1, total))
        m.symmetry = symInk > 0 ? 1 - Float(symMis) / Float(symInk) : 0
        guard ink > 0 else { return m }
        m.saturation = satSum / Float(ink)
        m.inkLum = Float(inkLumSum) / Float(ink) / 255
        m.outline = Float(outline) / Float(ink)
        m.warm = Float(warm) / Float(max(1, warm + cool))
        func meanStd(_ v: [Float]) -> (Float, Float) {
            var mean: Float = 0, sd: Float = 0
            vDSP_normalize(v, 1, nil, 1, &mean, &sd, vDSP_Length(v.count))
            return (mean, sd)
        }
        let (mrg, srg) = meanStd(rgs), (myb, syb) = meanStd(ybs)
        m.colorfulness = sqrt(srg * srg + syb * syb) + 0.3 * sqrt(mrg * mrg + myb * myb)

        let sorted = buckets.sorted { $0.value.0 > $1.value.0 }
        m.paletteCount = sorted.filter { Float($0.value.0) / Float(ink) >= 0.005 }.count
        var hueFamilies = Set<Int>()
        var pastel: Float = 0, warmMuted: Float = 0
        for (_, v) in sorted {
            let share = Float(v.0) / Float(ink)
            let r = Float(v.1) / Float(v.0) / 255, g = Float(v.2) / Float(v.0) / 255, b = Float(v.3) / Float(v.0) / 255
            let (hh, ss, bb) = hsb(r, g, b)
            if bb > 0.8 && ss > 0.12 && ss < 0.45 { pastel += share }
            if hh > 15 && hh < 60 && ss > 0.3 && ss < 0.85 && bb > 0.3 && bb < 0.85 { warmMuted += share }
            if ss > 0.6 && bb > 0.5 && share > 0.03 { hueFamilies.insert(Int(hh / 45)) }
        }
        m.pastelShare = pastel; m.warmMutedShare = warmMuted; m.vividHueFamilies = hueFamilies.count
        for (_, v) in sorted.prefix(12) where m.palette.count < 6 {
            let share = Float(v.0) / Float(ink)
            guard share >= 0.01 else { break }
            let r = v.1 / v.0, g = v.2 / v.0, b = v.3 / v.0
            let (hh, ss, bb) = hsb(Float(r) / 255, Float(g) / 255, Float(b) / 255)
            // Skip near-duplicates of a swatch already chosen.
            if m.palette.contains(where: { abs($0.h - hh) < 12 && abs($0.s - ss) < 0.12 && abs($0.b - bb) < 0.12 }) { continue }
            m.palette.append(Swatch(hex: String(format: "#%02X%02X%02X", r, g, b), h: hh, s: ss, b: bb, share: share))
        }
        return m
    }

    static func hsb(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float, Float) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h: Float = 0
        if d > 0 {
            if mx == r { h = 60 * ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = 60 * ((b - r) / d + 2) }
            else { h = 60 * ((r - g) / d + 4) }
        }
        if h < 0 { h += 360 }
        return (h, mx > 0 ? d / mx : 0, mx)
    }

    /// 64-bit difference hash of the content box, for near-duplicate detection.
    static func dHash(_ img: CGImage, crop: CGRect) -> UInt64 {
        let src = img.cropping(to: crop.integral) ?? img
        guard let ctx = CGContext(data: nil, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 9, height: 8))
        ctx.interpolationQuality = .medium
        ctx.draw(src, in: CGRect(x: 0, y: 0, width: 9, height: 8))
        guard let p = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        var hash: UInt64 = 0
        for y in 0..<8 { for x in 0..<8 { hash <<= 1; if p[y * 9 + x] > p[y * 9 + x + 1] { hash |= 1 } } }
        return hash
    }

    /// Content box on white with a margin, at a size Vision likes.
    static func visionImage(_ img: CGImage, crop: CGRect) -> CGImage? {
        let src = img.cropping(to: crop.integral) ?? img
        let side = 384
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let s = Double(side) * 0.88 / Double(max(src.width, src.height))
        let w = Double(src.width) * s, h = Double(src.height) * s
        ctx.interpolationQuality = s > 1 ? .none : .high
        ctx.draw(src, in: CGRect(x: (Double(side) - w) / 2, y: (Double(side) - h) / 2, width: w, height: h))
        return ctx.makeImage()
    }

    // MARK: Interpretation

    private static func s(_ x: Float, _ a: Float, _ b: Float) -> Float {
        let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t)
    }

    static func vibes(_ m: Measures, item: ClipItem, labels: [String: Float]) -> [String: Float] {
        var v: [String: Float] = [:]
        let mono: Float = m.saturation < 0.08 || m.paletteCount <= 2 ? 1 : (m.saturation < 0.15 ? 0.5 : 0)
        let maxSide = max(item.width, item.height)
        let photo = s(Float(m.paletteCount), 40, 110) * (item.colors ?? 0 > 256 ? 1 : 0.75)
        let pixel: Float = maxSide <= 64 ? 1 : max(maxSide <= 128 && m.paletteCount <= 16 ? 0.4 : 0, s(m.dither, 0.04, 0.12) * 0.6)
        // Engraving: dense fine hatching, not just a thin outline.
        let engraving = mono * s(m.edge, 0.22, 0.38) * s(m.inkCoverage, 0.12, 0.25) * (maxSide > 96 ? 1 : 0.3)
        let handDrawn = max(mono, m.paletteCount <= 4 ? 0.7 : 0) * s(m.edge, 0.015, 0.05) * (1 - engraving) * (1 - pixel)
        let cartoon = (m.paletteCount >= 3 && m.paletteCount <= 60 ? 1 : 0.3) * s(m.saturation, 0.2, 0.5)
            * max(s(m.outline, 0.03, 0.12), 0.4) * (1 - photo) * (1 - pixel * 0.5)
        let vintage = s(m.saturation, 0.08, 0.2) * (1 - s(m.saturation, 0.35, 0.6)) * (m.paletteCount >= 3 ? 1 : 0.3) * (1 - photo * 0.6)
        let ornamental = s(m.symmetry, 0.8, 0.95) * s(m.edge, 0.12, 0.25) * s(m.inkCoverage, 0.1, 0.3)
            * (1 - s(m.inkCoverage, 0.7, 0.9)) * (1 - photo) * (maxSide > 64 ? 1 : 0.3)
        let geometric = s(m.symmetry, 0.8, 0.95) * (1 - s(Float(m.paletteCount), 8, 24)) * (1 - s(m.edge, 0.12, 0.25))
        v["Style:Photographic"] = photo
        v["Style:Pixel art"] = pixel
        v["Style:Engraving"] = engraving
        v["Style:Hand-drawn"] = handDrawn
        v["Style:Cartoon"] = cartoon
        v["Style:Vintage print"] = vintage
        v["Style:Ornamental"] = ornamental
        v["Style:Geometric"] = geometric

        let dark = s(1 - m.lumAll, 0.45, 0.72)
        v["Tone:Dark"] = dark
        v["Tone:Playful"] = min(1, s(m.colorfulness, 35, 85) * 0.6 + cartoon * 0.5) * (1 - dark * 0.5)
        v["Tone:Cheerful"] = s(m.inkLum, 0.4, 0.68) * s(m.saturation, 0.3, 0.6) * (0.55 + 0.45 * m.warm) * (1 - dark)
        v["Tone:Elegant"] = (1 - s(m.saturation, 0.12, 0.4)) * (0.25 + 0.75 * s(m.symmetry, 0.55, 0.85))
            * (1 - s(m.inkCoverage, 0.35, 0.7)) * (1 - pixel) * (1 - dark * 0.7)
        v["Tone:Minimal"] = (1 - s(m.inkCoverage, 0.08, 0.4)) * (1 - s(m.edge, 0.04, 0.14)) * (m.paletteCount <= 6 ? 1 : 0.5)
        v["Tone:Nostalgic"] = max(s(m.dither, 0.02, 0.08), vintage * 0.85, engraving * 0.7,
                                  (m.paletteCount >= 3 && m.paletteCount <= 16 && mono == 0) ? 0.5 : 0)

        v["Era:Antique"] = engraving * 0.9
        v["Era:50s"] = s(m.pastelShare, 0.25, 0.55) * (1 - photo)
        v["Era:60s"] = (m.vividHueFamilies >= 4 ? 0.7 : 0) * (1 - photo)
        v["Era:70s"] = s(m.warmMutedShare, 0.3, 0.6) * (1 - photo)
        v["Era:80s"] = max(pixel * 0.65, s(m.dither, 0.03, 0.1) * 0.7)
        v["Era:90s"] = (item.colors == 256 ? 0.6 : 0) * max(cartoon, photo, 0.5)
        return v.mapValues { ($0 * 100).rounded() / 100 }
    }

    // Vision identifiers → our subjects / categories (first match wins).
    static let labelSubjects: [(String, String)] = [
        ("dog", "Dogs"), ("canine", "Dogs"), ("puppy", "Dogs"), ("cat", "Cats"), ("feline", "Cats"), ("kitten", "Cats"),
        ("bird", "Birds"), ("parrot", "Birds"), ("owl", "Birds"), ("duck", "Birds"), ("penguin", "Birds"), ("fish", "Fish & Sea Life"),
        ("shark", "Fish & Sea Life"), ("whale", "Fish & Sea Life"), ("horse", "Horses"), ("bear", "Bears"), ("insect", "Insects & Bugs"),
        ("butterfly", "Insects & Bugs"), ("spider", "Insects & Bugs"), ("reptile", "Reptiles & Amphibians"), ("frog", "Reptiles & Amphibians"),
        ("snake", "Reptiles & Amphibians"), ("monkey", "Primates"), ("ape", "Primates"), ("cow", "Farm Animals"), ("pig", "Farm Animals"),
        ("sheep", "Farm Animals"), ("chicken", "Farm Animals"), ("dinosaur", "Dinosaurs & Fantasy"), ("dragon", "Dinosaurs & Fantasy"),
    ]
    static let labelCategories: [(String, String)] = [
        ("animal", "Animals"), ("mammal", "Animals"), ("pet", "Animals"), ("wildlife", "Animals"),
        ("people", "People"), ("person", "People"), ("adult", "People"), ("child", "People"), ("baby", "People"), ("face", "People"),
        ("portrait", "People"), ("crowd", "People"), ("clown", "People"),
        ("food", "Food"), ("fruit", "Food"), ("vegetable", "Food"), ("dessert", "Food"), ("drink", "Food"), ("cake", "Food"),
        ("vehicle", "Vehicles"), ("car", "Vehicles"), ("aircraft", "Vehicles"), ("airplane", "Vehicles"), ("boat", "Vehicles"),
        ("ship", "Vehicles"), ("train", "Vehicles"), ("bicycle", "Vehicles"), ("motorcycle", "Vehicles"), ("truck", "Vehicles"), ("rocket", "Vehicles"),
        ("building", "Buildings"), ("house", "Buildings"), ("castle", "Buildings"), ("church", "Buildings"), ("tower", "Buildings"),
        ("architecture", "Buildings"), ("structure", "Buildings"),
        ("flower", "Nature"), ("plant", "Nature"), ("tree", "Nature"), ("leaf", "Nature"), ("mountain", "Nature"), ("sky", "Nature"),
        ("landscape", "Nature"), ("sun", "Nature"), ("moon", "Nature"), ("water", "Nature"), ("planet", "Nature"), ("star_sky", "Nature"),
        ("text", "Typography"), ("document", "Typography"), ("handwriting", "Typography"), ("letter", "Typography"), ("calligraphy", "Typography"),
        ("screenshot", "Scenes & Screens"), ("computer", "Objects"), ("electronics", "Objects"), ("tool", "Objects"), ("furniture", "Objects"),
        ("clock", "Objects"), ("musical_instrument", "Objects"), ("toy", "Objects"), ("ball", "Objects"), ("weapon", "Objects"),
        ("clothing", "Objects"), ("sign", "Symbols & Signs"), ("flag", "Symbols & Signs"), ("symbol", "Symbols & Signs"), ("logo", "Symbols & Signs"),
        ("heart", "Symbols & Signs"), ("arrow", "Symbols & Signs"), ("pattern", "Ornaments"), ("ornament", "Ornaments"), ("mandala", "Ornaments"),
    ]

    static func visionSubject(_ labels: [String: Float]) -> String? {
        for (key, subj) in labelSubjects { if let c = labels[key], c >= 0.3 { return subj } }
        return nil
    }

    static let nameCategories: [(String, String)] = [
        ("BORDER", "Borders & Frames"), ("FRAME", "Borders & Frames"), ("CORNER", "Borders & Frames"), ("DIVIDER", "Borders & Frames"),
        ("ORNAM", "Ornaments"), ("DECO", "Ornaments"), ("SCROLL", "Ornaments"), ("FLOUR", "Ornaments"), ("MANDAL", "Ornaments"),
        ("ALPHA", "Typography"), ("FONT", "Typography"), ("LETTER", "Typography"), ("ABC", "Typography"), ("LOGO", "Symbols & Signs"),
        ("FLOWER", "Nature"), ("ROSE", "Nature"), ("TREE", "Nature"), ("LEAF", "Nature"), ("MOUNTAIN", "Nature"), ("SUNSET", "Nature"),
        ("EARTH", "Nature"), ("PLANET", "Nature"), ("SPACE", "Nature"), ("CAR", "Vehicles"), ("TRUCK", "Vehicles"), ("PLANE", "Vehicles"),
        ("SHIP", "Vehicles"), ("BOAT", "Vehicles"), ("TRAIN", "Vehicles"), ("SHUTTLE", "Vehicles"), ("JET", "Vehicles"),
        ("HOUSE", "Buildings"), ("CASTLE", "Buildings"), ("CHURCH", "Buildings"), ("GIRL", "People"), ("WOMAN", "People"), ("MAN", "People"),
        ("BOY", "People"), ("BABY", "People"), ("LADY", "People"), ("SANTA", "People"), ("CLOWN", "People"), ("FACE", "People"),
        ("APPLE", "Food"), ("CAKE", "Food"), ("PIZZA", "Food"), ("HEART", "Symbols & Signs"), ("STAR", "Symbols & Signs"),
        ("FLAG", "Symbols & Signs"), ("ARROW", "Symbols & Signs"), ("SIGN", "Symbols & Signs"),
    ]

    static func category(item: ClipItem, m: Measures, labels: [String: Float], vibes: [String: Float], visionSubject: String?) -> String {
        let aspect = Float(max(item.width, item.height)) / Float(max(1, min(item.width, item.height)))
        if m.ringInk > 0.12 && m.centerInk < 0.03 { return "Borders & Frames" }
        if aspect > 5 && m.inkCoverage > 0.05 { return "Borders & Frames" }
        if item.subject != nil { return "Animals" }
        let name = item.baseName.uppercased()
        for (k, c) in nameCategories where name.contains(k) { return c }
        if visionSubject != nil { return "Animals" }
        if item.format == .ico || max(item.width, item.height) <= 64 {
            // Icons: prefer content labels if Vision is confident, else Objects.
            for (k, c) in labelCategories { if let x = labels[k], x >= 0.35 { return c } }
            return "Objects"
        }
        for (k, c) in labelCategories { if let x = labels[k], x >= 0.3 { return c } }
        if (vibes["Style:Ornamental"] ?? 0) > 0.6 || (vibes["Style:Geometric"] ?? 0) > 0.6 { return "Ornaments" }
        if (vibes["Style:Photographic"] ?? 0) > 0.6 || item.isAnimated { return "Scenes & Screens" }
        for (k, c) in labelCategories { if let x = labels[k], x >= 0.15 { return c } }
        return "Other"
    }
}

// MARK: - Similarity

/// Holds normalized feature vectors and answers "what looks like this?".
struct SimilarityIndex {
    let ids: [String]
    let index: [String: Int]
    let dim: Int
    let matrix: [Float]          // n × n cosine similarities

    init(features: [String: [Float]], ids wanted: [String]) {
        let ok = wanted.filter { features[$0] != nil }
        let dim = ok.first.flatMap { features[$0]?.count } ?? 0
        let ids = ok.filter { features[$0]!.count == dim }
        self.ids = ids; self.dim = dim
        index = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        let n = ids.count
        guard n > 0, dim > 0 else { matrix = []; return }
        var a = [Float](); a.reserveCapacity(n * dim)
        for id in ids { a.append(contentsOf: features[id]!) }
        var m = [Float](repeating: 0, count: n * n)
        // M = A · Aᵀ
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(n), Int32(n), Int32(dim), 1, a, Int32(dim), a, Int32(dim), 0, &m, Int32(n))
        matrix = m
    }

    var isEmpty: Bool { ids.isEmpty }

    func similarity(_ a: String, _ b: String) -> Float? {
        guard let i = index[a], let j = index[b] else { return nil }
        return matrix[i * ids.count + j]
    }

    func neighbors(of id: String, limit: Int, among allowed: Set<String>? = nil) -> [(String, Float)] {
        guard let i = index[id] else { return [] }
        let n = ids.count
        var r: [(String, Float)] = []
        r.reserveCapacity(n)
        for j in 0..<n where j != i {
            if let allowed, !allowed.contains(ids[j]) { continue }
            r.append((ids[j], matrix[i * n + j]))
        }
        r.sort { $0.1 > $1.1 }
        return Array(r.prefix(limit))
    }

    /// Order that walks from each picture to its most similar unvisited neighbor, so look-alikes sit together.
    func similarityOrder(_ subset: [String]) -> [String] {
        let present = subset.filter { index[$0] != nil }
        var unvisited = Set(present)
        var out: [String] = []
        var current = present.first
        let n = ids.count
        while let c = current {
            out.append(c); unvisited.remove(c)
            let i = index[c]!
            var best: String?, bestS: Float = -2
            for u in unvisited { let s = matrix[i * n + index[u]!]; if s > bestS { bestS = s; best = u } }
            // Jump to a fresh cluster when nothing nearby is left.
            current = bestS > 0.55 ? best : present.first { unvisited.contains($0) }
        }
        return out + subset.filter { index[$0] == nil }
    }
}

enum DuplicateFinder {
    /// Groups of pictures that are identical or nearly identical.
    static func groups(_ analyses: [String: Analysis], sizes: [String: (Int, Int)], similarity: SimilarityIndex) -> [[String]] {
        let ids = Array(analyses.keys).sorted()
        var parent = Dictionary(uniqueKeysWithValues: ids.map { ($0, $0) })
        func find(_ x: String) -> String { var x = x; while parent[x]! != x { parent[x] = parent[parent[x]!]!; x = parent[x]! }; return x }
        func union(_ a: String, _ b: String) { let ra = find(a), rb = find(b); if ra != rb { parent[ra] = rb } }
        var byHash: [String: String] = [:]
        for id in ids {
            guard let h = analyses[id]?.pixelHash, !h.isEmpty else { continue }
            if let other = byHash[h] { union(id, other) } else { byHash[h] = id }
        }
        let list = ids.compactMap { id -> (String, UInt64, Double)? in
            guard let a = analyses[id], a.dHash != 0, let s = sizes[id] else { return nil }
            return (id, a.dHash, Double(s.0) / Double(max(1, s.1)))
        }
        for i in 0..<list.count {
            for j in (i + 1)..<list.count {
                let (a, ha, ra) = list[i], (b, hb, rb) = list[j]
                guard (ha ^ hb).nonzeroBitCount <= 5, abs(ra - rb) / max(ra, rb) < 0.12 else { continue }
                if let sim = similarity.similarity(a, b), sim < 0.9 { continue }
                union(a, b)
            }
        }
        var groups: [String: [String]] = [:]
        for id in ids { groups[find(id), default: []].append(id) }
        return groups.values.filter { $0.count > 1 }.sorted { $0[0] < $1[0] }
    }
}
