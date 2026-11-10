import XCTest
@testable import LeafhourCore

final class ListeningResumeTests: XCTestCase {
    func testSavingResumeDoesNotRehashOrReadOriginalBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try OfflineLibrary(root: root, scope: .device)
        let source = root.appendingPathComponent("synthetic.txt")
        try Data("Synthetic original.".utf8).write(to: source)
        let book = try await library.importFile(source)
        let retained = try await library.originalURL(book.id)
        try Data("Changed bytes: opening must still verify these separately.".utf8).write(to: retained)
        let resume = ListeningResume(bookID: book.id, sourceVersion: book.sourceVersion, voiceID: "", speed: 1)
        try await library.saveListeningResume(resume)
        let saved = try await library.listeningResume()
        XCTAssertEqual(saved, resume, "Small metadata writes cannot scan a whole audiobook's assets")
        do { _ = try await library.readingOpening(book.id); XCTFail("An invalid source must still fail actual opening") } catch {}
    }
    func testScopedResumeSurvivesRelaunchAndExplicitStopClearsIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let owner = UUID(), other = UUID()
        let library = try OfflineLibrary(root: root, scope: .account(owner))
        let source = root.appendingPathComponent("synthetic.txt")
        try Data("Synthetic listening paragraph. Another sentence.".utf8).write(to: source)
        let book = try await library.importFile(source)
        let resume = ListeningResume(bookID: book.id, sourceVersion: book.sourceVersion, voiceID: "system", speed: 1.5)
        try await library.saveListeningResume(resume)
        let reopened = try OfflineLibrary(root: root, scope: .account(owner))
        let restored = try await reopened.listeningResume()
        XCTAssertEqual(restored, resume)
        let separate = try OfflineLibrary(root: root, scope: .account(other))
        let isolated = try await separate.listeningResume()
        XCTAssertNil(isolated)
        try await reopened.saveListeningResume(nil)
        let stopped = try await library.listeningResume()
        XCTAssertNil(stopped)
        let verified = try await library.verify(book.id)
        XCTAssertTrue(verified)
    }

    func testResumeRejectsReplacedSourceAndInvalidSpeed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try OfflineLibrary(root: root, scope: .device)
        let source = root.appendingPathComponent("synthetic.txt")
        try Data("Synthetic source.".utf8).write(to: source)
        let book = try await library.importFile(source)
        for value in [
            ListeningResume(bookID: book.id, sourceVersion: "replaced", voiceID: "", speed: 1),
            ListeningResume(bookID: book.id, sourceVersion: book.sourceVersion, voiceID: "", speed: .infinity),
            ListeningResume(bookID: "../escape", sourceVersion: book.sourceVersion, voiceID: "", speed: 1)
        ] {
            do { try await library.saveListeningResume(value); XCTFail("Invalid resume accepted") } catch {}
        }
        let current = ListeningResume(bookID: book.id, sourceVersion: book.sourceVersion, voiceID: "", speed: 1)
        try await library.saveListeningResume(current)
        try await library.setLocalArchived([book.id], archived: true)
        let archived = try await library.listeningResume()
        XCTAssertNil(archived, "Removed books do not reappear in the mini player")
    }
}
