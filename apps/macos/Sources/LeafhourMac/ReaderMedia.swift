import AppKit
import LeafhourCore
import PDFKit
import SwiftUI

struct NativePDF: NSViewRepresentable {
    let session: ReaderSession
    var surround: Color = Color(nsColor: .windowBackgroundColor)
    var onUserScroll: ((CGFloat) -> Void)?
    var onSelection: ((DesktopReflectionTarget?) -> Void)?

    static func selectedExcerpt(in view: PDFView, book: LocalBook) -> DesktopReflectionTarget? {
        guard let selection = view.currentSelection, selection.pages.count == 1,
              let page = selection.pages.first, let document = view.document,
              selection.numberOfTextRanges(on: page) == 1 else { return nil }
        let index = document.index(for: page)
        guard book.chapters.indices.contains(index), let passage = book.chapters[index].passages.first,
              let text = page.string, text.utf16.elementsEqual(passage.text.utf16) else { return nil }
        let bounds = selection.range(at: 0, on: page)
        guard let range = Range(bounds, in: text),
              let excerpt = ReflectionMutation.excerpt(String(text[range])) else { return nil }
        return .capture(book, kind: "highlight", sourceID: "mac:original:\(bounds.location):\(bounds.length)",
                        passageID: passage.id, excerpt: excerpt, layer: "original")
    }

    func makeCoordinator() -> Coordinator { Coordinator(session: session, onUserScroll: onUserScroll) }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.document = PDFDocument(url: session.original)
        context.coordinator.observe(view, onSelection: onSelection)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        view.backgroundColor = NSColor(surround)
        let revision = session.navigationID
        guard context.coordinator.revision != revision else { return }
        context.coordinator.revision = revision
        guard let page = view.document?.page(at: session.chapterIndex) else { return }
        var pageY = session.currentAnchor?.pageY
        if pageY == nil, let anchor = session.currentAnchor, anchor.chapterID == session.chapter.id, anchor.characterOffset > 0,
           let passage = session.chapter.passages.first(where: { $0.id == anchor.passageID }) {
            pageY = PDFTextAnchor.locate(anchor, source: passage.text, on: page)?.pageY
        }
        if let y = pageY, y.isFinite {
            context.coordinator.restoreVisiblePosition(in: view, page: page, y: y)
        } else if view.currentPage != page {
            view.go(to: page)
        }
    }

    static func dismantleNSView(_ view: PDFView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor final class Coordinator {
        let session: ReaderSession
        var revision: UUID?
        private var observer: NSObjectProtocol?
        private var scrollObservers: [NSObjectProtocol] = []
        private var pendingRestore: UUID?
        private var pendingScrollSave: Task<Void, Never>?
        private let onUserScroll: ((CGFloat) -> Void)?

        init(session: ReaderSession, onUserScroll: ((CGFloat) -> Void)? = nil) {
            self.session = session
            self.onUserScroll = onUserScroll
        }

        func observe(_ view: PDFView, onSelection: ((DesktopReflectionTarget?) -> Void)? = nil) {
            observer = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self, weak view] _ in
                Task { @MainActor in
                    guard let self, let view, self.observer != nil, let document = view.document, let page = view.currentPage,
                          self.revision == self.session.navigationID else { return }
                    let index = document.index(for: page)
                    guard index != self.session.chapterIndex, self.session.book.chapters.indices.contains(index),
                          let passage = self.session.book.chapters[index].passages.first else { return }
                    self.session.go(to: index, anchor: ReadingAnchor(chapterID: self.session.book.chapters[index].id, passageID: passage.id))
                    self.session.recordReadingInteraction()
                }
            }
            scrollObservers = [NSScrollView.didLiveScrollNotification, NSScrollView.didEndLiveScrollNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self, weak view] event in
                    Task { @MainActor in
                        guard let self, !self.scrollObservers.isEmpty, let view, let scroll = event.object as? NSScrollView,
                              scroll === view.documentView?.enclosingScrollView, self.revision == self.session.navigationID else { return }
                        self.onUserScroll?(scroll.contentView.bounds.minY)
                        self.pendingRestore = nil
                        self.pendingScrollSave?.cancel()
                        if name == NSScrollView.didEndLiveScrollNotification {
                            self.saveVisiblePosition(in: view)
                        } else {
                            let navigation = self.session.navigationID
                            self.pendingScrollSave = Task { [weak self, weak view] in
                                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                                guard let self, let view, self.session.navigationID == navigation else { return }
                                self.saveVisiblePosition(in: view)
                            }
                        }
                    }
                }
            }
            if let onSelection {
                let subscription = NotificationCenter.default.addObserver(forName: .PDFViewSelectionChanged,
                    object: view, queue: .main) { [weak self, weak view] _ in
                        Task { @MainActor in
                            guard let self, let view, self.observer != nil else { return }
                            onSelection(NativePDF.selectedExcerpt(in: view, book: self.session.book))
                        }
                    }
                scrollObservers.append(subscription)
            }
        }

        func restoreVisiblePosition(in view: PDFView, page: PDFPage, y: CGFloat) {
            let bounds = page.bounds(for: view.displayBox)
            let target = CGPoint(x: bounds.midX, y: min(bounds.maxY, max(bounds.minY, y)))
            view.go(to: PDFDestination(page: page, at: CGPoint(x: bounds.minX, y: target.y)))
            guard page.rotation.isMultiple(of: 180) else { return }
            let restore = UUID(), navigation = session.navigationID
            pendingRestore = restore
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, self.pendingRestore == restore, self.session.navigationID == navigation else { return }
                self.pendingRestore = nil
                view.layoutDocumentView()
                view.layoutSubtreeIfNeeded()
                guard let scroll = view.documentView?.enclosingScrollView, view.bounds.height > 2 else { return }
                let clip = scroll.contentView
                let line = clip.convert(view.convert(target, from: page), from: view)
                let top = clip.convert(Self.topPoint(in: view), from: view)
                var desired = clip.bounds
                desired.origin.y += line.y - top.y
                clip.scroll(to: clip.constrainBoundsRect(desired).origin)
                scroll.reflectScrolledClipView(clip)
            }
        }

        private func saveVisiblePosition(in view: PDFView) {
            guard view.bounds.height > 2, let document = view.document else { return }
            let top = Self.topPoint(in: view)
            guard let page = view.page(for: top, nearest: true), page.rotation.isMultiple(of: 180) else { return }
            let index = document.index(for: page)
            guard session.book.chapters.indices.contains(index) else { return }
            let chapter = session.book.chapters[index]
            guard let passage = chapter.passages.first else { return }
            let visibleY = view.convert(top, to: page).y
            guard visibleY.isFinite else { return }
            let pageBounds = page.bounds(for: view.displayBox)
            let y = min(pageBounds.maxY, max(pageBounds.minY, visibleY))
            let anchor = ReadingAnchor(chapterID: chapter.id, passageID: passage.id, pageY: Double(y))
            if let previous = session.currentAnchor, previous.chapterID == chapter.id,
               let previousY = previous.pageY, abs(previousY - y) < 1 { return }
            if index == session.chapterIndex {
                session.moved(anchor)
            } else {
                session.go(to: index, anchor: anchor)
                // The viewport already moved. Consume this navigation without
                // asking PDFKit to jump to the same line a second time.
                revision = session.navigationID
            }
            session.recordReadingInteraction()
        }

        private static func topPoint(in view: PDFView) -> CGPoint {
            let bounds = view.bounds
            return CGPoint(x: bounds.midX, y: view.isFlipped ? bounds.minY + 1 : bounds.maxY - 1)
        }

        func stop() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            for scrollObserver in scrollObservers { NotificationCenter.default.removeObserver(scrollObserver) }
            observer = nil
            scrollObservers = []
            pendingRestore = nil
            pendingScrollSave?.cancel()
        }
    }
}

struct ListeningBar: View {
    @Bindable var listening: DesktopListening
    var palette: ReadingPalette
    var detached = false
    var compact = false
    @State private var showFullControls = false
    var locate: () -> Void
    var ask: (() -> Void)?
    var showTranslation: Binding<Bool>?
    var requestSignIn: (() -> Void)?
    var companion: DesktopListeningCompanion?
    var toggleCompanion: (() -> Void)?

    private var locateTitle: LocalizedStringKey {
        if detached { return "Return to Listening" }
        if !listening.followAlong { return "Resume Following" }
        return listening.sentence == nil ? "Locate Playback" : "Locate Spoken Sentence"
    }

    var body: some View {
        Group {
            if let error = listening.error {
                errorContent(error)
            } else {
                HStack(spacing: 12) {
                    transport
                    if compact && !showFullControls {
                        Button(action: locate) { icon("location.circle") }
                            .accessibilityLabel(Text(locateTitle)).help(locateTitle)
                    } else {
                        nowPlaying
                        tools
                    }
                    if compact {
                        Button { showFullControls.toggle() } label: {
                            icon(showFullControls ? "chevron.down" : "ellipsis")
                        }
                        .accessibilityLabel(showFullControls ? Text("Compact player") : Text("Show player controls"))
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.accent)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: compact && !showFullControls && listening.error == nil ? 200 : 820, minHeight: 58)
        .background(palette.panel, in: .rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(palette.line, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.10), radius: 10, y: 3)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("reader-listening-bar")
    }

    private var nowPlaying: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(verbatim: detached ? listening.title : listening.chapterTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.ink)
                    .layoutPriority(1)
                Text(verbatim: "·").accessibilityHidden(true)
                Text(verbatim: playbackCaption)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(palette.muted)
            .lineLimit(1)
            Text(verbatim: listening.preview.isEmpty ? playbackCaption : listening.preview)
                .font(bookFont(14))
                .foregroundStyle(palette.ink)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(detached ? listening.title : listening.chapterTitle)
        .accessibilityValue(playbackCaption + ", " + listening.preview)
    }

    private var transport: some View {
        HStack(spacing: 3) {
            Button { listening.skip(-1) } label: {
                icon("backward.end.fill")
            }
            .accessibilityLabel("Previous passage")
            .help("Previous passage")
            ListeningPlaybackButton(listening: listening, palette: palette, size: 36)
            Button { listening.skip(1) } label: {
                icon("forward.end.fill")
            }
            .accessibilityLabel("Next passage")
            .help("Next passage")
        }
        .padding(3)
        .background(palette.accent.opacity(0.08), in: Capsule())
        .fixedSize()
    }

    private var tools: some View {
        HStack(spacing: 2) {
            if let ask, listening.sentence != nil {
                Button(action: ask) { icon("bubble.left") }
                    .accessibilityLabel("Ask This Sentence")
                    .help("Ask This Sentence")
            }
            if let showTranslation {
                Toggle(isOn: showTranslation) {
                    icon("character.bubble")
                        .background(showTranslation.wrappedValue ? palette.accent.opacity(0.10) : .clear, in: .rect(cornerRadius: 7))
                }
                .toggleStyle(.button)
                .accessibilityLabel("Listening Translation")
                .help("Show the original and translation of the spoken paragraph")
            }
            Button(action: locate) { icon("location.circle") }
                .accessibilityLabel(Text(locateTitle))
                .help(locateTitle)
            if let toggleCompanion {
                let showing = companion?.isVisible == true
                let label: LocalizedStringKey = showing ? "Hide Listening Window" : "Show Listening Window"
                Button(action: toggleCompanion) {
                    icon(showing ? "pip.fill" : "pip")
                }
                .accessibilityLabel(Text(label))
                .help(label)
            }
            ListeningVoiceControl(listening: listening, palette: palette, requestSignIn: requestSignIn)
            options
        }
        .fixedSize()
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .frame(width: 25, height: 30)
            .contentShape(Rectangle())
    }

    private func errorContent(_ error: String) -> some View {
        HStack(spacing: 10) {
            Label(error, systemImage: "exclamationmark.circle")
                .font(.callout).lineLimit(2)
                .foregroundStyle(palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            if listening.onlineVoice != nil || listening.localVoice != nil {
                Button("Resume playback", systemImage: "arrow.clockwise", action: listening.resume)
                    .labelStyle(.iconOnly)
                    .help("Resume playback")
                Button("Use Mac Voice") {
                    listening.selectVoice(.mac(nil))
                    listening.resume()
                }
                .font(.caption.weight(.medium))
            }
            ListeningVoiceControl(listening: listening, palette: palette, requestSignIn: requestSignIn)
            Button("Dismiss", systemImage: "xmark") { listening.error = nil }
                .labelStyle(.iconOnly)
                .help("Dismiss")
        }
    }

    private var options: some View {
        Menu {
            Picker("Speed", selection: $listening.speed) {
                ForEach([0.75, 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { value in
                    Text(value.formatted() + "×").tag(value)
                }
            }
            Toggle("Follow Along", isOn: $listening.followAlong)
            Button("Stop playback", systemImage: "stop.circle") { listening.stop() }
        } label: {
            Text(listening.speed.formatted() + "×")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Playback settings")
        .help("Playback settings")
    }

    private var playbackCaption: String {
        let onlineNotice = listening.needsSpeechPermission ? String(localized: "Online voice needs permission") : nil
        let voiceName = listening.usingPreviousDownload ? nil : listening.localVoice?.name ?? listening.onlineVoice?.displayLabel ?? listening.macVoiceName
        let change = listening.checkingOnlineVoice ? String(localized: "Checking online voice…") : listening.voiceSwitchNotice
        return [playbackStatus, voiceName, change ?? onlineNotice, listening.textLayerLabel].compactMap { $0 }.joined(separator: " · ")
    }

    private var playbackStatus: String {
        if listening.localVoice != nil {
            if listening.preparingOnline { return String(localized: "Preparing local audio…") }
            return listening.phase == .paused ? String(localized: "Paused") : String(localized: "Reading Aloud")
        }
        if listening.preparingOnline {
            if listening.waitingForMoreAudio { return String(localized: "Preparing next audio…") }
            return listening.onlineVoice != nil
                ? String(localized: "Preparing online audio…")
                : String(localized: "Checking online narration…")
        }
        if listening.usingPreviousDownload {
            return listening.phase == .paused
                ? String(localized: "Paused · Downloaded audio")
                : String(localized: "Listening · Downloaded audio")
        }
        if listening.onlineVoice != nil {
            return listening.phase == .paused
                ? String(localized: "Paused")
                : String(localized: "Reading Aloud")
        }
        return listening.phase == .paused ? String(localized: "Paused · Mac voice") : String(localized: "Listening · Mac voice")
    }
}

struct ListeningPlaybackButton: View {
    let listening: DesktopListening
    let palette: ReadingPalette
    let size: CGFloat
    private var playing: Bool { listening.phase == .playing }
    private var label: LocalizedStringKey { playing ? "Pause playback" : "Resume playback" }

    var body: some View {
        Button(action: listening.togglePlayback) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 13, weight: .semibold))
                .offset(x: playing ? 0 : 0.7)
                .frame(width: size, height: size)
                .foregroundStyle(palette.paper)
                .background(palette.accent, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("listening-play-pause")
        .accessibilityLabel(Text(label))
        .accessibilityHint("Space")
        .help(playing ? "Pause playback (Space)" : "Resume playback (Space)")
    }
}

struct ChapterAudioStatus: View {
    let preparation: DesktopListening.ChapterPreparation
    let palette: ReadingPalette
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            switch preparation.state {
            case .preparing:
                ProgressView().controlSize(.small)
                Text("Preparing chapter audio…")
                Text("\(preparation.completed)/\(preparation.total)")
                    .monospacedDigit().foregroundStyle(palette.muted)
            case .ready:
                Label("Chapter audio available offline", systemImage: "checkmark.circle")
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.circle")
            }
            Spacer(minLength: 4)
            if case .preparing = preparation.state {
                Button("Cancel", action: dismiss)
            } else {
                Button("Dismiss", systemImage: "xmark", action: dismiss).labelStyle(.iconOnly)
            }
        }
        .font(.caption)
        .buttonStyle(.plain)
        .foregroundStyle(palette.accent)
        .padding(.horizontal, 17)
        .frame(minHeight: 35)
        .background(palette.panel)
        .overlay(alignment: .top) { Rectangle().fill(palette.line).frame(height: 1) }
    }
}
