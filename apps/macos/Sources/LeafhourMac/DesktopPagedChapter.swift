import LeafhourCore
import SwiftUI

/// Coalesce a burst of manual turns before posting to the system speech queue.
@MainActor final class DesktopPageAnnouncement {
    private var pending: Task<Void, Never>?

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    func schedule(_ announce: @escaping @MainActor () -> Void) {
        cancel()
        pending = Task {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            announce()
        }
    }
}

struct DesktopPagedChapter<Row: View>: View {
    let session: ReaderSession
    let start: Int
    let layout: DesktopPagePlan.Layout
    let title: String
    let bookTitle: String
    let palette: ReadingPalette
    let turn: DesktopPageTurn?
    let edgePull: CGFloat
    let playback: () -> DesktopPageLocation?
    let cursor: DesktopPageCursor
    @Binding var window: DesktopPagePlan.Window?
    @Binding var progress: DesktopReadingProgress
    var manual: () -> Void
    var navigateChapter: (Int) -> Void
    var row: (Passage, DesktopPageSlice) -> Row
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var plan = DesktopPagePlan()
    @State private var index = 0
    @State private var backwards = false
    @State private var pendingLastChapter: Int?
    @State private var retained: DesktopPageLocation?
    @State private var opening = true
    @State private var paperTurn = DesktopPaperTurn()
    @State private var announcement = DesktopPageAnnouncement()

    private var valid: Bool { plan.navigation == session.navigationID && plan.pages.indices.contains(index) }
    private var page: [DesktopPageSlice] { valid ? plan.pages[index] : [] }
    private var motion: DesktopReadingOptions.Motion { layout.options.resolvedMotion(reduced: reduceMotion) }

    private var transition: AnyTransition {
        switch motion {
        case .instant, .paper: return .identity
        case .fade: return .opacity
        case .slide:
            return .asymmetric(insertion: .move(edge: backwards ? .leading : .trailing),
                               removal: .move(edge: backwards ? .trailing : .leading))
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let edge = max(0, (geometry.size.width - layout.width) / 2 - 8)
            ZStack(alignment: .top) {
                if valid {
                    let sheet = min(geometry.size.width - 16, layout.width + (layout.flowing ? 108 : 92))
                    ZStack {
                        ScrollView {
                            VStack(spacing: 16) {
                                runningHead.frame(height: 20)
                                if layout.flowing {
                                    HStack(alignment: .top, spacing: DesktopReadingOptions.gutter) {
                                        column(0)
                                        column(1)
                                    }
                                } else { column(0) }
                            }
                            .frame(width: layout.width)
                            .padding(.top, layout.topMargin)
                            .padding(.bottom, 10)
                            .frame(maxWidth: .infinity, alignment: .top)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .id(index)
                        .transition(transition)
                    }
                    .frame(width: max(1, sheet))
                    .frame(maxHeight: .infinity)
                    .background { paper }
                    .overlay(alignment: .leading) {
                        if index > 0 || session.chapterIndex > 0 { liftEdge(max(0, -edgePull)) }
                    }
                    .overlay(alignment: .trailing) {
                        if index + 1 < plan.pages.count || session.chapterIndex + 1 < session.book.chapters.count {
                            liftEdge(max(0, edgePull))
                        }
                    }
                    .overlay { DesktopPaperOverlay(turn: paperTurn).allowsHitTesting(false).accessibilityHidden(true) }
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(palette.ink.opacity(0.08)) }
                    .background { pageEdges }
                    .padding(.top, 5).padding(.bottom, 11)
                } else if plan.navigation != session.navigationID {
                    ProgressView().controlSize(.small).padding(.top, 50)
                } else {
                    Text(verbatim: title).font(.title).padding()
                }
                HStack(spacing: 0) {
                    DesktopPageEdge(previous: true) { move(-1) }.frame(width: edge)
                        .disabled(index <= 0 && session.chapterIndex == 0)
                    Spacer(minLength: 0)
                    DesktopPageEdge(previous: false) { move(1) }.frame(width: edge)
                        .disabled(index + 1 >= plan.pages.count && session.chapterIndex + 1 >= session.book.chapters.count)
                }
                .foregroundStyle(palette.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(palette.ink.opacity(0.045))
            .clipped()
            .onChange(of: geometry.size) { _, _ in paperTurn.cancel() }
            .onChange(of: motion) { _, _ in paperTurn.cancel() }
            .onChange(of: layout) { _, _ in announcement.cancel() }
            .onDisappear { paperTurn.cancel(); announcement.cancel() }
        }
        .task(id: layout) {
            guard layout.width > 0 && layout.height > 0 else { return }
            let same = plan.navigation == layout.navigation
            if same { try? await Task.sleep(for: .milliseconds(75)) }
            guard !Task.isCancelled, let updated = try? await DesktopPagePlan.make(
                layout: layout, chapter: session.chapter, start: start,
                markdown: session.book.rendersMarkdown, translations: session.translations,
                imageSize: { session.readableResourceURL($0).flatMap(DesktopPagePlan.imageSize) }
            ), !Task.isCancelled, layout.navigation == session.navigationID else { return }
            let last = pendingLastChapter == session.chapterIndex
            if !same && plan.navigation != nil { opening = false }
            // Sample the live player after measurement. An earlier snapshot can
            // race a manual page turn or a word boundary while TextKit yields.
            let current = playback()
            let saved: DesktopPageLocation? = session.currentAnchor.flatMap { anchor -> DesktopPageLocation? in
                guard opening else { return nil }
                if let layer = anchor.layer, layer != "original", anchor.layerOffset != nil,
                   let passage = session.chapter.passages.first(where: { $0.id == anchor.passageID }),
                   let translation = session.translations[passage.id],
                   let offset = DesktopReadingLocator.resolvedTranslationOffset(
                        anchor: anchor, passage: passage, translation: translation,
                        variant: layout.preferences.translationVariant, targetLanguage: session.translationSettings.targetLanguage,
                        onIssue: { session.message = $0 }) {
                    return DesktopPageLocation(anchor: anchor, translationOffset: offset)
                }
                return cursor.restore(anchor, text: session.translations[anchor.passageID]?.text(
                    layout.preferences.translationVariant))
            }
            let target = current ?? (same ? retained : nil) ?? saved ?? session.currentAnchor.map {
                DesktopPageLocation(anchor: $0, exactSource: false)
            }
            plan = updated
            index = last ? max(0, updated.pages.count - 1) : updated.index(for: target)
            pendingLastChapter = nil
            if last { retained = page.first?.location }
            else if let current { retained = current }
            else if !same { retained = nil }
            report(save: last)
        }
        .onChange(of: turn) { _, value in if let value { move(value.direction) } }
        .onChange(of: playback()) { _, current in
            guard valid, let current, current.anchor.chapterID == session.chapter.id else { return }
            retained = current
            let next = plan.index(for: current)
            if next != index { index = next; report(save: false) }
        }
        .onChange(of: session.chapterLoadError) { _, error in if error != nil { pendingLastChapter = nil } }
    }

    @ViewBuilder private func liftEdge(_ amount: CGFloat) -> some View {
        if motion == .paper {
            LinearGradient(colors: [.black.opacity(0.18), palette.paper, .white.opacity(0.18), .black.opacity(0.16)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: amount * 26)
                .shadow(color: .black.opacity(0.24), radius: 5)
                .animation(amount == 0 ? .easeOut(duration: 0.13) : nil, value: amount)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private var runningHead: some View {
        let left = index * (layout.flowing ? 2 : 1) + 1
        let right = layout.flowing && page.contains { $0.column == 1 }
        return HStack(spacing: 10) {
            Text(verbatim: String(left)).monospacedDigit().foregroundStyle(palette.accent)
            if layout.flowing {
                Text(verbatim: bookTitle).frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: DesktopReadingOptions.gutter - 20)
            }
            Text(verbatim: title)
                .frame(maxWidth: .infinity, alignment: layout.flowing ? .trailing : .center)
                .accessibilityAddTraits(.isHeader)
            if right { Text(verbatim: String(left + 1)).monospacedDigit().foregroundStyle(palette.accent) }
            else if !layout.flowing { Text(verbatim: String(left)).hidden() }
        }
        .font(bookFont(12, weight: .medium)).tracking(0.55).lineLimit(1)
        .foregroundStyle(palette.muted)
    }

    private var paper: some View {
        ZStack {
            palette.paper
            if layout.flowing {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .black.opacity(0.035), location: 0.35),
                    .init(color: .black.opacity(0.115), location: 0.494),
                    .init(color: .black.opacity(0.21), location: 0.5),
                    .init(color: .white.opacity(0.105), location: 0.52),
                    .init(color: .black.opacity(0.036), location: 0.60), .init(color: .clear, location: 1)
                ], startPoint: .leading, endPoint: .trailing).frame(width: DesktopReadingOptions.gutter)
            } else {
                LinearGradient(colors: [.black.opacity(0.095), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 10).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var pageEdges: some View {
        ZStack {
            ForEach([4, 2], id: \.self) { offset in
                RoundedRectangle(cornerRadius: 3).fill(palette.paper)
                    .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(palette.ink.opacity(0.14), lineWidth: 0.6) }
                    .padding(.horizontal, CGFloat(offset) / 2).offset(y: CGFloat(offset))
            }
        }
        .shadow(color: .black.opacity(0.13), radius: 7, y: 3)
    }

    private func column(_ number: Int) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(page.filter { $0.column == number }, id: \.passage) { part in
                if session.chapter.passages.indices.contains(part.passage) {
                    row(session.chapter.passages[part.passage], part)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func move(_ direction: Int) {
        guard plan.navigation == session.navigationID, !session.loadingChapter else { return }
        announcement.cancel()
        let next = index + direction
        if !plan.pages.indices.contains(next) {
            let destination = session.chapterIndex + direction
            guard session.book.chapters.indices.contains(destination) else { return }
            paperTurn.cancel()
            manual()
            pendingLastChapter = direction < 0 ? destination : nil
            navigateChapter(destination)
            return
        }
        manual()
        backwards = direction < 0
        if motion == .paper {
            paperTurn.prepare(direction: direction, spread: layout.flowing)
            index = next
            paperTurn.reveal()
        } else {
            withAnimation(motion == .instant ? nil : .easeOut(duration: 0.19)) { index = next }
        }
        retained = page.first?.location
        report(save: true)
    }

    private func report(save: Bool) {
        window = plan.window(at: index)
        guard let first = page.first else { progress = .init(); return }
        progress = plan.measure.progress(first.anchor.passageID, index: index, pages: plan.pages.count)
        guard save else { return }
        if NSWorkspace.shared.isVoiceOverEnabled, let host = paperTurn.overlay?.window {
            let count = plan.pages.count
            let label = layout.flowing ? String(localized: "Spread \(index + 1) of \(count)")
                                       : String(localized: "Page \(index + 1) of \(count)")
            let message = title + ", " + label
            announcement.schedule { [weak host] in
                guard let host, host.isKeyWindow else { return }
                NSAccessibility.post(element: host, notification: .announcementRequested, userInfo: [
                    .announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue
                ])
            }
        }
        opening = false
        cursor.save(first.location, text: session.translations[first.anchor.passageID]?.text(
            first.spoken?.variant ?? layout.preferences.translationVariant
        ))
        var visibleAnchor = first.anchor
        if let passage = session.chapter.passages.first(where: { $0.id == first.anchor.passageID }) {
            if first.original == nil, let offset = first.translation?.location,
               let anchor = DesktopReadingLocator.anchor(passage: passage, session: session,
                                                         layer: layout.preferences.translationVariant.rawValue,
                                                         targetLanguage: session.translationSettings.targetLanguage,
                                                         utf16Offset: offset) {
                visibleAnchor = anchor
            } else if first.original != nil,
                      let text = ReadingLocator.layerText(for: passage, layer: "original", targetLanguage: nil, translation: nil),
                      let utf16 = ReadingLocator.utf16Offset(forScalarOffset: first.anchor.characterOffset, in: text) {
                visibleAnchor = ReadingLocator.locatorAnchor(anchor: first.anchor, layer: "original", targetLanguage: nil,
                                                              text: text, utf16Offset: utf16)
            }
        }
        session.protectOpeningPosition()
        session.recordVisible(visibleAnchor, navigationID: layout.navigation)
        session.recordReadingInteraction()
    }
}
