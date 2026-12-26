import SwiftUI
import AppKit

// The look of the brainstorming sheets: one huge word, three short steps, black lines on white, words for buttons.
// Sizes are given for a 1440 × 900 window and scale with it.

private struct InkScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
    var k: CGFloat { get { self[InkScaleKey.self] } set { self[InkScaleKey.self] = newValue } }
}

enum Ink {
    static let faint = Color.black.opacity(0.4)
    static func font(_ size: CGFloat, bold: Bool, k: CGFloat) -> Font {
        .custom(bold ? "Arial-BoldMT" : "ArialMT", fixedSize: max(11, size * k))
    }
    static func scale(_ size: CGSize) -> CGFloat { min(1.3, max(0.7, min(size.width / 1440, size.height / 900))) }
}

private struct InkText: ViewModifier {
    @Environment(\.k) private var k
    let size: CGFloat, bold: Bool
    func body(content: Content) -> some View { content.font(Ink.font(size, bold: bold, k: k)) }
}
private struct InkFrame: ViewModifier {
    @Environment(\.k) private var k
    let width: CGFloat
    func body(content: Content) -> some View { content.overlay(Rectangle().strokeBorder(.black, lineWidth: max(1, width * k))) }
}
extension View {
    func ink(_ size: CGFloat, bold: Bool = false) -> some View { modifier(InkText(size: size, bold: bold)) }
    func inkFrame(_ width: CGFloat = 3.4) -> some View { modifier(InkFrame(width: width)) }
}

struct Rule: View {
    @Environment(\.k) private var k
    var width: CGFloat = 1.4
    var body: some View { Rectangle().fill(.black).frame(height: max(1, width * k)) }
}

/// Black box with white words: the one thing to do next.
struct SolidButton: View {
    @Environment(\.k) private var k
    @Environment(\.isEnabled) private var enabled
    @State private var over = false
    let title: String
    var size: CGFloat = 19
    var height: CGFloat = 46
    var fill = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).ink(size, bold: true).lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 16 * k)
                .frame(maxWidth: fill ? .infinity : nil).frame(height: height * k)
                .foregroundStyle(over && enabled ? .black : .white)
                .background(over && enabled ? Color.white : enabled ? .black : .black.opacity(0.25))
                .overlay { if enabled { Rectangle().strokeBorder(.black, lineWidth: 3 * k) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
    }
}

struct FrameButton: View {
    @Environment(\.k) private var k
    @Environment(\.isEnabled) private var enabled
    @State private var over = false
    let title: String
    var size: CGFloat = 17
    var height: CGFloat = 46
    var fill = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).ink(size, bold: true).lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 14 * k)
                .frame(maxWidth: fill ? .infinity : nil).frame(height: height * k)
                .foregroundStyle(over && enabled ? .white : .black)
                .background(over && enabled ? Color.black : .white)
                .overlay(Rectangle().strokeBorder(.black, lineWidth: 3 * k))
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(.plain).onHover { over = $0 }
    }
}

/// An underlined word you can click. `on` turns it white on black.
struct WordButton: View {
    @Environment(\.k) private var k
    @Environment(\.isEnabled) private var enabled
    @State private var over = false
    let title: String
    var on = false
    var size: CGFloat = 14.5
    let action: () -> Void
    init(_ title: String, on: Bool = false, size: CGFloat = 14.5, action: @escaping () -> Void) {
        self.title = title; self.on = on; self.size = size; self.action = action
    }
    var body: some View {
        Button(action: action) { WordLabel(title: title, on: on, over: over && enabled, size: size).opacity(enabled ? 1 : 0.35) }
            .buttonStyle(.plain).onHover { over = $0 }
    }
}

struct WordLabel: View {
    @Environment(\.k) private var k
    let title: String
    var on = false
    var over = false
    var size: CGFloat = 14.5
    var body: some View {
        Text(title).ink(size, bold: true).lineLimit(1).minimumScaleFactor(0.75)
            .padding(.vertical, 3 * k)
            .overlay(alignment: .bottom) { if !on { Rectangle().frame(height: max(1, (over ? 3 : 1.6) * k)) } }
            .foregroundStyle(on ? .white : .black)
            .padding(.horizontal, on ? 6 * k : 0)
            .background(on ? Color.black : .clear)
            .contentShape(Rectangle())
    }
}

/// A menu that looks like an underlined word.
struct WordMenu<Content: View>: View {
    let title: String
    var size: CGFloat = 14.5
    @ViewBuilder let content: () -> Content
    var body: some View {
        Menu(content: content) { WordLabel(title: title, size: size) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

/// A hand-ticked box.
struct TickBox: View {
    @Environment(\.k) private var k
    let title: String
    @Binding var isOn: Bool
    var size: CGFloat = 15
    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 12 * k) {
                let s = max(13, 18 * k)
                Rectangle().strokeBorder(.black, lineWidth: max(1.5, 2.4 * k)).frame(width: s, height: s)
                    .overlay {
                        if isOn {
                            Path { p in
                                p.move(to: CGPoint(x: -s * 0.15, y: s * 0.3)); p.addLine(to: CGPoint(x: s * 0.45, y: s * 0.88)); p.addLine(to: CGPoint(x: s * 1.4, y: -s * 0.5))
                            }
                            .stroke(.black, style: StrokeStyle(lineWidth: max(2.5, 5 * k)))
                        }
                    }
                Text(title).ink(size, bold: true).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The sheet's top: one huge word, three numbered steps, and something short at the right (usually the minutes).
struct SheetHead<Right: View>: View {
    @Environment(\.k) private var k
    let title: String
    let steps: [(String, String)]
    @ViewBuilder let right: () -> Right
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.custom("Arial-BoldMT", fixedSize: 132 * k)).tracking(-1)
                .fixedSize().frame(height: 100 * k).offset(x: -5 * k)
            HStack(alignment: .top, spacing: 0) {
                ForEach(steps.indices, id: \.self) { i in
                    HStack(alignment: .top, spacing: 13 * k) {
                        Text("\(i + 1)").ink(16.5, bold: true)
                        Text(steps[i].0 + "\n" + steps[i].1).ink(16.5).fixedSize()
                    }
                    .frame(width: 260 * k, alignment: .leading)
                }
                Spacer(minLength: 0)
                right()
            }
            .padding(.top, 20 * k)
        }
    }
}

/// Section title with a thick line under it.
struct InkSection: View {
    @Environment(\.k) private var k
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        VStack(alignment: .leading, spacing: 8 * k) { Text(title).ink(14, bold: true); Rule(width: 4) }
    }
}
