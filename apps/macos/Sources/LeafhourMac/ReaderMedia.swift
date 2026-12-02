import AppKit
import LeafhourCore
import PDFKit
import SwiftUI

struct NativePDF: NSViewRepresentable {
    let session: ReaderSession

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.document = PDFDocument(url: session.original)
        context.coordinator.observe(view)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let revision = session.navigationID
        guard context.coordinator.revision != revision else { return }
        context.coordinator.revision = revision
        guard let page = view.document?.page(at: session.chapterIndex) else { return }
        if let y = session.currentAnchor?.pageY {
            view.go(to: PDFDestination(page: page, at: CGPoint(x: page.bounds(for: .mediaBox).minX, y: y)))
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

        init(session: ReaderSession) { self.session = session }

        func observe(_ view: PDFView) {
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
        }

        func stop() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }
    }
}

struct ListeningBar: View {
    let session: ReaderSession
    @Bindable var listening: DesktopListening
    var palette: ReadingPalette
    var jump: (ReadingAnchor) -> Void

    var body: some View {
        HStack(spacing: 13) {
            if let error = listening.error {
                Label(error, systemImage: "exclamationmark.circle").lineLimit(2)
                Spacer()
                Button("Dismiss", systemImage: "xmark") { listening.error = nil }.labelStyle(.iconOnly)
            } else {
                Button { listening.skip(-1) } label: { Image(systemName: "backward.end.fill") }
                    .accessibilityLabel("Previous passage")
                Button { listening.toggle(session) } label: {
                    Image(systemName: listening.phase == .playing ? "pause.fill" : "play.fill")
                        .frame(width: 22, height: 24)
                }.accessibilityLabel(listening.phase == .playing ? String(localized: "Pause playback") : String(localized: "Resume playback"))
                Button { listening.skip(1) } label: { Image(systemName: "forward.end.fill") }
                    .accessibilityLabel("Next passage")
                VStack(alignment: .leading, spacing: 3) {
                    Text(listening.phase == .paused ? String(localized: "Paused · Mac voice") : String(localized: "Listening · Mac voice"))
                        .font(.system(size: 11, weight: .semibold))
                    Text(listening.preview).lineLimit(1).font(bookFont(12)).foregroundStyle(palette.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    Picker("Speed", selection: $listening.speed) {
                        ForEach([0.75, 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { value in
                            Text(value.formatted() + "×").tag(value)
                        }
                    }
                    Toggle("Follow Along", isOn: $listening.followAlong)
                    Button("Go to Spoken Passage") {
                        if let anchor = listening.anchor { jump(anchor) }
                    }
                } label: { Text(listening.speed.formatted() + "×").monospacedDigit() }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Playback settings")
                Button { listening.stop() } label: { Image(systemName: "stop.circle") }
                    .accessibilityLabel("Stop playback")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.accent)
        .padding(.horizontal, 18).frame(minHeight: 53)
        .background(palette.panel)
        .overlay(alignment: .top) { Rectangle().fill(palette.line).frame(height: 1) }
    }
}
