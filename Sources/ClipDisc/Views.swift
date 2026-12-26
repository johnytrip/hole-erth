import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Drag & drop of library pictures

/// A still picture under the pointer while dragging, so nothing animates during the drag.
struct DragPreview: View {
    let image: CGImage?
    var body: some View {
        if let image {
            let w = Double(image.width), h = Double(image.height), s = min(1, 160 / max(w, h, 1))
            Image(decorative: image, scale: 1).resizable().interpolation(.none).frame(width: w * s, height: h * s).opacity(0.85)
        } else {
            Image(systemName: "photo").font(.largeTitle)
        }
    }
}

enum AssetDrop {
    /// Inside the app the drop carries the picture's id (for the page); outside it carries a prepped PNG.
    static func provider(for item: ClipItem, image: CGImage? = nil, frame: Int? = nil) -> NSItemProvider {
        let file = image.flatMap { Prep.temporaryFile($0, item: item, frame: frame) } ?? (item.isLocal ? Exporter.temporaryPNG(item) : nil)
        let p = file.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider()
        p.registerDataRepresentation(forTypeIdentifier: UTType.clipAsset.identifier, visibility: .ownProcess) { done in
            done(Data(item.id.utf8), nil); return nil
        }
        p.suggestedName = item.baseName
        return p
    }
    /// A kept word travels like a picture does. As plain text alone, macOS never handed it back to the page.
    static func provider(forWord w: String) -> NSItemProvider {
        let p = NSItemProvider()
        p.registerDataRepresentation(forTypeIdentifier: UTType.clipAsset.identifier, visibility: .ownProcess) { done in
            done(Data((wordMark + w).utf8), nil); return nil
        }
        p.registerObject(w as NSString, visibility: .all)       // for other apps
        return p
    }
    static let wordMark = "word::"
    static func word(_ id: String) -> String? { id.hasPrefix(wordMark) ? String(id.dropFirst(wordMark.count).prefix(200)) : nil }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var line: CGFloat?              // between the rows, when it isn't the same
    var lastRight = false           // the last one stands at the right end of its row
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 10_000
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, width: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { x = 0; y += rowH + (line ?? spacing); rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); width = max(width, x - spacing)
        }
        return CGSize(width: lastRight && proposal.width != nil ? maxW : min(width, maxW), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for (n, s) in subviews.enumerated() {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + (line ?? spacing); rowH = 0 }
            if lastRight && n == subviews.count - 1 { x = bounds.maxX - sz.width }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}
