import LeafhourCore
import SwiftUI

struct DesktopPagedChapter<Row: View>: View {
    let session: ReaderSession
    let start: Int
    let layout: DesktopPagePlan.Layout
    let title: String
    let palette: ReadingPalette
    let turn: DesktopPageTurn?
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

    private var valid: Bool { plan.navigation == session.navigationID && plan.pages.indices.contains(index) }
    private var page: [DesktopPageSlice] { valid ? plan.pages[index] : [] }
    private var motion: DesktopReadingOptions.Motion { reduceMotion ? .instant : layout.options.motion }

    private var transition: AnyTransition {
        switch motion {
        case .instant: return .identity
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
                    ScrollView {
                        VStack(spacing: 14) {
                            Text(verbatim: title).font(.callout).foregroundStyle(palette.muted)
                                .lineLimit(1).accessibilityAddTraits(.isHeader)
                            if layout.flowing {
                                HStack(alignment: .top, spacing: DesktopTranslationViewport.columnGap) {
                                    column(0)
                                    column(1)
                                }
                            } else { column(0) }
                        }
                        .frame(width: layout.width)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                    .id(index)
                    .transition(transition)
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
            .clipped()
        }
        .task(id: layout) {
            guard layout.width > 0 && layout.height > 0 else { return }
            let same = plan.navigation == layout.navigation
            if same { try? await Task.sleep(for: .milliseconds(75)) }
            guard !Task.isCancelled, let updated = try? await DesktopPagePlan.make(
                layout: layout, chapter: session.chapter, start: start,
                markdown: session.book.rendersMarkdown, translations: session.translations
            ), !Task.isCancelled, layout.navigation == session.navigationID else { return }
            let last = pendingLastChapter == session.chapterIndex
            if !same && plan.navigation != nil { opening = false }
            // Sample the live player after measurement. An earlier snapshot can
            // race a manual page turn or a word boundary while TextKit yields.
            let current = playback()
            let saved = session.currentAnchor.flatMap { anchor in
                opening ? cursor.restore(anchor, text: session.translations[anchor.passageID]?.text(
                    layout.preferences.translationVariant)) : nil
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
        let next = index + direction
        if !plan.pages.indices.contains(next) {
            let destination = session.chapterIndex + direction
            guard session.book.chapters.indices.contains(destination) else { return }
            manual()
            pendingLastChapter = direction < 0 ? destination : nil
            navigateChapter(destination)
            return
        }
        manual()
        backwards = direction < 0
        withAnimation(motion == .instant ? nil : .easeOut(duration: 0.19)) { index = next }
        retained = page.first?.location
        report(save: true)
    }

    private func report(save: Bool) {
        window = plan.window(at: index)
        guard let first = page.first else { progress = .init(); return }
        progress = plan.measure.progress(first.anchor.passageID, index: index, pages: plan.pages.count)
        guard save else { return }
        opening = false
        cursor.save(first.location, text: session.translations[first.anchor.passageID]?.text(
            first.spoken?.variant ?? layout.preferences.translationVariant
        ))
        session.protectOpeningPosition()
        session.recordVisible(first.anchor, navigationID: layout.navigation)
        session.recordReadingInteraction()
    }
}
