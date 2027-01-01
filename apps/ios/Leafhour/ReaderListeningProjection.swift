import Foundation
import Observation
import LeafhourCore

/// A cheap request identity. A SwiftUI body may compare this value repeatedly;
/// source hashing, sentence tokenization and chapter searches belong to prepare.
struct ReaderListeningProjectionRequest: Sendable {
    struct Key: Equatable, Sendable {
        let sessionID: ObjectIdentifier
        let sourceVersion: String
        let chapterIndex: Int
        let requestedChapterID: String?
        let playbackLayer: String?
        let viewMode: ReaderViewMode
        let translationVariant: ReaderTranslationVariant
        let contentRevision: Int
        let savedPosition: ReaderListeningPosition?
        let viewport: ReadingAnchor?
        let independentResume: Bool
    }
    let key: Key
    let book: LocalBook
    let original: URL
    let translations: [String: ReadingTranslation]

    @MainActor init(session: ReaderSession, speech: ReaderSpeech, browsingChapterID: String?, forceOriginal: Bool = false) {
        let hasPlayback = speech.playing || speech.paused
        let independent = speech.prefersIndependentListeningResume
        let mayResume = !forceOriginal && !hasPlayback && browsingChapterID == nil && (speech.allowsPositionResume || independent)
        key = Key(sessionID: ObjectIdentifier(session), sourceVersion: session.book.sourceVersion,
            chapterIndex: session.chapterIndex,
            requestedChapterID: browsingChapterID ?? (hasPlayback ? speech.chapterID : nil),
            playbackLayer: forceOriginal ? "original" : hasPlayback ? speech.requestedLayer : (mayResume && independent ? session.state.listeningPosition?.layer : nil),
            viewMode: session.state.preferences.viewMode, translationVariant: session.state.preferences.translationVariant,
            contentRevision: session.contentRevision,
            savedPosition: mayResume ? session.state.listeningPosition : nil,
            viewport: mayResume ? session.currentAnchor : nil, independentResume: independent)
        book = session.book; original = session.original; translations = session.translations
    }
}

struct ReaderListeningPreparedChapter: Sendable {
    let chapterIndex: Int
    let passageIndices: [Int]
    let previousChapterID: String?
    let nextChapterID: String?
    let resumePosition: ReaderListeningPosition?
    let variant: ReaderTranslationVariant?
    let markdown: MarkdownChapterDocument?
}

/// Only a current, visible request can publish. Retaining the last completed
/// projection makes a quick reading/listening round trip reuse its parsed text.
@MainActor @Observable final class ReaderListeningProjection {
    private(set) var rows: [ReaderListeningPassage] = []
    private(set) var chapterIndex: Int?
    private(set) var previousChapterID: String?
    private(set) var nextChapterID: String?
    private(set) var resumePosition: ReaderListeningPosition?
    private(set) var hasProjection = false
    private var preparedKey: ReaderListeningProjectionRequest.Key?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var task: Task<ReaderListeningPreparedChapter?, Never>?
    @ObservationIgnored private var knownChapters: [String: Int] = [:]
    @ObservationIgnored private var owner: ObjectIdentifier?
    typealias Preparation = @Sendable (ReaderListeningProjectionRequest, [String: Int]) async -> ReaderListeningPreparedChapter?
    @ObservationIgnored private let preparation: Preparation

    init(preparation: @escaping Preparation = { request, known in
        await ReaderListeningProjection.prepare(request, knownChapters: known)
    }) { self.preparation = preparation }

    func isCurrent(_ key: ReaderListeningProjectionRequest.Key) -> Bool { preparedKey == key }

    func project(_ request: ReaderListeningProjectionRequest) async {
        if preparedKey == request.key { cancel(); return }
        cancel()
        if owner != request.key.sessionID {
            owner = request.key.sessionID; knownChapters = [:]
            rows = []; chapterIndex = nil; previousChapterID = nil; nextChapterID = nil
            resumePosition = nil; hasProjection = false; preparedKey = nil
        }
        let marker = generation, prepare = preparation, known = knownChapters
        let worker = Task.detached(priority: .userInitiated) { await prepare(request, known) }
        task = worker
        let prepared = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled, !worker.isCancelled, generation == marker, owner == request.key.sessionID,
              let prepared, request.book.chapters.indices.contains(prepared.chapterIndex) else { return }
        let chapter = request.book.chapters[prepared.chapterIndex]
        knownChapters[chapter.id] = prepared.chapterIndex
        rows = prepared.passageIndices.map { index in
            ReaderListeningPassage(chapterID: chapter.id, passage: chapter.passages[index], variant: prepared.variant,
                translation: request.translations[chapter.passages[index].id], comparisonVariant: request.key.translationVariant,
                markdownDocument: prepared.markdown, passageIndex: index)
        }
        chapterIndex = prepared.chapterIndex
        previousChapterID = prepared.previousChapterID; nextChapterID = prepared.nextChapterID
        resumePosition = prepared.resumePosition
        hasProjection = true; preparedKey = request.key; task = nil
    }

    func cancel() { generation = UUID(); task?.cancel(); task = nil }

    nonisolated static func prepare(_ request: ReaderListeningProjectionRequest, knownChapters: [String: Int]) async -> ReaderListeningPreparedChapter? {
        guard !Task.isCancelled, request.book.chapters.indices.contains(request.key.chapterIndex) else { return nil }
        let key = request.key, book = request.book
        func index(of id: String) -> Int? {
            if book.chapters[key.chapterIndex].id == id { return key.chapterIndex }
            if let index = knownChapters[id], book.chapters.indices.contains(index), book.chapters[index].id == id { return index }
            return book.chapters.firstIndex { $0.id == id }
        }
        var resume: ReaderListeningPosition?
        if let saved = key.savedPosition, saved.sourceVersion == key.sourceVersion, (key.independentResume || saved.viewport == key.viewport),
           saved.layer == "original" || (key.independentResume && ReaderTranslationVariant(rawValue: saved.layer) != nil) || (key.viewMode != .source && saved.layer == key.translationVariant.rawValue),
           let chapterIndex = index(of: saved.chapterID),
           let passage = book.chapters[chapterIndex].passages.first(where: { $0.id == saved.passageID }) {
            let variant: ReaderTranslationVariant? = key.independentResume ? ReaderTranslationVariant(rawValue: saved.layer)
                : key.viewMode == .source || (key.viewMode == .parallel && saved.layer == "original") ? nil : key.translationVariant
            let content = ReaderSpeechContent(chapterID: saved.chapterID, passage: passage, variant: variant, translation: request.translations[passage.id])
            if content.layer == saved.layer, content.fingerprint == saved.textFingerprint,
               (0...content.source.utf16.count).contains(saved.utf16Offset) { resume = saved }
        }
        guard !Task.isCancelled else { return nil }
        // Resolve the target once, outside any chapter-search predicate. The
        // old predicate rehashed and tokenized the saved paragraph per chapter.
        let targetID = key.requestedChapterID ?? resume?.chapterID
        let chapterIndex = targetID.flatMap { index(of: $0) } ?? key.chapterIndex
        let chapter = book.chapters[chapterIndex]
        let originalLayer = key.playbackLayer.map { $0 == "original" } ?? (key.viewMode == .source)
        let usesMarkdown = book.rendersMarkdown && (originalLayer || !chapter.passages.contains { request.translations[$0.id]?.text(key.translationVariant) != nil })
        let markdown: MarkdownChapterDocument?
        if usesMarkdown {
            let retained: String?
            if MarkdownChapterDocument.canUseRetainedSource(for: book) {
                retained = (try? String(contentsOf: request.original, encoding: .utf8)) ?? (try? String(contentsOf: request.original, encoding: .utf16))
            } else { retained = nil }
            guard !Task.isCancelled else { return nil }
            markdown = MarkdownChapterDocument(book: book, chapter: chapter, retainedSource: retained)
        } else { markdown = nil }
        var indices: [Int] = []
        for (index, passage) in chapter.passages.enumerated() {
            guard !Task.isCancelled else { return nil }
            if passage.resourcePath == nil, !passage.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { indices.append(index) }
        }
        func adjacentChapter(_ delta: Int) -> String? {
            var index = chapterIndex + delta
            while book.chapters.indices.contains(index), !Task.isCancelled {
                let chapter = book.chapters[index]
                if chapter.passages.contains(where: { $0.resourcePath == nil && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { return chapter.id }
                index += delta
            }
            return nil
        }
        let previous = adjacentChapter(-1), next = adjacentChapter(1)
        guard !Task.isCancelled else { return nil }
        let variant: ReaderTranslationVariant?
        if let layer = key.playbackLayer { variant = ReaderTranslationVariant(rawValue: layer) }
        else if let resume { variant = ReaderTranslationVariant(rawValue: resume.layer) }
        else { variant = key.viewMode == .translation ? key.translationVariant : nil }
        return ReaderListeningPreparedChapter(chapterIndex: chapterIndex, passageIndices: indices,
            previousChapterID: previous, nextChapterID: next,
            resumePosition: resume, variant: variant, markdown: markdown)
    }

    deinit { task?.cancel() }
}
