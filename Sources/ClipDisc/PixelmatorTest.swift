import AppKit

extension SelfTest {
    /// `--pixelmator-test <folder> [how many fonts]`: sends pages of slogans to Pixelmator Pro the way the app does, and measures where the letters land.
    /// Closes only the documents it opened, without saving.
    @MainActor static func pixelmatorTest(out: String, count: Int) {
        setvbuf(stdout, nil, _IOLBF, 0)
        let dir = URL(fileURLWithPath: out); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let words = "Rabbit bÿte", all = FontSort.families(CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []).filter { !$0.foreign }
        // The usual one, then some from every kind, spread over the list.
        var fonts: [String?] = [nil, "Futura-Medium", "HelveticaNeue-Bold", "Georgia-Bold", "Zapfino"]
        let left = all.map(\.main.ps).filter { !fonts.contains($0) }, step = max(1, Double(left.count) / Double(max(1, count - fonts.count)))
        fonts += stride(from: 0.0, to: Double(left.count), by: step).map { left[Int($0)] }
        fonts = Array(fonts.prefix(count))
        let k = Ship.dpi / 25.4
        var bad: [String] = [], worst = 0.0
        for (n, page) in stride(from: 0, to: fonts.count, by: 4).map({ Array(fonts[$0..<min($0 + 4, fonts.count)]) }).enumerated() {
            var comp = Composition(); comp.background = .white
            for (i, f) in page.enumerated() {
                let e = CompositionRenderer.extent(words, f), size = min(130 / e.width, 34 / (e.up + e.down))
                var l = Layer.slogan(words, frame: CGRect(x: 40, y: 18 + Double(i) * 70, width: e.width * size, height: (e.up + e.down) * size)); l.font = f
                comp.layers.append(l)
            }
            let psd = dir.appendingPathComponent("page\(n).psd"), png = dir.appendingPathComponent("page\(n).png")
            try? Ship.psd(comp, sloganAsPicture: false)?.write(to: psd)
            try? FileManager.default.removeItem(at: png)
            let r = Pixelmator.ask(Pixelmator.script(comp, psd: psd) + """
            set o to ""
            repeat with t in (get text layers of d)
                set o to o & (font of text content of t as text) & "|" & (size of text content of t as text) & linefeed
            end repeat
            export d to (POSIX file "\(png.path)") as PNG
            close d saving no
            return o
            """)
            if let e = r.error { print("page \(n): \(e)"); bad.append("page \(n)"); continue }
            let got = r.answer.split(separator: "\n").map(String.init)
            guard let mine = CompositionRenderer.bitmap(comp, dpi: Ship.dpi), let src = CGImageSourceCreateWithURL(png as CFURL, nil), let theirs = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("page \(n): no picture"); bad.append("page \(n)"); continue }
            if n == 0, let p = Imaging.pngData(mine) { try? p.write(to: dir.appendingPathComponent("mine0.png")) }
            for (i, l) in comp.layers.enumerated() {
                let band = CGRect(x: 0, y: (18 + Double(i) * 70 - 17) * k, width: Double(mine.width), height: 69 * k).integral
                guard let a = ink(mine, band), let b = ink(theirs, band) else { print("  \(l.font ?? "usual"): no ink"); bad.append(l.font ?? "usual"); continue }
                let d = [b.minX - a.minX, b.minY - a.minY, b.maxX - a.maxX, b.maxY - a.maxY].map { $0 / k }, off = d.map(abs).max()!
                worst = max(worst, off)
                let want = CompositionRenderer.sloganFontName(l.font), has = got.contains { $0.hasPrefix(want + "|") }
                if off > 0.3 || !has { bad.append(want) }
                print(String(format: "  %@ %@ left %+.2f top %+.2f right %+.2f bottom %+.2f mm, size %.0f px %@", off > 0.3 || !has ? "FAIL" : "ok  ", want, d[0], d[1], d[2], d[3], CompositionRenderer.fontSize(l) * k, has ? "" : "arrived as \(got)"))
            }
        }
        print(String(format: "%d fonts, worst %.2f mm. ", fonts.count, worst) + (bad.isEmpty ? "all fine" : "\(bad.count) FAILED: \(bad)"))
    }

    /// The box around everything dark in part of a white page.
    private static func ink(_ img: CGImage, _ part: CGRect) -> CGRect? {
        guard let cut = img.cropping(to: part) else { return nil }
        let w = cut.width, h = cut.height
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.draw(cut, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in 0..<w where p[y * w + x] < 110 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        return x1 < 0 ? nil : CGRect(x: Double(x0), y: Double(y0), width: Double(x1 - x0), height: Double(y1 - y0))
    }
}
