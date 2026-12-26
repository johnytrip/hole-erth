import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()
    private let queue = OperationQueue()
    /// Thumbnails are generated once per disc and kept here (under ~/Library/Caches).
    var diskDirectory: URL? {
        didSet { if let d = diskDirectory { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) } }
    }

    init() {
        cache.countLimit = 3000
        queue.maxConcurrentOperationCount = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        queue.qualityOfService = .userInitiated
    }

    static func cacheDirectory(discKey: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipDisc/\(discKey)/thumbs-v2", isDirectory: true)
    }

    func clear() { cache.removeAllObjects() }
    func cached(_ id: String) -> NSImage? { cache.object(forKey: id as NSString) }

    func fileURL(_ id: String, trim: Bool) -> URL? {
        guard let d = diskDirectory else { return nil }
        let h = Insecure.SHA1.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return d.appendingPathComponent(h + (trim ? "-t" : "-f") + ".png")
    }

    /// Writes a thumbnail to disk if there isn't one yet (used by the background analyzer).
    func storeIfMissing(_ id: String, decoded cg: CGImage, trim: Bool) {
        guard let u = fileURL(id, trim: trim), !FileManager.default.fileExists(atPath: u.path) else { return }
        if let png = Imaging.pngData(Imaging.thumbnail(cg, maxSide: 320, trim: trim)) { try? png.write(to: u) }
    }

    /// Downloads wait here, not in the decoding queue, so a slow server never holds up pictures already on the Mac.
    private let network: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 4; q.qualityOfService = .userInitiated; return q
    }()

    func thumbnail(for item: ClipItem, trim: Bool) async -> NSImage? {
        if let c = cached(item.id) { return c }
        if let p = item.page {          // scanned pages have their own small copies; the disc's folder isn't used
            var img: NSImage?
            guard await run(on: network, { if let cg = p.small() { img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)) } }) else { return nil }
            if let img { cache.setObject(img, forKey: item.id as NSString) }
            return img
        }
        let hasFile = fileURL(item.id, trim: trim).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        if !hasFile, case .remote(let f) = item.source, !ArchiveOrg.isCached(f) {
            // Scrolled past before its turn came? Then it is skipped, so the pictures in view come first.
            guard await run(on: network, { _ = try? ArchiveOrg.data(f) }) else { return nil }
        }
        var img: NSImage?
        guard await run(on: queue, {
            autoreleasepool {
                let file = self.fileURL(item.id, trim: trim)
                if let file, let d = try? Data(contentsOf: file), let i = NSImage(data: d), let rep = i.representations.first {
                    i.size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
                    img = i
                } else if let data = try? item.loadData(), let cg = item.decode(data) {
                    let t = Imaging.thumbnail(cg, maxSide: 320, trim: trim)
                    img = NSImage(cgImage: t, size: NSSize(width: t.width, height: t.height))
                    if let file, let png = Imaging.pngData(t) { try? png.write(to: file) }
                }
            }
        }) else { return nil }
        if let img { cache.setObject(img, forKey: item.id as NSString) }
        return img
    }

    /// Runs `work` on `q` unless the calling task is cancelled before it starts; newest requests go first.
    private func run(on q: OperationQueue, _ work: @escaping () -> Void) async -> Bool {
        final class Flag: @unchecked Sendable { var cancelled = false }
        let flag = Flag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                let op = BlockOperation {
                    if flag.cancelled { c.resume(returning: false); return }
                    work(); c.resume(returning: true)
                }
                op.queuePriority = .high
                // Older waiting requests drop a step, so whatever just scrolled into view is fetched first.
                for o in q.operations where !o.isExecuting && o.queuePriority.rawValue > Operation.QueuePriority.veryLow.rawValue {
                    o.queuePriority = Operation.QueuePriority(rawValue: o.queuePriority.rawValue - 4) ?? .veryLow
                }
                q.addOperation(op)
            }
        } onCancel: { flag.cancelled = true }
    }
}

enum Imaging {
    /// Draws the image on white (old clipart often uses transparency or no background).
    static func flatten(_ img: CGImage) -> (CGContext, [UInt8])? {
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let p = ctx.data else { return nil }
        let buf = [UInt8](UnsafeBufferPointer(start: p.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
        return (ctx, buf)
    }

    /// Bounding box of content that differs from the corner color, in top-left pixel coordinates.
    static func contentBounds(_ img: CGImage) -> CGRect? {
        guard let (_, px) = flatten(img) else { return nil }
        let w = img.width, h = img.height
        let bg = (px[0], px[1], px[2])
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            var row = y * w * 4
            for x in 0..<w {
                if abs(Int(px[row]) - Int(bg.0)) > 24 || abs(Int(px[row + 1]) - Int(bg.1)) > 24 || abs(Int(px[row + 2]) - Int(bg.2)) > 24 {
                    if x < minX { minX = x }; if x > maxX { maxX = x }
                    if y < minY { minY = y }; if y > maxY { maxY = y }
                }
                row += 4
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    static func thumbnail(_ img: CGImage, maxSide: Int, trim: Bool) -> CGImage {
        var src = img
        if trim, let b = contentBounds(img) {
            let full = CGFloat(img.width * img.height)
            if b.width * b.height < full * 0.8 {
                let pad: CGFloat = 6
                let r = b.insetBy(dx: -pad, dy: -pad).intersection(CGRect(x: 0, y: 0, width: img.width, height: img.height))
                if let (ctx, _) = flatten(img), let flat = ctx.makeImage(), let c = flat.cropping(to: r) { src = c }
            }
        }
        let w = src.width, h = src.height
        let scale = min(1, Double(maxSide) / Double(max(w, h)))
        if scale >= 1 { return src }
        let tw = max(1, Int(Double(w) * scale)), th = max(1, Int(Double(h) * scale))
        guard let ctx = CGContext(data: nil, width: tw, height: th, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return src }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: tw, height: th))
        ctx.interpolationQuality = .high
        ctx.draw(src, in: CGRect(x: 0, y: 0, width: tw, height: th))
        return ctx.makeImage() ?? src
    }

    /// Crops to the content box, keeping transparency.
    static func trimmed(_ img: CGImage) -> CGImage {
        guard let b = contentBounds(img) else { return img }
        if b.width * b.height >= CGFloat(img.width * img.height) * 0.98 { return img }
        let r = b.insetBy(dx: -2, dy: -2).intersection(CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return img.cropping(to: r) ?? img
    }

    /// Makes the background transparent: flood-fills from the edges through pixels close to the
    /// corner color, so white areas inside the drawing (eyes, highlights) stay white.
    static func knockout(_ img: CGImage, tolerance: Int = 40) -> CGImage {
        let w = img.width, h = img.height
        guard w > 2, h > 2, w * h <= 16_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let base = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return img }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = UnsafeMutableBufferPointer(start: base, count: w * h * 4)
        // Background = the most common corner color; skip if the corners disagree (a full-bleed picture).
        let corners = [0, w - 1, (h - 1) * w, h * w - 1]
        func color(_ i: Int) -> (Int, Int, Int, Int) { (Int(p[i * 4]), Int(p[i * 4 + 1]), Int(p[i * 4 + 2]), Int(p[i * 4 + 3])) }
        func close(_ a: (Int, Int, Int, Int), _ b: (Int, Int, Int, Int)) -> Bool {
            if a.3 < 16 && b.3 < 16 { return true }
            return abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2) <= tolerance && abs(a.3 - b.3) < 64
        }
        var bg = color(corners[0]), votes = 0
        for c in corners { let v = corners.filter { close(color($0), color(c)) }.count; if v > votes { votes = v; bg = color(c) } }
        guard votes >= 3, bg.3 > 16 else { return img }
        var seen = [Bool](repeating: false, count: w * h)
        var stack: [Int] = []
        for x in 0..<w { stack.append(x); stack.append((h - 1) * w + x) }
        for y in 0..<h { stack.append(y * w); stack.append(y * w + w - 1) }
        while let i = stack.popLast() {
            if seen[i] { continue }
            seen[i] = true
            guard close(color(i), bg) else { continue }
            p[i * 4] = 0; p[i * 4 + 1] = 0; p[i * 4 + 2] = 0; p[i * 4 + 3] = 0
            let x = i % w, y = i / w
            if x > 0 { stack.append(i - 1) }; if x < w - 1 { stack.append(i + 1) }
            if y > 0 { stack.append(i - w) }; if y < h - 1 { stack.append(i + w) }
        }
        // Soft edge: where the fill stopped, pixels mixed with the background (anti-aliasing,
        // JPEG haze) become partly see-through, with the background taken out of their colour,
        // so no light rim is left around the drawing.
        // Full-colour pictures (scans, JPEGs) get a two-pixel rim judged against the colour just
        // inside; pictures of 256 colours or fewer (pixel art) only lose pixels very close to the
        // background, so their flat fills stay solid.
        let orig = Array(p)
        func dist(_ i: Int) -> Int { abs(Int(orig[i * 4]) - bg.0) + abs(Int(orig[i * 4 + 1]) - bg.1) + abs(Int(orig[i * 4 + 2]) - bg.2) }
        var palette = Set<UInt32>()
        for i in stride(from: 0, to: w * h, by: max(1, w * h / 200_000)) where palette.count <= 256 {
            palette.insert(UInt32(orig[i * 4]) << 16 | UInt32(orig[i * 4 + 1]) << 8 | UInt32(orig[i * 4 + 2]))
        }
        let fullColour = palette.count > 256
        func cleared(_ i: Int) -> Bool { p[i * 4 + 3] == 0 && seen[i] }
        var rim: [Int] = []
        var inRim = [Bool](repeating: false, count: w * h)
        for i in 0..<(w * h) where seen[i] && p[i * 4 + 3] == 255 { rim.append(i); inRim[i] = true }
        if fullColour {
            for i in rim {
                let x = i % w, y = i / w
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, ny >= 0, nx < w, ny < h else { continue }
                    let j = ny * w + nx
                    if !inRim[j] && !cleared(j) { inRim[j] = true; rim.append(j) }
                }
            }
        }
        var alpha: [(Int, Double)] = []
        for i in rim {
            let d = dist(i)
            var a: Double
            if fullColour {
                // Compare with the strongest colour within two pixels: that's what the edge was mixed from.
                let x = i % w, y = i / w
                var ref = d
                for ny in max(0, y - 2)...min(h - 1, y + 2) { for nx in max(0, x - 2)...min(w - 1, x + 2) {
                    let j = ny * w + nx
                    if !cleared(j) { ref = max(ref, dist(j)) }
                } }
                a = ref > 0 ? Double(d) / Double(ref) : 1
            } else {
                let soft = tolerance * 3
                a = d < soft ? Double(d) / Double(soft) : 1
            }
            if a < 0.95 { alpha.append((i, a)) }
        }
        for (i, a) in alpha {
            for k in 0..<3 {
                let c = Double(orig[i * 4 + k]), b = Double(k == 0 ? bg.0 : k == 1 ? bg.1 : bg.2)
                p[i * 4 + k] = UInt8(min(a * 255, max(0, c - b * (1 - a))))
            }
            p[i * 4 + 3] = UInt8(a * 255)
        }
        return ctx.makeImage() ?? img
    }

    /// Recolours by brightness: black → ink, white → paper, greys in between. Transparency is kept.
    static func duotone(_ img: CGImage, ink: RGBA, paper: RGBA) -> CGImage {
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let base = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return img }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = UnsafeMutableBufferPointer(start: base, count: w * h * 4)
        let i0 = [ink.r, ink.g, ink.b].map { $0 * 255 }, p0 = [paper.r, paper.g, paper.b].map { $0 * 255 }
        for i in stride(from: 0, to: p.count, by: 4) {
            let a = Double(p[i + 3])
            guard a > 0 else { continue }
            // Un-premultiply, take brightness, then mix and premultiply again.
            let l = (Double(p[i]) * 0.299 + Double(p[i + 1]) * 0.587 + Double(p[i + 2]) * 0.114) / a
            let t = min(1, max(0, l))
            for k in 0..<3 { p[i + k] = UInt8(min(255, (i0[k] + (p0[k] - i0[k]) * t) * a / 255)) }
        }
        return ctx.makeImage() ?? img
    }

    static func pngData(_ img: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}

enum Exporter {
    static func write(_ item: ClipItem, to url: URL, asPNG: Bool, prep: Bool = true) throws {
        let data = try item.loadData()
        if asPNG {
            let o = prep ? Prep.Options.current(for: item) : Prep.Options(cutout: false, size: .x1)   // PNGs leave the app prepped
            guard let cg = item.decode(data), let png = Prep.png(Prep.process(cg, o), o) else {
                throw ZipError.extractFailed(item.name)
            }
            try png.write(to: url)
        } else {
            try data.write(to: url)
        }
    }

    /// Writes a PNG to a temp folder, for drag-and-drop and sharing.
    static func temporaryPNG(_ item: ClipItem) -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HoleErth", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(Prep.name(item, .current(for: item)))
        do { try write(item, to: url, asPNG: true); return url } catch { return nil }
    }

    static func copyToPasteboard(_ item: ClipItem) {
        guard let data = try? item.loadData(), let cg = item.decode(data) else { return }
        Prep.copy(cg, .current(for: item))
    }

    @MainActor static func saveSingle(_ item: ClipItem, original: Bool) {
        let panel = NSSavePanel()
        let png = !original || item.format.needsConversion
        panel.nameFieldStringValue = png ? Prep.name(item, original ? Prep.Options(cutout: false, size: .x1) : .current(for: item)) : item.name
        if png { panel.allowedContentTypes = [.png] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? write(item, to: url, asPNG: png, prep: !original)
    }
}
