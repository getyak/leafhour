import AppKit
import SwiftUI

struct ReadingPalette {
    let paper: Color
    let panel: Color
    let ink: Color
    let muted: Color
    let accent: Color
    let line: Color

    static let light = Self(paper: Color(hex: 0xfaf9f5), panel: Color(hex: 0xfdfcf8), ink: Color(hex: 0x292a25),
                            muted: Color(hex: 0x6b695f), accent: Color(hex: 0x3f594c), line: Color(hex: 0xe6e2d8))
    static let dark = Self(paper: Color(hex: 0x181b19), panel: Color(hex: 0x202421), ink: Color(hex: 0xe4e5dc),
                           muted: Color(hex: 0xa7ab9f), accent: Color(hex: 0xaac6ab), line: Color(hex: 0x383c35))
    static let warm = Self(paper: Color(hex: 0xf5efdf), panel: Color(hex: 0xfbf7ec), ink: Color(hex: 0x373027),
                           muted: Color(hex: 0x6f6252), accent: Color(hex: 0x775535), line: Color(hex: 0xded4bf))

    init(theme: String, appearance: ColorScheme) {
        switch theme {
        case "night": self = .dark
        case "warm": self = .warm
        case "paper": self = .light
        default: self = appearance == .dark ? .dark : .light
        }
    }

    private init(paper: Color, panel: Color, ink: Color, muted: Color, accent: Color, line: Color) {
        self.paper = paper
        self.panel = panel
        self.ink = ink
        self.muted = muted
        self.accent = accent
        self.line = line
    }
}

extension Color {
    fileprivate init(hex: UInt32) {
        self.init(red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

func bookFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight, design: .serif)
}

func desktopImage(_ name: String) -> NSImage? {
    Bundle.main.url(forResource: name, withExtension: "webp").flatMap { NSImage(contentsOf: $0) }
}

struct DesktopActionStyle: ButtonStyle {
    var palette: ReadingPalette
    var prominent = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16)
            .frame(minHeight: 34)
            .foregroundStyle(prominent ? palette.paper : palette.accent)
            .background(prominent ? palette.accent : palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

struct CoverPlaceholder: View {
    var title: String
    var author: String
    var palette: ReadingPalette

    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: "leaf").font(.system(size: 12))
            Rectangle().fill(palette.accent.opacity(0.32)).frame(width: 26, height: 1)
            Text(title).font(bookFont(15, weight: .semibold)).lineLimit(5).multilineTextAlignment(.center)
            Text(author).font(.system(size: 9)).lineLimit(2).multilineTextAlignment(.center)
        }
        .foregroundStyle(palette.accent)
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.accent.opacity(0.1))
        .padding(1)
        .overlay(Rectangle().strokeBorder(palette.line))
    }
}
