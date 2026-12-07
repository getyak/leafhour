import LeafhourCore
import SwiftUI

struct DesktopShelfOpening: View {
    let library: DesktopLibrary
    let palette: ReadingPalette
    let openImporter: () -> Void
    let showDetails: (ShelfEntry) -> Void

    var body: some View {
        let recent = library.recentEntry
        let featured = recent ?? .sample(.alice)

        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                copy(recent: recent)
                    .frame(minWidth: 275, idealWidth: 370, maxWidth: .infinity, alignment: .leading)
                artwork(featured, recent: recent)
                    .frame(width: 300, height: 246)
            }
            VStack(alignment: .leading, spacing: 0) {
                copy(recent: recent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                artwork(featured, recent: recent)
                    .frame(height: 196)
            }
        }
        .background(alignment: .leading) {
            LinearGradient(colors: [palette.panel, palette.paper], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .clipShape(.rect(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).strokeBorder(palette.line).allowsHitTesting(false)
        }
    }

    private func artwork(_ featured: ShelfEntry, recent: ShelfEntry?) -> some View {
        Button { openFeatured(recent) } label: {
            ShelfArtwork(entry: featured, library: library) { cover in
                DesktopBookStage(entry: featured, cover: cover)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open \(featured.presentation.title)")
        .disabled(library.working != nil || library.openingEntryID != nil)
    }

    private func copy(recent: ShelfEntry?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let recent {
                let display = recent.presentation
                let saved = library.resumesSavedEdition(recent)
                Label("Continue reading", systemImage: "bookmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text(display.title)
                    .font(bookFont(40))
                    .lineLimit(3)
                    .accessibilityAddTraits(.isHeader)
                if !display.author.isEmpty { Text(display.author).font(.callout).foregroundStyle(palette.muted) }
                if !saved, let resume = recent.remote?.resume, let label = resume.label, !label.isEmpty {
                    Text(PublicBookPresentation.resumeLabel(bookID: recent.remote?.id, visibility: recent.remote?.visibility,
                                                            label: label, chapterID: resume.chapterID, structure: recent.remote?.sourceStructure))
                        .font(.callout).foregroundStyle(palette.muted).lineLimit(1)
                }
                continuationActions(recent, saved: saved).padding(.top, 5)
            } else {
                Text("A room for reading").font(bookFont(41)).accessibilityAddTraits(.isHeader)
                Text("Open a classic or bring a book of your own.")
                    .font(.callout).foregroundStyle(palette.muted)
                HStack(spacing: 9) {
                    Button("Read Alice") { openFeatured(nil) }.buttonStyle(.borderedProminent)
                    Button(library.account == nil ? "Import a Book" : "Import and Sync Book", action: openImporter)
                        .buttonStyle(.bordered)
                        .disabled(library.bookImport != nil)
                }.padding(.top, 5)
            }
        }
        .tint(palette.accent)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24).padding(.vertical, 20)
        .disabled(library.working != nil || library.openingEntryID != nil)
    }

    private func continuationActions(_ book: ShelfEntry, saved: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 9) { continuationButtons(book, saved: saved) }
            VStack(alignment: .leading, spacing: 7) { continuationButtons(book, saved: saved) }
        }
    }

    @ViewBuilder private func continuationButtons(_ book: ShelfEntry, saved: Bool) -> some View {
        Button { openFeatured(book) } label: {
            Label(saved ? "Resume saved edition" : "Resume Reading", systemImage: "arrow.right")
        }
        .buttonStyle(.borderedProminent)
        Button { showDetails(book) } label: { Label("Book Details", systemImage: "info.circle") }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .help("Book Details")
        if saved {
            Button("Open current edition") { Task { await library.openCurrentEdition(book) } }
                .buttonStyle(.link)
        }
    }

    private func openFeatured(_ book: ShelfEntry?) {
        if let book { Task { await library.resume(book) } }
        else { Task { await library.open(.sample(.alice)) } }
    }
}
