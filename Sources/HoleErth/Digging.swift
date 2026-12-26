import SwiftUI

/// A shovel at work, for places where something is still on its way. An old GIF: 96 × 72 points, black only.
/// It digs up a typewriter, a teapot, a snail and the earth, piles them up and starts again. When motion is turned off, only the pile shows.
struct Digging: View {
    /// How many points on the screen one drawn point takes, in halves, so they all come out equally large.
    var scale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var began = Date()

    init(scale: CGFloat = 1) { self.scale = scale }
    /// As large as fits in `room`, with some air around it.
    init(in room: CGSize, most: CGFloat = 1) {
        scale = max(0.5, min(most, (min(room.width / Self.size.width, room.height / Self.size.height) * 0.92 * 2).rounded(.down) / 2))
    }

    var body: some View {
        TimelineView(.periodic(from: began, by: Self.beat)) { t in
            if let i = Self.frame(still ? Self.count - 1 : Int(t.date.timeIntervalSince(began) / Self.beat + 0.5)) {
                Image(decorative: i, scale: 1).interpolation(.none).resizable()
            }
        }
        .frame(width: Self.size.width * scale, height: Self.size.height * scale)
        .opacity(0.5)       // half black: it is only waiting, the pictures matter more
        .accessibilityElement().accessibilityLabel("Digging")
    }

    static let size = CGSize(width: 96, height: 72), count = 41
    private static let beat = 0.12, rest = 8      // seconds a frame; how many beats the finished pile stands there

    /// The frame for a beat, however long it has been going on.
    static func frame(_ beat: Int) -> CGImage? {
        guard frames.count == count else { return nil }
        return frames[min(count - 1, max(0, beat) % (count + rest))]
    }

    /// One bit a point, 1 is black, row by row and frame by frame, packed with deflate.
    private static let frames: [CGImage] = {
        let row = Int(size.width) / 8, one = row * Int(size.height)
        guard let packed = Data(base64Encoded: drawn, options: .ignoreUnknownCharacters),
              let all = try? (packed as NSData).decompressed(using: .zlib) as Data, all.count == one * count else { return [] }
        return (0..<count).compactMap { n in
            // As a mask: a set bit is painted in the fill colour, the rest stays empty.
            guard let from = CGDataProvider(data: Data(all[(n * one)..<((n + 1) * one)]) as CFData),
                  let mask = CGImage(maskWidth: Int(size.width), height: Int(size.height), bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: row, provider: from, decode: [1, 0], shouldInterpolate: false),
                  let c = CGContext(data: nil, width: mask.width, height: mask.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.setFillColor(CGColor(gray: 0, alpha: 1))
            let all = CGRect(origin: .zero, size: size)
            c.clip(to: all, mask: mask); c.fill(all)
            return c.makeImage()
        }
    }()

    private static let drawn = """
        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
        """
}
