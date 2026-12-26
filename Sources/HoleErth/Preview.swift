import SwiftUI
import AppKit
import ImageIO

// MARK: - Detail / preview

@MainActor
final class PreviewModel: ObservableObject {
    @Published var image: CGImage?
    @Published var frameIndex = 0
    @Published var isPlaying = false
    @Published var failed = false
    private var flic: FlicDecoder?
    private var gifFrames: [(CGImage, Double)] = []
    private var playTask: Task<Void, Never>?
    private var loading: String?
    private(set) var frameCount = 1

    func load(_ item: ClipItem) async {
        stop(); image = nil; failed = false; flic = nil; gifFrames = []; frameIndex = 0; frameCount = item.frames
        if let p = item.page {      // the small copy at once, the full scan as soon as it is here
            let id = item.id; loading = id
            if let s = await Task.detached(priority: .userInitiated, operation: { p.small() }).value, loading == id, !Task.isCancelled { image = s }
            let full = await Task.detached(priority: .userInitiated) { (try? p.data()).flatMap(PageRef.decode) }.value
            guard loading == id, !Task.isCancelled else { return }
            if let full { image = full }
            failed = image == nil
            return
        }
        loading = item.id
        let result: (CGImage?, FlicDecoder?, [(CGImage, Double)]) = await Task.detached(priority: .userInitiated) {
            guard let data = try? item.loadData() else { return (nil, nil, []) }
            if item.format.isAnimationFormat, let f = FlicDecoder(data: data) {
                return (f.nextFrame(), f, [])
            }
            if item.format == .gif, item.frames > 1, let src = CGImageSourceCreateWithData(data as CFData, nil) {
                var frames: [(CGImage, Double)] = []
                for i in 0..<CGImageSourceGetCount(src) {
                    guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
                    let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
                    let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                    let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
                    frames.append((cg, max(0.02, delay)))
                }
                return (frames.first?.0, nil, frames)
            }
            return (item.decode(data), nil, [])
        }.value
        image = result.0; flic = result.1; gifFrames = result.2; failed = image == nil
        if flic != nil || gifFrames.count > 1 { frameIndex = 1; play() }
    }

    var isAnimation: Bool { flic != nil || gifFrames.count > 1 }

    func play() {
        guard isAnimation, !isPlaying else { return }
        isPlaying = true
        playTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let delay: Double
                if let f = self.flic {
                    self.image = f.nextFrame(); self.frameIndex = f.frameIndex; delay = f.frameDelay
                } else {
                    let i = self.frameIndex % self.gifFrames.count
                    self.image = self.gifFrames[i].0; delay = self.gifFrames[i].1
                    self.frameIndex = i + 1
                }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    func stop() { playTask?.cancel(); playTask = nil; isPlaying = false }

    /// The cut-out version of the frame on screen, worked out once per frame.
    /// Animations are not cropped, so the picture doesn't jump while it plays.
    private var cutCache: (CGImage, CGImage)?
    func cut(_ cg: CGImage) -> CGImage {
        if let c = cutCache, c.0 === cg { return c.1 }
        let r = isAnimation ? Imaging.knockout(cg) : Prep.cutout(cg)
        cutCache = (cg, r)
        return r
    }

    func step() {
        stop()
        if let f = flic { image = f.nextFrame(); frameIndex = f.frameIndex }
        else if !gifFrames.isEmpty { let i = frameIndex % gifFrames.count; image = gifFrames[i].0; frameIndex = i + 1 }
    }
}

struct PreviewImage: View {
    @ObservedObject var model: PreviewModel
    var zoom: CGFloat? = nil   // nil = fit
    var cutout = false
    var page = false

    var body: some View {
        Group {
            if let raw = model.image {
                let cg = cutout ? model.cut(raw) : raw
                let img = Image(decorative: cg, scale: 1), smooth: Image.Interpolation = max(cg.width, cg.height) > 1200 ? .high : .none      // scans are far bigger than the box
                if let zoom {
                    img.resizable().interpolation(page || zoom <= 1 && smooth == .high ? .high : .none)
                        .frame(width: CGFloat(cg.width) * zoom, height: CGFloat(cg.height) * zoom)
                } else {
                    img.resizable().interpolation(smooth).aspectRatio(contentMode: .fit)
                        .frame(maxWidth: CGFloat(cg.width) * 4, maxHeight: CGFloat(cg.height) * 4)
                }
            } else if model.failed {
                Text(page ? "No page here." : "This file can’t be read.").ink(16.5)
            } else {
                Digging(scale: 2)
            }
        }
    }
}

struct PlaybackControls: View {
    @Environment(\.k) private var k
    @ObservedObject var model: PreviewModel
    var body: some View {
        if model.isAnimation {
            HStack(spacing: 14 * k) {
                WordButton(model.isPlaying ? "STOP" : "PLAY", size: 13) { model.isPlaying ? model.stop() : model.play() }
                WordButton("NEXT FRAME", size: 13) { model.step() }
                Text("\(model.frameIndex) of \(model.frameCount)").ink(13).monospacedDigit()
            }
            .padding(.horizontal, 8 * k).padding(.vertical, 4 * k).background(Color.white)
        }
    }
}

/// How the picture leaves the app. How big and whether cut out is one word, with the choices behind it.
struct PrepBar: View {
    @Environment(\.k) private var k
    @ObservedObject var model: PreviewModel
    let item: ClipItem
    @AppStorage(Prep.cutoutKey) private var cutout = true
    @AppStorage(Prep.sizeKey) private var size = Prep.Size.x1.rawValue
    @State private var note: String?
    @State private var choosing = false

    private var cuts: Bool { cutout && !item.isWholePage }
    private var options: Prep.Options { Prep.Options(cutout: cuts, size: Prep.Size(rawValue: size) ?? .x1) }
    private var frame: Int? { model.isAnimation ? model.frameIndex : nil }

    var body: some View {
        HStack(spacing: 14 * k) {
            WordButton("TO PIXELMATOR", size: 13) {
                if let cg = model.image { model.stop(); Pixelmator.send(item, image: cg, frame: frame) { n in flash(n) } }
            }
            .help("Send it to Pixelmator Pro, as a new layer in the open document")
            WordButton("COPY", size: 13) { if let cg = model.image { model.stop(); Prep.copy(cg, options); flash("Copied") } }
            WordButton("SAVE", size: 13) { if let cg = model.image { model.stop(); Prep.save(cg, item: item, frame: frame) } }
                .help(model.isAnimation ? "Save this frame as PNG…" : "Save as PNG…")
            Spacer(minLength: 0)
            if let note { Text(note).ink(12).lineLimit(1) }
            else {
                WordButton(options.size.label + (cuts ? ", CUT OUT" : item.isWholePage ? ", WHOLE PAGE" : ""), size: 13) { choosing = true }
                    .help("How big, and with or without its background")
                    .popover(isPresented: $choosing, arrowEdge: .leading) { choices }
            }
        }
    }

    var choices: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("HOW BIG").ink(14, bold: true)
            HStack(spacing: 16) { ForEach(Prep.Size.allCases) { s in WordButton(s.label, on: size == s.rawValue, size: 17) { size = s.rawValue } } }
                .help("Enlarge with sharp, square pixels. A3 is as big as fits A3 at 300 dpi.")
            Text(sizeText + " pixels").ink(14).monospacedDigit()
            Rule()
            if item.isWholePage { Text("A whole page isn’t cut out. Cut a piece first.").ink(14) }
            else { TickBox(title: "CUT OUT", isOn: $cutout).help("Background made see-through and cropped to the drawing") }
            if model.isAnimation {
                WordButton("SAVE ALL FRAMES") { choosing = false; model.stop(); Prep.saveAllFrames(item) { n in flash("Saved \(n) frames") } }
                    .help("Save every frame as its own PNG, lined up, next to the original file")
            }
        }
        .padding(20).frame(width: 260, alignment: .leading)
        .foregroundStyle(.black).background(Color.white).environment(\.k, 1)
    }

    private var sizeText: String {
        guard let raw = model.image else { return "" }
        let base = cuts ? model.cut(raw) : raw
        let (w, h) = Prep.resultSize(base, options)
        return "\(w) × \(h)"
    }

    private func flash(_ s: String) {
        note = s
        Task { try? await Task.sleep(for: .seconds(1.6)); note = nil }
    }
}
