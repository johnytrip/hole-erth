import Foundation
import CoreGraphics

/// Draws old Adobe Illustrator files (88 to 5.5), which most Macintosh clip art was saved as.
/// They look like PostScript, but the drawing itself is only a list of simple steps: move, line, curve, fill, stroke.
enum IllustratorFile {
    static func draw(_ d: Data, longest: CGFloat = 1600) -> CGImage? {
        guard d.count < 12_000_000, d.prefix(3000).range(of: Data("Adobe Illustrator".utf8)) != nil else { return nil }
        let b = [UInt8](d)
        func find(_ s: String, from: Int = 0) -> Int? { d.range(of: Data(s.utf8), in: min(d.endIndex, d.startIndex + from)..<d.endIndex).map { $0.upperBound - d.startIndex } }
        // The size, from the notes at the top. A better one may follow it.
        var box: CGRect?
        for key in ["%%HiResBoundingBox:", "%%BoundingBox:"] where box == nil {
            guard let p = find(key) else { continue }
            let line = b[p...].prefix { $0 != 10 && $0 != 13 }
            let n = String(decoding: line, as: UTF8.self).split(separator: " ").compactMap { Double($0) }.filter { abs($0) < 1_000_000 }       // also leaves out “nan” and “inf”
            if n.count >= 4, n[2] > n[0], n[3] > n[1] { box = CGRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1]) }
        }
        guard let box, let start = find("%%EndSetup") ?? find("%%EndProlog") else { return nil }
        let r = box.insetBy(dx: -1, dy: -1), f = longest / max(r.width, r.height), w = max(1, Int(r.width * f)), h = max(1, Int(r.height * f))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.scaleBy(x: f, y: f); c.translateBy(x: -r.minX, y: -r.minY)

        var nums: [CGFloat] = [], path = CGMutablePath(), together: CGMutablePath?, at = CGPoint.zero
        var fill = CGColor(gray: 0, alpha: 1), line = CGColor(gray: 0, alpha: 1), clip = false, depth = 0, painted = 0
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        func ink(_ n: ArraySlice<CGFloat>, tint: CGFloat = 1) -> CGColor {
            let v = n.map { min(1, max(0, $0)) * tint }, i = v.startIndex
            return CGColor(colorSpace: sRGB, components: [(1 - v[i]) * (1 - v[i + 3]), (1 - v[i + 1]) * (1 - v[i + 3]), (1 - v[i + 2]) * (1 - v[i + 3]), 1])!
        }
        func gray(_ v: CGFloat) -> CGColor { CGColor(colorSpace: sRGB, components: [v, v, v, 1])! }
        /// `how`: fill, stroke, both or neither.
        func paint(close: Bool, fills: Bool, strokes: Bool) {
            if close, !path.isEmpty { path.closeSubpath() }
            if let t = together { t.addPath(path) }
            else {
                if clip { if !path.isEmpty { c.addPath(path); c.clip() }; clip = false }
                if !path.isEmpty { show(path, fills, strokes) }
            }
            how = (fills, strokes)
            path = CGMutablePath()
        }
        var how = (false, false)
        func show(_ p: CGPath, _ fills: Bool, _ strokes: Bool) {
            if fills { c.addPath(p); c.setFillColor(fill); c.fillPath(using: together == nil ? .winding : .evenOdd) }
            if strokes { c.addPath(p); c.setStrokeColor(line); c.strokePath() }
            if fills || strokes { painted += 1 }
        }
        func p(_ k: Int) -> CGPoint { CGPoint(x: nums[nums.count - k], y: nums[nums.count - k + 1]) }

        var i = start
        while i < b.count {
            let ch = b[i]
            if ch <= 32 { i += 1; continue }
            if ch == 0x25 {      // a note, up to the end of the line
                let s = i; while i < b.count, b[i] != 10, b[i] != 13 { i += 1 }
                if b[s..<i].starts(with: Array("%%Trailer".utf8)) || b[s..<i].starts(with: Array("%%PageTrailer".utf8)) { break }
                continue
            }
            if ch == 0x28 {      // words in brackets: skipped
                var level = 0
                while i < b.count { if b[i] == 0x5C { i += 2; continue }; if b[i] == 0x28 { level += 1 } else if b[i] == 0x29 { level -= 1; if level == 0 { i += 1; break } }; i += 1 }
                continue
            }
            if ch == 0x5B || ch == 0x5D || ch == 0x7B || ch == 0x7D { i += 1; continue }
            let s = i
            while i < b.count, b[i] > 32, ![0x28, 0x5B, 0x5D, 0x7B, 0x7D, 0x25].contains(b[i]) { i += 1 }
            if i == s { i += 1; continue }
            let word = String(decoding: b[s..<i], as: UTF8.self)
            if let n = Double(word) { nums.append(n.isFinite ? min(1e7, max(-1e7, CGFloat(n))) : 0); continue }
            let n = nums.count
            switch word {
            case "m" where n >= 2: at = p(2); path.move(to: at)
            case "l" where n >= 2, "L" where n >= 2: guard !path.isEmpty else { break }; at = p(2); path.addLine(to: at)
            case "c" where n >= 6, "C" where n >= 6: guard !path.isEmpty else { break }; at = p(2); path.addCurve(to: at, control1: p(6), control2: p(4))
            case "v" where n >= 4, "V" where n >= 4: guard !path.isEmpty else { break }; let from = at; at = p(2); path.addCurve(to: at, control1: from, control2: p(4))
            case "y" where n >= 4, "Y" where n >= 4: guard !path.isEmpty else { break }; at = p(2); path.addCurve(to: at, control1: p(4), control2: at)
            case "f", "F": paint(close: word == "f", fills: true, strokes: false)
            case "s", "S": paint(close: word == "s", fills: false, strokes: true)
            case "b", "B": paint(close: word == "b", fills: true, strokes: true)
            case "n", "N": paint(close: word == "n", fills: false, strokes: false)
            case "*u": together = CGMutablePath()
            case "*U": if let t = together { show(t, how.0, how.1); together = nil }
            case "W": clip = true
            case "q": c.saveGState(); depth += 1
            case "Q": if depth > 0 { c.restoreGState(); depth -= 1 }
            case "g" where n >= 1: fill = gray(nums[n - 1])
            case "G" where n >= 1: line = gray(nums[n - 1])
            case "k" where n >= 4: fill = ink(nums[(n - 4)...])
            case "K" where n >= 4: line = ink(nums[(n - 4)...])
            case "x" where n >= 5: fill = ink(nums[(n - 5)..<(n - 1)], tint: 1 - nums[n - 1])
            case "X" where n >= 5: line = ink(nums[(n - 5)..<(n - 1)], tint: 1 - nums[n - 1])
            case "Xa" where n >= 3: fill = CGColor(colorSpace: sRGB, components: [nums[n - 3], nums[n - 2], nums[n - 1], 1])!
            case "XA" where n >= 3: line = CGColor(colorSpace: sRGB, components: [nums[n - 3], nums[n - 2], nums[n - 1], 1])!
            case "w" where n >= 1: c.setLineWidth(max(0.1, nums[n - 1]))
            case "J" where n >= 1: c.setLineCap(CGLineCap(rawValue: Int32(clamping: Int(nums[n - 1]))) ?? .butt)
            case "j" where n >= 1: c.setLineJoin(CGLineJoin(rawValue: Int32(clamping: Int(nums[n - 1]))) ?? .miter)
            case "M" where n >= 1: c.setMiterLimit(max(1, nums[n - 1]))
            case "d" where n >= 1: let l = nums.dropLast().filter { $0 >= 0 }; c.setLineDash(phase: nums[n - 1], lengths: l.reduce(0, +) > 0 ? Array(l) : [])
            default: break
            }
            nums.removeAll(keepingCapacity: true)
        }
        return painted > 0 ? c.makeImage() : nil
    }
}
