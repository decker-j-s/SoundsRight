import SwiftUI

// The look: plain white, black text, and a teacher's red and green.
// Red always means wrong and green always means right, so neither is used for
// anything else. Every color has a light and a dark version, and iOS picks
// the right one. To change a color everywhere, change it here: the app, the
// keyboard and the Mac window all share this file.
enum Theme {
    static let page = color(light: 0xFFFFFF, dark: 0x1C1C1E)      // screen background
    static let card = color(light: 0xFFFFFF, dark: 0x2A2A2C)      // keyboard sheet and keys, on iOS's gray
    static let fill = color(light: 0xF4F4F5, dark: 0x2A2A2C)      // soft gray blocks on a white page
    static let line = color(light: 0xE5E5E8, dark: 0x3D3D40)      // borders and dividers
    static let ink = color(light: 0x17171A, dark: 0xF2F0EC)       // text and main buttons
    static let mutedInk = color(light: 0x66666B, dark: 0xABA9A6)  // small, quiet text
    static let wrong = color(light: 0xC8281D, dark: 0xFF8A7E)
    static let right = color(light: 0x1E7A3A, dark: 0x8CCB8C)
    static let almost = color(light: 0x8A5A00, dark: 0xE5B567)    // 不太对: not wrong, not natural yet

    /// Bold headings in the iPhone's normal font.
    static func heading(_ style: Font.TextStyle) -> Font {
        .system(style, weight: .bold)
    }

    // iPhone and Mac each have their own way to say "this color in light mode,
    // that one in dark mode", so this part is written twice.
    private static func color(light: Int, dark: Int) -> Color {
        #if canImport(UIKit)
        Color(uiColor: UIColor { UIColor(rgb($0.userInterfaceStyle == .dark ? dark : light)) })
        #else
        Color(nsColor: NSColor(name: nil) { look in
            NSColor(rgb(look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light))
        })
        #endif
    }

    /// 0xB3261E → red B3, green 26, blue 1E (the same codes design tools use).
    private static func rgb(_ hex: Int) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255,
              green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
    }
}

extension View {
    /// A soft gray block that groups a few things together. Used sparingly:
    /// lists use thin lines (RuledRow) instead.
    func softCard() -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 10))
    }

    /// The keyboard's white sheet, with a thin border.
    func cardBackground() -> some View {
        self
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
    }

    /// The thin circle around small icon buttons (🔊 and 👎).
    func roundIcon(size: CGFloat, color: Color = Theme.mutedInk) -> some View {
        self
            .font(.footnote)
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(color == Theme.mutedInk ? Theme.line : color))
            .contentShape(Circle())
    }

    /// Plain background and ink-colored text and buttons for a whole screen.
    func pageStyle() -> some View {
        self
            .foregroundStyle(Theme.ink)
            .background(Theme.page.ignoresSafeArea())
            .tint(Theme.ink)
    }
}

/// The line you write your answer on. It gets darker while you're typing.
struct WritingLine: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(active ? Theme.ink : Theme.mutedInk.opacity(0.5))
                    .frame(height: active ? 2 : 1)
            }
            .contentShape(Rectangle())
    }
}

/// The main button on a screen: solid ink with page-colored text.
struct InkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(Theme.page)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Key-like buttons for the keyboard and the Mac window. They shrink slightly
/// while pressed. `filled` = the main one (Replace).
struct KeyStyle: ButtonStyle {
    var filled = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(filled ? Theme.page : isEnabled ? Theme.ink : Theme.mutedInk)
            .background(filled ? Theme.ink : Theme.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(filled ? Color.clear : Theme.line))
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The small outlined "Use this" button.
struct OutlineStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.ink))
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// The red/green line: deletions crossed out in red pen, additions in green.
struct TrackedChanges: View {
    let original: String
    let corrected: String

    var body: some View {
        var line = AttributedString()
        for segment in diffSegments(original: original, corrected: corrected) {
            var piece = AttributedString(segment.text)
            switch segment.kind {
            case .same: break
            case .removed:
                piece.foregroundColor = Theme.wrong
                piece.strikethroughStyle = .single
            case .added:
                piece.foregroundColor = Theme.right
            }
            line += piece
        }
        return Text(line)
    }
}
