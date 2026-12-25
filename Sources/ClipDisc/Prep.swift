import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Prep: the dull work done before a picture goes to Pixelmator or Photoshop.
/// One small set of choices, applied to everything that leaves the app (drag out, copy, save).
enum Prep {
    enum Size: String, CaseIterable, Identifiable {
        case x1 = "1", x2 = "2", x4 = "4", x8 = "8", a3 = "a3"
        var id: String { rawValue }
        var label: String { self == .a3 ? "A3" : rawValue + "×" }
    }

    static let cutoutKey = "prepCutout", sizeKey = "prepSize"
    /// A3 at 300 dpi, in pixels.
    static let a3Long = 4961, a3Short = 3508
    /// Keeps enlargements within what Pixelmator opens comfortably.
    static let maxSide = 10_000

    struct Options: Equatable {
        var cutout = true
        var size = Size.x1
        static var current: Options {
            let d = UserDefaults.standard
            return Options(cutout: d.object(forKey: cutoutKey) as? Bool ?? true,
                           size: Size(rawValue: d.string(forKey: sizeKey) ?? "") ?? .x1)
        }
        static func current(for item: ClipItem) -> Options { var o = current; if item.isWholePage { o.cutout = false }; return o }
        var isOriginal: Bool { !cutout && size == .x1 }
    }

    /// Whole-pixel enlargement factor: pixels stay square and sharp, never smudged.
    static func factor(width: Int, height: Int, size: Size) -> Int {
        guard width > 0, height > 0 else { return 1 }
        let hi = max(width, height), lo = min(width, height)
        let want: Int
        switch size {
        case .x1: want = 1
        case .x2: want = 2
        case .x4: want = 4
        case .x8: want = 8
        case .a3: want = max(1, min(a3Long / hi, a3Short / lo))
        }
        return max(1, min(want, maxSide / hi))
    }

    static func cutout(_ img: CGImage) -> CGImage { Imaging.trimmed(Imaging.knockout(img)) }

    static func enlarged(_ img: CGImage, by f: Int) -> CGImage {
        guard f > 1 else { return img }
        let w = img.width * f, h = img.height * f
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return img }
        ctx.interpolationQuality = .none
        ctx.setShouldAntialias(false)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? img
    }

    static func process(_ img: CGImage, _ o: Options = .current) -> CGImage {
        let base = o.cutout ? cutout(img) : img
        return enlarged(base, by: factor(width: base.width, height: base.height, size: o.size))
    }

    /// The size a picture will have after prep, for the label next to the choices.
    static func resultSize(_ img: CGImage, _ o: Options) -> (Int, Int) {
        let f = factor(width: img.width, height: img.height, size: o.size)
        return (img.width * f, img.height * f)
    }

    static func png(_ img: CGImage, _ o: Options) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        let dpi = o.size == .a3 ? 300 : 72
        CGImageDestinationAddImage(dest, img, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    // MARK: Frames

    /// Preps frames together: one crop box for all of them, so they stay lined up as layers.
    static func process(frames: [CGImage], _ o: Options) -> [CGImage] {
        guard let first = frames.first else { return [] }
        var list = frames
        if o.cutout {
            list = frames.map { Imaging.knockout($0) }
            var box: CGRect?
            for f in list { if let b = Imaging.contentBounds(f) { box = box.map { $0.union(b) } ?? b } }
            if let b = box {
                let r = b.insetBy(dx: -2, dy: -2).intersection(CGRect(x: 0, y: 0, width: first.width, height: first.height))
                list = list.map { $0.cropping(to: r) ?? $0 }
            }
        }
        let f = factor(width: list[0].width, height: list[0].height, size: o.size)
        return list.map { enlarged($0, by: f) }
    }

    /// Every frame of a GIF or FLI/FLC, as whole pictures.
    static func frames(_ item: ClipItem) -> [CGImage] {
        guard let data = try? item.loadData() else { return [] }
        if item.format.isAnimationFormat, let f = FlicDecoder(data: data) {
            return (0..<f.frameCount).compactMap { _ in f.nextFrame() }
        }
        if let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 1 {
            return (0..<CGImageSourceGetCount(src)).compactMap { CGImageSourceCreateImageAtIndex(src, $0, nil) }
        }
        return item.decode(data).map { [$0] } ?? []
    }

    // MARK: Files

    static func name(_ item: ClipItem, frame: Int? = nil, _ o: Options) -> String {
        var n = item.baseName
        if let frame { n += String(format: "_%03d", frame) }
        if o.cutout { n += "_cut" }
        let f = o.size == .a3 ? "A3" : o.size == .x1 ? "" : o.size.rawValue + "x"
        if !f.isEmpty { n += "_" + f }
        return n + ".png"
    }

    /// Writes a prepped PNG to the temporary folder, for dragging into other apps.
    static func temporaryFile(_ img: CGImage, item: ClipItem, frame: Int? = nil, _ options: Options? = nil) -> URL? {
        let o = options ?? .current(for: item)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ClipDisc", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name(item, frame: frame, o))
        guard let data = png(process(img, o), o), (try? data.write(to: url)) != nil else { return nil }
        return url
    }

    static func copy(_ img: CGImage, _ o: Options = .current) {
        let out = process(img, o)
        let pb = NSPasteboard.general
        pb.clearContents()
        if let data = png(out, o) { pb.setData(data, forType: .png) }   // keeps transparency for Pixelmator
        pb.writeObjects([NSImage(cgImage: out, size: NSSize(width: out.width, height: out.height))])
    }

    @MainActor static func save(_ img: CGImage, item: ClipItem, frame: Int? = nil) {
        let o = Options.current(for: item)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name(item, frame: frame, o)
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let out = process(img, o)
        try? png(out, o)?.write(to: url)
    }

    /// Saves every frame as its own PNG, in a new folder, next to a copy of the original file.
    @MainActor static func saveAllFrames(_ item: ClipItem, done: @escaping @MainActor (Int) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = "Save Frames Here"
        panel.message = "A folder named “\(item.baseName) frames” will be made here, with the original file inside."
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let o = Options.current
        Task.detached(priority: .userInitiated) {
            let n = writeFrames(item, into: parent, o)
            await MainActor.run { done(n) }
        }
    }

    @discardableResult
    static func writeFrames(_ item: ClipItem, into parent: URL, _ o: Options) -> Int {
        let fm = FileManager.default
        var dir = parent.appendingPathComponent(item.baseName + " frames", isDirectory: true)
        var k = 2
        while fm.fileExists(atPath: dir.path) { dir = parent.appendingPathComponent("\(item.baseName) frames \(k)", isDirectory: true); k += 1 }
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return 0 }
        if let data = try? item.loadData() { try? data.write(to: dir.appendingPathComponent(item.name)) }
        var n = 0
        for (i, f) in process(frames: frames(item), o).enumerated() {
            if let d = png(f, o), (try? d.write(to: dir.appendingPathComponent(name(item, frame: i + 1, o)))) != nil { n += 1 }
        }
        return n
    }
}
