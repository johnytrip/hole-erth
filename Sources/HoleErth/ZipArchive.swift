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
    case notAZip, corrupt, extractFailed(String)
    var errorDescription: String? {
        switch self {
        case .notAZip: return "Not a ZIP archive"
        case .corrupt: return "Damaged ZIP archive"
        case .extractFailed(let m): return "Could not extract: \(m)"
        }
    }
}

/// Minimal ZIP reader. Handles stored and deflated entries natively and falls back to
/// /usr/bin/unzip for the PKZIP 1.x methods (shrink, implode) common on early-90s discs.
enum ZipArchive {
    private static func u16(_ p: UnsafeRawBufferPointer, _ o: Int) -> Int {
        Int(p[o]) | Int(p[o + 1]) << 8
    }
    private static func u32(_ p: UnsafeRawBufferPointer, _ o: Int) -> Int {
        Int(p[o]) | Int(p[o + 1]) << 8 | Int(p[o + 2]) << 16 | Int(p[o + 3]) << 24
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
            let count = u16(p, eocd + 10)
            let cdSize = u32(p, eocd + 12)
            let cdOffset = u32(p, eocd + 16)
            let actualStart = eocd - cdSize
            guard actualStart >= 0 else { throw ZipError.corrupt }
            let shift = actualStart - cdOffset
            var o = actualStart
            var result: [ZipEntry] = []
            result.reserveCapacity(count)
            for _ in 0..<count {
                guard o + 46 <= n, u32(p, o) == 0x02014B50 else { break }
                let method = UInt16(u16(p, o + 10))
                let csize = u32(p, o + 20)
                let usize = u32(p, o + 24)
                let nameLen = u16(p, o + 28)
                let extraLen = u16(p, o + 30)
                let commentLen = u16(p, o + 32)
                let lho = u32(p, o + 42)
                guard o + 46 + nameLen <= n else { break }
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
        if entry.method == 0 || entry.method == 8 {
            let data = try Data(contentsOf: url, options: .alwaysMapped)
            return try data.withUnsafeBytes { p -> Data in
                let lh = entry.localHeaderOffset + shift
                guard lh >= 0, lh + 30 <= p.count, u32(p, lh) == 0x04034B50 else { throw ZipError.corrupt }
                let start = lh + 30 + u16(p, lh + 26) + u16(p, lh + 28)
                guard start + entry.compressedSize <= p.count else { throw ZipError.corrupt }
                if entry.method == 0 {
                    let len = min(entry.compressedSize, prefix ?? .max)
                    return Data(p[start..<(start + len)])
                }
                let want = min(entry.uncompressedSize, prefix ?? .max)
                guard want > 0 else { return Data() }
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
        return try extractWithUnzip(entry.name, from: url)
    }

    private static func extractWithUnzip(_ name: String, from url: URL) throws -> Data {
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
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard !data.isEmpty else { throw ZipError.extractFailed(name) }
        return data
    }
}
