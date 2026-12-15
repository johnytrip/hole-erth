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
    private(set) var frameCount = 1

    func load(_ item: ClipItem) async {
        stop(); image = nil; failed = false; flic = nil; gifFrames = []; frameIndex = 0; frameCount = item.frames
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

    func step() {
        stop()
        if let f = flic { image = f.nextFrame(); frameIndex = f.frameIndex }
        else if !gifFrames.isEmpty { let i = frameIndex % gifFrames.count; image = gifFrames[i].0; frameIndex = i + 1 }
    }
}

struct PreviewImage: View {
    @ObservedObject var model: PreviewModel
    var zoom: CGFloat? = nil   // nil = fit

    var body: some View {
        Group {
            if let cg = model.image {
                let img = Image(decorative: cg, scale: 1)
                if let zoom {
                    img.resizable().interpolation(.none)
                        .frame(width: CGFloat(cg.width) * zoom, height: CGFloat(cg.height) * zoom)
                } else {
                    img.resizable().interpolation(.none).aspectRatio(contentMode: .fit)
                        .frame(maxWidth: CGFloat(cg.width) * 4, maxHeight: CGFloat(cg.height) * 4)
                }
            } else if model.failed {
                ContentUnavailableView("Can’t Display", systemImage: "exclamationmark.triangle",
                                       description: Text("This file couldn’t be decoded."))
            } else {
                ProgressView()
            }
        }
    }
}

struct PlaybackControls: View {
    @ObservedObject var model: PreviewModel
    var body: some View {
        if model.isAnimation {
            HStack {
                Button { model.isPlaying ? model.stop() : model.play() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                }
                Button { model.step() } label: { Image(systemName: "forward.frame.fill") }
                Text("Frame \(model.frameIndex) of \(model.frameCount)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
    }
}

struct LargeViewer: View {
    let item: ClipItem
    @StateObject private var model = PreviewModel()
    @State private var zoom: CGFloat? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(item.name).font(.headline)
                Text("\(item.width)×\(item.height)").foregroundStyle(.secondary)
                Spacer()
                PlaybackControls(model: model)
                Picker("Zoom", selection: $zoom) {
                    Text("Fit").tag(CGFloat?.none)
                    Text("100%").tag(CGFloat?.some(1))
                    Text("200%").tag(CGFloat?.some(2))
                    Text("400%").tag(CGFloat?.some(4))
                }
                .pickerStyle(.segmented).frame(width: 260).labelsHidden()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(10)
            Divider()
            Group {
                if zoom == nil {
                    PreviewImage(model: model).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView([.horizontal, .vertical]) { PreviewImage(model: model, zoom: zoom).padding(20) }
                }
            }
            .background(Color.white)
        }
        .frame(minWidth: 720, idealWidth: 960, minHeight: 540, idealHeight: 760)
        .task { await model.load(item) }
        .onDisappear { model.stop() }
    }
}
