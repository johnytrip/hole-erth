import Foundation
import CoreGraphics
import ImageIO
import AppKit
import PDFKit
import UniformTypeIdentifiers

enum ImageFormat: String, CaseIterable, Identifiable, Codable {
    case gif = "GIF", pcx = "PCX", bmp = "BMP", ico = "ICO", jpeg = "JPEG", png = "PNG"
    case tiff = "TIFF", tga = "TGA", fli = "FLI", flc = "FLC", wmf = "WMF", eps = "EPS"
    case pdf = "PDF", psd = "PSD", svg = "SVG", webp = "WEBP", heic = "HEIC"
    case other = "PICTURE"      // anything else macOS can open: AVIF, JPEG 2000, camera files, icons
    var id: String { rawValue }
    var isVector: Bool { [.wmf, .eps, .pdf, .svg].contains(self) }
    var isAnimationFormat: Bool { self == .fli || self == .flc }
    /// Formats macOS can't open on its own; exported as PNG instead.
    var needsConversion: Bool { [.pcx, .fli, .flc, .tga, .wmf, .eps].contains(self) }

    /// Best guess before the file has been read (remote pictures).
    static func guess(ext: String) -> ImageFormat? {
        switch ext {
        case "gif": return .gif
        case "pcx": return .pcx
        case "bmp", "dib", "rle": return .bmp
        case "ico": return .ico
        case "jpg", "jpeg": return .jpeg
        case "png": return .png
        case "tif", "tiff": return .tiff
        case "tga": return .tga
        case "fli": return .fli
        case "flc": return .flc
        case "wmf": return .wmf
        case "eps", "epsf", "epi": return .eps
        case "pdf": return .pdf
        case "psd": return .psd
        case "svg": return .svg
        case "webp": return .webp
        case "heic", "heif": return .heic
        default: return nil
        }
    }

    static let candidateExtensions: Set<String> =
        ["gif", "pcx", "bmp", "dib", "rle", "ico", "jpg", "jpeg", "png", "tif", "tiff", "tga", "fli", "flc", "wmf", "eps", "epsf", "epi", "psd", "svg", "webp", "heic", "heif"]
    /// On this Mac PDFs too, page by page. On archive.org they are mostly manuals and copies of scans.
    static let localExtensions = candidateExtensions.union(["pdf"]).union(more)
    /// Only for your own files.
    static let more: Set<String> = Set((CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).compactMap { UTType($0) }.filter { $0.conforms(to: .image) }.flatMap { $0.tags[.filenameExtension] ?? [] }.map { $0.lowercased() })
        .subtracting(candidateExtensions).subtracting(["pdf", "ai", "cur"])
    /// Formats whose size can't be read from the first few bytes.
    static let readWhole: Set<String> = ["pdf", "psd", "svg", "webp", "heic", "heif"]

    /// Identifies the format from file contents (extensions on these discs are unreliable).
    static func sniff(_ d: Data, ext: String) -> ImageFormat? {
        if let f = known(d, ext: ext) { return f }
        guard more.contains(ext), let s = CGImageSourceCreateWithData(d as CFData, nil), CGImageSourceGetCount(s) > 0 else { return nil }
        return .other
    }
    private static func known(_ d: Data, ext: String) -> ImageFormat? {
        guard d.count >= 16 else { return nil }
        let b = [UInt8](d.prefix(16))
        if b[0] == 0x47, b[1] == 0x49, b[2] == 0x46, b[3] == 0x38 { return .gif }
        if b[0] == 0x42, b[1] == 0x4D { return .bmp }
        if b[0] == 0xFF, b[1] == 0xD8 { return .jpeg }
        if b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return .png }
        if (b[0] == 0x49 && b[1] == 0x49 && b[2] == 0x2A) || (b[0] == 0x4D && b[1] == 0x4D && b[3] == 0x2A) { return .tiff }
        if b[0] == 0, b[1] == 0, b[2] == 1, b[3] == 0, b[4] > 0 { return .ico }
        if b[0] == 0x0A, [0, 2, 3, 4, 5].contains(b[1]), b[2] == 1, [1, 2, 4, 8].contains(b[3]) { return .pcx }
        if d.count >= 128, b[5] == 0xAF, b[4] == 0x11 { return .fli }
        if d.count >= 128, b[5] == 0xAF, b[4] == 0x12 { return .flc }
        if ext == "tga", [0, 1, 2, 3, 9, 10, 11].contains(b[2]) { return .tga }
        if Array(b[0..<4]) == Array("8BPS".utf8) { return .psd }
        if Array(b[0..<4]) == Array("RIFF".utf8), Array(b[8..<12]) == Array("WEBP".utf8) { return .webp }
        if Array(b[4..<8]) == Array("ftyp".utf8), ["heic", "heix", "heim", "heis", "hevc", "hevx", "mif1", "msf1"].contains(String(decoding: b[8..<12], as: UTF8.self)) { return .heic }
        if d.prefix(1024).range(of: Data("%PDF-".utf8)) != nil, !["eps", "epsf", "epi"].contains(ext) { return .pdf }
        if WMFRenderer.isWMF(d) { return .wmf }
        if d.prefix(4096).range(of: Data("<svg".utf8)) != nil { return .svg }
        if EPSPreview.isEPS(d), ["eps", "epsf", "epi"].contains(ext) { return .eps }
        return nil
    }
}

struct ImageInfo {
    var width: Int
    var height: Int
    var colors: Int?      // palette size / 2^bits, nil if unknown
    var frames: Int = 1
}

enum ImageDecoder {
    /// The most points an old picture may have (8192 × 8192). Its header can claim any size, and memory is set aside by it.
    static let mostPoints = 1 << 26

    static func probe(_ d: Data, format: ImageFormat) -> ImageInfo? {
        switch format {
        case .pcx: return PCXDecoder.info(d)
        case .fli, .flc: return FlicDecoder.info(d)
        case .wmf:
            guard let h = WMFRenderer.header(d) else { return nil }
            let s = WMFRenderer.naturalSize(h)
            return ImageInfo(width: Int(s.width), height: Int(s.height), colors: nil)
        case .eps:
            guard let img = EPSPreview.preview(d) else { return nil }
            return ImageInfo(width: img.width, height: img.height, colors: nil)
        case .pdf, .svg:
            guard let s = format == .pdf ? Paper.size(d) : SVGPicture.size(d) else { return nil }
            return ImageInfo(width: max(1, Int(s.width.rounded())), height: max(1, Int(s.height.rounded())), colors: nil)
        case .gif:
            guard d.count >= 13 else { return nil }
            let w = Int(d[6]) | Int(d[7]) << 8, h = Int(d[8]) | Int(d[9]) << 8
            let packed = d[10]
            let colors = packed & 0x80 != 0 ? 1 << (Int(packed & 7) + 1) : nil
            var frames = 1
            if let src = CGImageSourceCreateWithData(d as CFData, nil) { frames = max(1, CGImageSourceGetCount(src)) }
            return w > 0 && h > 0 ? ImageInfo(width: w, height: h, colors: colors, frames: frames) : nil
        default:
            guard let src = CGImageSourceCreateWithData(d as CFData, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int,
                  let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
            var colors: Int?
            if format == .bmp, d.count >= 30 {
                let bits = Int(d[28]) | Int(d[29]) << 8
                if bits > 0 && bits <= 8 { colors = 1 << bits } else if bits > 8 { colors = 1 << 24 }
            } else if let depth = props[kCGImagePropertyDepth] as? Int {
                colors = depth >= 24 ? 1 << 24 : 1 << min(depth, 24)
            }
            // ICO files hold several sizes of one icon, not animation frames; the others here are shown as one picture.
            let one = [.ico, .psd, .webp, .heic, .other].contains(format), turned = (props[kCGImagePropertyOrientation] as? Int ?? 1) > 4
            return ImageInfo(width: turned ? h : w, height: turned ? w : h, colors: colors, frames: one ? 1 : max(1, CGImageSourceGetCount(src)))
        }
    }

    static func decode(_ d: Data, format: ImageFormat) -> CGImage? {
        switch format {
        case .pcx: return PCXDecoder.decode(d)
        case .fli, .flc:
            let dec = FlicDecoder(data: d)
            return dec?.nextFrame()
        case .wmf: return WMFRenderer.rasterize(d)
        case .ico where ICODecoder.decode(d) != nil: return ICODecoder.decode(d)
        case .eps: return EPSPreview.preview(d)
        case .pdf: return Paper.draw(d)
        case .svg: return SVGPicture.draw(d)
        default:
            guard let src = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
            // ICO files hold several sizes; pick the largest.
            var best = 0
            if format == .ico {
                var bestArea = 0
                for i in 0..<CGImageSourceGetCount(src) {
                    if let p = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any],
                       let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
                       w * h > bestArea { bestArea = w * h; best = i }
                }
            }
            // Photos from a phone lie on their side, with a note saying which way is up.
            if let p = CGImageSourceCopyPropertiesAtIndex(src, best, nil) as? [CFString: Any], (p[kCGImagePropertyOrientation] as? Int ?? 1) > 1,
               let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
               let up = CGImageSourceCreateThumbnailAtIndex(src, best, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                        kCGImageSourceThumbnailMaxPixelSize: max(w, h)] as CFDictionary) { return up }
            return CGImageSourceCreateImageAtIndex(src, best, nil)
        }
    }
}

// MARK: - PDF and SVG

/// PDFs: every page is a picture of its own.
enum Paper {
    static let maxSide: CGFloat = 2400

    private static func page(_ d: Data) -> CGPDFPage? {
        CGDataProvider(data: d as CFData).flatMap { CGPDFDocument($0) }.flatMap { $0.isUnlocked ? $0.page(at: 1) : nil }
    }
    private static func size(_ p: CGPDFPage) -> CGSize {
        let b = p.getBoxRect(.cropBox)
        return p.rotationAngle % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
    }
    /// A page can claim any size. Numbers this large are damage, and too much for an Int.
    static func sane(_ s: CGSize) -> Bool { s.width >= 1 && s.height >= 1 && s.width < 1_000_000 && s.height < 1_000_000 }
    static func size(_ d: Data) -> CGSize? { page(d).map { size($0) }.flatMap { sane($0) ? $0 : nil } }

    static func draw(_ d: Data) -> CGImage? {
        guard let p = page(d) else { return nil }
        let s = size(p)
        guard sane(s) else { return nil }
        let k = maxSide / max(s.width, s.height), w = max(1, Int((s.width * k).rounded())), h = max(1, Int((s.height * k).rounded()))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.interpolationQuality = .high
        c.scaleBy(x: k, y: k)
        // getDrawingTransform turns the page and never enlarges, so it gets a box of the page's own size.
        c.concatenate(p.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: s), rotate: 0, preserveAspectRatio: true))
        c.clip(to: p.getBoxRect(.cropBox))
        c.drawPDFPage(p)
        return c.makeImage()
    }

    static func count(_ url: URL) -> Int {
        guard let d = CGPDFDocument(url as CFURL), d.isUnlocked else { return 0 }
        return d.numberOfPages
    }

    /// One page as a small PDF of its own, still drawn in lines.
    static func single(_ url: URL, page n: Int) throws -> Data {
        let bad = ArchiveError("Page \(n + 1) of “\(url.lastPathComponent)” couldn’t be read.")
        guard let doc = PDFDocument(url: url), let p = doc.page(at: n) else { throw bad }
        if doc.pageCount == 1 { return try Data(contentsOf: url) }
        let one = PDFDocument()
        one.insert(p, at: 0)
        guard let d = one.dataRepresentation() else { throw bad }
        return d
    }
}

enum SVGPicture {
    private static func image(_ d: Data) -> NSImage? {
        guard let i = NSImage(data: d), i.isValid, i.size.width > 0, i.size.height > 0, i.size.width < 1_000_000, i.size.height < 1_000_000 else { return nil }
        return i
    }
    static func size(_ d: Data) -> CGSize? { image(d)?.size }

    static func draw(_ d: Data) -> CGImage? {
        guard let i = image(d) else { return nil }
        let k = 1600 / max(i.size.width, i.size.height), w = max(1, Int((i.size.width * k).rounded())), h = max(1, Int((i.size.height * k).rounded()))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        i.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()
    }
}

// MARK: - Pixel helpers

func makeRGBAImage(_ rgba: [UInt8], width: Int, height: Int) -> CGImage? {
    guard width > 0, height > 0, rgba.count >= width * height * 4 else { return nil }
    guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                   bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
}

// MARK: - PCX (ZSoft Paintbrush)

enum PCXDecoder {
    static let egaDefault: [UInt8] = [
        0,0,0, 0,0,170, 0,170,0, 0,170,170, 170,0,0, 170,0,170, 170,85,0, 170,170,170,
        85,85,85, 85,85,255, 85,255,85, 85,255,255, 255,85,85, 255,85,255, 255,255,85, 255,255,255]

    private struct Header {
        let version, bpp, planes, bytesPerLine, width, height: Int
    }

    private static func header(_ d: Data) -> Header? {
        guard d.count > 128 else { return nil }
        func w(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
        let width = w(8) - w(4) + 1, height = w(10) - w(6) + 1
        let h = Header(version: Int(d[1]), bpp: Int(d[3]), planes: max(1, Int(d[65])),
                       bytesPerLine: w(66), width: width, height: height)
        guard width > 0, height > 0, width < 8192, height < 8192, h.bytesPerLine > 0,
              [1, 2, 4, 8].contains(h.bpp), h.planes <= 4, h.bytesPerLine * h.planes * height <= ImageDecoder.mostPoints * 4 else { return nil }
        return h
    }

    static func info(_ d: Data) -> ImageInfo? {
        guard let h = header(d) else { return nil }
        let bits = h.bpp * h.planes
        return ImageInfo(width: h.width, height: h.height, colors: bits >= 24 ? 1 << 24 : 1 << bits)
    }

    static func decode(_ d: Data) -> CGImage? {
        guard let h = header(d) else { return nil }
        let bytes = [UInt8](d)
        let lineLen = h.bytesPerLine * h.planes
        var raw = [UInt8](repeating: 0, count: lineLen * h.height)
        var src = 128, dst = 0
        while dst < raw.count && src < bytes.count {
            let c = bytes[src]; src += 1
            if c & 0xC0 == 0xC0 {
                let run = Int(c & 0x3F)
                guard src < bytes.count else { break }
                let v = bytes[src]; src += 1
                for _ in 0..<run where dst < raw.count { raw[dst] = v; dst += 1 }
            } else { raw[dst] = c; dst += 1 }
        }

        var palette = [UInt8](repeating: 0, count: 768)
        if h.bpp == 8 && h.planes == 1 {
            if bytes.count >= 769, bytes[bytes.count - 769] == 0x0C {
                palette = Array(bytes[(bytes.count - 768)...])
            } else { for i in 0..<256 { palette[i*3] = UInt8(i); palette[i*3+1] = UInt8(i); palette[i*3+2] = UInt8(i) } }
        } else if h.bpp * h.planes == 1 {
            palette[0...2] = [0, 0, 0]; palette[3...5] = [255, 255, 255]
        } else {
            let hdrPal = Array(bytes[16..<64])
            let usable = h.version != 3 && hdrPal.contains { $0 != 0 }
            for i in 0..<48 { palette[i] = usable ? hdrPal[i] : egaDefault[i] }
        }

        // Damaged headers can claim fewer bytes per line than the width needs; read defensively.
        func px(_ i: Int) -> UInt8 { i < raw.count ? raw[i] : 0 }
        var rgba = [UInt8](repeating: 255, count: h.width * h.height * 4)
        for y in 0..<h.height {
            let line = y * lineLen
            for x in 0..<h.width {
                let o = (y * h.width + x) * 4
                if h.bpp == 8 && h.planes >= 3 {
                    rgba[o] = px(line + x)
                    rgba[o+1] = px(line + h.bytesPerLine + x)
                    rgba[o+2] = px(line + 2 * h.bytesPerLine + x)
                    continue
                }
                var idx = 0
                if h.bpp == 8 {
                    idx = Int(px(line + x))
                } else if h.planes == 1 {
                    let perByte = 8 / h.bpp
                    let byte = px(line + x / perByte)
                    let shift = 8 - h.bpp * (x % perByte + 1)
                    idx = Int(byte >> UInt8(shift)) & ((1 << h.bpp) - 1)
                } else {
                    for p in 0..<h.planes {
                        let byte = px(line + p * h.bytesPerLine + x / 8)
                        if byte & (0x80 >> UInt8(x % 8)) != 0 { idx |= 1 << p }
                    }
                }
                idx = min(idx, 255)
                rgba[o] = palette[idx*3]; rgba[o+1] = palette[idx*3+1]; rgba[o+2] = palette[idx*3+2]
            }
        }
        return makeRGBAImage(rgba, width: h.width, height: h.height)
    }
}

// MARK: - FLI / FLC (Autodesk Animator)

final class FlicDecoder {
    let data: [UInt8]
    let width: Int, height: Int, frameCount: Int
    /// Delay between frames in seconds.
    let frameDelay: Double
    private let firstFrameOffset: Int
    private var offset: Int
    private(set) var frameIndex = 0
    private var pixels: [UInt8]
    private var palette = [UInt8](repeating: 0, count: 768)

    static func info(_ d: Data) -> ImageInfo? {
        guard d.count >= 128 else { return nil }
        let w = Int(d[8]) | Int(d[9]) << 8, h = Int(d[10]) | Int(d[11]) << 8
        let frames = Int(d[6]) | Int(d[7]) << 8
        guard w > 0, h > 0, w * h <= 1 << 24 else { return nil }        // these films are small; 4096 × 4096 is far more than any
        return ImageInfo(width: w, height: h, colors: 256, frames: max(1, frames))
    }

    init?(data d: Data) {
        guard let i = FlicDecoder.info(d) else { return nil }
        data = [UInt8](d)
        width = i.width; height = i.height; frameCount = i.frames
        let isFLC = data[4] == 0x12
        let speed = Int(data[16]) | Int(data[17]) << 8 | Int(data[18]) << 16 | Int(data[19]) << 24
        if isFLC { frameDelay = speed > 0 ? Double(speed) / 1000 : 0.07 }
        else { frameDelay = speed > 0 ? Double(speed & 0xFFFF) / 70 : 0.07 }
        var first = 128
        if isFLC {
            let o1 = Int(data[80]) | Int(data[81]) << 8 | Int(data[82]) << 16 | Int(data[83]) << 24
            if o1 > 0 && o1 < data.count { first = o1 }
        }
        firstFrameOffset = first
        offset = first
        pixels = [UInt8](repeating: 0, count: width * height)
    }

    func rewind() { offset = firstFrameOffset; frameIndex = 0 }

    private func u16(_ o: Int) -> Int { o + 1 < data.count ? Int(data[o]) | Int(data[o + 1]) << 8 : 0 }
    private func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }

    /// Decodes the next frame; rewinds automatically at the end of the animation.
    func nextFrame() -> CGImage? {
        if frameIndex >= frameCount || offset + 16 > data.count { rewind() }
        // Skip non-frame chunks (prefix chunks in FLC).
        while offset + 16 <= data.count {
            let size = u32(offset), type = u16(offset + 4)
            guard size >= 16 else { break }
            if type == 0xF1FA {
                let chunks = u16(offset + 6)
                var c = offset + 16
                for _ in 0..<chunks {
                    guard c + 6 <= data.count else { break }
                    let csize = u32(c), ctype = u16(c + 4)
                    guard csize >= 6 else { break }
                    decodeChunk(type: ctype, at: c + 6, end: min(c + csize, data.count))
                    c += csize
                }
                offset += size
                frameIndex += 1
                return render()
            }
            offset += size
        }
        return render()
    }

    private func decodeChunk(type: Int, at start: Int, end: Int) {
        var p = start
        func byte() -> Int { guard p < end else { return 0 }; defer { p += 1 }; return Int(data[p]) }
        func sbyte() -> Int { Int(Int8(bitPattern: UInt8(byte()))) }
        func word() -> Int { let v = u16(p); p += 2; return v }
        let w = width, h = height
        switch type {
        case 4, 11: // COLOR_256 / COLOR_64
            let packets = word()
            var idx = 0
            for _ in 0..<packets {
                idx += byte()
                var count = byte(); if count == 0 { count = 256 }
                for _ in 0..<count where idx < 256 {
                    for k in 0..<3 {
                        let v = byte()
                        palette[idx * 3 + k] = type == 11 ? UInt8(min(255, v * 255 / 63)) : UInt8(v)
                    }
                    idx += 1
                }
            }
        case 13: // BLACK
            for i in pixels.indices { pixels[i] = 0 }
        case 15: // BYTE_RUN
            for y in 0..<h {
                _ = byte()
                var x = 0
                while x < w && p < end {
                    let count = sbyte()
                    if count > 0 {
                        let v = UInt8(byte())
                        for _ in 0..<count where x < w { pixels[y * w + x] = v; x += 1 }
                    } else {
                        for _ in 0..<(-count) where x < w { pixels[y * w + x] = UInt8(byte()); x += 1 }
                    }
                }
            }
        case 16: // FLI_COPY
            for i in 0..<min(w * h, end - p) { pixels[i] = data[p + i] }
        case 12: // FLI_LC (byte delta)
            var y = word()
            let lines = word()
            for _ in 0..<lines where y < h {
                var x = 0
                let packets = byte()
                for _ in 0..<packets {
                    x += byte()
                    let count = sbyte()
                    if count > 0 {
                        for _ in 0..<count { if x < w { pixels[y * w + x] = UInt8(byte()) } else { _ = byte() }; x += 1 }
                    } else {
                        let v = UInt8(byte())
                        for _ in 0..<(-count) { if x < w { pixels[y * w + x] = v }; x += 1 }
                    }
                }
                y += 1
            }
        case 7: // FLC_SS2 (word delta)
            var lines = word()
            var y = 0
            while lines > 0 && y < h && p < end {
                var op = Int(Int16(bitPattern: UInt16(word())))
                // Line skip / last-byte opcodes precede the packet count.
                while op < 0 && p < end {
                    if UInt16(bitPattern: Int16(op)) & 0xC000 == 0xC000 {
                        y += -op
                    } else if y < h {
                        pixels[y * w + w - 1] = UInt8(op & 0xFF)
                    }
                    op = Int(Int16(bitPattern: UInt16(word())))
                }
                guard y < h, op >= 0 else { break }     // still below zero: the film was cut off here
                var x = 0
                for _ in 0..<op {
                    x += byte()
                    let count = sbyte()
                    if count > 0 {
                        for _ in 0..<count {
                            let a = UInt8(byte()), b = UInt8(byte())
                            if x < w { pixels[y * w + x] = a }; if x + 1 < w { pixels[y * w + x + 1] = b }
                            x += 2
                        }
                    } else {
                        let a = UInt8(byte()), b = UInt8(byte())
                        for _ in 0..<(-count) {
                            if x < w { pixels[y * w + x] = a }; if x + 1 < w { pixels[y * w + x + 1] = b }
                            x += 2
                        }
                    }
                }
                y += 1
                lines -= 1
            }
        default:
            break // PSTAMP and unknown chunks
        }
    }

    private func render() -> CGImage? {
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) {
            let c = Int(pixels[i]) * 3
            rgba[i * 4] = palette[c]; rgba[i * 4 + 1] = palette[c + 1]; rgba[i * 4 + 2] = palette[c + 2]
        }
        return makeRGBAImage(rgba, width: width, height: height)
    }
}

// MARK: - ICO (Windows icons)

/// Decodes classic BMP-style icons (1/4/8/24/32-bit with AND mask). ImageIO renders the old
/// palette icons nearly transparent, so we do it ourselves and only hand PNG entries to ImageIO.
enum ICODecoder {
    static func decode(_ d: Data) -> CGImage? {
        let b = [UInt8](d)
        guard b.count > 6 else { return nil }
        func u16(_ o: Int) -> Int { o + 1 < b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        let count = u16(4)
        var best: (Int, Int, Int)?   // offset, size, score
        for i in 0..<min(count, 64) {
            let e = 6 + i * 16
            guard e + 16 <= b.count else { break }
            let w = b[e] == 0 ? 256 : Int(b[e]), h = b[e + 1] == 0 ? 256 : Int(b[e + 1])
            let bits = u16(e + 6), size = u32(e + 8), off = u32(e + 12)
            guard off + size <= b.count, size >= 40 else { continue }      // no picture is smaller than its own header
            let score = w * h * 64 + max(bits, 1)
            if best == nil || score > best!.2 { best = (off, size, score) }
        }
        guard let (off, size, _) = best else { return nil }
        if b[off] == 0x89 && b[off + 1] == 0x50 {
            let sub = d.subdata(in: (d.startIndex + off)..<(d.startIndex + off + size))
            guard let s = CGImageSourceCreateWithData(sub as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(s, 0, nil)
        }
        let hs = u32(off), w = u32(off + 4), h = u32(off + 8) / 2, bits = u16(off + 14)
        guard w > 0, h > 0, w <= 512, h <= 512, [1, 4, 8, 24, 32].contains(bits) else { return nil }
        var colors = u32(off + 32)
        if colors == 0 && bits <= 8 { colors = 1 << bits }
        let pal = off + hs
        let xor = pal + colors * 4
        let xorRow = ((w * bits + 31) / 32) * 4
        let andOff = xor + xorRow * h
        let andRow = ((w + 31) / 32) * 4
        guard xor + xorRow * h <= b.count else { return nil }
        let hasAnd = andOff + andRow * h <= b.count
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        var anyAlpha = false
        if bits == 32 { for y in 0..<h { for x in 0..<w where b[xor + y * xorRow + x * 4 + 3] != 0 { anyAlpha = true; break } } }
        for y in 0..<h {
            let row = xor + (h - 1 - y) * xorRow
            for x in 0..<w {
                var r = 0, g = 0, bl = 0, a = 255
                switch bits {
                case 32:
                    let p = row + x * 4; bl = Int(b[p]); g = Int(b[p + 1]); r = Int(b[p + 2]); if anyAlpha { a = Int(b[p + 3]) }
                case 24:
                    let p = row + x * 3; bl = Int(b[p]); g = Int(b[p + 1]); r = Int(b[p + 2])
                default:
                    let bit = x * bits
                    let idx = (Int(b[row + bit / 8]) >> (8 - bits - bit % 8)) & ((1 << bits) - 1)
                    let p = pal + idx * 4
                    if p + 2 < b.count { bl = Int(b[p]); g = Int(b[p + 1]); r = Int(b[p + 2]) }
                }
                if hasAnd && !(bits == 32 && anyAlpha) {
                    let m = b[andOff + (h - 1 - y) * andRow + x / 8] >> (7 - x % 8) & 1
                    if m == 1 { a = 0 }
                }
                let o = (y * w + x) * 4
                // Premultiplied output.
                rgba[o] = UInt8(r * a / 255); rgba[o + 1] = UInt8(g * a / 255); rgba[o + 2] = UInt8(bl * a / 255); rgba[o + 3] = UInt8(a)
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
