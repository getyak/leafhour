import LeafhourCore
import SwiftUI

func desktopSessionTime(_ seconds: Int) -> String {
    let hours = seconds / 3600
    if hours > 0 { return String(format: "%d:%02d:%02d", hours, seconds / 60 % 60, seconds % 60) }
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
}

func desktopReadingDuration(_ seconds: Int, locale: Locale) -> String {
    Duration.seconds(seconds).formatted(
        .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)
            .locale(locale)
    )
}

struct DesktopReadingTime: View {
    let library: DesktopLibrary
    let session: ReaderSession
    let title: String
    let returnToReading: () -> Void

    @Environment(\.timeZone) private var timeZone
    @Environment(\.locale) private var locale
    @State private var day = Date()
    @State private var local: [ReadingJournal.Interval]?
    @State private var accountMonth: CloudJSON?
    @State private var localFailed = false
    @State private var accountFailed = false
    @State private var uploadPending = false
    @State private var loading = true
    @State private var refresh = 0

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
    private var monthKey: String { ReadingJournal.monthKey(day, calendar: calendar) }
    private var sessionStatus: LocalizedStringKey {
        if session.readingTimeError != nil { return "Save pending" }
        switch session.readingTimePhase {
        case .idle: return "Ready to record"
        case .finished: return "Session ended"
        case .paused: return session.readingTimeWantsRunning ? "Resumes in reader" : "Paused"
        case .active: return session.readingTimeSource == .focus ? "Focus timer" : "Foreground estimate"
        }
    }
    private var accountSeconds: Int? {
        guard let accountMonth, let bookID = session.book.cloud?.bookID,
              let row = accountMonth["days"].array.first(where: { $0["date"].string == ReadingJournal.dayKey(day, calendar: calendar) })
        else { return nil }
        return Int(row["books"].array.first(where: { $0["bookId"].string == bookID })?["durationSeconds"].number ?? 0)
    }

    var body: some View {
        // A stable popover size avoids a native window resize when history arrives.
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reading Time").font(.headline)
                    Text(title).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(desktopSessionTime(session.readingTimeDurationSeconds))
                        .font(.system(size: 29, weight: .medium, design: .rounded)).monospacedDigit()
                    Text(sessionStatus).foregroundStyle(.secondary)
                }
                sessionActions
                Toggle("Automatically record reading time", isOn: Binding(
                    get: { session.state.preferences.automaticReadingTime },
                    set: { enabled in
                        var preferences = session.state.preferences
                        preferences.automaticReadingTime = enabled
                        session.changePreferences(preferences)
                        if !enabled, session.readingTimeSource == .estimate { session.finishReadingTime() }
                    }
                ))
                Text("Automatic timing pauses after two minutes of inactivity. Both timers pause away from the reading page.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                DatePicker("Reading history", selection: $day, in: ...Date(), displayedComponents: .date)
                if let local {
                    durationRow("This Mac", seconds: ReadingJournal.seconds(local, on: day, calendar: calendar))
                }
                if let accountSeconds {
                    durationRow("Synced across devices", seconds: accountSeconds)
                    Text("The synced total can include time from this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if loading {
                    ProgressView("Loading reading history…").controlSize(.small)
                }
                if localFailed || accountFailed || uploadPending || session.readingTimeError != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        if localFailed { Text("Couldn’t load time from this Mac.") }
                        if accountFailed { Text("Couldn’t load synced reading time.") }
                        if uploadPending { Text("Reading time is waiting to sync.") }
                        if let error = session.readingTimeError { Text(error) }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                if session.book.cloud != nil || localFailed || session.readingTimeError != nil {
                    Button(session.book.cloud == nil ? "Retry" : "Sync Reading Time", systemImage: "arrow.clockwise") {
                        refresh += 1
                    }
                    .disabled(loading)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 376, height: 322)
        .task(id: monthKey + ":" + timeZone.identifier + ":" + String(refresh)) {
            await load(month: monthKey)
        }
    }

    @ViewBuilder private var sessionActions: some View {
        HStack {
            switch session.readingTimePhase {
            case .idle, .finished:
                Button("Start Focus Timer", systemImage: "play") {
                    session.startReadingTime(source: .focus)
                    if session.readingTimePhase != .idle && session.readingTimePhase != .finished {
                        returnToReading()
                    }
                }
            case .active, .paused:
                if session.readingTimeWantsRunning {
                    Button("Pause Timer", systemImage: "pause") { session.pauseReadingTime() }
                } else {
                    Button("Resume Timer", systemImage: "play") {
                        session.resumeReadingTime()
                        returnToReading()
                    }
                }
                Button("End Session", systemImage: "stop") { session.finishReadingTime(); refresh += 1 }
            }
        }
    }

    private func durationRow(_ label: LocalizedStringKey, seconds: Int) -> some View {
        LabeledContent(label) {
            Text(desktopReadingDuration(seconds, locale: locale)).monospacedDigit()
        }
    }

    private func load(month: String) async {
        loading = true
        accountMonth = nil
        localFailed = false
        accountFailed = false
        uploadPending = false
        defer { if !Task.isCancelled { loading = false } }

        // The reader pauses the clock while this popover is open.
        _ = await session.flushReadingTime()
        guard !Task.isCancelled else { return }
        do {
            let records = try await library.readingTimeOnMac(for: session)
            guard !Task.isCancelled else { return }
            local = records
        } catch {
            guard !Task.isCancelled else { return }
            localFailed = true
        }
        guard let owner = session.book.cloud?.ownerID else { return }
        do {
            let synced = try await library.syncReadingTime(for: session)
            guard !Task.isCancelled else { return }
            uploadPending = !synced
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { uploadPending = true }
        }
        guard !Task.isCancelled else { return }
        do {
            let records = try await library.accountReadingTime(month: month, calendar: calendar, ownerID: owner)
            guard !Task.isCancelled else { return }
            accountMonth = records
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { accountFailed = true }
        }
    }
}
