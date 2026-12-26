import AppKit

extension SelfTest {
    /// Prints how the fonts on this Mac are sorted and draws a sheet of each kind.
    @MainActor static func fontTest(out: String) {
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let t0 = Date(), all = FontSort.families(CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? [])
        print(all.count, "families in", String(format: "%.1f s", Date().timeIntervalSince(t0)))
        for k in FontKind.allCases {
            let v = all.filter { $0.kind == k && !$0.foreign }
            print("\n## \(k.name) \(v.count): " + v.map { "\($0.name) [\($0.main.style)]" + ($0.faces.count > 1 ? "×\($0.faces.count)" : "") }.joined(separator: ", "))
            let cols = 5, rh = 60, cw = 300, H = max(1, (v.count + cols - 1) / cols) * rh
            guard let c = CGContext(data: nil, width: cols * cw, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: cols * cw, height: H))
            for (i, f) in v.enumerated() {
                let e = CompositionRenderer.extent("Rabbit bite", f.main.ps), size = min(34 / (e.up + e.down), 280 / e.width)
                let x = Double(i % cols * cw + 6), y = Double(H - (i / cols + 1) * rh)
                c.textPosition = CGPoint(x: x, y: y + 18 + e.down * size); CTLineDraw(CompositionRenderer.line("Rabbit bite", size: size, f.main.ps), c)
                c.textPosition = CGPoint(x: x, y: y + 5); CTLineDraw(CompositionRenderer.line(f.name, size: 11, "ArialMT", color: CGColor(red: 0.8, green: 0, blue: 0, alpha: 1)), c)
            }
            if let im = c.makeImage(), let png = Imaging.pngData(im) { try? png.write(to: URL(fileURLWithPath: out + "/\(k.rawValue).png")) }
        }
        print("\n## foreign \(all.filter(\.foreign).count): " + all.filter(\.foreign).map(\.name).joined(separator: ", "))
        let s = FontSort.shapeScore(all)
        print("\nshape rule: \(s.right) of \(s.of) right\n" + s.wrong.joined(separator: "; "))
    }
}
