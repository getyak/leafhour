import Foundation
import Darwin
import LeafhourCore

@main
struct WeakNetworkProbe {
    static func main() async {
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            switch arguments.first {
            case "download": try await runDownload(arguments)
            case "open": try await runOpen(arguments)
            default:
                fputs("usage: weak-network-probe download|open ...\n", stderr); exit(2)
            }
        } catch {
            fputs("weak-network-probe error: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func value(_ name: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    private static func writeResult(_ value: [String: Any], to path: String) throws {
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]).write(to: url, options: .atomic)
    }

    private static func client(base: String, owner: String) -> CloudLibraryClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 600
        return CloudLibraryClient(baseURL: URL(string: base)!,
            credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "weak-network-probe"),
            configuration: configuration)
    }

    @MainActor
    private static func runDownload(_ arguments: [String]) async throws {
        guard let rootPath = value("--root", in: arguments), let base = value("--base", in: arguments),
              let owner = value("--owner", in: arguments), let bookID = value("--book", in: arguments),
              let version = value("--version", in: arguments), let resultPath = value("--result", in: arguments),
              let ownerUUID = UUID(uuidString: owner) else {
            fputs("missing required download argument\n", stderr); exit(2)
        }
        let start = arguments.contains("--start")
        let noteBody = value("--note", in: arguments) ?? "Offline note survives the weak-network restart"
        if let pidPath = value("--pidfile", in: arguments) {
            let pidURL = URL(fileURLWithPath: pidPath)
            try FileManager.default.createDirectory(at: pidURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("\(getpid())\n".utf8).write(to: pidURL, options: .atomic)
        }
        let root = URL(fileURLWithPath: rootPath, isDirectory: true)
        let library = try OfflineLibrary(root: root, scope: .account(ownerUUID))
        let client = client(base: base, owner: owner)
        let remote = CloudShelfBook(id: bookID, title: "Synthetic 12 MiB", author: "Fixture", contentVersion: version)

        if start {
            let localBooks = try await library.books()
            if !localBooks.contains(where: { $0.cloud?.bookID == bookID && $0.cloud?.contentVersion == version && $0.cloud?.ownerID == owner }) {
                let copy = try await client.openingReadingCopy(remote, ownerID: owner)
                let imported = try await library.importCloud(copy)
                let anchor = imported.chapters.compactMap { chapter in
                    chapter.passages.first.map { ReadingAnchor(chapterID: chapter.id, passageID: $0.id) }
                }.first!
                var state = try await library.state(imported.id)
                state.anchor = anchor
                let note = ReaderNote(anchor: anchor, quote: "seed", body: noteBody, clientPlatform: "ios")
                state.drafts[anchor.key] = NoteDraft(anchor: anchor, quote: "seed", body: "Draft survives the weak-network restart")
                state.notes = [note]
                try await library.saveState(state, bookID: imported.id)
            }
        }

        let saves = OfflineBookSaves()
        var finished = false
        var savedBook: LocalBook?
        let onSaved: @MainActor (LocalBook) async -> Void = { book in
            savedBook = book
            finished = true
        }
        let pending = try await library.pendingOfflineSaves(ownerID: owner)
        if !pending.isEmpty {
            await saves.resumePending(ownerID: owner, client: client, library: library, onSaved: onSaved)
        } else if start {
            saves.save(remote, ownerID: owner, client: client, library: library, onSaved: onSaved)
        } else {
            fputs("no pending offline save found\n", stderr); exit(3)
        }

        let deadline = Date().addingTimeInterval(300)
        while !finished {
            if Date() > deadline { fputs("probe timed out\n", stderr); exit(4) }
            if case .failed(let message) = saves.activity(for: bookID) {
                fputs("offline save failed: \(message)\n", stderr); exit(5)
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let book = savedBook else { exit(5) }
        let restarted = try OfflineLibrary(root: root, scope: .account(ownerUUID))
        let state = try await restarted.state(book.id)
        let notePreserved = state.notes.contains { $0.body == noteBody }
        let draftPreserved = state.drafts.values.contains { $0.body == "Draft survives the weak-network restart" }
        let listed = try await restarted.books()
        let full = listed.first { $0.cloud?.bookID == bookID && $0.cloud?.contentVersion == version }
        let result: [String: Any] = [
            "pid": Int(getpid()), "owner": owner, "bookID": bookID, "contentVersion": version,
            "bookPackageID": book.id, "complete": true, "hasOnlySomeChapters": book.hasOnlySomeChapters,
            "listedOfflineReady": full.map { !$0.hasOnlySomeChapters } ?? false,
            "notePreserved": notePreserved, "draftPreserved": draftPreserved,
            "anchorPreserved": state.anchor?.chapterID == book.chapters.first?.id,
            "pendingRemaining": try await restarted.pendingOfflineSaves(ownerID: owner).count
        ]
        try writeResult(result, to: resultPath)
        exit(0)
    }

    @MainActor
    private static func runOpen(_ arguments: [String]) async throws {
        guard let rootPath = value("--root", in: arguments), let base = value("--base", in: arguments),
              let owner = value("--owner", in: arguments), let bookID = value("--book", in: arguments),
              let version = value("--version", in: arguments), let resultPath = value("--result", in: arguments),
              let ownerUUID = UUID(uuidString: owner), let mode = value("--mode", in: arguments),
              mode == "cold" || mode == "reopen" else {
            fputs("usage: weak-network-probe open --root <parent> --base <url> --owner <uuid> --book <id> --version <v> --mode cold|reopen --result <path> [--iterations N] [--prepare-only]\n", stderr); exit(2)
        }
        let iterations = max(1, Int(value("--iterations", in: arguments) ?? "1") ?? 1)
        let root = URL(fileURLWithPath: rootPath, isDirectory: true)
        let remote = CloudShelfBook(id: bookID, title: "Synthetic 12 MiB", author: "Fixture", contentVersion: version)
        var durations: [Double] = []
        var fullDurations: [Double] = []
        let networkUnavailable = URL(string: "http://127.0.0.1:1/")!

        if mode == "cold" {
            for iteration in 0..<iterations {
                let caseRoot = root.appendingPathComponent("cold-\(iteration)", isDirectory: true)
                try? FileManager.default.removeItem(at: caseRoot)
                let library = try OfflineLibrary(root: caseRoot, scope: .account(ownerUUID))
                let client = client(base: base, owner: owner)
                let started = Date()
                let copy = try await client.openingReadingCopy(remote, ownerID: owner)
                let imported = try await library.importCloud(copy)
                let opening = try await library.readingOpening(imported.id)
                let session = ReaderSession(book: opening.book, state: opening.state, original: opening.original,
                                            directory: opening.directory, library: library, preparation: opening.preparation)
                let windowMatches = session.preparedTextWindow?.matchesSource(session.chapter) ?? false
                let elapsed = Date().timeIntervalSince(started) * 1000
                guard windowMatches, !session.chapter.passages.isEmpty else {
                    throw NSError(domain: "weak-network-probe", code: 20, userInfo: [NSLocalizedDescriptionKey: "cold open did not prepare readable text"])
                }
                durations.append(elapsed)
            }
        } else {
            let library = try OfflineLibrary(root: root, scope: .account(ownerUUID))
            let prepareClient = client(base: base, owner: owner)
            let books = try await library.books()
            let existing = books.first { $0.cloud?.bookID == bookID && $0.cloud?.contentVersion == version && $0.cloud?.ownerID == owner }
            let cachedID: String
            if let existing {
                cachedID = existing.id
            } else {
                let copy = try await prepareClient.openingReadingCopy(remote, ownerID: owner)
                cachedID = try await library.importCloud(copy).id
            }
            if arguments.contains("--prepare-only") {
                try writeResult(["mode": mode, "preparedBookID": cachedID], to: resultPath)
                exit(0)
            }
            // Prepare an unreachable offline client: reopening a cached edition
            // must not wait for network, records or authentication.
            let offlineClient = CloudLibraryClient(baseURL: networkUnavailable,
                credential: CloudCredential(account: CloudAccount(id: owner, email: nil), token: "weak-network-probe"),
                configuration: .ephemeral)
            _ = offlineClient
            for _ in 0..<iterations {
                let freshLibrary = try OfflineLibrary(root: root, scope: .account(ownerUUID))
                let started = Date()
                let opening = try await freshLibrary.readingOpening(cachedID)
                let session = ReaderSession(book: opening.book, state: opening.state, original: opening.original,
                                            directory: opening.directory, library: freshLibrary, preparation: opening.preparation)
                let windowMatches = session.preparedTextWindow?.matchesSource(session.chapter) ?? false
                let elapsed = Date().timeIntervalSince(started) * 1000
                guard windowMatches, !session.chapter.passages.isEmpty else {
                    throw NSError(domain: "weak-network-probe", code: 21, userInfo: [NSLocalizedDescriptionKey: "reopen did not prepare readable text"])
                }
                durations.append(elapsed)
                let fullStarted = Date()
                try await freshLibrary.verifyReadingOpening(opening)
                _ = try? await freshLibrary.readingTranslations(bookID: cachedID, targetLanguage: session.translationSettings.targetLanguage)
                fullDurations.append(Date().timeIntervalSince(fullStarted) * 1000 + elapsed)
            }
        }
        let sorted = durations.sorted()
        let percentile = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(ceil(Double(sorted.count) * 0.95)) - 1)]
        let result: [String: Any] = [
            "mode": mode, "iterations": iterations, "durationsMs": durations,
            "p50Ms": sorted[sorted.count / 2], "p95Ms": percentile, "maxMs": sorted.last ?? 0,
            "fullVerifyDurationsMs": fullDurations, "bookID": bookID, "contentVersion": version
        ]
        try writeResult(result, to: resultPath)
        exit(0)
    }
}
