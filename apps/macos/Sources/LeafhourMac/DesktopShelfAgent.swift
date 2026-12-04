import SwiftUI

struct DesktopShelfAgent: View {
    let library: DesktopLibrary
    @Binding var presented: Bool
    var signIn: () -> Void
    var onOpenSource: () -> Void
    @Environment(\.colorScheme) private var appearance
    @Environment(\.scenePhase) private var scenePhase

    private var palette: ReadingPalette { appearance == .dark ? .dark : .light }

    var body: some View {
        Button {
            presented.toggle()
        } label: {
            Image(systemName: "leaf")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(palette.accent)
                .frame(width: 44, height: 44)
                .background(palette.panel, in: Circle())
                .overlay { Circle().strokeBorder(palette.line).allowsHitTesting(false) }
                .contentShape(Circle())
                .shadow(color: .black.opacity(0.10), radius: 9, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reading Conversation")
        .accessibilityIdentifier("library-agent-launcher")
        .help("Reading Conversation")
        .disabled(library.working != nil)
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            if let conversation = library.shelfConversation {
                ConversationPane(conversation: conversation, palette: palette, isActive: scenePhase == .active,
                                 pauseBookAudio: { library.listening.pause() },
                                 librarySourceAction: sourceAction(for:), openSource: { _ in },
                                 requestSignIn: signIn, close: { presented = false })
                    .frame(width: 398, height: 456)
                    .background(palette.panel)
                    .id(library.account?.id)
            } else {
                VStack(alignment: .leading, spacing: 11) {
                    Text("Reading Conversation").font(.headline)
                    Text("Sign in to continue your reading conversations across devices.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Sign In", action: signIn)
                        .buttonStyle(.borderedProminent)
                }
                .padding(20)
                .frame(width: 300, alignment: .leading)
            }
        }
    }

    private func sourceAction(for source: DesktopSource) -> (() -> Void)? {
        guard library.openingEntryID == nil, library.canOpenShelfSource(source) else { return nil }
        return {
            Task {
                guard await library.openShelfSource(source) else {
                    if !Task.isCancelled, library.error == nil {
                        library.error = String(localized: "This source couldn’t be located in the book.")
                    }
                    return
                }
                onOpenSource()
            }
        }
    }
}
