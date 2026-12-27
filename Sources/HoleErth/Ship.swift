import Foundation
import AppKit
import CoreGraphics
import CoreText

// MARK: - Layered PSD

/// A picture layer for a PSD at a position on the canvas. It is packed at once: a large page has hundreds of megabytes of points,
/// and keeping them for every layer would fill the memory.
struct PSDLayer {
    var name: String
    var left: Int, top: Int, width: Int, height: Int
    var opacity: Double = 1
    var visible = true
    /// Opacity, red, green, blue.
    let channels: [Data]

    /// `rgba`: width × height × 4, straight (not premultiplied) alpha.
    init(name: String, left: Int, top: Int, width: Int, height: Int, rgba: [UInt8], opacity: Double = 1) {
        self.name = name; self.left = left; self.top = top; self.width = width; self.height = height; self.opacity = opacity
        channels = [3, 0, 1, 2].map { PSDWriter.rleChannel(rgba, width: width, height: height, offset: $0) }
    }
}

/// Writes Photoshop documents with real layers. Pixelmator Pro, Photoshop, Affinity and Photopea open them.
enum PSDWriter {
    static func data(width: Int, height: Int, dpi: Double, layers: [PSDLayer], composite: [UInt8]) -> Data {
        var d = Data()
        // Header
        d.append(contentsOf: Array("8BPS".utf8)); d.u16(1); d.append(Data(count: 6))
        d.u16(3); d.u32(UInt32(height)); d.u32(UInt32(width)); d.u16(8); d.u16(3)   // RGB, 8 bits
        d.u32(0)   // colour mode data
        // Image resources: resolution
        var res = Data()
        res.append(contentsOf: Array("8BIM".utf8)); res.u16(0x03ED); res.u16(0)   // empty name
        res.u32(16)
        let fixed = UInt32(dpi * 65536)
        res.u32(fixed); res.u16(1); res.u16(1); res.u32(fixed); res.u16(1); res.u16(1)
        d.u32(UInt32(res.count)); d.append(res)
        // Layers
        var info = Data()
        info.i16(Int16(layers.count))
        for l in layers {
            info.i32(Int32(l.top)); info.i32(Int32(l.left)); info.i32(Int32(l.top + l.height)); info.i32(Int32(l.left + l.width))
            info.u16(4)
            for (id, c) in zip([-1, 0, 1, 2], l.channels) { info.i16(Int16(id)); info.u32(UInt32(c.count)) }
            info.append(contentsOf: Array("8BIMnorm".utf8))
            info.append(UInt8(max(0, min(255, (l.opacity * 255).rounded()))))
            info.append(0)                              // clipping: base
            info.append(l.visible ? 0 : 2)              // flags: bit 1 = hidden
            info.append(0)
            var extra = Data()
            extra.u32(0); extra.u32(0)                  // no mask, no blending ranges
            extra.append(pascal(l.name, padTo: 4))
            // Unicode name, so accents and symbols survive.
            var uni = Data()
            let utf16 = Array(l.name.utf16)
            uni.u32(UInt32(utf16.count)); for c in utf16 { uni.u16(c) }
            while uni.count % 4 != 0 { uni.append(0) }
            extra.append(contentsOf: Array("8BIMluni".utf8)); extra.u32(UInt32(uni.count)); extra.append(uni)
            info.u32(UInt32(extra.count)); info.append(extra)
        }
        for l in layers { for c in l.channels { info.append(c) } }
        if info.count % 2 != 0 { info.append(0) }
        var lm = Data()
        lm.u32(UInt32(info.count)); lm.append(info)
        lm.u32(0)   // global layer mask
        d.u32(UInt32(lm.count)); d.append(lm)
        // Flattened image, for apps that don't read layers.
        d.u16(1)
        var counts = Data(), rows = Data()
        for k in 0..<3 {
            for y in 0..<height {
                let r = packBits(composite, start: y * width * 4 + k, count: width, stride: 4)
                counts.u16(UInt16(r.count)); rows.append(contentsOf: r)
            }
        }
        d.append(counts); d.append(rows)
        return d
    }

    static func rleChannel(_ px: [UInt8], width: Int, height: Int, offset: Int) -> Data {
        var d = Data(); d.u16(1)
        var counts = Data(), rows = Data()
        for y in 0..<height {
            let r = packBits(px, start: y * width * 4 + offset, count: width, stride: 4)
            counts.u16(UInt16(r.count)); rows.append(contentsOf: r)
        }
        d.append(counts); d.append(rows)
        return d
    }

    /// PackBits run-length encoding of one row of one channel.
    static func packBits(_ px: [UInt8], start: Int, count n: Int, stride s: Int) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(n / 4 + 8)
        func at(_ i: Int) -> UInt8 { px[start + i * s] }
        var i = 0
        while i < n {
            var run = 1
            while i + run < n && run < 128 && at(i + run) == at(i) { run += 1 }
            if run >= 2 {
                out.append(UInt8(bitPattern: Int8(1 - run))); out.append(at(i)); i += run
            } else {
                var j = i + 1
                while j < n && j - i < 128 && !(j + 1 < n && at(j) == at(j + 1)) { j += 1 }
                out.append(UInt8(j - i - 1))
                for k in i..<j { out.append(at(k)) }
                i = j
            }
        }
        return out
    }

    private static func pascal(_ s: String, padTo m: Int) -> Data {
        let bytes = Array((s.data(using: .macOSRoman, allowLossyConversion: true) ?? Data()).prefix(255))
        var d = Data([UInt8(bytes.count)]); d.append(contentsOf: bytes)
        while d.count % m != 0 { d.append(0) }
        return d
    }
}

private extension Data {
    mutating func u16(_ v: UInt16) { append(UInt8(v >> 8)); append(UInt8(v & 255)) }
    mutating func u32(_ v: UInt32) { for k in [24, 16, 8, 0] { append(UInt8(v >> UInt32(k) & 255)) } }
    mutating func i16(_ v: Int16) { u16(UInt16(bitPattern: v)) }
    mutating func i32(_ v: Int32) { u32(UInt32(bitPattern: v)) }
}

// MARK: - The page as layers

enum Ship {
    static let dpi = 300.0

    /// Draws into a fresh transparent bitmap with the page's top-left millimetre space, then returns straight RGBA.
    private static func raster(width w: Int, height h: Int, originMM: CGPoint, pxPerMM: Double, _ draw: (CGContext) -> Void) -> [UInt8]? {
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let p = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: pxPerMM, y: -pxPerMM)
        ctx.translateBy(x: -originMM.x, y: -originMM.y)
        draw(ctx)
        var buf = [UInt8](UnsafeBufferPointer(start: p, count: w * h * 4))
        for i in stride(from: 0, to: buf.count, by: 4) where buf[i + 3] > 0 && buf[i + 3] < 255 {
            let a = Double(buf[i + 3]) / 255
            for k in 0..<3 { buf[i + k] = UInt8(min(255, (Double(buf[i + k]) / a).rounded())) }
        }
        return buf
    }

    /// Box a layer covers on the page after rotation, in millimetres.
    static func bounds(_ l: Layer) -> CGRect {
        let f = l.frame, a = l.rotation * .pi / 180
        let c = CGPoint(x: f.midX, y: f.midY)
        let pts = [CGPoint(x: -f.width / 2, y: -f.height / 2), CGPoint(x: f.width / 2, y: -f.height / 2),
                   CGPoint(x: f.width / 2, y: f.height / 2), CGPoint(x: -f.width / 2, y: f.height / 2)].map {
            CGPoint(x: c.x + $0.x * cos(a) - $0.y * sin(a), y: c.y + $0.x * sin(a) + $0.y * cos(a))
        }
        let xs = pts.map(\.x), ys = pts.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    static func layerName(_ l: Layer) -> String { l.text ?? (l.asset.name as NSString).deletingPathExtension }

    /// The slogans that can be handed over as text you can edit. Text always arrives on top, and upright,
    /// so a slogan that is turned, mirrored or partly behind a picture is sent as a picture and looks the way you made it.
    static func liveSlogans(_ comp: Composition) -> [Layer] {
        var live: [Layer] = [], covered: [CGRect] = []
        for l in comp.layers.reversed() {       // from the top down
            if l.isText, l.rotation == 0, !l.flipH, !l.flipV, !covered.contains(where: { $0.intersects(l.frame) }) { live.append(l) } else { covered.append(bounds(l)) }
        }
        return live.reversed()
    }

    /// Where a text layer has to start so its letters stand where they stand on the page: editors count the font's own air on top.
    static func textTop(_ l: Layer) -> Double {
        let size = CompositionRenderer.fontSize(l), up = CompositionRenderer.extent(l.text ?? "", l.font).up
        return l.frame.minY + (up - CTFontGetAscent(CompositionRenderer.sloganFont(100, l.font)) / 100) * size
    }

    /// Paper, then every picture and slogan (bottom to top), at print resolution.
    /// `sloganAsPicture: false` leaves out the slogans that are added as live text instead.
    static func psd(_ comp: Composition, dpi: Double = dpi, sloganAsPicture: Bool = true) -> Data? {
        var comp = comp
        if !sloganAsPicture { let live = Set(liveSlogans(comp).map(\.id)); comp.layers.removeAll { live.contains($0.id) } }
        let k = dpi / 25.4
        let W = Int((comp.size.width * k).rounded()), H = Int((comp.size.height * k).rounded())
        guard W > 0, H > 0, W <= 30_000, H <= 30_000 else { return nil }
        var layers: [PSDLayer] = []
        // Paper
        var paper = [UInt8](repeating: 255, count: W * H * 4)
        let bg = [comp.background.r, comp.background.g, comp.background.b].map { UInt8(($0 * 255).rounded()) }
        for i in stride(from: 0, to: paper.count, by: 4) { paper[i] = bg[0]; paper[i + 1] = bg[1]; paper[i + 2] = bg[2] }
        layers.append(PSDLayer(name: "Paper", left: 0, top: 0, width: W, height: H, rgba: paper))
        paper = []
        // Pictures
        for l in comp.layers {
            let b = l.isText ? bounds(l).insetBy(dx: -2, dy: -2) : bounds(l)      // letters can lean out of their box
            let x0 = Int(floor(b.minX * k)), y0 = Int(floor(b.minY * k))
            let x1 = Int(ceil(b.maxX * k)), y1 = Int(ceil(b.maxY * k))
            guard x1 > x0, y1 > y0, (x1 - x0) * (y1 - y0) <= 120_000_000 else { continue }
            let origin = CGPoint(x: Double(x0) / k, y: Double(y0) / k)
            guard let px = raster(width: x1 - x0, height: y1 - y0, originMM: origin, pxPerMM: k, { ctx in
                ctx.interpolationQuality = comp.crisp ? .none : .high
                CompositionRenderer.drawLayer(l, comp, in: ctx, opacity: false)
            }) else { continue }
            layers.append(PSDLayer(name: layerName(l), left: x0, top: y0, width: x1 - x0, height: y1 - y0, rgba: px, opacity: l.opacity))
        }
        guard let flat = raster(width: W, height: H, originMM: .zero, pxPerMM: k, { CompositionRenderer.draw(comp, in: $0) }) else { return nil }
        return PSDWriter.data(width: W, height: H, dpi: dpi, layers: layers, composite: flat)
    }

    // MARK: Files

    /// Where sent boards are kept: Pictures/HOLE ERTH.
    static var folder: URL {
        let u = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("HOLE ERTH", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static func uniqueURL(in dir: URL, base: String, ext: String) -> URL {
        let clean = base.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        var u = dir.appendingPathComponent("\(clean).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(clean) \(n).\(ext)"); n += 1 }
        return u
    }

    @MainActor static func savePSD(_ comp: Composition) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = comp.name + ".psd"
        panel.allowedContentTypes = [.init(filenameExtension: "psd") ?? .data]
        panel.message = "Layered: paper, every picture and slogan on its own layer, at 300 dpi."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task.detached(priority: .userInitiated) {
            guard let d = psd(comp) else { await Pixelmator.alert("Couldn’t make the PSD", "The page is too big for a PSD at 300 dpi."); return }
            try? d.write(to: url)
        }
    }
}

// MARK: - Pixelmator Pro

enum Pixelmator {
    /// Pixelmator Pro's current and older app ids.
    static let ids = ["com.apple.pixelmator", "com.pixelmatorteam.pixelmator.x"]
    static var appID: String? { ids.first { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil } }
    static var isInstalled: Bool { appID != nil }

    @MainActor static func alert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal()
    }

    private static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static let deniedMessage = "HOLE ERTH isn’t allowed to control Pixelmator Pro. Turn it on in System Settings › Privacy & Security › Automation › HOLE ERTH."
    static func isDenied(_ err: String) -> Bool { err == deniedMessage }

    /// Runs a script against Pixelmator Pro, off the main thread. Returns an error message, or nil when it worked.
    static func run(_ body: String) -> String? { ask(body).error }

    /// The same, with what the script returned.
    static func ask(_ body: String) -> (answer: String, error: String?) {
        guard let id = appID else { return ("", "Pixelmator Pro isn’t installed.") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        let input = Pipe(), errPipe = Pipe(), outPipe = Pipe()
        p.standardInput = input; p.standardError = errPipe; p.standardOutput = outPipe
        do { try p.run() } catch { return ("", "The script couldn’t run.") }
        input.fileHandleForWriting.write(Data("tell application id \"\(id)\"\n\(body)\nend tell\n".utf8))
        try? input.fileHandleForWriting.close()
        let out = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        p.waitUntilExit()
        guard p.terminationStatus != 0 else { return (out, nil) }
        let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if msg.contains("-1743") || msg.contains("-1744") {
            return (out, deniedMessage)
        }
        return (out, msg.isEmpty ? "Pixelmator Pro didn’t answer." : msg.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Opens the PSD and puts the straight slogans on top as text. Leaves the document in `d`.
    static func script(_ comp: Composition, psd url: URL) -> String {
        var script = "set d to open (POSIX file \(quoted(url.path)))\n"
        let k = Ship.dpi / 25.4
        let white = CompositionRenderer.sloganColor(comp).components?.first ?? 0 > 0.5
        let c = white ? "{65535, 65535, 65535}" : "{4500, 4500, 5000}"
        for l in Ship.liveSlogans(comp) {
            let t = quoted(l.text ?? "")
            // Pixelmator keeps a little air around the letters inside a text layer: 5 pixels at the left, 4 at the top, for any font and size (measured on 40).
            let x = Int((l.frame.minX * k).rounded()) - 5, y = Int((Ship.textTop(l) * k).rounded()) - 4
            script += """
            tell d
                set t to make new text layer at beginning of layers with properties {text content:\(t), name:\(t)}
                tell text content of t
                    set its font to \(quoted(CompositionRenderer.sloganFontName(l.font)))
                    set its size to \(Int((CompositionRenderer.fontSize(l) * k).rounded()))
                    set its color to \(c)
                    try    -- its usual text style may be spaced out
                        set its character spacing to 0
                        set its line height to 1
                        set its baseline shift to 0
                    end try
                end tell
                set position of t to {\(x), \(y)}
                set opacity of t to \(Int((l.opacity * 100).rounded()))
            end tell

            """
        }
        return script
    }

    /// The page as a layered document: paper and pictures from a PSD, then the slogans as live text on top.
    /// The PSD is kept in Pictures/HOLE ERTH.
    @MainActor static func send(_ comp: Composition, done: @escaping @MainActor (String) -> Void) {
        guard isInstalled else { alert("Pixelmator Pro isn’t installed", "Use Export › Layered PSD to open the page in another editor."); return }
        let url = Ship.uniqueURL(in: Ship.folder, base: comp.name, ext: "psd")
        Task.detached(priority: .userInitiated) {
            guard let d = Ship.psd(comp, sloganAsPicture: false), (try? d.write(to: url)) != nil else {
                await MainActor.run { alert("Couldn’t make the document", "The page is too big for a PSD at 300 dpi.") }
                return
            }
            let script = "activate\n" + Pixelmator.script(comp, psd: url)
            let err = Pixelmator.run(script)
            let denied = err.map(isDenied) ?? false
            // Not allowed to script Pixelmator: the pictures still arrive, with the slogan as a picture layer.
            if denied, let d = Ship.psd(comp) { try? d.write(to: url) }
            await MainActor.run {
                if denied {
                    NSWorkspace.shared.open([url], withApplicationAt: NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID!)!, configuration: NSWorkspace.OpenConfiguration())
                    alert("Slogans went in as pictures, not text", err!)
                    done("Sent as layers")
                } else if let err {
                    alert("Pixelmator Pro didn’t finish", "The layers are in \(url.lastPathComponent) in Pictures › HOLE ERTH.\n\n\(err)")
                    done("Saved to Pictures › HOLE ERTH")
                } else {
                    done("Sent to Pixelmator")
                }
            }
        }
    }

    /// One picture into the document open in Pixelmator Pro, as a new layer on top; or as a new document.
    @MainActor static func send(picture png: URL, name: String, done: @escaping @MainActor (String) -> Void) {
        guard isInstalled else { alert("Pixelmator Pro isn’t installed", "Drag the picture into your editor instead."); return }
        let script = """
        activate
        if (count of documents) is 0 then
            open (POSIX file \(quoted(png.path)))
        else
            tell front document to make new image layer at beginning of layers with properties {file:(POSIX file \(quoted(png.path))), name:\(quoted(name))}
        end if
        """
        Task.detached(priority: .userInitiated) {
            let err = run(script)
            await MainActor.run {
                if let err, isDenied(err) {
                    NSWorkspace.shared.open([png], withApplicationAt: NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID!)!, configuration: NSWorkspace.OpenConfiguration())
                    alert("Opened as a new document", err)
                    done("Opened in Pixelmator")
                } else if let err {
                    alert("Pixelmator Pro didn’t finish", err)
                    done("Not sent")
                } else {
                    done("Sent to Pixelmator")
                }
            }
        }
    }

    /// A picture from the library, prepped (cut out, enlarged) as set in the Prep bar.
    @MainActor static func send(_ item: ClipItem, image: CGImage? = nil, frame: Int? = nil, done: @escaping @MainActor (String) -> Void) {
        Task.detached(priority: .userInitiated) {
            let img = image ?? (try? item.loadData()).flatMap { item.decode($0) }
            guard let img, let url = Prep.temporaryFile(img, item: item, frame: frame) else {
                await MainActor.run { done("Couldn’t load the picture") }
                return
            }
            await MainActor.run { send(picture: url, name: item.baseName, done: done) }
        }
    }
}
