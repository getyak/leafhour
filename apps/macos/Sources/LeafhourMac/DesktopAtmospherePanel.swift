import SwiftUI

struct DesktopAtmospherePanel: View {
    @Bindable var atmosphere: DesktopAtmosphere
    let palette: ReadingPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Reading Atmosphere")
                .font(bookFont(22, weight: .medium))
                .accessibilityAddTraits(.isHeader)

            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    tile(.forest)
                    tile(.rain)
                }
                GridRow {
                    tile(.hearth)
                    tile(.sea)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Scenes")

            Toggle("Show Backdrop", isOn: $atmosphere.showsBackdrop)
                .toggleStyle(.switch)
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("mac-atmosphere-backdrop")

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                volume("Nature Sounds", value: $atmosphere.natureVolume, identifier: "mac-atmosphere-nature-volume")
                volume("Music", value: $atmosphere.musicVolume, identifier: "mac-atmosphere-music-volume")
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Button(action: atmosphere.togglePlayback) {
                        Label(atmosphere.wantsPlayback ? "Pause Background Sound" : "Play Background Sound",
                              systemImage: atmosphere.wantsPlayback ? "pause.fill" : "play.fill")
                    }
                    .disabled(atmosphere.narrationActive)
                    .accessibilityIdentifier("mac-atmosphere-playback")
                    if atmosphere.phase == .loading {
                        ProgressView().controlSize(.small).accessibilityLabel("Preparing Background Sound…")
                    }
                }
                .frame(height: 22)
                ZStack(alignment: .topLeading) {
                    if atmosphere.narrationActive {
                        Text("Background sound is off during narration.")
                    } else if atmosphere.phase == .unavailable {
                        Label("Background sound is unavailable. Try playing again.", systemImage: "exclamationmark.circle")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Avoid resizing the native popover while it is opening or closing.
                .frame(height: 29, alignment: .topLeading)
            }
        }
        .padding(18)
        .frame(width: 350, height: 445, alignment: .topLeading)
        .tint(palette.accent)
    }

    private func volume(_ title: LocalizedStringKey, value: Binding<Double>, identifier: String) -> some View {
        HStack(spacing: 9) {
            Text(title)
                .font(.callout)
                .lineLimit(1)
                .frame(width: 95, alignment: .leading)
                .accessibilityHidden(true)
            Slider(value: value, in: 0...1) { Text(title) }
                .labelsHidden()
                .controlSize(.small)
                .accessibilityIdentifier(identifier)
            Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    private func tile(_ scene: DesktopAtmosphereScene) -> some View {
        let selected = atmosphere.scene == scene
        return Button { atmosphere.select(scene) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Color.primary.opacity(0.06)
                    .frame(height: 64)
                    .overlay {
                        if let image = atmosphere.image(for: scene) {
                            GeometryReader { frame in
                                Image(nsImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: frame.size.width, height: frame.size.height)
                                    .clipped()
                            }
                        }
                    }
                    .accessibilityHidden(true)
                HStack(spacing: 4) {
                    Text(scene.title).font(.system(size: 12, weight: selected ? .semibold : .regular))
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(palette.accent)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 9)
                .frame(height: 28)
            }
            .background(.quaternary.opacity(0.36))
            .clipShape(.rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(selected ? palette.accent : Color.primary.opacity(0.12), lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("mac-atmosphere-" + scene.rawValue)
    }
}

struct DesktopAtmosphereBackdrop: View {
    let image: NSImage
    let protectedWidth: CGFloat
    @Environment(\.colorScheme) private var appearance

    var body: some View {
        GeometryReader { frame in
            let margin = (frame.size.width - protectedWidth) / 2
            if margin > 0 {
                let edge = margin / frame.size.width
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: frame.size.width, height: frame.size.height)
                    .clipped()
                    .saturation(0.72)
                    .opacity((appearance == .dark ? 0.45 : 0.68) * min(1, margin / 72))
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .black, location: 0),
                            .init(color: .clear, location: edge),
                            .init(color: .clear, location: 1 - edge),
                            .init(color: .black, location: 1)
                        ], startPoint: .leading, endPoint: .trailing)
                    }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
