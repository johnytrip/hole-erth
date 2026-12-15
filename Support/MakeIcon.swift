import AppKit
// Draws the app icon: a shiny CD-ROM on a warm rounded tile.
let out = CommandLine.arguments[1]
for (size, scales) in [(16, [1, 2]), (32, [1, 2]), (128, [1, 2]), (256, [1, 2]), (512, [1, 2])] {
    for s in scales {
        let px = size * s
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let c = NSGraphicsContext.current!.cgContext
        let f = CGFloat(px)
        let tile = CGRect(x: f * 0.1, y: f * 0.1, width: f * 0.8, height: f * 0.8)
        let path = CGPath(roundedRect: tile, cornerWidth: f * 0.18, cornerHeight: f * 0.18, transform: nil)
        c.addPath(path); c.clip()
        let g = CGGradient(colorsSpace: nil, colors: [NSColor(red: 0.98, green: 0.55, blue: 0.25, alpha: 1).cgColor,
                                                      NSColor(red: 0.80, green: 0.22, blue: 0.40, alpha: 1).cgColor] as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: f), end: CGPoint(x: f, y: 0), options: [])
        let center = CGPoint(x: f / 2, y: f / 2), r = f * 0.3
        let disc = CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
        c.setShadow(offset: CGSize(width: 0, height: -f * 0.01), blur: f * 0.03, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        c.setFillColor(NSColor(white: 0.86, alpha: 1).cgColor); c.fillEllipse(in: disc)
        c.setShadow(offset: .zero, blur: 0)
        c.saveGState(); c.addEllipse(in: disc); c.clip()
        let sheen = CGGradient(colorsSpace: nil, colors: [NSColor.systemTeal.withAlphaComponent(0.55).cgColor, NSColor.white.withAlphaComponent(0.1).cgColor,
                                                          NSColor.systemPurple.withAlphaComponent(0.5).cgColor, NSColor.systemYellow.withAlphaComponent(0.45).cgColor] as CFArray,
                               locations: [0, 0.35, 0.65, 1])!
        c.drawLinearGradient(sheen, start: CGPoint(x: disc.minX, y: disc.maxY), end: CGPoint(x: disc.maxX, y: disc.minY), options: [])
        c.restoreGState()
        c.setStrokeColor(NSColor.white.withAlphaComponent(0.6).cgColor); c.setLineWidth(max(1, f * 0.006))
        for k in [0.62, 0.8] { let rr = r * k; c.strokeEllipse(in: CGRect(x: center.x - rr, y: center.y - rr, width: 2 * rr, height: 2 * rr)) }
        let hub = r * 0.34
        c.setFillColor(NSColor(white: 0.97, alpha: 1).cgColor); c.fillEllipse(in: CGRect(x: center.x - hub, y: center.y - hub, width: 2 * hub, height: 2 * hub))
        let hole = r * 0.12
        c.setBlendMode(.clear); c.fillEllipse(in: CGRect(x: center.x - hole, y: center.y - hole, width: 2 * hole, height: 2 * hole))
        NSGraphicsContext.restoreGraphicsState()
        let name = s == 1 ? "icon_\(size)x\(size).png" : "icon_\(size)x\(size)@2x.png"
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
    }
}
