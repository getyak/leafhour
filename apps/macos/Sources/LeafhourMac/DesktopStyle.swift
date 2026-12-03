import AppKit
import LeafhourCore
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
        switch DesktopPaper(theme: theme) {
        case .night: self = .dark
        case .warm: self = .warm
        case .paper: self = .light
        case .sage: self = Self(0xe7eee1, 0xf0f4eb, 0x29372c, 0x506357, 0x385942, 0xcbd8cb)
        case .mist: self = Self(0xe7eff4, 0xf1f6f8, 0x24343d, 0x526571, 0x365a70, 0xcbd9e0)
        case .sand: self = Self(0xf0e0c2, 0xf6ead3, 0x3b3025, 0x69583d, 0x765127, 0xdcc9a8)
        case .rose: self = Self(0xfaebe0, 0xfcf3eb, 0x402e29, 0x74574d, 0x894f3f, 0xead4c8)
        case .dusk: self = Self(0x2b333d, 0x333c47, 0xeef0f2, 0xb6c4cf, 0xbdd1e6, 0x4a5867)
        case .system: self = appearance == .dark ? .dark : .light
        }
    }

    private init(_ paper: UInt32, _ panel: UInt32, _ ink: UInt32, _ muted: UInt32, _ accent: UInt32, _ line: UInt32) {
        self.init(paper: Color(hex: paper), panel: Color(hex: panel), ink: Color(hex: ink), muted: Color(hex: muted),
                  accent: Color(hex: accent), line: Color(hex: line))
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

enum DesktopPaper: String, CaseIterable {
    case warm, paper, sage, mist, sand, rose, dusk, night, system

    init(theme: String) {
        switch theme {
        case "white": self = .paper
        case "leaf": self = .sage
        default: self = Self(rawValue: theme) ?? .system
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .warm: "Sepia"
        case .paper: "Paper White"
        case .sage: "Sage"
        case .mist: "Mist"
        case .sand: "Sand"
        case .rose: "Apricot"
        case .dusk: "Dusk"
        case .night: "Night"
        case .system: "System"
        }
    }

    func colorScheme(following system: ColorScheme) -> ColorScheme {
        switch self {
        case .system: system
        case .dusk, .night: .dark
        default: .light
        }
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

func desktopReadingFont(_ style: ReaderFontStyle, size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
    if style == .kai, let kai = NSFont(name: weight == .regular ? "STKaitiSC-Regular" : "STKaitiSC-Bold", size: size) {
        return kai
    }
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    let design: NSFontDescriptor.SystemDesign
    switch style {
    case .serif, .kai: design = .serif
    case .sans: design = .default
    case .rounded: design = .rounded
    }
    return base.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? base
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
