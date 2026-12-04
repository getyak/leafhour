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
    @State private var hoveredChapter: String?

    private var accent: Color { scene?.contentsTint ?? palette.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Contents")
                .font(bookFont(24, weight: .medium))
                .foregroundStyle(palette.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("mac-reader-contents")
                .padding(.horizontal, 21)
                .padding(.top, 19)
                .padding(.bottom, 14)
            Rectangle().fill(palette.line).frame(height: 1)
                .padding(.horizontal, 19)
                .accessibilityHidden(true)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(session.book.chapters.enumerated()), id: \.element.id) { index, chapter in
                            row(chapter, index: index)
                                .id(chapter.id)
                                .onAppear { visibleChapters.insert(chapter.id) }
                                .onDisappear { visibleChapters.remove(chapter.id) }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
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
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Circle()
                    .fill(current ? palette.accent : .clear)
                    .frame(width: 5, height: 5)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    .accessibilityHidden(true)
                Text(chapterTitle(chapter))
                    .font(bookFont(15, weight: current ? .semibold : .regular))
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(minHeight: 32)
            .background {
                RoundedRectangle(cornerRadius: 8)
                    .fill(current ? accent.opacity(contrast == .increased ? 0.34 : 0.18)
                          : palette.ink.opacity(hoveredChapter == chapter.id ? 0.06 : 0))
            }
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

struct DesktopReaderSidebarHeader: View {
    @Binding var tab: DesktopReaderSidebarTab
    let palette: ReadingPalette
    var jumpToLatest: (() -> Void)?
    var close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Picker("Reading Sidebar", selection: $tab) {
                Label("AI", systemImage: "bubble.left").tag(DesktopReaderSidebarTab.conversation)
                Label("Reading Notes", systemImage: "note.text").tag(DesktopReaderSidebarTab.notes)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("mac-reader-sidebar-tabs")
            Spacer(minLength: 4)
            if let jumpToLatest {
                headerButton("Jump to Latest Reply", icon: "arrow.down", action: jumpToLatest)
            }
            headerButton("Close Sidebar", icon: "xmark", action: close)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1) }
    }

    private func headerButton(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(palette.muted)
        .accessibilityLabel(Text(title))
        .help(title)
    }
}
