
import AppKit
import CryptoKit
import Foundation
import LeafhourCore
import Observation

struct DesktopTranslationViewport {
    static let columnGap: CGFloat = 34
    let height: CGFloat
    let width: CGFloat
    let frames: [String: CGRect]
    var options = DesktopReadingOptions()
    var pages: DesktopPagePlan.Window?

    static func usesColumns(width: CGFloat, preferences: ReaderPreferences) -> Bool {
        DesktopReadingOptions().columns(width: width, preferences: preferences) != nil
    }

    static func columnWidth(_ width: CGFloat) -> CGFloat { max(1, (width - columnGap) / 2) }

    var visible: Set<String> {
        Set(frames.filter { $0.value.maxY > 0 && $0.value.minY < height }.map(\.key))
    }

    func futurePassages(in chapter: BookChapter, startingAt index: Int, bottom: inout CGFloat,
                        in book: LocalBook, preferences: ReaderPreferences) -> [Passage] {
        guard width > 0 else { return [] }
        if let pages, pages.chapter == chapter.id {
            bottom = CGFloat(pages.pageCount) * height
            return chapter.passages.prefix(pages.lastPassage + 1).dropFirst(index).filter {
                ReadingTranslationPlan.isPageText($0, in: book)
            }
        }
        let limit = height * 6
        var result: [Passage] = []
        for passage in chapter.passages.dropFirst(index) {
            guard bottom < limit else { break }
            if let frame = frames[passage.id], frame.minY >= bottom - 20 {
                if frame.minY >= limit { bottom = limit; break }
                bottom = frame.maxY + 20
            } else {
                bottom += rowHeight(passage, book: book, preferences: preferences) + 20
            }
            if ReadingTranslationPlan.isPageText(passage, in: book) { result.append(passage) }
        }
        return result
    }

    private func rowHeight(_ passage: Passage, book: LocalBook, preferences: ReaderPreferences) -> CGFloat {
        if passage.resourcePath != nil { return 450 }
        let font = desktopReadingFont(preferences.fontStyle,
                                      size: options.textSize(preferences, translated: false, heading: passage.heading),
                                      weight: passage.heading ? .semibold : .regular)
        let document = DesktopProseDocument(narration: DesktopNarrationText(passage.text, usesMarkdown: book.rendersMarkdown),
                                             font: font, lineSpacing: preferences.lineSpacing, color: .labelColor)
        let storage = NSTextStorage(attributedString: document.text)
        let layout = NSLayoutManager()
        let columns = options.columns(width: width, preferences: preferences)
        let measuredWidth = passage.heading ? width : (columns?.original ?? width)
        let container = NSTextContainer(containerSize: NSSize(width: measuredWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)
        return max(1, ceil(layout.usedRect(for: container).maxY))
    }
}

@MainActor @Observable
final class DesktopReadingTranslation {
    struct Window: Equatable {
        let chapter: String
        let visible: [String]
        let navigation: UUID
        var pages: DesktopPagePlan.Window?
    }

    struct Unit: Sendable {
        let localID: String
        let remoteID: String
        let remoteOriginal: String
        let localOriginal: String
        var isTitle = false
    }

    struct Access: Sendable {
        let identity: CloudBookIdentity
        let cloud: CloudLibraryClient
        let classic: DesktopClassicAudio?
        let storage: OfflineLibrary
        let cache: DesktopEditionTranslationCache

        func makeUnit(for passage: Passage, chapter: BookChapter) -> Unit? {
            if let classic {
                guard let match = classic.match(passage, in: chapter) else { return nil }
                return .init(localID: passage.id, remoteID: match.passageID,
                             remoteOriginal: match.text, localOriginal: passage.text)
            }
            return .init(localID: passage.id, remoteID: passage.id, remoteOriginal: passage.text, localOriginal: passage.text)
        }

        func makeTitle(for chapter: BookChapter) -> Unit? {
            let canonical: String
            let chapterID: String
            if let classic {
                guard let remote = classic.chapter(matching: chapter) else { return nil }
                canonical = remote.title
                chapterID = remote.id
            } else {
                canonical = chapter.translationSourceTitle ?? chapter.title
                chapterID = chapter.id
            }
            guard !canonical.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return .init(localID: chapter.id, remoteID: "chapter-title:" + chapterID,
                         remoteOriginal: canonical, localOriginal: canonical, isTitle: true)
        }
    }

    private(set) var activation: UUID?
    private(set) var pending = Set<String>()
    private(set) var revealed = Set<String>()
    private(set) var problem: String?
    private(set) var titleTranslations: [String: ReadingTranslation] = [:]
    private var cacheLanguage: ReadingLanguage?
    @ObservationIgnored private var window: Window?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var sequence = UUID()
    var needsWindow: Bool { activation != nil && window == nil }

    func activate() {
        if activation != nil, task != nil { return }
        cancel()
        activation = UUID()
    }

    func cancel() {
        activation = nil
        invalidateWindow()
    }

    func invalidateWindow() {
        sequence = UUID()
        task?.cancel()
        task = nil
        window = nil
        pending.removeAll()
        revealed.removeAll()
        problem = nil
    }

    func readCache(for session: ReaderSession, library: DesktopLibrary) async {
        let language = session.translationSettings.targetLanguage
        if cacheLanguage != language {
            cacheLanguage = language
            titleTranslations = [:]
        }
        let rows = await library.readSavedDesktopTranslations(for: session, language: language)
        guard !Task.isCancelled, session.translationSettings.targetLanguage == language else { return }
        session.updateTranslations(rows.passages)
        titleTranslations.merge(rows.titles) { existing, _ in existing }
    }

    func title(_ chapter: BookChapter, in session: ReaderSession, library: DesktopLibrary) -> String {
        let fallback = session.displayChapterTitle(chapter)
        let preferences = session.state.preferences
        guard preferences.viewMode != .source else { return fallback }
        let language = session.translationSettings.targetLanguage
        let body = chapter.titleTranslations?[language.rawValue]
            ?? library.bundledTranslationTitle(chapter, in: session, language: language)
            ?? (cacheLanguage == language ? titleTranslations[chapter.id]?.text(preferences.translationVariant) : nil)
        guard let body, !body.isEmpty else { return fallback }
        let source = chapter.translationSourceTitle ?? chapter.title
        guard body != source else { return body }
        if preferences.viewMode != .parallel { return body }
        return preferences.parallelOrder == .sourceFirst ? source + "\n" + body : body + "\n" + source
    }

    func request(_ viewport: DesktopTranslationViewport, session: ReaderSession, library: DesktopLibrary,
                 contentsVisible: Bool = false, contentsChapters: Set<String> = []) {
        guard activation != nil, session.state.preferences.viewMode != .source,
              !session.loadingChapter, viewport.height > 0, viewport.width > 0 else { return }
        let chapter = session.chapter
        let visibleIDs = viewport.pages.map { viewport.visible.intersection($0.visible) } ?? viewport.visible
        let visible = chapter.passages.filter { visibleIDs.contains($0.id) }
        guard let last = visible.last,
              let index = chapter.passages.firstIndex(where: { $0.id == last.id }),
              let frame = viewport.frames[last.id] else { return }
        let next = Window(chapter: chapter.id, visible: visible.map(\.id), navigation: session.navigationID, pages: viewport.pages)
        guard next != window else { return }
        invalidateWindow()
        window = next
        guard let access = library.desktopTranslationAccess(for: session) else { return }
        let language = session.translationSettings.targetLanguage
        let token = sequence
        let visibleText = visible.filter { ReadingTranslationPlan.isPageText($0, in: session.book) }
        let missing = visibleText.lazy.compactMap { passage -> String? in
            guard session.translations[passage.id]?.text(session.state.preferences.translationVariant) == nil else { return nil }
            return access.makeUnit(for: passage, chapter: chapter)?.localID
        }
        pending = Set(missing.prefix(2))
        task = Task { [weak self] in
            guard let self else { return }
            await self.perform(viewport, firstFutureIndex: index + 1, firstFutureTop: frame.maxY + 20,
                               visible: visibleText, session: session, library: library, access: access,
                               token: token, navigation: next.navigation, language: language,
                               contentsVisible: contentsVisible, contentsChapters: contentsChapters)
        }
    }

    private func perform(_ viewport: DesktopTranslationViewport, firstFutureIndex: Int, firstFutureTop: CGFloat,
                         visible: [Passage], session: ReaderSession, library: DesktopLibrary, access: Access,
                         token: UUID, navigation: UUID, language: ReadingLanguage,
                         contentsVisible: Bool, contentsChapters: Set<String>) async {
        let variant = session.state.preferences.translationVariant
        func ensureCurrent() throws {
            try Task.checkCancellation()
            guard token == sequence, activation != nil, session.navigationID == navigation,
                  !session.loadingChapter,
                  session.translationSettings.targetLanguage == language, session.state.preferences.viewMode != .source,
                  library.reader === session, library.account?.id == access.identity.ownerID else { throw CancellationError() }
        }
        func missingPassages(_ rows: [Passage], chapter: BookChapter) -> [Unit] {
            rows.compactMap { passage in
                guard session.translations[passage.id]?.text(variant) == nil else { return nil }
                return access.makeUnit(for: passage, chapter: chapter)
            }
        }
        func missingTitle(_ chapter: BookChapter) -> Unit? {
            guard chapter.titleTranslations?[language.rawValue] == nil,
                  library.bundledTranslationTitle(chapter, in: session, language: language) == nil,
                  titleTranslations[chapter.id]?.text(variant) == nil else { return nil }
            return access.makeTitle(for: chapter)
        }
        defer {
            if token == sequence {
                pending.removeAll()
                task = nil
            }
        }
        do {
            try await Task.sleep(for: .milliseconds(90))
            await readCache(for: session, library: library)
            try ensureCurrent()
            let chapterIndex = session.chapterIndex
            let foreground = missingPassages(visible, chapter: session.chapter)
            let privacy = try await access.cloud.accountPrivacy(ownerID: access.identity.ownerID)
            try ensureCurrent()
            guard privacy.permitsReadingAI else {
                problem = String(localized: "Enable Reading AI in account privacy to prepare translations.")
                return
            }
            try await translate(foreground, access: access, session: session, language: language,
                                showProgress: true, ensureCurrent: ensureCurrent)
            let title = missingTitle(session.chapter)
            let outline = session.book.chapters
            let titleTargets = outline.count <= 32 ? outline : outline.filter { contentsChapters.contains($0.id) }
            let otherTitles = titleTargets.filter { $0.id != session.chapter.id }.compactMap(missingTitle)
            if let title {
                try await translate([title], access: access, session: session, language: language,
                                    showProgress: false, ensureCurrent: ensureCurrent)
            }
            if contentsVisible {
                try await translate(otherTitles, access: access, session: session, language: language,
                                    showProgress: false, ensureCurrent: ensureCurrent)
            }

            var bottom = firstFutureTop
            for index in chapterIndex..<session.book.chapters.count where bottom < viewport.height * 6 {
                try ensureCurrent()
                if session.book.chapters[index].passages.isEmpty {
                    guard await session.loadChapterForListening(index) else { break }
                    await readCache(for: session, library: library)
                    try ensureCurrent()
                }
                let chapter = session.book.chapters[index]
                let sameChapter = index == chapterIndex
                if !sameChapter { bottom += 135 }
                let passages = viewport.futurePassages(in: chapter, startingAt: sameChapter ? firstFutureIndex : 0,
                                                       bottom: &bottom, in: session.book, preferences: session.state.preferences)
                try await translate(missingPassages(passages, chapter: chapter), access: access, session: session,
                                    language: language, showProgress: false, ensureCurrent: ensureCurrent)
            }
            if !contentsVisible {
                try await translate(otherTitles, access: access, session: session, language: language,
                                    showProgress: false, ensureCurrent: ensureCurrent)
            }
        } catch is CancellationError { }
        catch {
            guard (try? ensureCurrent()) != nil else { return }
            problem = error.localizedDescription
        }
    }

    private func translate(_ units: [Unit], access: Access, session: ReaderSession, language: ReadingLanguage,
                           showProgress: Bool, ensureCurrent: () throws -> Void) async throws {
        guard !units.isEmpty else { return }
        defer { if (try? ensureCurrent()) != nil, showProgress { pending.removeAll() } }
        for start in stride(from: 0, to: units.count, by: 2) {
            try ensureCurrent()
            let batch = units[start..<min(start + 2, units.count)]
            if showProgress { pending = Set(batch.map(\.localID)) }
            var rows: [CloudJSON] = []
            try await withThrowingTaskGroup(of: (Unit, CloudJSON?).self) { group in
                for unit in batch {
                    group.addTask {
                        do { return (unit, try await Self.generate(unit, access: access, language: language)) }
                        catch let error as CloudRequestError where [409, 413, 422, 429, 502, 503].contains(error.status) {
                            return (unit, nil)
                        }
                    }
                }
                for try await (unit, row) in group {
                    try ensureCurrent()
                    pending.remove(unit.localID)
                    guard let row, row["id"].string == unit.remoteID, row["original"].string == unit.remoteOriginal else { continue }
                    let verified = row["translations"].object.filter {
                        $0.value["sourceVersion"].string == access.identity.contentVersion
                            && ($0.value["targetLanguage"].string ?? "zh") == language.rawValue
                    }
                    var receipt = row.object
                    receipt["translations"] = .object(verified)
                    guard var value = ReadingTranslation(.object(receipt), targetLanguage: language),
                          value.literal != nil || value.interpretive != nil else { continue }
                    value.original = unit.localOriginal
                    if unit.isTitle {
                        titleTranslations[unit.localID] = value
                    } else {
                        if showProgress { revealed.insert(unit.localID) }
                        session.updateTranslations([unit.localID: value])
                    }
                    if unit.isTitle || access.classic != nil {
                        try? await access.cache.store(value, id: unit.localID, isTitle: unit.isTitle,
                                                      identity: access.identity, language: language)
                    } else {
                        rows.append(.object(receipt))
                    }
                }
            }
            try ensureCurrent()
            if !rows.isEmpty { try? await access.storage.cacheCloudPassages(rows, bookID: session.book.id, targetLanguage: language) }
        }
    }

    private nonisolated static func generate(_ unit: Unit, access: Access, language: ReadingLanguage) async throws -> CloudJSON? {
        let requestID = UUID().uuidString.lowercased()
        for attempt in 0...2 {
            do {
                return try await access.cloud.translateReadingUnit(bookID: access.identity.bookID,
                    contentVersion: access.identity.contentVersion, passageID: unit.remoteID,
                    targetLanguage: language, ownerID: access.identity.ownerID, requestID: requestID)
            } catch let error as CloudRequestError where error.status == 429 && attempt < 2 {
                try await Task.sleep(for: .seconds(min(4, max(1, error.retryAfter ?? 1))))
            }
        }
        return nil
    }
}

actor DesktopEditionTranslationCache {
    struct Rows: Codable {
        var passages: [String: ReadingTranslation] = [:]
        var titles: [String: ReadingTranslation] = [:]
    }

    let directory: URL
    init(directory: URL) { self.directory = directory }

    private func file(_ identity: CloudBookIdentity, _ language: ReadingLanguage) throws -> URL {
        let key = try JSONEncoder().encode([identity.ownerID, identity.bookID, identity.contentVersion, language.rawValue])
        return directory.appendingPathComponent(SHA256.hash(data: key).map { String(format: "%02x", $0) }.joined() + ".json")
    }

    func read(identity: CloudBookIdentity, language: ReadingLanguage) -> Rows {
        guard let path = try? file(identity, language),
              let data = try? Data(contentsOf: path),
              let rows = try? JSONDecoder().decode(Rows.self, from: data) else { return Rows() }
        return rows
    }

    func store(_ row: ReadingTranslation, id: String, isTitle: Bool, identity: CloudBookIdentity, language: ReadingLanguage) throws {
        try Task.checkCancellation()
        var rows = read(identity: identity, language: language)
        if isTitle { rows.titles[id] = row } else { rows.passages[id] = row }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(rows).write(to: file(identity, language), options: .atomic)
    }
}
