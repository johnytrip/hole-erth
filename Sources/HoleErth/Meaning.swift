import Foundation
import CoreML
import CoreGraphics
import CryptoKit
import Accelerate

// MARK: - Installing the model

/// Apple's MobileCLIP-S2 (Core ML). It puts pictures and words into one "meaning space", so a word can find
/// pictures and a picture can find words. Runs on this Mac only; nothing is sent anywhere.
/// Licence: Apple Machine Learning Research Model License (non-commercial research use).
enum MeaningSetup {
    struct File: Sendable { let remote: String; let local: String; let size: Int; let sha256: String }

    private static let hf = "https://huggingface.co/apple/coreml-mobileclip/resolve/main/"
    private static let gh = "https://raw.githubusercontent.com/apple-aiml-research/ml-mobileclip/main/ios_app/MobileCLIPExplore/Resources/"
    static let files: [File] = [
        File(remote: hf + "mobileclip_s2_image.mlpackage/Manifest.json", local: "image.mlpackage/Manifest.json",
             size: 617, sha256: "6a1a3f93b8dca6c237dbb5dc7b19bb3c987042d14860288304986c099d8796b6"),
        File(remote: hf + "mobileclip_s2_image.mlpackage/Data/com.apple.CoreML/model.mlmodel", local: "image.mlpackage/Data/com.apple.CoreML/model.mlmodel",
             size: 299_056, sha256: "2aeb3359f6cde65e9f9248ec2a742e9939bd4bbf48c2f55fcd255b4504d96a1b"),
        File(remote: hf + "mobileclip_s2_image.mlpackage/Data/com.apple.CoreML/weights/weight.bin", local: "image.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
             size: 71_397_632, sha256: "6cbc7fb06b6072c1cae9c4496d67e0e6217adbf726dfeb82e44d4efe87c34c00"),
        File(remote: hf + "mobileclip_s2_text.mlpackage/Manifest.json", local: "text.mlpackage/Manifest.json",
             size: 617, sha256: "ea6a189d82fee2ee36eadb99022cda66a7f6b50a4bf9cc1d9541c7ea3b4242a0"),
        File(remote: hf + "mobileclip_s2_text.mlpackage/Data/com.apple.CoreML/model.mlmodel", local: "text.mlpackage/Data/com.apple.CoreML/model.mlmodel",
             size: 128_127, sha256: "b8651b6d030bae419a9548b41c8fae11f96b59cfa21b6e532a4c4434522b4b80"),
        File(remote: hf + "mobileclip_s2_text.mlpackage/Data/com.apple.CoreML/weights/weight.bin", local: "text.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
             size: 126_866_880, sha256: "8e8d5454f104b6cbb58d98bf11e038ff1f1943599efea111260a832f094cd0ce"),
        File(remote: gh + "clip-vocab.json", local: "clip-vocab.json",
             size: 1_197_317, sha256: "7aeb221a2a93047170070379743b49204c13d6993d9947323cd94b75c1f657ba"),
        File(remote: gh + "clip-merges.txt", local: "clip-merges.txt",
             size: 3_194_958, sha256: "7e0847f6fced8bd28a736dcaeab20e64ac19010771700197ba479a0a8e517d4f"),
    ]
    static var downloadSize: Int { files.reduce(0) { $0 + $1.size } }
    static let licenseNote = "Meaning search uses Apple’s MobileCLIP-S2 model, licensed by Apple for non-commercial research use only."

    static var directory: URL {
        AssetStore.realBaseDirectory.appendingPathComponent("Models/MobileCLIP-S2", isDirectory: true)
    }
    static var imageModelURL: URL { directory.appendingPathComponent("image.mlmodelc") }
    static var textModelURL: URL { directory.appendingPathComponent("text.mlmodelc") }
    static var vocabURL: URL { directory.appendingPathComponent("clip-vocab.json") }
    static var mergesURL: URL { directory.appendingPathComponent("clip-merges.txt") }

    static var isInstalled: Bool {
        let fm = FileManager.default
        return [imageModelURL, textModelURL, vocabURL, mergesURL].allSatisfy { fm.fileExists(atPath: $0.path) }
    }

    /// Downloads (about 203 MB), checks and compiles the model. `progress` gets 0…1 and a short status.
    static func install(progress: @escaping @Sendable (Double, String) -> Void) async throws {
        let fm = FileManager.default
        let staging = directory.appendingPathComponent("download", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let total = Double(downloadSize)
        var done = 0
        for f in files {
            let dest = staging.appendingPathComponent(f.local)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let s = (try? fm.attributesOfItem(atPath: dest.path))?[.size] as? Int, s == f.size, sha256(dest) == f.sha256 {
                done += f.size; continue      // already here from an interrupted install
            }
            try? fm.removeItem(at: dest)
            let base = done
            try await fetch(URL(string: f.remote)!, to: dest) { bytes in
                progress(min(0.97, Double(base + Int(bytes)) / total * 0.97), "Downloading Apple’s model…")
            }
            let size = (try? fm.attributesOfItem(atPath: dest.path))?[.size] as? Int ?? -1
            guard size == f.size else { throw ArchiveError("A model file arrived incomplete (\(dest.lastPathComponent)). Please try again.") }
            if sha256(dest) != f.sha256 { try? fm.removeItem(at: dest); throw ArchiveError("A model file didn’t match Apple’s checksum. Please try again.") }
            done += f.size
        }
        progress(0.97, "Preparing the model for this Mac…")
        for (pkg, out) in [("image.mlpackage", imageModelURL), ("text.mlpackage", textModelURL)] {
            let compiled = try await MLModel.compileModel(at: staging.appendingPathComponent(pkg))
            try? fm.removeItem(at: out)
            try fm.moveItem(at: compiled, to: out)
        }
        for name in ["clip-vocab.json", "clip-merges.txt"] {
            let out = directory.appendingPathComponent(name)
            try? fm.removeItem(at: out)
            try fm.moveItem(at: staging.appendingPathComponent(name), to: out)
        }
        try? fm.removeItem(at: staging)
        MeaningModel.reset()
        progress(1, "Ready")
    }

    static func remove() {
        try? FileManager.default.removeItem(at: directory)
        MeaningModel.reset()
    }

    private static func sha256(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try? h.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func fetch(_ url: URL, to dest: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        var req = URLRequest(url: url, timeoutInterval: 120)
        req.setValue(ArchiveOrg.userAgent, forHTTPHeaderField: "User-Agent")
        final class Box: @unchecked Sendable { var observation: NSKeyValueObservation? }
        let box = Box()
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            let task = URLSession.shared.downloadTask(with: req) { tmp, resp, err in
                box.observation?.invalidate()
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard let tmp, code == 200 else { c.resume(throwing: err ?? ArchiveError("The download answered with error \(code).")); return }
                do { try FileManager.default.moveItem(at: tmp, to: dest); c.resume() } catch { c.resume(throwing: error) }
            }
            box.observation = task.progress.observe(\.completedUnitCount) { p, _ in progress(p.completedUnitCount) }
            task.resume()
        }
    }
}

// MARK: - The model

/// Turns a picture or a phrase into a 512-number "meaning" vector (unit length). Thread-safe.
final class MeaningModel: @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: MeaningModel?
    nonisolated(unsafe) private static var failed = false

    /// The loaded model, or nil when it isn't installed (or couldn't load).
    static var shared: MeaningModel? {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        guard !failed, MeaningSetup.isInstalled else { return nil }
        do { cached = try MeaningModel() } catch { failed = true; NSLog("HOLE ERTH: meaning model didn't load: \(error)") }
        return cached
    }
    static var isAvailable: Bool { MeaningSetup.isInstalled }
    static func reset() { lock.lock(); cached = nil; failed = false; lock.unlock() }

    let dim: Int
    let side: Int
    private let imageModel: MLModel
    private let textModel: MLModel
    private let imageInput: String, imageOutput: String
    private let imageConstraint: MLImageConstraint
    private let textInput: String, textOutput: String
    private let textType: MLMultiArrayDataType
    private let tokenizer: CLIPTokenizer
    private let imageLock = NSLock(), textLock = NSLock()
    private var textCache: [String: [Float]] = [:]

    private init() throws {
        let config = MLModelConfiguration()
        config.computeUnits = .all
        imageModel = try MLModel(contentsOf: MeaningSetup.imageModelURL, configuration: config)
        // Words on the processor: the same answers, ready sooner. On the graphics chip macOS can crash when pictures are looked at meanwhile.
        let words = MLModelConfiguration(); words.computeUnits = .cpuOnly
        textModel = try MLModel(contentsOf: MeaningSetup.textModelURL, configuration: words)
        guard let (iName, iDesc) = imageModel.modelDescription.inputDescriptionsByName.first(where: { $0.value.type == .image }),
              let constraint = iDesc.imageConstraint,
              let iOut = imageModel.modelDescription.outputDescriptionsByName.first(where: { $0.value.type == .multiArray })?.key,
              let (tName, tDesc) = textModel.modelDescription.inputDescriptionsByName.first(where: { $0.value.type == .multiArray }),
              let tOut = textModel.modelDescription.outputDescriptionsByName.first(where: { $0.value.type == .multiArray })?.key
        else { throw ArchiveError("The meaning model has an unexpected shape.") }
        imageInput = iName; imageConstraint = constraint; imageOutput = iOut
        textInput = tName; textOutput = tOut
        textType = tDesc.multiArrayConstraint?.dataType ?? .int32
        side = constraint.pixelsWide
        tokenizer = try CLIPTokenizer(vocab: MeaningSetup.vocabURL, merges: MeaningSetup.mergesURL)
        dim = imageModel.modelDescription.outputDescriptionsByName[iOut]?.multiArrayConstraint?.shape.last?.intValue ?? 512
    }

    // MARK: Pictures

    func embed(image: CGImage) -> [Float]? {
        guard let square = Self.prepared(image, side: side),
              let value = try? MLFeatureValue(cgImage: square, constraint: imageConstraint, options: nil),
              let input = try? MLDictionaryFeatureProvider(dictionary: [imageInput: value]) else { return nil }
        imageLock.lock(); defer { imageLock.unlock() }
        guard let out = try? imageModel.prediction(from: input), let arr = out.featureValue(for: imageOutput)?.multiArrayValue else { return nil }
        return Self.normalized(arr)
    }

    /// The picture's content box, centred on white with a small margin, as a square the model expects.
    static func prepared(_ img: CGImage, side: Int) -> CGImage? {
        let box = contentBox(img)
        let src = img.cropping(to: box) ?? img
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let s = Double(side) * 0.92 / Double(max(src.width, src.height, 1))
        let w = Double(src.width) * s, h = Double(src.height) * s
        ctx.interpolationQuality = s > 1 ? .none : .high
        ctx.draw(src, in: CGRect(x: (Double(side) - w) / 2, y: (Double(side) - h) / 2, width: w, height: h))
        return ctx.makeImage()
    }

    /// Where the drawing is: everything that differs from the background colour in the corners (original pixel coordinates).
    static func contentBox(_ img: CGImage) -> CGRect {
        let full = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        let maxSide = 256
        let s = min(1, Double(maxSide) / Double(max(img.width, img.height, 1)))
        let w = max(1, Int(Double(img.width) * s)), h = max(1, Int(Double(img.height) * s))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return full }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .none
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let p = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return full }
        func px(_ x: Int, _ y: Int) -> (Int, Int, Int) { let o = (y * w + x) * 4; return (Int(p[o]), Int(p[o + 1]), Int(p[o + 2])) }
        let corners = [px(0, 0), px(w - 1, 0), px(0, h - 1), px(w - 1, h - 1)]
        let bg = corners.max { a, b in
            corners.filter { abs($0.0 - a.0) + abs($0.1 - a.1) + abs($0.2 - a.2) < 30 }.count <
            corners.filter { abs($0.0 - b.0) + abs($0.1 - b.1) + abs($0.2 - b.2) < 30 }.count
        } ?? (255, 255, 255)
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w {
            let c = px(x, y)
            if abs(c.0 - bg.0) + abs(c.1 - bg.1) + abs(c.2 - bg.2) > 48 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
        } }
        guard maxX >= minX else { return full }
        // Bitmap memory runs top-down, like CGImage cropping.
        let r = CGRect(x: Double(minX) / s, y: Double(minY) / s, width: Double(maxX - minX + 1) / s, height: Double(maxY - minY + 1) / s)
        return r.insetBy(dx: -2, dy: -2).integral.intersection(full)
    }

    // MARK: Words

    /// One phrase, embedded as is.
    func embed(text: String) -> [Float]? {
        textLock.lock(); defer { textLock.unlock() }
        if let c = textCache[text] { return c }
        let ids = tokenizer.encode(text)
        guard let arr = try? MLMultiArray(shape: [1, NSNumber(value: ids.count)], dataType: textType) else { return nil }
        for (i, t) in ids.enumerated() { arr[i] = NSNumber(value: t) }
        guard let input = try? MLDictionaryFeatureProvider(dictionary: [textInput: MLFeatureValue(multiArray: arr)]),
              let out = try? textModel.prediction(from: input), let emb = out.featureValue(for: textOutput)?.multiArrayValue else { return nil }
        let v = Self.normalized(emb)
        if textCache.count > 4000 { textCache.removeAll() }
        textCache[text] = v
        return v
    }

    static func prompts(_ c: String) -> [String] { [c, "a drawing of \(c)", "clip art of \(c)", "an illustration of \(c)"] }

    /// A word or phrase as a picture subject: averaged over a few ways of saying "a picture of …".
    func embed(concept: String) -> [Float]? {
        let c = concept.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return nil }
        let vs = Self.prompts(c).compactMap { embed(text: $0) }
        guard let first = vs.first else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        for v in vs { vDSP_vadd(sum, 1, v, 1, &sum, 1, vDSP_Length(sum.count)) }
        return Self.unit(sum)
    }

    /// Many concepts at once (batched on the Neural Engine): much faster than one by one.
    func embed(concepts: [String]) -> [[Float]]? {
        let prompts = concepts.flatMap { Self.prompts($0) }
        var vectors: [[Float]] = []
        vectors.reserveCapacity(prompts.count)
        for start in stride(from: 0, to: prompts.count, by: 64) {
            let chunk = Array(prompts[start..<min(prompts.count, start + 64)])
            var inputs: [MLFeatureProvider] = []
            for p in chunk {
                let ids = tokenizer.encode(p)
                guard let arr = try? MLMultiArray(shape: [1, NSNumber(value: ids.count)], dataType: textType) else { return nil }
                for (i, t) in ids.enumerated() { arr[i] = NSNumber(value: t) }
                guard let f = try? MLDictionaryFeatureProvider(dictionary: [textInput: MLFeatureValue(multiArray: arr)]) else { return nil }
                inputs.append(f)
            }
            textLock.lock()
            let out = try? textModel.predictions(fromBatch: MLArrayBatchProvider(array: inputs))
            textLock.unlock()
            guard let out else { return nil }
            for i in 0..<out.count {
                guard let a = out.features(at: i).featureValue(for: textOutput)?.multiArrayValue else { return nil }
                vectors.append(Self.normalized(a))
            }
        }
        let per = Self.prompts("x").count
        return stride(from: 0, to: vectors.count, by: per).map { k in
            var sum = [Float](repeating: 0, count: vectors[k].count)
            for v in vectors[k..<(k + per)] { vDSP_vadd(sum, 1, v, 1, &sum, 1, vDSP_Length(sum.count)) }
            return Self.unit(sum)
        }
    }

    // MARK: Vectors

    static func normalized(_ arr: MLMultiArray) -> [Float] {
        let shaped = MLShapedArray<Float>(converting: arr)
        return unit(Array(shaped.scalars))
    }

    static func unit(_ v: [Float]) -> [Float] {
        var v = v
        var n: Float = 0
        vDSP_svesq(v, 1, &n, vDSP_Length(v.count))
        n = n.squareRoot()
        if n > 0 { var inv = 1 / n; vDSP_vsmul(v, 1, &inv, &v, 1, vDSP_Length(v.count)) }
        return v
    }

    static func dot(_ a: [Float], _ b: [Float]) -> Float {
        var d: Float = 0
        vDSP_dotpr(a, 1, b, 1, &d, vDSP_Length(min(a.count, b.count)))
        return d
    }
}

// MARK: - Tokenizer

/// CLIP's byte-pair tokenizer: turns text into the 77 numbers the text model reads.
final class CLIPTokenizer: @unchecked Sendable {
    static let contextLength = 77
    private let encoder: [String: Int]
    private let ranks: [String: Int]          // "a b" → merge priority
    private let byteToChar: [Character]
    private let start: Int, end: Int
    private var cache: [String: [String]] = [:]
    private let lock = NSLock()
    private let pattern = try! NSRegularExpression(
        pattern: #"<\|startoftext\|>|<\|endoftext\|>|'s|'t|'re|'ve|'m|'ll|'d|[\p{L}]+|[\p{N}]|[^\s\p{L}\p{N}]+"#, options: [.caseInsensitive])

    init(vocab: URL, merges: URL) throws {
        encoder = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: vocab))
        let lines = try String(contentsOf: merges, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: true)
        // CLIP uses the first 49152 - 256 - 2 merges; skip the "#version" header.
        let body = lines.drop { $0.hasPrefix("#version") }.prefix(49152 - 256 - 2)
        var r: [String: Int] = [:]
        r.reserveCapacity(body.count)
        for (i, l) in body.enumerated() { r[String(l)] = i }
        ranks = r
        // GPT-2 / CLIP byte → printable character table.
        var bs = Array(33...126) + Array(161...172) + Array(174...255)
        var cs = bs
        var n = 0
        for b in 0..<256 where !bs.contains(b) { bs.append(b); cs.append(256 + n); n += 1 }
        var table = [Character](repeating: " ", count: 256)
        for (b, c) in zip(bs, cs) { table[b] = Character(UnicodeScalar(UInt32(c))!) }
        byteToChar = table
        guard let s = encoder["<|startoftext|>"], let e = encoder["<|endoftext|>"] else { throw ArchiveError("The word list is incomplete.") }
        start = s; end = e
    }

    /// Token ids, wrapped in start/end markers and padded with zeros to 77.
    func encode(_ text: String) -> [Int] {
        let clean = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var ids: [Int] = []
        let ns = clean as NSString
        for m in pattern.matches(in: clean, range: NSRange(location: 0, length: ns.length)) {
            let token = ns.substring(with: m.range)
            let chars = String(token.utf8.map { byteToChar[Int($0)] })
            for piece in bpe(chars) { if let id = encoder[piece] { ids.append(id) } }
        }
        let room = Self.contextLength - 2
        if ids.count > room { ids = Array(ids.prefix(room)) }
        var out = [start] + ids + [end]
        out += [Int](repeating: 0, count: Self.contextLength - out.count)
        return out
    }

    private func bpe(_ token: String) -> [String] {
        lock.lock(); if let c = cache[token] { lock.unlock(); return c }; lock.unlock()
        var word = token.map { String($0) }
        guard !word.isEmpty else { return [] }
        word[word.count - 1] += "</w>"
        while word.count > 1 {
            var best: (rank: Int, at: Int)?
            for i in 0..<(word.count - 1) {
                if let r = ranks[word[i] + " " + word[i + 1]], r < (best?.rank ?? .max) { best = (r, i) }
            }
            guard let b = best else { break }
            let first = word[b.at], second = word[b.at + 1]
            var merged: [String] = []
            merged.reserveCapacity(word.count)
            var i = 0
            while i < word.count {
                if i < word.count - 1, word[i] == first, word[i + 1] == second { merged.append(first + second); i += 2 }
                else { merged.append(word[i]); i += 1 }
            }
            word = merged
        }
        lock.lock(); if cache.count > 20000 { cache.removeAll() }; cache[token] = word; lock.unlock()
        return word
    }
}
