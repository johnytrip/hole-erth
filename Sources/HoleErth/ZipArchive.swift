import Foundation
import Compression

/// DOS code page 437, used for file names and text files on 1990s shareware discs.
let cp437: String.Encoding = String.Encoding(
    rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))

func decodeDOSText(_ data: Data) -> String {
    String(data: data, encoding: cp437) ?? String(decoding: data, as: UTF8.self)
}

struct ZipEntry: Hashable {
    let name: String
    let method: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
    var dosDate: Int = 0          // raw MS-DOS date: bits 9-15 year-1980, 5-8 month, 0-4 day
    /// Year the file was last saved, e.g. 1993 (nil if the archive has no date).
    var year: Int? { dosDate == 0 ? nil : 1980 + (dosDate >> 9) }
    var dateString: String? {
        guard dosDate != 0 else { return nil }
        let m = (dosDate >> 5) & 15, d = dosDate & 31
        return String(format: "%04d-%02d-%02d", 1980 + (dosDate >> 9), m, d)
    }
}

enum ZipError: Error, LocalizedError {
    case notAZip, corrupt, tooLarge(String), extractFailed(String)
    var errorDescription: String? {
        switch self {
        case .notAZip: return "Not a ZIP archive"
        case .corrupt: return "Damaged ZIP archive"
        case .tooLarge(let m): return "Too large to open: \(m)"
        case .extractFailed(let m): return "Could not extract: \(m)"
        }
    }
}

/// Minimal ZIP reader. Handles stored and deflated entries natively and falls back to
/// /usr/bin/unzip for the PKZIP 1.x methods (shrink, implode) common on early-90s discs.
enum ZipArchive {
    /// The most one file in a ZIP may unpack to. A header can claim anything, and a small ZIP can swell to gigabytes.
    static let largest = 256 << 20
    /// Deflate can't pack tighter than this, so a header that claims more is lying.
    static let tightest = 1032

    private static func u16(_ p: UnsafeRawBufferPointer, _ o: Int) -> Int {
        Int(p[o]) | Int(p[o + 1]) << 8
    }
    private static func u32(_ p: UnsafeRawBufferPointer, _ o: Int) -> Int {
        Int(p[o]) | Int(p[o + 1]) << 8 | Int(p[o + 2]) << 16 | Int(p[o + 3]) << 24
    }

    /// Eight bytes, for ZIPs over 4 GB or with over 65,535 files. A number no real file can have comes back as nil.
    private static func u64(_ p: UnsafeRawBufferPointer, _ o: Int) -> Int? {
        guard o >= 0, o + 8 <= p.count, u32(p, o + 4) < 1 << 20 else { return nil }
        return u32(p, o) | u32(p, o + 4) << 32
    }

    /// Returns the entries plus the byte shift to apply to stored offsets (for archives with
    /// junk prepended, e.g. self-extractor stubs).
    static func entries(at url: URL) throws -> (entries: [ZipEntry], shift: Int) {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        return try data.withUnsafeBytes { p -> ([ZipEntry], Int) in
            let n = p.count
            guard n >= 22 else { throw ZipError.notAZip }
            var eocd = -1
            var i = n - 22
            let lower = max(0, n - 22 - 65_535)
            while i >= lower {
                if p[i] == 0x50, p[i + 1] == 0x4B, p[i + 2] == 0x05, p[i + 3] == 0x06 { eocd = i; break }
                i -= 1
            }
            guard eocd >= 0 else { throw ZipError.notAZip }
            var count = u16(p, eocd + 10), cdSize = u32(p, eocd + 12), cdOffset = u32(p, eocd + 16), end = eocd
            // Large ZIPs (ZIP64) keep the real numbers in a second record, right before the first.
            if count == 0xFFFF || cdSize == 0xFFFF_FFFF || cdOffset == 0xFFFF_FFFF, eocd >= 76, u32(p, eocd - 20) == 0x07064B50 {
                var at = eocd - 76
                if u32(p, at) != 0x06064B50, let told = u64(p, eocd - 12), told + 56 <= eocd { at = told }
                guard u32(p, at) == 0x06064B50, let c = u64(p, at + 32), let s = u64(p, at + 40), let o = u64(p, at + 48) else { throw ZipError.corrupt }
                count = c; cdSize = s; cdOffset = o; end = at
            }
            let actualStart = end - cdSize
            guard actualStart >= 0 else { throw ZipError.corrupt }
            let shift = actualStart - cdOffset
            var o = actualStart
            var result: [ZipEntry] = []
            result.reserveCapacity(min(count, cdSize / 46))
            for _ in 0..<count {
                guard o + 46 <= n, u32(p, o) == 0x02014B50 else { break }
                let method = UInt16(u16(p, o + 10))
                var csize = u32(p, o + 20)
                var usize = u32(p, o + 24)
                let nameLen = u16(p, o + 28)
                let extraLen = u16(p, o + 30)
                let commentLen = u16(p, o + 32)
                var lho = u32(p, o + 42)
                guard o + 46 + nameLen <= n else { break }
                // In a ZIP64 the numbers that don't fit follow the name, in this order.
                if usize == 0xFFFF_FFFF || csize == 0xFFFF_FFFF || lho == 0xFFFF_FFFF {
                    var x = o + 46 + nameLen
                    let stop = min(n, x + extraLen)
                    while x + 4 <= stop {
                        let size = u16(p, x + 2)
                        if u16(p, x) == 1 {
                            var q = x + 4
                            func next(_ v: inout Int) { if v == 0xFFFF_FFFF, q + 8 <= min(stop, x + 4 + size), let real = u64(p, q) { v = real; q += 8 } }
                            next(&usize); next(&csize); next(&lho)
                            break
                        }
                        x += 4 + size
                    }
                }
                let nameData = Data(p[(o + 46)..<(o + 46 + nameLen)])
                let name = decodeDOSText(nameData)
                result.append(ZipEntry(name: name, method: method, compressedSize: csize,
                                       uncompressedSize: usize, localHeaderOffset: lho, dosDate: u16(p, o + 14)))
                o += 46 + nameLen + extraLen + commentLen
            }
            return (result, shift)
        }
    }

    /// Extracts an entry. When `prefix` is given, only roughly that many leading bytes are
    /// needed (used for cheap header probing).
    static func extract(_ entry: ZipEntry, shift: Int, from url: URL, prefix: Int? = nil) throws -> Data {
        guard prefix != nil || entry.uncompressedSize <= largest else { throw ZipError.tooLarge(entry.name) }
        if entry.method == 0 || entry.method == 8 {
            let data = try Data(contentsOf: url, options: .alwaysMapped)
            return try data.withUnsafeBytes { p -> Data in
                let lh = entry.localHeaderOffset + shift
                guard lh >= 0, lh + 30 <= p.count, u32(p, lh) == 0x04034B50 else { throw ZipError.corrupt }
                let start = lh + 30 + u16(p, lh + 26) + u16(p, lh + 28)
                guard start <= p.count, entry.compressedSize <= p.count - start else { throw ZipError.corrupt }
                if entry.method == 0 {
                    let len = min(entry.compressedSize, prefix ?? .max)
                    guard len <= largest else { throw ZipError.tooLarge(entry.name) }
                    return Data(p[start..<(start + len)])
                }
                let want = min(entry.uncompressedSize, prefix ?? .max)
                guard want > 0 else { return Data() }
                guard entry.uncompressedSize <= (entry.compressedSize + 1) * tightest else { throw ZipError.corrupt }
                var out = Data(count: want)
                let written = out.withUnsafeMutableBytes { dst -> Int in
                    compression_decode_buffer(
                        dst.bindMemory(to: UInt8.self).baseAddress!, want,
                        p.baseAddress!.advanced(by: start).assumingMemoryBound(to: UInt8.self),
                        entry.compressedSize, nil, COMPRESSION_ZLIB)
                }
                guard written > 0 else { throw ZipError.extractFailed(entry.name) }
                out.count = written
                return out
            }
        }
        return try extractWithUnzip(entry.name, from: url, atMost: min(entry.uncompressedSize, prefix ?? .max))
    }

    private static func extractWithUnzip(_ name: String, from url: URL, atMost limit: Int) throws -> Data {
        guard limit > 0 else { return Data() }
        // unzip treats names as wildcard patterns; escape the special characters.
        var pattern = ""
        for ch in name { if "[]*?\\".contains(ch) { pattern.append("\\") }; pattern.append(ch) }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-p", "-qq", url.path, pattern]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        // Only as much as was asked for, and never more than the ZIP says there is.
        var data = Data()
        while data.count < limit, let more = try? pipe.fileHandleForReading.read(upToCount: min(1 << 20, limit - data.count)), !more.isEmpty { data.append(more) }
        if data.count >= limit { proc.terminate() }      // the rest isn't needed
        proc.waitUntilExit()
        guard !data.isEmpty else { throw ZipError.extractFailed(name) }
        return data
    }
}
