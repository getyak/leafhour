import Observation
import SwiftUI

@MainActor @Observable
final class DesktopReaderToolbarVisibility {
    private(set) var isDimmed = false
    @ObservationIgnored private var turningOffset: CGFloat?

    func update(offset: CGFloat, userDriven: Bool) {
        if offset <= 20 {
            isDimmed = false
            turningOffset = offset
            return
        }
        guard userDriven, let turningOffset else {
            self.turningOffset = offset
            return
        }
        if isDimmed {
            if turningOffset - offset >= 24 {
                isDimmed = false
                self.turningOffset = offset
            } else {
                self.turningOffset = max(turningOffset, offset)
            }
        } else if offset - turningOffset >= 56 {
            isDimmed = true
            self.turningOffset = offset
        } else {
            self.turningOffset = min(turningOffset, offset)
        }
    }

    func reveal() {
        isDimmed = false
        turningOffset = nil
    }
}

extension View {
    func readerToolbarLabel(_ dimmed: Bool) -> some View {
        modifier(DesktopReaderToolbarLabel(dimmed: dimmed))
    }
}

private struct DesktopReaderToolbarLabel: ViewModifier {
    let dimmed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isFocused) private var focused
    @State private var hovered = false

    func body(content: Content) -> some View {
        let quiet = dimmed && !hovered && !focused && !voiceOver && !switchControl && contrast != .increased
        content
            .opacity(quiet ? 0.52 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.17), value: quiet)
            .onHover { hovered = $0 }
    }
}
