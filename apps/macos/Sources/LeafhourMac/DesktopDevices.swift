import LeafhourCore
import SwiftUI

struct DesktopDeviceReadingTime {
    struct Book {
        let id: String
        let title: String
        let intervals: [ReadingJournal.Interval]
    }

    var books: [Book] = []
    var pending = 0
    var incomplete = false
}

struct DesktopReadingDay {
    struct Book: Identifiable {
        let id: String
        let title: String
        let seconds: Int
    }

    let seconds: Int
    let books: [Book]
}

enum DesktopReadingSource: String, CaseIterable, Identifiable {
    case thisMac, all, macos, ios, web

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .thisMac: "This Mac"
        case .all: "All Devices"
        case .macos: "macOS"
        case .ios: "iOS"
        case .web: "Web"
        }
    }

    func day(in month: CloudJSON, on date: Date, calendar: Calendar) -> DesktopReadingDay? {
        guard self != .thisMac else { return nil }
        let summary = self == .all ? month : month["platforms"][rawValue]
        let key = ReadingJournal.dayKey(date, calendar: calendar)
        guard let day = summary["days"].array.first(where: { $0["date"].string == key }),
              let seconds = day["durationSeconds"].number else { return nil }
        let books = day["books"].array.compactMap { book -> DesktopReadingDay.Book? in
            guard let id = book["bookId"].string, let seconds = book["durationSeconds"].number, seconds > 0 else { return nil }
            return .init(id: id, title: CloudShelfBook.title(book["title"]), seconds: Int(seconds))
        }
        return .init(seconds: Int(seconds), books: books)
    }
}

extension DesktopDeviceReadingTime {
    func day(on date: Date, calendar: Calendar) -> DesktopReadingDay {
        let rows = books.compactMap { book -> DesktopReadingDay.Book? in
            let seconds = ReadingJournal.seconds(book.intervals, on: date, calendar: calendar)
            return seconds > 0 ? .init(id: book.id, title: book.title, seconds: seconds) : nil
        }
        let seconds = ReadingJournal.seconds(books.flatMap(\.intervals), on: date, calendar: calendar)
        return .init(seconds: seconds, books: rows)
    }
}

struct DesktopDevices: View {
    let library: DesktopLibrary
    let requestSignIn: () -> Void

    @Environment(\.colorScheme) private var appearance
    @Environment(\.timeZone) private var timeZone
    @Environment(\.locale) private var locale
    @State private var date = Date()
    @State private var source: DesktopReadingSource = .all
    @State private var device: DesktopDeviceReadingTime?
    @State private var month: CloudJSON?
    @State private var monthKey: String?
    @State private var loading = true
    @State private var localFailed = false
    @State private var accountFailed = false
    @State private var update = 0
    @State private var lastUploadAttempt = 0

    private var palette: ReadingPalette { appearance == .dark ? .dark : .light }
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = timeZone
        return value
    }
    private var selectedMonth: String { ReadingJournal.monthKey(date, calendar: calendar) }
    private var owner: String? { library.account?.id }
    private var currentSource: DesktopReadingSource { owner == nil ? .thisMac : source }
    private var day: DesktopReadingDay? {
        if currentSource == .thisMac { return device?.day(on: date, calendar: calendar) }
        guard monthKey == selectedMonth, let month, month["timeZone"].string == timeZone.identifier else { return nil }
        return currentSource.day(in: month, on: date, calendar: calendar)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                readingHistory
            }
            .frame(maxWidth: 660, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
        .background(palette.paper)
        .accessibilityIdentifier("mac-devices")
        .task(id: "\(library.working == nil):\(selectedMonth):\(timeZone.identifier):\(update)") {
            guard library.working == nil else { return }
            await load(owner: owner, month: selectedMonth, calendar: calendar, update: update)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Devices").font(bookFont(39, weight: .medium)).foregroundStyle(palette.ink)
                .accessibilityAddTraits(.isHeader)
            if owner == nil {
                Text("Sign in to sync reading time and view records from your other devices.")
                    .foregroundStyle(palette.muted)
                Button("Sign In", action: requestSignIn)
                    .buttonStyle(DesktopActionStyle(palette: palette))
            } else {
                if let email = library.account?.email {
                    Text(verbatim: email).foregroundStyle(palette.muted).textSelection(.enabled)
                }
                HStack(spacing: 12) {
                    Button {
                        update += 1
                    } label: {
                        Label("Sync Reading Time", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(DesktopActionStyle(palette: palette))
                    .disabled(loading || library.working != nil)
                    .accessibilityIdentifier("mac-sync-reading-time")
                    if loading { ProgressView().controlSize(.small).accessibilityLabel("Loading reading history…") }
                    else if let device, device.pending > 0 {
                        Label("Reading time is waiting to sync.", systemImage: "clock")
                            .font(.callout).foregroundStyle(palette.muted)
                    }
                }
            }
            if localFailed || device?.incomplete == true {
                HStack {
                    Label("Some records from this Mac couldn’t be read.", systemImage: "exclamationmark.circle")
                        .foregroundStyle(palette.muted)
                    if owner == nil {
                        Button("Retry") { update += 1 }.disabled(loading || library.working != nil)
                    }
                }
            }
            if accountFailed && owner != nil {
                Label("Couldn’t load synced reading time.", systemImage: "exclamationmark.circle")
                    .foregroundStyle(palette.muted)
            }
        }
        .font(.callout)
    }

    private var readingHistory: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Reading history").font(bookFont(23, weight: .medium)).foregroundStyle(palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Today") { date = Date() }.disabled(calendar.isDateInToday(date))
                DatePicker("Reading Date", selection: $date, in: ...Date(), displayedComponents: .date)
                    .labelsHidden()
            }
            if owner != nil {
                Picker("Reading Source", selection: $source) {
                    ForEach(DesktopReadingSource.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("mac-reading-source")
            }
            VStack(alignment: .leading, spacing: 12) {
                if let day {
                    Text(desktopReadingDuration(day.seconds, locale: locale))
                        .font(.system(size: 35, weight: .medium, design: .rounded))
                        .monospacedDigit().foregroundStyle(palette.ink)
                        .accessibilityIdentifier("mac-reading-total")
                    if day.books.isEmpty {
                        Text("No reading time recorded for this date.").foregroundStyle(palette.muted)
                    }
                    ForEach(day.books.sorted(by: { $0.seconds > $1.seconds }), id: \.id) { book in
                        Divider().overlay(palette.line)
                        LabeledContent {
                            Text(desktopReadingDuration(book.seconds, locale: locale)).monospacedDigit()
                        } label: {
                            Text(verbatim: book.title).foregroundStyle(palette.ink)
                        }
                    }
                } else if loading {
                    ProgressView("Loading reading history…").controlSize(.small)
                } else {
                    Text("Reading records are unavailable for this source.").foregroundStyle(palette.muted)
                }
                if currentSource == .thisMac, owner != nil {
                    Text("Includes local reading and sessions waiting to sync.")
                        .font(.caption).foregroundStyle(palette.muted)
                } else if currentSource != .all, let month, month["platformCoverage"]["complete"] == .bool(false) {
                    Text("Some older records appear only in All Devices.")
                        .font(.caption).foregroundStyle(palette.muted)
                }
            }
            .font(.callout)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func load(owner: String?, month: String, calendar: Calendar, update: Int) async {
        loading = true
        accountFailed = false
        localFailed = false
        defer { if !Task.isCancelled { loading = false } }
        do {
            let value = try await library.deviceReadingTime(retryUploads: update != lastUploadAttempt)
            guard !Task.isCancelled, self.owner == owner else { return }
            lastUploadAttempt = update
            device = value
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, self.owner == owner else { return }
            localFailed = true
        }

        guard let owner else { return }
        do {
            let value = try await library.accountReadingTime(month: month, calendar: calendar, ownerID: owner)
            guard !Task.isCancelled, self.owner == owner else { return }
            self.month = value
            monthKey = month
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled, self.owner == owner { accountFailed = true }
        }
    }
}
