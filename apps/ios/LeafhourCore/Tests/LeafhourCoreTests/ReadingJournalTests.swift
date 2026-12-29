import XCTest
@testable import LeafhourCore

final class ReadingJournalTests: XCTestCase {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c }
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }

    func testPlatformAndUpdatedDateRemainExplicitAndCloudIntervalsCanBeUnioned() throws {
        let record: CloudJSON = .object(["book": .object(["bookId": .string("book"), "title": .string("Book")]), "records": .object(["comments": .array([
            .object(["id": .string("note"), "origin": .string("user"), "text": .string("Thought"), "clientPlatform": .string("ios"), "createdAt": .string("2026-11-01T00:00:00Z"), "updatedAt": .string("2026-11-02T00:00:00Z")]),
            .object(["id": .string("mac"), "origin": .string("user"), "text": .string("Mac thought"), "clientPlatform": .string("macos")]),
            .object(["id": .string("legacy"), "origin": .string("user"), "text": .string("Kept without guessing")])
        ])])])
        let notes = ReadingJournal.cloudNotes([record])
        XCTAssertEqual(notes.first(where: { $0.id.hasSuffix(":note") })?.platform, "ios")
        XCTAssertEqual(notes.first(where: { $0.id.hasSuffix(":note") })?.date, date("2026-11-02T00:00:00Z"))
        XCTAssertEqual(notes.first(where: { $0.id.hasSuffix(":mac") })?.platform, "macos")
        XCTAssertNil(notes.first(where: { $0.id.hasSuffix(":legacy") })?.platform)
        let row: CloudJSON = .object(["intervals": .array([.object(["startedAt": .string("2026-11-02T00:00:00Z"), "endedAt": .string("2026-11-02T00:10:00Z")])])])
        let cloud = try XCTUnwrap(ReadingJournal.cloudIntervals(row, bookID: "book"))
        let local = ReadingJournal.Interval(bookID: "book", start: date("2026-11-02T00:05:00Z"), end: date("2026-11-02T00:15:00Z"))
        XCTAssertEqual(ReadingJournal.seconds(cloud + [local], on: local.start, calendar: calendar), 900)
        XCTAssertNil(ReadingJournal.cloudIntervals(.object([:]), bookID: "book"))
    }

    func testMergedNotesDeduplicateSyncedUUIDsWithoutLosingAnotherBookOrVersion() {
        let uuid = UUID()
        func note(book: String, version: String, local: Bool, date: Date, text: String) -> ReadingJournal.Note {
            ReadingJournal.Note(id: book + ":note:" + (local ? uuid.uuidString : uuid.uuidString.lowercased()), bookID: book, title: book, text: text, quote: "", attribution: "我的笔记", quoteAttribution: "作者原文", date: date, anchor: nil, passageID: "p", contentVersion: version, kind: "note", platform: "ios", deviceLocal: local)
        }
        let cloud = note(book: "cloud", version: "v1", local: false, date: date("2026-11-01T00:00:00Z"), text: "Saved")
        let local = note(book: "local", version: "hash", local: true, date: date("2026-11-02T00:00:00Z"), text: "Pending edit")
        let merged = ReadingJournal.mergedNotes(cloud: [cloud], device: [local], bookIDs: ["local": "cloud"], bookVersions: ["local": "v1"])
        XCTAssertEqual(merged.count, 1); XCTAssertEqual(merged.first?.text, "Pending edit"); XCTAssertTrue(merged.first?.deviceLocal == true)
        XCTAssertEqual(ReadingJournal.mergedNotes(cloud: [cloud], device: [local], bookIDs: ["local": "other"], bookVersions: ["local": "v1"]).count, 2)
        XCTAssertEqual(ReadingJournal.mergedNotes(cloud: [cloud], device: [local], bookIDs: ["local": "cloud"], bookVersions: ["local": "older"]).count, 2)
    }

    func testSyncedQuestionAndNonUUIDCommentUseTheRealCloudMapping() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try OfflineLibrary(root: root, scope: .account(UUID()))
        let input = root.appendingPathComponent("journal.txt")
        try Data("Invented source paragraph for a read-only journal test.".utf8).write(to: input)
        let book = try await library.importFile(input)
        let passage = book.chapters[0].passages[0], anchor = ReadingAnchor(chapterID: book.chapters[0].id, passageID: passage.id)
        for (kind, raw) in [("question", "chat-not-a-uuid"), ("note", "comment-not-a-uuid")] {
            let id = CloudBookSync.noteID(kind == "question" ? "question:" + raw : raw)
            var state = try await library.state(book.id)
            state.notes = [ReaderNote(id: id, anchor: anchor, quote: passage.text, body: "Updated locally", modifiedAt: date("2026-11-02T00:00:00Z"), clientPlatform: "web")]
            let local = ReadingJournal.localNotes(book: book, state: state, remoteNoteIDs: [id.uuidString: raw])
            XCTAssertEqual(local.first?.kind, kind)
            XCTAssertEqual(local.first?.attribution, kind == "question" ? "我的提问" : "我的笔记")
            let cloud: CloudJSON = .object(["book": .object(["bookId": .string("cloud"), "title": .string("Book")]), "records": .object([
                "contentVersion": .string("v1"), kind == "question" ? "questions" : "comments": .array([.object([
                    "id": .string(raw), "origin": .string("user"), "text": .string("Saved"), "clientPlatform": .string("web"), "createdAt": .string("2026-11-01T00:00:00Z")])])])])
            let merged = ReadingJournal.mergedNotes(cloud: ReadingJournal.cloudNotes([cloud]), device: local, bookIDs: [book.id: "cloud"], bookVersions: [book.id: "v1"])
            XCTAssertEqual(merged.count, 1); XCTAssertEqual(merged.first?.kind, kind)
            XCTAssertEqual(merged.first?.text, "Updated locally"); XCTAssertEqual(merged.first?.platform, "web")
        }
    }

    func testIntervalProjectionCannotClaimACompleteDurationWithMissingIntervals() throws {
        let month = date("2026-11-02T12:00:00Z")
        let days = ReadingJournal.monthDays(month, calendar: calendar).map { value in
            CloudJSON.object(["date": .string(ReadingJournal.dayKey(value, calendar: calendar)), "durationSeconds": .number(60), "books": .array([]), "intervals": .array([])])
        }
        let response: CloudJSON = .object(["month": .string("2026-11"), "timeZone": .string(calendar.timeZone.identifier), "days": .array(days)])
        XCTAssertThrowsError(try ReadingJournal.validateMonth(response, month: "2026-11", calendar: calendar))
    }

    func testSevenDaysCrossMonthAndKeepAnExplicitZeroDay() {
        let days = ReadingJournal.lastSevenDays(ending: date("2026-11-02T12:00:00Z"), calendar: calendar)
        XCTAssertEqual(days.map { ReadingJournal.dayKey($0, calendar: calendar) }, ["2026-10-27", "2026-10-28", "2026-10-29", "2026-10-30", "2026-10-31", "2026-11-01", "2026-11-02"])
    }

    func testLocalIntervalsUnionAcrossBooksAndSplitAtLocalMidnight() {
        let rows = [ReadingJournal.Interval(bookID: "a", start: date("2026-11-01T15:50:00Z"), end: date("2026-11-01T16:10:00Z")), ReadingJournal.Interval(bookID: "b", start: date("2026-11-01T16:00:00Z"), end: date("2026-11-01T16:20:00Z"))]
        XCTAssertEqual(ReadingJournal.seconds(rows, on: date("2026-11-01T12:00:00Z"), calendar: calendar), 600)
        XCTAssertEqual(ReadingJournal.seconds(rows, on: date("2026-11-02T12:00:00Z"), calendar: calendar), 1200)
        XCTAssertEqual(ReadingJournal.seconds(rows, on: date("2026-11-02T12:00:00Z"), bookID: "a", calendar: calendar), 600)
    }

    func testCloudNotesKeepBookIdentityAttributionAndUnknownDates() throws {
        let entries: [CloudJSON] = [.object(["book": .object(["bookId": .string("a"), "title": .string("A")]), "records": .object(["contentVersion": .string("v1"), "comments": .array([.object(["id": .string("same"), "origin": .string("assistant"), "text": .string("AI words"), "quote": .string("translated"), "quoteOrigin": .string("translation")])])])]), .object(["book": .object(["bookId": .string("b"), "title": .string("B")]), "records": .object(["comments": .array([.object(["id": .string("same"), "origin": .string("user"), "text": .string("My words")]), .object(["id": .string("gone"), "text": .string("Deleted"), "deletedAt": .string("2026-11-01")])])])])]
        let notes = ReadingJournal.cloudNotes(entries)
        XCTAssertEqual(notes.count, 2)
        XCTAssertEqual(Set(notes.map(\.id)).count, 2)
        XCTAssertNil(notes.first?.date)
        let ai = try XCTUnwrap(notes.first(where: { $0.bookID == "a" }))
        XCTAssertEqual(ai.attribution, "AI 内容")
        XCTAssertEqual(ai.quoteAttribution, "译文引用")
        XCTAssertEqual(ai.contentVersion, "v1")
    }

    func testMonthlyResponseRejectsMissingDaysAndNegativeTime() throws {
        XCTAssertThrowsError(try ReadingJournal.validateMonth(.object(["books": .array([])]), month: "2026-11", calendar: calendar))
        let invalid: CloudJSON = .object(["month": .string("2026-11"), "days": .array([.object(["date": .string("2026-11-01"), "durationSeconds": .number(-1)])])])
        XCTAssertThrowsError(try ReadingJournal.validateMonth(invalid, month: "2026-11", calendar: calendar))
    }
    func testDSTDayUsesActualCalendarBoundaries() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!
        let day = date("2026-11-01T12:00:00Z")
        let rows = [ReadingJournal.Interval(bookID: "a", start: date("2026-11-01T04:00:00Z"), end: date("2026-11-02T05:00:00Z"))]
        XCTAssertEqual(ReadingJournal.seconds(rows, on: day, calendar: c), 25 * 3600)
    }
    func testFractionalIntervalsUseTheSameMillisecondRoundingAsStoredRecords() {
        let base = date("2026-11-02T00:00:00Z")
        let rows = (0..<150).map { i in ReadingJournal.Interval(bookID: "a", start: base.addingTimeInterval(Double(i)), end: base.addingTimeInterval(Double(i) + 0.4)) }
        XCTAssertEqual(ReadingJournal.seconds(rows, on: base, calendar: calendar), 60)
    }
    func testCloudMonthAcceptsTheActualLengthOfAFallBackDay() throws {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!
        let day = date("2026-11-01T12:00:00Z")
        let days = ReadingJournal.monthDays(day, calendar: c).map { value in CloudJSON.object(["date": .string(ReadingJournal.dayKey(value, calendar: c)), "durationSeconds": .number(c.isDate(value, inSameDayAs: day) ? 90000 : 0), "books": .array([])]) }
        XCTAssertNoThrow(try ReadingJournal.validateMonth(.object(["month": .string("2026-11"), "timeZone": .string(c.timeZone.identifier), "days": .array(days)]), month: "2026-11", calendar: c))
    }
    func testCloudNoteWithOnlyPassageIDKeepsItsVerifiedVersionForSourceResolution() {
        let row: CloudJSON = .object([
            "book": .object(["bookId": .string("b"), "title": .string("Book")]),
            "records": .object([
                "contentVersion": .string("v1"),
                "comments": .array([.object(["id": .string("n"), "origin": .string("user"), "text": .string("Thought"), "passageId": .string("p2")])])
            ])
        ])
        let note = ReadingJournal.cloudNotes([row]).first
        XCTAssertEqual(note?.passageID, "p2")
        XCTAssertNil(note?.anchor)
        XCTAssertEqual(note?.contentVersion, "v1")
    }
}

extension ReadingJournalTests {
    func testNotebookPreviewFindsOriginalCharactersInQuotedAndPersonalText() throws {
        let source = String(repeating: "冬天", count: 90) + "👩🏽‍🚀Café" + String(repeating: "🌊", count: 80)
        let quote = try XCTUnwrap(ReadingJournal.searchHit(in: "Not my words", quote: source, query: " cafe "))
        XCTAssertTrue(quote.isQuote)
        XCTAssertEqual(quote.excerpt.match, "Café")
        XCTAssertTrue(quote.excerpt.before.hasPrefix("…"))
        XCTAssertTrue(quote.excerpt.before.hasSuffix("👩🏽‍🚀"))
        XCTAssertTrue(quote.excerpt.after.hasSuffix("…"))
        XCTAssertLessThanOrEqual(quote.excerpt.after.count, 65)
        XCTAssertNil(ReadingJournal.searchHit(in: "", quote: source, query: "  "))
        XCTAssertNil(ReadingJournal.searchHit(in: "冬天", quote: source, query: "spring"))
        let thought = try XCTUnwrap(ReadingJournal.searchHit(in: "冬天", quote: source, query: "冬"))
        XCTAssertFalse(thought.isQuote)
        XCTAssertEqual(thought.excerpt.before + thought.excerpt.match + thought.excerpt.after, "冬天")
    }
}
