import AppKit
import Observation
import SwiftUI

/// The player and the reader room share a session. This controller owns only its presentation.
@MainActor @Observable
final class DesktopListeningCompanion {
    private enum Automatic: String { case ask, enabled, disabled }

    private(set) var isVisible = false
    private(set) var isOffering = false
    private var automatic: Automatic {
        didSet { defaults.set(automatic.rawValue, forKey: Self.automaticKey) }
    }
    var automaticallyFloats: Bool {
        get { automatic == .enabled }
        set { setAutomaticallyFloats(newValue) }
    }
    private var openedAutomatically = false
    private(set) var isExpanded = false
    @ObservationIgnored private(set) var window: NSPanel?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private weak var listening: DesktopListening?
    @ObservationIgnored private var hasChosenExpansion = false
    private let width: CGFloat = 374
    private static let automaticKey = "leafhour.listeningCompanionAutomatic"
    private let positionKey = "leafhour.listeningCompanionTopLeft"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        automatic = defaults.string(forKey: Self.automaticKey).flatMap(Automatic.init(rawValue:)) ?? .ask
    }

    private func setAutomaticallyFloats(_ enabled: Bool) {
        automatic = enabled ? .enabled : .disabled
        if enabled && isOffering {
            isOffering = false
            fitToContent()
        } else if !enabled && openedAutomatically {
            hide()
        }
    }

    func leftReader(library: DesktopLibrary, openReader: @escaping () -> Void) {
        guard !isVisible, automatic != .disabled, library.listening.phase != .stopped else { return }
        show(library: library, openReader: openReader, automatically: true)
    }

    func returnedToReader() {
        if openedAutomatically && !isOffering { hide() }
    }

    func toggle(library: DesktopLibrary, openReader: @escaping () -> Void) {
        if isVisible && !isOffering { hide(); return }
        show(library: library, openReader: openReader, automatically: false)
    }

    private func show(library: DesktopLibrary, openReader: @escaping () -> Void, automatically: Bool) {
        let listening = library.listening
        guard listening.phase != .stopped else { return }
        self.listening = listening
        openedAutomatically = automatically
        isOffering = automatically && automatic == .ask
        if !hasChosenExpansion { isExpanded = listening.companionShowsComparison }

        let panel = window ?? makeWindow()
        let host = ListeningCompanionHost(rootView: ListeningCompanionView(
            listening: listening, presentation: self, openReader: { [weak self, weak library] in
                guard let library, let reader = library.listening.reader,
                      let position = library.listening.locationRequest() else { return }
                if self?.openedAutomatically == true { self?.hide() }
                openReader()
                Task {
                    guard library.listening.reader === reader else { return }
                    await library.returnToListening(at: position)
                }
            }))
        host.sizingOptions = []
        host.setAccessibilityIdentifier("listening-companion-content")
        panel.contentView = host
        let savedTopLeft = defaults.string(forKey: positionKey).map(NSPointFromString)
        positionWindow(topLeft: savedTopLeft, on: panel)
        isVisible = true
        panel.orderFrontRegardless()
    }

    func answerOffer(enable: Bool) {
        guard isOffering else { return }
        setAutomaticallyFloats(enable)
        isOffering = false
        if enable { fitToContent() }
    }

    func toggleExpansion() {
        isExpanded.toggle()
        hasChosenExpansion = true
        fitToContent()
    }

    func readingModeChanged(showsComparison: Bool) {
        if showsComparison && !hasChosenExpansion { isExpanded = true }
        fitToContent()
    }

    func hide() {
        guard let window else { return }
        savePosition(of: window)
        isVisible = false
        isOffering = false
        openedAutomatically = false
        window.orderOut(nil)
        window.contentView = nil
    }

    func fitToContent() {
        guard let window, isVisible else { return }
        positionWindow(topLeft: NSPoint(x: window.frame.minX, y: window.frame.maxY), on: window)
    }

    func savePosition(of window: NSWindow) {
        guard window === self.window, isVisible else { return }
        defaults.set(NSStringFromPoint(NSPoint(x: window.frame.minX, y: window.frame.maxY)), forKey: positionKey)
    }

    private func makeWindow() -> NSPanel {
        let panel = ListeningCompanionPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: 64),
                                            styleMask: [.borderless, .nonactivatingPanel],
                                            backing: .buffered, defer: false)
        panel.title = String(localized: "Listening Window")
        panel.identifier = NSUserInterfaceItemIdentifier("listening-companion")
        panel.isMovable = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        window = panel
        return panel
    }

    private func positionWindow(topLeft: NSPoint?, on panel: NSPanel) {
        let height: CGFloat
        if isOffering {
            height = 148
        } else if isExpanded {
            height = listening?.companionShowsComparison == true ? 314 : 244
        } else {
            height = 64
        }
        let fallbackScreen = panel.screen ?? NSScreen.main
        let frame = Self.visibleFrame(topLeft: topLeft, size: NSSize(width: width, height: height),
                                     screens: NSScreen.screens.map(\.visibleFrame), fallback: fallbackScreen?.visibleFrame)
        panel.setFrame(frame, display: false)
    }

    static func visibleFrame(topLeft: NSPoint?, size: NSSize, screens: [NSRect], fallback: NSRect?) -> NSRect {
        let desired = topLeft.flatMap { $0.x.isFinite && $0.y.isFinite ? $0 : nil }
        let screen = desired.flatMap { point in screens.first { $0.insetBy(dx: -1, dy: -1).contains(point) } }
            ?? fallback ?? screens.first ?? NSRect(origin: .zero, size: size)
        let width = min(size.width, screen.width)
        let height = min(size.height, screen.height)
        let preferred = desired.flatMap { screen.insetBy(dx: -1, dy: -1).contains($0) ? $0 : nil }
            ?? NSPoint(x: screen.maxX - width - 24, y: screen.maxY - 24)
        return NSRect(x: min(max(screen.minX, preferred.x), screen.maxX - width),
                      y: min(max(screen.minY, preferred.y - height), screen.maxY - height),
                      width: width, height: height)
    }
}

private final class ListeningCompanionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class ListeningCompanionHost: NSHostingView<ListeningCompanionView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct ListeningCompanionView: View {
    let listening: DesktopListening
    let presentation: DesktopListeningCompanion
    let openReader: () -> Void
    @Environment(\.colorScheme) private var appearance
    private var palette: ReadingPalette {
        ReadingPalette(theme: listening.reader?.state.preferences.theme ?? "", appearance: appearance)
    }
    private var expansionLabel: LocalizedStringKey { presentation.isExpanded ? "Hide Spoken Text" : "Show Spoken Text" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if presentation.isOffering {
                offer
            } else {
                controls
                if presentation.isExpanded {
                    Rectangle().fill(palette.line).frame(height: 1).padding(.horizontal, 15).accessibilityHidden(true)
                    excerpt
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.panel)
        .clipShape(.rect(cornerRadius: 15))
        .overlay {
            RoundedRectangle(cornerRadius: 15).strokeBorder(palette.line, lineWidth: 1).allowsHitTesting(false)
        }
        .foregroundStyle(palette.ink)
        .onChange(of: listening.companionShowsComparison) { _, showsComparison in
            presentation.readingModeChanged(showsComparison: showsComparison)
        }
        .onChange(of: listening.phase) { _, phase in
            if phase == .stopped { presentation.hide() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            presentation.fitToContent()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMoveNotification)) { event in
            if let window = event.object as? NSWindow { presentation.savePosition(of: window) }
        }
    }

    private var offer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Keep the listening player visible?", systemImage: "pip")
                .font(.headline)
                .foregroundStyle(palette.ink)
                .accessibilityAddTraits(.isHeader)
            Text("Float the player when you return to the library or switch apps. Change this anytime in Reading Appearance → Reading.")
                .font(.callout)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            HStack(spacing: 8) {
                Spacer()
                Button("Keep Off") { presentation.answerOffer(enable: false) }
                    .buttonStyle(.bordered)
                Button("Enable Floating Player") { presentation.answerOffer(enable: true) }
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.regular)
        }
        .padding(16)
        .tint(palette.accent)
        .accessibilityIdentifier("floating-player-offer")
    }

    private var controls: some View {
        HStack(spacing: 7) {
            Button(action: openReader) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: listening.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
                    status.font(.system(size: 10, weight: .medium)).foregroundStyle(palette.muted)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Return to Listening")
            .accessibilityHint("Return to Listening")
            .frame(minWidth: 90)

            control("Replay Excerpt", "arrow.counterclockwise", action: listening.replayCompanionExcerpt)
                .disabled(!listening.canReplayCompanionExcerpt)
            ListeningPlaybackButton(listening: listening, palette: palette, size: 32)
            control(expansionLabel, presentation.isExpanded ? "chevron.up" : "chevron.down", action: presentation.toggleExpansion)
            control("Hide Listening Window", "xmark", action: presentation.hide)
        }
        .padding(.horizontal, 14)
        .frame(height: 63)
    }

    private var status: Text {
        if let error = listening.error { return Text(verbatim: error) }
        if listening.phase == .paused { return Text("Paused") }
        if listening.preparingOnline || listening.waitingForMoreAudio { return Text("Preparing audio…") }
        return Text(verbatim: listening.chapterTitle)
    }

    private var excerpt: some View {
        let rows = listening.companionExcerpt
        return VStack(alignment: .leading, spacing: 8) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(rows) { row in
                            excerptRow(row)
                        }
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 8)
                    .id("excerpt-start")
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: rows.map(\.text)) {
                    scroll.scrollTo("excerpt-start", anchor: .top)
                }
            }
            Button("Return to Listening", systemImage: "arrow.up.right", action: openReader)
                .buttonStyle(.link)
                .foregroundStyle(palette.accent)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 15)
                .accessibilityIdentifier("ListeningCompanionReturn")
        }
        .padding(.bottom, 11)
    }

    private func excerptRow(_ row: DesktopListening.CompanionRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                if row.isNarrated {
                    Image(systemName: "speaker.wave.1.fill").accessibilityHidden(true)
                }
                Text(row.isTranslation ? "Translation" : "Original")
                if row.isNarrated {
                    Text("•").accessibilityHidden(true)
                    Text("Narrated text")
                }
            }
            .lineLimit(1)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(row.isNarrated ? palette.accent : palette.muted)
            Group {
                if let content = row.text {
                    Text(verbatim: content)
                        .font(bookFont(14)).foregroundStyle(palette.ink)
                        .textSelection(.enabled)
                } else {
                    Text("Translation unavailable")
                        .font(.system(size: 12)).foregroundStyle(palette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 10)
        .padding(.vertical, 4)
        .background(alignment: .leading) {
            if row.isNarrated {
                Capsule().fill(palette.accent).frame(width: 2).padding(.vertical, 2).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(row.isTranslation ? "ListeningCompanionTranslation" : "ListeningCompanionOriginal")
    }

    private func control(_ label: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 28, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.accent)
        .help(label)
        .accessibilityLabel(Text(label))
    }
}
