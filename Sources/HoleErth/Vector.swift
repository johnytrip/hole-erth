import Foundation
import CoreGraphics
import CoreText
import ImageIO

// MARK: - Windows Metafile (WMF)

/// A small renderer for 16-bit Windows Metafiles, the vector clipart format of the early 1990s.
/// Handles the drawing records clipart actually uses: pens, brushes, fonts, polygons, rectangles,
/// ellipses, arcs, text and embedded DIB bitmaps.
enum WMFRenderer {
    struct Header { var bounds: CGRect; var unitsPerInch: Int; var recordsStart: Int }

    static func isWMF(_ d: Data) -> Bool {
        guard d.count >= 18 else { return false }
        if d[0] == 0xD7, d[1] == 0xCD, d[2] == 0xC6, d[3] == 0x9A { return true }
        let t = Int(d[0]) | Int(d[1]) << 8, hs = Int(d[2]) | Int(d[3]) << 8, v = Int(d[4]) | Int(d[5]) << 8
        return (t == 1 || t == 2) && hs == 9 && (v == 0x300 || v == 0x100)
    }

    private static func i16(_ d: Data, _ o: Int) -> Int {
        guard o + 1 < d.count else { return 0 }
        return Int(Int16(bitPattern: UInt16(d[d.startIndex + o]) | UInt16(d[d.startIndex + o + 1]) << 8))
    }
    private static func u16(_ d: Data, _ o: Int) -> Int { i16(d, o) & 0xFFFF }
    private static func u32(_ d: Data, _ o: Int) -> Int { u16(d, o) | u16(d, o + 2) << 16 }

    static func header(_ d: Data) -> Header? {
        guard isWMF(d) else { return nil }
        var off = 0
        var bounds: CGRect?
        var inch = 1440
        if d[d.startIndex] == 0xD7 {
            let l = i16(d, 6), t = i16(d, 8), r = i16(d, 10), b = i16(d, 12)
            inch = max(1, u16(d, 14))
            bounds = CGRect(x: min(l, r), y: min(t, b), width: abs(r - l), height: abs(b - t))
            off = 22
        }
        let hdrWords = u16(d, off + 2)
        let start = off + hdrWords * 2
        if bounds == nil || bounds!.width < 1 || bounds!.height < 1 {
            // Fall back to the window set up before the first drawing record.
            var org = CGPoint.zero, ext: CGSize?
            let drawing: Set<Int> = [0x0213, 0x0324, 0x0325, 0x0538, 0x041B, 0x061C, 0x0418, 0x0817, 0x081A, 0x0830, 0x0521, 0x0A32, 0x0F43, 0x0B41, 0x0940]
            var p = start
            while p + 6 <= d.count {
                let size = u32(d, p), fn = u16(d, p + 4)
                if size < 3 || fn == 0 || drawing.contains(fn) { break }
                if fn == 0x020B { org = CGPoint(x: i16(d, p + 8), y: i16(d, p + 6)) }
                if fn == 0x020C { ext = CGSize(width: i16(d, p + 8), height: i16(d, p + 6)) }
                p += size * 2
            }
            guard let e = ext, e.width != 0, e.height != 0 else { return nil }
            bounds = CGRect(x: min(org.x, org.x + e.width), y: min(org.y, org.y + e.height), width: abs(e.width), height: abs(e.height))
            inch = 96
        }
        return Header(bounds: bounds!, unitsPerInch: inch, recordsStart: start)
    }

    /// Natural pixel size at 96 dpi, clamped to something sensible.
    static func naturalSize(_ h: Header) -> CGSize {
        var w = h.bounds.width / CGFloat(h.unitsPerInch) * 96, hh = h.bounds.height / CGFloat(h.unitsPerInch) * 96
        if max(w, hh) < 256 { let s = 256 / max(w, hh, 1); w *= s; hh *= s }
        if max(w, hh) > 2400 { let s = 2400 / max(w, hh); w *= s; hh *= s }
        return CGSize(width: max(1, w.rounded()), height: max(1, hh.rounded()))
    }

    static func rasterize(_ d: Data, maxSide: CGFloat = 1600) -> CGImage? {
        guard let h = header(d) else { return nil }
        let nat = naturalSize(h)
        let s = maxSide / max(nat.width, nat.height)
        let w = Int((nat.width * s).rounded()), hh = Int((nat.height * s).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: hh, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(hh)); ctx.scaleBy(x: 1, y: -1)
        draw(d, header: h, in: ctx, size: CGSize(width: w, height: hh))
        return ctx.makeImage()
    }

    private enum Obj { case pen(CGColor?, CGFloat), brush(CGColor?), font(CGFloat, String, Bool, Bool, Double), other }

    /// Draws the metafile into a top-left-origin (flipped) context filling `size`.
    static func draw(_ d: Data, header h: Header, in ctx: CGContext, size: CGSize) {
        var org = h.bounds.origin, ext = h.bounds.size   // ext is signed: negative flips that axis
        var objects: [Obj?] = []
        var pen: (CGColor?, CGFloat) = (CGColor(gray: 0, alpha: 1), 0)
        var brush: CGColor? = CGColor(gray: 1, alpha: 1)
        var font: (CGFloat, String, Bool, Bool, Double) = (12, "Helvetica", false, false, 0)
        var textColor = CGColor(gray: 0, alpha: 1)
        var textAlign = 0
        var winding = false
        var pos = CGPoint.zero
        var stack: [(CGColor?, CGFloat, CGColor?, CGPoint, CGPoint, CGSize)] = []
        // Placeable files: the bounding box is the frame. Otherwise: the window extent decides.
        let placeable = d[d.startIndex] == 0xD7
        let frame = h.bounds

        /// Some files give the frame in one unit and draw in another: same shape, different size. Then the drawing's own window fills the frame.
        var ownUnits = false
        func measure() {
            let w = abs(ext.width), h = abs(ext.height), f = frame.width / max(1, frame.height)
            ownUnits = placeable && w > 50 && h > 50 && abs(w / h / f - 1) < 0.03 && abs(w / frame.width - 1) > 0.05
        }
        func sx() -> CGFloat { placeable && !ownUnits ? size.width / frame.width : size.width / ext.width }
        func sy() -> CGFloat { placeable && !ownUnits ? size.height / frame.height : size.height / ext.height }
        func pt(_ x: Int, _ y: Int) -> CGPoint {
            if placeable && !ownUnits {      // a negative window extent means that axis runs the other way: many drawings count height from the bottom up
                return CGPoint(x: (ext.width < 0 ? frame.maxX - CGFloat(x) : CGFloat(x) - frame.minX) * sx(),
                               y: (ext.height < 0 ? frame.maxY - CGFloat(y) : CGFloat(y) - frame.minY) * sy())
            }
            return CGPoint(x: (CGFloat(x) - org.x) * sx(), y: (CGFloat(y) - org.y) * sy())
        }
        func color(_ o: Int) -> CGColor {
            guard o + 3 <= d.count else { return CGColor(gray: 0, alpha: 1) }       // the file ends here
            return CGColor(red: CGFloat(d[d.startIndex + o]) / 255, green: CGFloat(d[d.startIndex + o + 1]) / 255,
                    blue: CGFloat(d[d.startIndex + o + 2]) / 255, alpha: 1)
        }
        func add(_ o: Obj) {
            if let i = objects.firstIndex(where: { $0 == nil }) { objects[i] = o } else { objects.append(o) }
        }
        func strokeFill(_ path: CGPath, fill: Bool) {
            if fill, let b = brush {
                ctx.addPath(path); ctx.setFillColor(b); ctx.fillPath(using: winding ? .winding : .evenOdd)
            }
            if let c = pen.0 {
                ctx.addPath(path); ctx.setStrokeColor(c)
                ctx.setLineWidth(max(1, pen.1 * abs(sx())))
                ctx.setLineJoin(.round); ctx.setLineCap(.round); ctx.strokePath()
            }
        }
        func rect(_ p: Int) -> CGRect {
            let bottom = i16(d, p), right = i16(d, p + 2), top = i16(d, p + 4), left = i16(d, p + 6)
            let p1 = pt(left, top), p2 = pt(right, bottom)
            return CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
        }
        func points(_ p: Int, _ n: Int) -> [CGPoint] {
            (0..<n).map { pt(i16(d, p + $0 * 4), i16(d, p + $0 * 4 + 2)) }
        }
        func drawText(_ s: String, at p: CGPoint) {
            guard !s.isEmpty else { return }
            let size = max(4, abs(font.0 * sy()))
            let ctFont = CTFontCreateWithName(font.1 as CFString, size, nil)
            var traits: CTFontSymbolicTraits = []
            if font.2 { traits.insert(.traitBold) }
            if font.3 { traits.insert(.traitItalic) }
            let f2 = CTFontCreateCopyWithSymbolicTraits(ctFont, size, nil, traits, traits) ?? ctFont
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: f2,
                                                                  kCTForegroundColorAttributeName as NSAttributedString.Key: textColor])
            let line = CTLineCreateWithAttributedString(attr)
            var asc: CGFloat = 0, desc: CGFloat = 0, lead: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, &asc, &desc, &lead))
            var x = p.x, y = p.y
            switch textAlign & 6 { case 6: x -= width / 2; case 2: x -= width; default: break }
            switch textAlign & 24 { case 24: break /* baseline */; case 8: y -= desc /* bottom */; default: y += asc /* top */ }
            ctx.saveGState()
            ctx.translateBy(x: x, y: y)
            if font.4 != 0 { ctx.rotate(by: -CGFloat(font.4) / 10 * .pi / 180) }
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = .zero
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        func drawDIB(_ dibOff: Int, recordEnd: Int, dest: CGRect) {
            guard dibOff + 40 <= recordEnd else { return }
            let hdrSize = u32(d, dibOff)
            let bits = u16(d, dibOff + 14)
            var clr = u32(d, dibOff + 32)
            if clr == 0 && bits <= 8 { clr = 1 << bits }
            let comp = u32(d, dibOff + 16)
            let masks = (comp == 3) ? 12 : 0
            let pixelOffset = 14 + hdrSize + masks + clr * 4
            let total = 14 + (recordEnd - dibOff)
            var bmp = Data([0x42, 0x4D]) + le32(total) + le32(0) + le32(pixelOffset)
            bmp.append(d.subdata(in: (d.startIndex + dibOff)..<(d.startIndex + recordEnd)))
            guard let src = CGImageSourceCreateWithData(bmp as CFData, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
            ctx.saveGState()
            ctx.translateBy(x: dest.minX, y: dest.maxY); ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .none
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: dest.width, height: dest.height))
            ctx.restoreGState()
        }

        var p = h.recordsStart
        var guardCount = 0
        while p + 6 <= d.count, guardCount < 200_000 {
            guardCount += 1
            let size = u32(d, p), fn = u16(d, p + 4)
            if fn == 0 || size < 3 { break }
            let a = p + 6, end = min(d.count, p + size * 2)
            switch fn {
            case 0x020B: org = CGPoint(x: i16(d, a + 2), y: i16(d, a))
            case 0x020C:
                let ex = CGFloat(i16(d, a + 2)), ey = CGFloat(i16(d, a))
                if ex != 0 && ey != 0 { ext = CGSize(width: ex, height: ey); measure() }
            case 0x0106: winding = u16(d, a) == 2
            case 0x0209: textColor = color(a)
            case 0x012E: textAlign = u16(d, a)
            case 0x02FA:
                let style = u16(d, a), w = CGFloat(i16(d, a + 2))
                add(.pen(style & 0xF == 5 ? nil : color(a + 6), w))
            case 0x02FC:
                let style = u16(d, a)
                add(.brush(style == 1 ? nil : style == 2 ? color(a + 2).copy(alpha: 0.5) : color(a + 2)))
            case 0x0142, 0x01F9: add(.brush(CGColor(gray: 0.6, alpha: 1)))
            case 0x02FB:
                let height = CGFloat(abs(i16(d, a))), esc = Double(i16(d, a + 4)), weight = i16(d, a + 8)
                let italic = a + 10 < end && d[d.startIndex + a + 10] != 0
                var nameBytes: [UInt8] = []
                var q = a + 18
                while q < end, d[d.startIndex + q] != 0, nameBytes.count < 32 { nameBytes.append(d[d.startIndex + q]); q += 1 }
                var name = String(decoding: nameBytes, as: UTF8.self)
                if name.isEmpty || name.uppercased().contains("SYSTEM") { name = "Helvetica" }
                if name.uppercased().hasPrefix("TMS") || name.uppercased().contains("ROMAN") { name = "Times New Roman" }
                if name.uppercased() == "HELV" || name.uppercased() == "ARIAL" { name = "Helvetica" }
                add(.font(height == 0 ? 12 : height, name, weight >= 600, italic, esc))
            case 0x00F7, 0x06FF, 0x01FA, 0x01FB, 0x01FC, 0x01FD, 0x01FE, 0x02FD, 0x02FE: add(.other)
            case 0x012D:
                let i = u16(d, a)
                if i < objects.count, let o = objects[i] {
                    switch o {
                    case .pen(let c, let w): pen = (c, w)
                    case .brush(let c): brush = c
                    case .font(let s, let n, let b, let it, let e): font = (s, n, b, it, e)
                    case .other: break
                    }
                }
            case 0x01F0:
                let i = u16(d, a); if i < objects.count { objects[i] = nil }
            case 0x001E: stack.append((pen.0, pen.1, brush, pos, org, ext))
            case 0x0127: if let s = stack.popLast() { pen = (s.0, s.1); brush = s.2; pos = s.3; org = s.4; ext = s.5; measure() }
            case 0x0214: pos = pt(i16(d, a + 2), i16(d, a))
            case 0x0213:
                let q = pt(i16(d, a + 2), i16(d, a))
                let path = CGMutablePath(); path.move(to: pos); path.addLine(to: q)
                strokeFill(path, fill: false); pos = q
            case 0x0325, 0x0324:
                let n = u16(d, a)
                guard a + 2 + n * 4 <= end, n > 1 else { break }
                let path = CGMutablePath(); path.addLines(between: points(a + 2, n))
                if fn == 0x0324 { path.closeSubpath() }
                strokeFill(path, fill: fn == 0x0324)
            case 0x0538:
                let polys = u16(d, a)
                var q = a + 2 + polys * 2
                let path = CGMutablePath()
                for k in 0..<polys {
                    let n = u16(d, a + 2 + k * 2)
                    guard q + n * 4 <= end else { break }
                    path.addLines(between: points(q, n)); path.closeSubpath()
                    q += n * 4
                }
                strokeFill(path, fill: true)
            case 0x041B: strokeFill(CGPath(rect: rect(a), transform: nil), fill: true)
            case 0x061C:
                let r = rect(a + 4)
                let rw = min(r.width / 2, abs(CGFloat(i16(d, a + 2)) * sx()) / 2), rh = min(r.height / 2, abs(CGFloat(i16(d, a)) * sy()) / 2)
                strokeFill(CGPath(roundedRect: r, cornerWidth: rw, cornerHeight: rh, transform: nil), fill: true)
            case 0x0418: strokeFill(CGPath(ellipseIn: rect(a), transform: nil), fill: true)
            case 0x0817, 0x081A, 0x0830:
                let r = rect(a + 8)
                let end1 = pt(i16(d, a + 2), i16(d, a)), start1 = pt(i16(d, a + 6), i16(d, a + 4))
                let c = CGPoint(x: r.midX, y: r.midY)
                guard r.width > 0, r.height > 0 else { break }
                func ang(_ q: CGPoint) -> CGFloat { atan2((q.y - c.y) / r.height, (q.x - c.x) / r.width) }
                let path = CGMutablePath()
                let t = CGAffineTransform(translationX: c.x, y: c.y).scaledBy(x: r.width / 2, y: r.height / 2)
                // Windows arcs run counter-clockwise on screen; in a flipped context that is decreasing angle.
                if fn == 0x081A { path.move(to: .zero, transform: t) }
                path.addArc(center: .zero, radius: 1, startAngle: ang(start1), endAngle: ang(end1), clockwise: true, transform: t)
                if fn != 0x0817 { path.closeSubpath() }
                strokeFill(path, fill: fn != 0x0817)
            case 0x0521:
                let n = u16(d, a)
                guard a + 2 + n <= end else { break }
                let s = decodeDOSText(d.subdata(in: (d.startIndex + a + 2)..<(d.startIndex + a + 2 + n)))
                let o = a + 2 + ((n + 1) & ~1)
                drawText(s, at: pt(i16(d, o + 2), i16(d, o)))
            case 0x0A32:
                let y = i16(d, a), x = i16(d, a + 2), n = u16(d, a + 4), opts = u16(d, a + 6)
                let so = a + 8 + ((opts & 0x6) != 0 ? 8 : 0)
                guard so + n <= end else { break }
                drawText(decodeDOSText(d.subdata(in: (d.startIndex + so)..<(d.startIndex + so + n))), at: pt(x, y))
            case 0x0F43:
                let destH = i16(d, a + 14), destW = i16(d, a + 16), yD = i16(d, a + 18), xD = i16(d, a + 20)
                let p1 = pt(xD, yD), p2 = pt(xD + destW, yD + destH)
                drawDIB(a + 22, recordEnd: end, dest: CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y)))
            case 0x0B41:
                let destH = i16(d, a + 12), destW = i16(d, a + 14), yD = i16(d, a + 16), xD = i16(d, a + 18)
                let p1 = pt(xD, yD), p2 = pt(xD + destW, yD + destH)
                if size * 2 > 40 + 26 {
                    drawDIB(a + 20, recordEnd: end, dest: CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y)))
                }
            case 0x0940:
                let hgt = i16(d, a + 8), wid = i16(d, a + 10), yD = i16(d, a + 12), xD = i16(d, a + 14)
                let p1 = pt(xD, yD), p2 = pt(xD + wid, yD + hgt)
                drawDIB(a + 16, recordEnd: end, dest: CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y)))
            default: break
            }
            p += size * 2
        }
    }

    private static func le32(_ v: Int) -> Data { var x = UInt32(truncatingIfNeeded: v).littleEndian; return Data(bytes: &x, count: 4) }
}

// MARK: - EPS

/// EPS files can't be rendered on modern macOS (it no longer ships a PostScript interpreter),
/// but most clipart EPS files carry a preview: a TIFF or WMF in a DOS binary header, or an EPSI bitmap.
enum EPSPreview {
    static func isEPS(_ d: Data) -> Bool {
        guard d.count >= 30 else { return false }
        let b = [UInt8](d.prefix(4))
        if b == [0xC5, 0xD0, 0xD3, 0xC6] { return true }
        return d.prefix(11) == Data("%!PS-Adobe-".utf8)
    }

    static func preview(_ d: Data) -> CGImage? {
        let b = [UInt8](d.prefix(30))
        if b.count >= 30, b[0] == 0xC5, b[1] == 0xD0, b[2] == 0xD3, b[3] == 0xC6 {
            func u32(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 | Int(b[o + 2]) << 16 | Int(b[o + 3]) << 24 }
            let wmfStart = u32(12), wmfLen = u32(16), tiffStart = u32(20), tiffLen = u32(24)
            if tiffLen > 0, tiffStart + tiffLen <= d.count {
                let t = d.subdata(in: (d.startIndex + tiffStart)..<(d.startIndex + tiffStart + tiffLen))
                if let s = CGImageSourceCreateWithData(t as CFData, nil), let img = CGImageSourceCreateImageAtIndex(s, 0, nil) { return img }
            }
            if wmfLen > 0, wmfStart + wmfLen <= d.count {
                return WMFRenderer.rasterize(d.subdata(in: (d.startIndex + wmfStart)..<(d.startIndex + wmfStart + wmfLen)))
            }
            return nil
        }
        return epsi(d) ?? IllustratorFile.draw(d)
    }

    /// `%%BeginPreview: w h depth lines` followed by `% hexdata` lines.
    static func epsi(_ d: Data) -> CGImage? {
        let text = String(decoding: d.prefix(4_000_000), as: UTF8.self)
        guard let r = text.range(of: "%%BeginPreview:") else { return nil }
        let rest = text[r.upperBound...]
        let lines = rest.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
        guard let first = lines.first else { return nil }
        let nums = first.split(separator: " ").compactMap { Int($0) }
        guard nums.count >= 3, nums[0] > 0, nums[1] > 0, [1, 2, 4, 8].contains(nums[2]),
              nums[0] <= 16_384, nums[1] <= 16_384, nums[0] * nums[1] <= ImageDecoder.mostPoints else { return nil }
        let w = nums[0], h = nums[1], depth = nums[2]
        var hex: [UInt8] = []
        for line in lines.dropFirst() {
            if line.hasPrefix("%%EndPreview") { break }
            var digit: UInt8?
            for c in line.utf8 where c != 0x25 && c != 0x20 {
                let v: UInt8
                switch c { case 0x30...0x39: v = c - 0x30; case 0x41...0x46: v = c - 0x37; case 0x61...0x66: v = c - 0x57; default: continue }
                if let dd = digit { hex.append(dd << 4 | v); digit = nil } else { digit = v }
            }
        }
        let rowBytes = (w * depth + 7) / 8
        guard hex.count >= rowBytes * h else { return nil }
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        let maxV = (1 << depth) - 1
        for y in 0..<h {
            for x in 0..<w {
                let bit = x * depth
                let byte = hex[y * rowBytes + bit / 8]
                let v = Int(byte >> (8 - depth - bit % 8)) & maxV
                let g = UInt8(255 - v * 255 / maxV) // EPSI: 0 = white
                let o = (y * w + x) * 4
                rgba[o] = g; rgba[o + 1] = g; rgba[o + 2] = g
            }
        }
        return makeRGBAImage(rgba, width: w, height: h)
    }
}
