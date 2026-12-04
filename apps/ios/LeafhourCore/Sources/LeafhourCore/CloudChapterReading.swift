import Foundation

public extension CloudLibraryClient {
    /// A mode change authorizes a translation request without a payment receipt.
    /// The server still checks ownership, the Reading AI grant and billing.
    func translateReadingUnit(bookID: String, contentVersion: String, passageID: String,
                              targetLanguage: ReadingLanguage, ownerID: String, requestID: String) async throws -> CloudJSON {
        let body = try CloudJSON.encode([
            "id": .string(requestID), "passageId": .string(passageID), "contentVersion": .string(contentVersion),
            "targetLanguage": .string(targetLanguage.rawValue), "fillMissing": .bool(true)
        ])
        let path = "/api/library/books/" + CloudJSON.component(bookID) + "/translate"
        let row = try CloudJSON.decode(await data(path: path, method: "POST", body: body, ownerID: ownerID, timeout: 50))
        guard row["id"].string == passageID, row["original"].string != nil else {
            throw CloudRequestError(status: 409, message: "The translation did not match the requested text.")
        }
        return row
    }

    /// Prepare only the chapter needed for first paint. The shelf's resume point
    /// supplies stable IDs without a second metadata request on the opening path.
    func openingReadingCopy(_ remote: CloudShelfBook, ownerID: String,
                            destination: ReadingAnchor? = nil, passageID: String? = nil) async throws -> CloudReadingCopy {
        let generation = try readingDownloadGeneration(ownerID: ownerID)
        let path = "/api/library/books/" + CloudJSON.component(remote.id)
        let resume = destination ?? remote.resume?.anchor
        var query = "?chapterOnly=1&contentVersion=" + CloudJSON.component(remote.contentVersion)
        if let chapter = destination?.chapterID ?? (passageID == nil ? resume?.chapterID : nil) {
            query += "&chapterId=" + CloudJSON.component(chapter)
        }
        if let passage = destination?.passageID ?? passageID ?? resume?.passageID {
            query += "&passageId=" + CloudJSON.component(passage)
        }
        let manifest: CloudJSON
        do {
            manifest = try await readingJSON(path: path + "/reading" + query, ownerID: ownerID)
        } catch let error as CloudRequestError where error.status == 404 || error.status == 405 {
            // Deployments with only the chapter API can open the same way.
            manifest = try await readingJSON(path: path + "/reading-manifest", ownerID: ownerID)
        }
        guard manifest["bookId"].string == remote.id, manifest["contentVersion"].string == remote.contentVersion else {
            throw CloudRequestError(status: 409, message: "书籍已更新，请刷新书房后重新打开。")
        }
        let identity = CloudBookIdentity(ownerID: ownerID, bookID: remote.id, contentVersion: remote.contentVersion,
                                         sourceFormat: manifest["source"]["format"].string ?? "text")
        let withText = Set(manifest["sections"].array.filter { !$0["paragraphs"].array.isEmpty }.compactMap { $0["chapterId"].string })
        let chapters = manifest["chapters"].array
        guard !chapters.isEmpty, chapters.count <= 5_000 else { throw CloudChapterReading.invalidChapter }
        let outline = try chapters.compactMap { chapter -> BookChapter? in
            guard let id = chapter["id"].string, !id.isEmpty else { throw CloudChapterReading.invalidChapter }
            guard manifest["reading"]["chapterOnly"].boolean == true || withText.isEmpty || withText.contains(id) else { return nil }
            return BookChapter(id: id, title: CloudShelfBook.title(chapter["title"]), sourcePath: id, passages: [],
                               translationSourceTitle: chapter["titleOriginal"].string,
                               titleTranslations: chapter["titleTranslations"].object.compactMapValues(\.string))
        }
        guard let first = outline.first, Set(outline.map(\.id)).count == outline.count else {
            throw CloudChapterReading.invalidChapter
        }
        let start = manifest["readingStart"]
        let publisherAnchor = start["chapterId"].string.flatMap { chapter in
            start["passageId"].string.map { ReadingAnchor(chapterID: chapter, passageID: $0) }
        }
        let linked = passageID.flatMap { id in
            manifest["sections"].array.first { $0["paragraphs"].array.contains { $0["id"].string == id } }?["chapterId"].string
                .map { ReadingAnchor(chapterID: $0, passageID: id) }
        }
        if passageID != nil, linked == nil { throw CloudChapterReading.invalidChapter }
        let requested = [destination, linked, remote.resume?.anchor, publisherAnchor].compactMap { $0 }
            .first { anchor in outline.contains { $0.id == anchor.chapterID } }
        if let destination, requested != destination { throw CloudChapterReading.invalidChapter }
        let id = requested?.chapterID ?? first.id
        let response: CloudJSON
        let embedded = manifest["sections"].array.filter { $0["chapterId"].string == id }
        if !embedded.isEmpty, embedded.allSatisfy({ section in
            section["paragraphs"].array.allSatisfy { $0["unloaded"].boolean != true && $0["original"].string != nil }
        }) {
            response = .object(["bookId": .string(remote.id), "contentVersion": .string(remote.contentVersion),
                                "chapterId": .string(id), "sections": .array(embedded)])
        } else {
            response = try await readingChapter(bookID: identity.bookID, chapterID: id,
                                                contentVersion: identity.contentVersion, ownerID: identity.ownerID)
        }
        let parsed = try CloudChapterReading.chapter(response, identity: identity, outline: outline, chapterID: id)
        if let exact = destination ?? linked, !parsed.chapter.passages.contains(where: { $0.id == exact.passageID }) {
            throw CloudChapterReading.invalidChapter
        }
        let anchor = parsed.chapter.passages.first { $0.id == requested?.passageID } ?? parsed.chapter.passages[0]
        let startHint = publisherAnchor.map { CloudReadingStartHint(identity: identity, anchor: $0) }
        let offset = destination == nil && linked == nil && anchor.id == remote.resume?.passageID
            ? (remote.resume?.resolvedOffset(in: anchor) ?? 0) : (destination?.characterOffset ?? 0)
        let openingAnchor = ReadingAnchor(chapterID: id, passageID: anchor.id, characterOffset: offset)
        var metadata = manifest.object
        metadata["sections"] = .array(parsed.sections)
        metadata["reading"] = .object(["partial": .bool(outline.count > 1), "loadedChapters": .array([.string(id)])])
        let bookChapters = outline.map { $0.id == id ? parsed.chapter : $0 }
        try validateReadingDownload(ownerID: ownerID, generation: generation)
        return CloudReadingCopy(identity: identity, title: CloudShelfBook.title(manifest["title"]),
                                author: manifest["author"].string ?? remote.author, chapters: bookChapters,
                                content: try CloudJSON.encode(metadata), readingStart: startHint,
                                usesChapterCache: true, openingAnchor: openingAnchor)
    }
}

enum CloudChapterReading {
    static var invalidChapter: CloudRequestError { CloudRequestError(status: 409, message: "暂时无法核对这章的正文，请重试。") }

    static func chapter(_ value: CloudJSON, identity: CloudBookIdentity, outline: [BookChapter],
                        chapterID: String) throws -> (chapter: BookChapter, sections: [CloudJSON]) {
        guard value["bookId"].string == identity.bookID, value["contentVersion"].string == identity.contentVersion,
              value["chapterId"].string == chapterID, var chapter = outline.first(where: { $0.id == chapterID }) else {
            throw invalidChapter
        }
        let sections = value["sections"].array
        var ids: Set<String> = [], passages: [Passage] = []
        for section in sections {
            guard section["chapterId"].string == chapterID else { throw invalidChapter }
            for row in section["paragraphs"].array {
                guard let id = row["id"].string, !id.isEmpty, let text = row["original"].string,
                      row["unloaded"].boolean != true, ids.insert(id).inserted, ids.count <= 100_000 else {
                    throw invalidChapter
                }
                passages.append(Passage(id: id, text: text, heading: row["source"]["type"].string == "heading"))
            }
        }
        guard !passages.isEmpty else { throw invalidChapter }
        chapter.passages = passages
        return (chapter, sections)
    }
}

/// Coalesce the current reader's user navigation and one-chapter lookahead.
public actor CloudChapterLoader {
    private let client: CloudLibraryClient
    private let library: OfflineLibrary
    private let book: LocalBook
    private var pending: [String: (id: UUID, task: Task<LocalBook, Error>)] = [:]

    public init(client: CloudLibraryClient, library: OfflineLibrary, book: LocalBook) {
        self.client = client
        self.library = library
        self.book = book
    }

    func load(_ chapterID: String) async throws -> LocalBook {
        try Task.checkCancellation()
        if let job = pending[chapterID], !job.task.isCancelled { return try await job.task.value }
        guard let identity = book.cloud else { throw CloudChapterReading.invalidChapter }
        let task = Task {
            let cached = try await library.book(book.id)
            guard cached.cloud == identity else { throw CloudChapterReading.invalidChapter }
            if cached.chapters.contains(where: { $0.id == chapterID && !$0.passages.isEmpty }) { return cached }
            let generation = try await client.readingDownloadGeneration(ownerID: identity.ownerID)
            let value = try await client.readingChapter(bookID: identity.bookID, chapterID: chapterID,
                                                        contentVersion: identity.contentVersion, ownerID: identity.ownerID)
            try Task.checkCancellation()
            try await client.validateReadingDownload(ownerID: identity.ownerID, generation: generation)
            return try await library.cacheReadingChapter(value, bookID: book.id, chapterID: chapterID, identity: identity)
        }
        let id = UUID()
        pending[chapterID] = (id, task)
        defer { if pending[chapterID]?.id == id { pending[chapterID] = nil } }
        return try await task.value
    }

    func translations() async throws -> [String: ReadingTranslation] {
        try await library.readingTranslations(bookID: book.id)
    }

    public func cancel(except chapterID: String? = nil) {
        guard !Task.isCancelled else { return }
        for (key, job) in pending where key != chapterID { job.task.cancel() }
    }
}
