import Foundation
import CoreGraphics

/// Finds the pictures on a scanned page: whatever is drawn in shapes much bigger than letters.
enum PictureFinder {
    /// Pieces of the page, biggest first. An empty list with `full` means the whole page is one picture.
    static func find(_ img: CGImage) -> (cuts: [PageRef.Cut], full: Bool) {
        // Work at one size, so "bigger than a letter" means the same on every scan.
        let w = 600, h = min(1200, max(200, Int((Double(img.height) / Double(img.width) * 600).rounded())))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return ([], false) }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let base = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return ([], false) }

        // The paper is the commonest light tone; a dark or colourful page counts as one picture.
        var hist = [Int](repeating: 0, count: 256)
        for i in 0..<(w * h) { hist[Int(base[i])] += 1 }
        var paper = 255, best = 0
        for v in 128..<256 { let s = hist[max(0, v - 6)...min(255, v + 6)].reduce(0, +); if s > best { best = s; paper = v } }
        if Double(best) < Double(w * h) * 0.30 { return ([], true) }
        let ink = min(paper - 34, 205)

        var mark = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) where Int(base[i]) < ink { mark[i] = 1 }
        struct Box { var x0, y0, x1, y1, n: Int; var w: Int { x1 - x0 + 1 }; var h: Int { y1 - y0 + 1 } }
        var big: [Box] = [], stack: [Int] = []
        for start in 0..<(w * h) where mark[start] == 1 {
            var b = Box(x0: w, y0: h, x1: 0, y1: 0, n: 0)
            stack.append(start); mark[start] = 2
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                b.n += 1
                if x < b.x0 { b.x0 = x }; if x > b.x1 { b.x1 = x }; if y < b.y0 { b.y0 = y }; if y > b.y1 { b.y1 = y }
                for ny in max(0, y - 1)...min(h - 1, y + 1) { for nx in max(0, x - 1)...min(w - 1, x + 1) {
                    let j = ny * w + nx
                    if mark[j] == 1 { mark[j] = 2; stack.append(j) }
                } }
            }
            // Letters, rules, and the dark rim of the scan are left out.
            let rim = (b.x0 <= 2 && b.w < 40) || (b.x1 >= w - 3 && b.w < 40) || (b.y0 <= 2 && b.h < 40) || (b.y1 >= h - 3 && b.h < 40)
            if b.w >= 34, b.h >= 34, !rim { big.append(b) }
        }
        // A frame around the page, or around nearly all of it, says nothing about what is inside.
        big.removeAll { $0.w > w * 85 / 100 && $0.h > h * 80 / 100 && $0.n < $0.w * $0.h / 6 }
        // Parts that touch or nearly touch are one picture.
        let gap = 9
        var joined = true
        while joined {
            joined = false
            outer: for a in big.indices { for b in big.indices where b > a {
                let p = big[a], q = big[b]
                if p.x0 - gap <= q.x1, q.x0 - gap <= p.x1, p.y0 - gap <= q.y1, q.y0 - gap <= p.y1 {
                    big[a] = Box(x0: min(p.x0, q.x0), y0: min(p.y0, q.y0), x1: max(p.x1, q.x1), y1: max(p.y1, q.y1), n: p.n + q.n)
                    big.remove(at: b); joined = true; break outer
                }
            } }
        }
        var cuts: [PageRef.Cut] = [], full = false
        for b in big.sorted(by: { $0.w * $0.h > $1.w * $1.h }) {
            let share = Double(b.w * b.h) / Double(w * h)
            if share > 0.62 { full = true; continue }
            guard share > 0.022, b.w >= 66, b.h >= 66, b.w < b.h * 6, b.h < b.w * 5, b.n * 40 > b.w * b.h else { continue }
            let m = 4, x0 = max(0, b.x0 - m), y0 = max(0, b.y0 - m), x1 = min(w, b.x1 + 1 + m), y1 = min(h, b.y1 + 1 + m)
            cuts.append(.init(x: Double(x0) / Double(w), y: Double(y0) / Double(h), w: Double(x1 - x0) / Double(w), h: Double(y1 - y0) / Double(h)))
        }
        return (cuts, full && cuts.isEmpty)
    }
}
