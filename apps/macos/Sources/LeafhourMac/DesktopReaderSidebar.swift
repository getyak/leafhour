import LeafhourCore
import SwiftUI

struct DesktopContents: View {
    let session: ReaderSession
    let palette: ReadingPalette
    let scene: DesktopAtmosphereScene?
    var chapterTitle: (BookChapter) -> String
    var navigate: (Int) -> Void
    @Binding var visibleChapters: Set<String>
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredChapter: String?

    private var accent: Color { scene?.contentsTint ?? palette.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Contents")
                    .font(bookFont(25, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("mac-reader-contents")
                Text("Chapter \(session.chapterIndex + 1) of \(session.book.chapters.count)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(palette.muted)
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 15)
            Rectangle().fill(palette.line).frame(height: 1)
                .padding(.horizontal, 20)
                .accessibilityHidden(true)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(session.book.chapters.enumerated()), id: \.element.id) { index, chapter in
                            row(chapter, index: index)
                                .id(chapter.id)
                                .onAppear { visibleChapters.insert(chapter.id) }
                                .onDisappear { visibleChapters.remove(chapter.id) }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                }
                .onAppear { proxy.scrollTo(session.chapter.id, anchor: .center) }
                .onChange(of: session.chapter.id) { _, id in
                    if !visibleChapters.contains(id) { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
        .background {
            ZStack {
                palette.panel
                if scene != nil {
                    LinearGradient(colors: [accent.opacity(0.12), accent.opacity(0.03)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .ignoresSafeArea(.container, edges: .top)
        }
    }

    private func row(_ chapter: BookChapter, index: Int) -> some View {
        let current = index == session.chapterIndex
        return Button {
            navigate(index)
        } label: {
            Text(chapterTitle(chapter))
                .font(bookFont(15, weight: current ? .semibold : .regular))
                .foregroundStyle(palette.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 13)
                .padding(.trailing, 10)
                .padding(.vertical, 8)
                .frame(minHeight: 35)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 9)
                    shape.fill(current ? accent.opacity(contrast == .increased ? 0.30 : 0.13)
                               : palette.ink.opacity(hoveredChapter == chapter.id ? 0.065 : 0))
                    if current {
                        shape.strokeBorder(accent.opacity(contrast == .increased ? 0.64 : 0.22))
                    }
                }
                .overlay(alignment: .leading) {
                    if current {
                        Capsule().fill(palette.accent)
                            .frame(width: 2, height: 15)
                            .padding(.leading, 5)
                            .accessibilityHidden(true)
                    }
                }
                .animation(reduceMotion ? nil : .desktopSidebarFeedback, value: hoveredChapter == chapter.id)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredChapter = chapter.id }
            else if hoveredChapter == chapter.id { hoveredChapter = nil }
        }
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

private extension DesktopAtmosphereScene {
    // Representative midtones from the four bundled backdrop photos.
    var contentsTint: Color {
        switch self {
        case .forest: Color(hex: 0x58654c)
        case .rain: Color(hex: 0x8e927f)
        case .hearth: Color(hex: 0xcb3a08)
        case .sea: Color(hex: 0x537175)
        }
    }
}

enum DesktopReaderSidebarTab: Hashable { case conversation, notes }

extension Animation {
    static var desktopSidebarReveal: Animation { .timingCurve(0.20, 0.70, 0.30, 1, duration: 0.24) }
    static var desktopSidebarFeedback: Animation { .easeOut(duration: 0.13) }
}

extension View {
    func desktopSidebarReveal(from edge: HorizontalEdge) -> some View {
        modifier(DesktopSidebarReveal(edge: edge))
    }
}

private struct DesktopSidebarReveal: ViewModifier {
    let edge: HorizontalEdge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var revealed = false

    func body(content: Content) -> some View {
        let visible = revealed || reduceMotion || voiceOver
        content
            .opacity(visible ? 1 : 0)
            .offset(x: visible ? 0 : (edge == .leading ? -9 : 9))
            .clipped()
            // Keep the split divider and the book's scroll geometry native during the reveal.
            .animation(reduceMotion || voiceOver ? nil : .desktopSidebarReveal, value: revealed)
            .task {
                await Task.yield()
                if !Task.isCancelled { revealed = true }
            }
    }
}

struct DesktopReaderSidebarHeader: View {
    @Binding var tab: DesktopReaderSidebarTab
    let palette: ReadingPalette
    var jumpToLatest: (() -> Void)?
    var close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                tabButton(.conversation, title: "AI", icon: "bubble.left")
                tabButton(.notes, title: "Reading Notes", icon: "note.text")
            }
            .padding(3)
            .background(palette.ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Reading Sidebar")
            .accessibilityIdentifier("mac-reader-sidebar-tabs")
            Spacer(minLength: 0)
            if let jumpToLatest {
                headerButton("Jump to Latest Reply", icon: "arrow.down", action: jumpToLatest)
            }
            headerButton("Close Sidebar", icon: "xmark", action: close)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1) }
    }

    private func tabButton(_ value: DesktopReaderSidebarTab, title: LocalizedStringKey, icon: String) -> some View {
        let selected = tab == value
        return Button {
            tab = value
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(minHeight: 26)
                .foregroundStyle(selected ? palette.accent : palette.muted)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 7).fill(palette.panel)
                            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(palette.line) }
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(reduceMotion ? nil : .desktopSidebarFeedback, value: selected)
    }

    private func headerButton(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(palette.muted)
        .accessibilityLabel(Text(title))
        .help(title)
    }
}
