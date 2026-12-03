import SwiftUI
import UIKit

/// Reading controls only. The reader owns navigation, speech and its idle clock.
struct ReaderBottomBar: View {
    @Environment(\.locale) private var interfaceLocale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    enum Mode { case reading, listening }

    var paper: Color = .readingPaper
    let mode: Mode
    var framed = true
    let chapterAccessibilityValue: String
    var listeningAccessibilityHint = L("打开听书控制，点击播放后才开始。")
    let onContents: () -> Void
    let onRead: () -> Void
    let onListen: () -> Void
    let onAppearance: () -> Void
    let onTypography: () -> Void
    var onInteraction: () -> Void = {}
    /// Retain the chrome for keyboard focus and held buttons alike.
    var onFocusChange: (Bool) -> Void = { _ in }
    var controlsVisible = true

    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var iconSize = 20.0
    private enum Control: Hashable {
        case contents, read, listen, appearance, typography
        var identifier: String {
            switch self {
            case .contents: "reader-contents"
            case .read: "reader-read"
            case .listen: "reader-listen"
            case .appearance: "reader-appearance"
            case .typography: "reader-typography"
            }
        }
    }
    @FocusState private var focusedControl: Control?
    @State private var pressedControls: Set<Control> = []

    var body: some View {
        let _ = interfaceLocale
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                contentsButton(expanded: false)
                readingModes(expanded: false)
                appearanceButton(expanded: false)
                typographyButton(expanded: false)
            }.fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 10) {
                readingModes(expanded: true)
                HStack(spacing: 8) {
                    contentsButton(expanded: false, fillsWidth: true)
                    appearanceButton(expanded: false, fillsWidth: true)
                    typographyButton(expanded: false, fillsWidth: true)
                }
            }
        }
        .padding(6)
        // The shell groups controls; only the touched button should react.
        .modifier(ReaderBottomBarSurface(paper: paper, framed: framed))
        .frame(maxWidth: .infinity)
        .accessibilityHidden(!controlsVisible)
        .onChange(of: focusedControl != nil || !pressedControls.isEmpty) { _, retained in onFocusChange(retained) }
        .onChange(of: controlsVisible) { _, visible in
            if !visible { focusedControl = nil; pressedControls = []; onFocusChange(false) }
        }
        .onDisappear { focusedControl = nil; pressedControls = []; onFocusChange(false) }
    }

    private func contentsButton(expanded: Bool, fillsWidth: Bool = false) -> some View {
        iconButton(L("目录"), symbol: "list.bullet", control: .contents, expanded: expanded, fillsWidth: fillsWidth, action: onContents)
            .accessibilityValue(chapterAccessibilityValue)
            .accessibilityHint(L("打开目录与阅读进度"))
            .accessibilityHidden(!controlsVisible)
    }

    private func appearanceButton(expanded: Bool, fillsWidth: Bool = false) -> some View {
        iconButton(L("外观"), symbol: "circle.lefthalf.filled", control: .appearance, expanded: expanded, fillsWidth: fillsWidth, action: onAppearance)
            .accessibilityHint(L("选择阅读纸面与夜读外观"))
            .accessibilityHidden(!controlsVisible)
    }

    private func iconButton(_ title: String, symbol: String, control: Control, expanded: Bool, fillsWidth: Bool = false, action: @escaping () -> Void) -> some View {
        Button { perform(action, control: control) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: iconSize, weight: .regular))
                if expanded {
                    Text(title).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, expanded ? 14 : 4).padding(.vertical, 4)
            .frame(minWidth: 44, maxWidth: expanded || fillsWidth ? .infinity : nil, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ReaderBottomBarPressStyle { setPressed($0, control: control) })
        .focused($focusedControl, equals: control)
        .accessibilityLabel(title)
        .accessibilityIdentifier(control.identifier)
    }

    private func typographyButton(expanded: Bool, fillsWidth: Bool = false) -> some View {
        Button { perform(onTypography, control: .typography) } label: {
            HStack(spacing: 12) {
                Text("Aa").font(.system(.body, design: .serif).weight(.semibold))
                if expanded {
                    Text(L("排版")).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, expanded ? 14 : 4).padding(.vertical, 4)
            .frame(minWidth: 44, maxWidth: expanded || fillsWidth ? .infinity : nil, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(ReaderBottomBarPressStyle { setPressed($0, control: .typography) })
        .focused($focusedControl, equals: .typography)
        .accessibilityLabel(L("阅读设置"))
        .accessibilityHint(L("调整字号与行间距"))
        .accessibilityIdentifier(Control.typography.identifier)
        .accessibilityHidden(!controlsVisible)
    }

    private func readingModes(expanded: Bool) -> some View {
        HStack(spacing: 2) {
            modeButton(L("阅读"), control: .read, selected: mode == .reading, expanded: expanded, action: onRead)
                .accessibilityHint(L("继续看书，暂停当前朗读并保留听书位置"))
                .accessibilityHidden(!controlsVisible)
            if mode == .reading {
                modeButton(L("听书"), control: .listen, selected: false, expanded: expanded, action: onListen)
                    .accessibilityHint(listeningAccessibilityHint)
                    .accessibilityHidden(!controlsVisible)
            }
        }
        .padding(3)
    }

    private func modeButton(_ title: String, control: Control, selected: Bool, expanded: Bool, action: @escaping () -> Void) -> some View {
        Button { perform(action, control: control) } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: control == .read ? "book" : "headphones")
                        .font(.system(size: iconSize, weight: .semibold))
                } else {
                    Text(title).font(.subheadline.weight(.semibold))
                }
            }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .frame(minWidth: 50, maxWidth: expanded ? .infinity : nil, minHeight: 44)
                .background(selected ? Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.08) : .clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(ReaderBottomBarPressStyle { setPressed($0, control: control) }).foregroundStyle(Color.primary)
        .focused($focusedControl, equals: control)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(control.identifier)
    }

    private func perform(_ action: () -> Void, control: Control) {
        VideoAcceptanceFixture.traceReaderNavigation("bar.\(mode == .reading ? "reading" : "listening").perform.\(control.identifier)")
        onInteraction()
        action()
    }

    private func setPressed(_ pressed: Bool, control: Control) {
        guard controlsVisible, pressedControls.contains(control) != pressed else { return }
        VideoAcceptanceFixture.traceReaderNavigation("bar.\(mode == .reading ? "reading" : "listening").pressed.\(control.identifier).\(pressed)")
        if pressed { pressedControls.insert(control) } else { pressedControls.remove(control) }
        // A cancelled drag is still an interaction. Restart the quiet interval
        // on release, rather than dismissing the controls beneath a held finger.
        onInteraction()
    }
}

private struct ReaderBottomBarSurface: ViewModifier {
    let paper: Color
    let framed: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if framed { content.modifier(ReaderGlassSurface(paper: paper, interactive: false)) }
        else { content }
    }
}

/// A bounded ink response keeps a held navigation button legible without
/// turning the complete glass bar into a scaling, shimmering touch surface.
struct ReaderBottomBarPressStyle: ButtonStyle {
    let onPressChange: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    init(onPressChange: @escaping (Bool) -> Void) { self.onPressChange = onPressChange }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Capsule()
                    .fill(Color.primary.opacity(configuration.isPressed ? pressedOpacity : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
                    .allowsHitTesting(false)
            }
            // The capsule is artwork, not a smaller rounded hit target.
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, pressed in onPressChange(pressed) }
            .onDisappear { if configuration.isPressed { onPressChange(false) } }
    }

    private var pressedOpacity: Double {
        if contrast == .increased { return colorScheme == .dark ? 0.26 : 0.20 }
        return colorScheme == .dark ? 0.16 : 0.10
    }
}
