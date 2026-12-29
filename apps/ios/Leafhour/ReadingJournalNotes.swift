import SwiftUI
import LeafhourCore

struct JournalNoteDetail: View {
    @Environment(LibraryModel.self) private var model: LibraryModel?
    @Environment(\.locale) private var interfaceLocale
    let note: ReadingJournal.Note
    let openSource: () async -> String?
    @State private var busy = false
    @State private var error: String?
    @State private var sourceTask: Task<Void, Never>?
    var body: some View {
        let _ = interfaceLocale
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(note.displayAttribution).foregroundStyle(Color.leafInk)
                        Spacer(minLength: 8)
                        if let date = note.date {
                            Text(date, format: .dateTime.year().month().day()).foregroundStyle(.secondary)
                        }
                    }.font(.subheadline)
                    Text(verbatim: note.title).font(.system(.title, design: .serif).weight(.medium))
                        .accessibilityAddTraits(.isHeader)
                }
                if !note.text.isEmpty { Text(note.text).font(.system(.title3, design: .serif)).lineSpacing(9).textSelection(.enabled) }
                if !note.quote.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(note.displayQuoteAttribution).font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: note.quote).font(.system(.body, design: .serif)).lineSpacing(7).textSelection(.enabled)
                    }.padding(.leading, 16).overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: 1) }
                }
                if let model, let source = ReflectionSource(note: note, books: model.books) {
                    ReflectionCaptureButton(source: source)
                }
                Button {
                    busy = true
                    sourceTask = Task { error = await openSource(); busy = false }
                } label: {
                    HStack { Label(note.isDraft ? L("回到原文继续写") : L("回到原文"), systemImage: "arrow.up.right"); if busy { ProgressView() } }.frame(minHeight: 44)
                }.disabled(busy).accessibilityIdentifier("journal-note-source")
                if let error { Text(error).font(.subheadline).foregroundStyle(.secondary).accessibilityIdentifier("journal-source-error") }
                ShareLink(item: [note.title, note.attribution, note.text, note.quoteAttribution, note.quote].filter { !$0.isEmpty }.joined(separator: "\n\n")) { Label(L("导出这条笔记"), systemImage: "square.and.arrow.up").frame(minHeight: 44) }
            }.padding(24).frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity)
        }.background(Color.shelfPaper).navigationTitle(L("笔记详情")).navigationBarTitleDisplayMode(.inline)
            .onDisappear { sourceTask?.cancel(); sourceTask = nil; busy = false }
    }
}

struct JournalDayDetail: View {
    @Environment(\.locale) private var interfaceLocale
    let date: Date
    let journal: ReadingJournalModel
    let scope: JournalScope
    let notes: [ReadingJournal.Note]
    let openNote: (ReadingJournal.Note) -> Void
    var body: some View {
        let _ = interfaceLocale
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text(date, format: .dateTime.month(.wide).day()).font(.system(.largeTitle, design: .serif).weight(.medium))
                Text(date, format: .dateTime.weekday(.wide)).font(.subheadline).foregroundStyle(.secondary)
                Text(journal.seconds(on: date, scope: scope).map(ReadingJournal.duration) ?? L("记录待读取"))
                    .font(.system(.largeTitle, design: .serif)).accessibilityIdentifier("journal-day-duration")
                Divider()
                let ids = journal.bookIDs(on: date, scope: scope)
                Text(L("当天读过")).font(.system(.title3, design: .serif).weight(.semibold))
                ForEach(ids, id: \.self) { id in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Image(systemName: "book.closed").foregroundStyle(Color.leafInk)
                        Text(journal.title(id, on: date, scope: scope)).frame(maxWidth: .infinity, alignment: .leading)
                        Text(journal.seconds(on: date, scope: scope, bookID: id).map(ReadingJournal.duration) ?? "—").font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                }
                if ids.isEmpty, journal.seconds(on: date, scope: scope) != nil { Text(L("这一天没有记录阅读时间。")).font(.subheadline).foregroundStyle(.secondary) }
                Divider()
                Text(scope == .device ? L("当天更新的笔记") : L("留下的想法")).font(.system(.title3, design: .serif).weight(.semibold))
                let dayNotes = notes.filter { $0.date.map { journal.calendar.isDate($0, inSameDayAs: date) } ?? false }
                ForEach(dayNotes) { note in Button { openNote(note) } label: { JournalNotePreview(note: note) }.buttonStyle(JournalPressStyle()) }
                if dayNotes.isEmpty { Text(L("已载入的笔记中，没有这一天的记录。")).font(.subheadline).foregroundStyle(.secondary) }
                if !scope.includesLocal, let count = journal.cloudDay(date, scope: scope)?["notes"].number, Int(count) > dayNotes.count {
                    Text(L("当天还有笔记未载入，可在笔记页继续读取。")).font(.footnote).foregroundStyle(.secondary)
                }
            }.padding(24).frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity)
        }.background(Color.shelfPaper).navigationTitle(L("阅读日历")).navigationBarTitleDisplayMode(.inline)
    }
}
