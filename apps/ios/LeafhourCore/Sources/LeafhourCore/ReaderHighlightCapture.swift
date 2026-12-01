import Foundation

/// Account record for an exact selection. Layout positions are never sent as text offsets.
public struct ReaderHighlightCapture: Encodable, Equatable, Sendable {
    public struct Part: Codable, Equatable, Sendable {
        public let passageId: String
        public let language: String
        public let variant: String
        public let start: Int
        public let end: Int
        public let text: String
        public let targetLanguage: String?
    }

    public let id: String
    public let bookId: String
    public let contentVersion: String
    public let chapterId: String
    public let parts: [Part]

    public enum CaptureError: Error { case invalidSelection }

    public init(id: UUID, identity: CloudBookIdentity, chapter: BookChapter, quotes: [SelectedQuote],
                translations: [String: ReadingTranslation], targetLanguage: ReadingLanguage) throws {
        self.id = id.uuidString.lowercased()
        bookId = identity.bookID
        contentVersion = identity.contentVersion
        chapterId = chapter.id
        guard (1...8).contains(quotes.count), let first = quotes.first else { throw CaptureError.invalidSelection }
        let isTranslation = first.origin == "translation"
        var previous = -1
        var size = 2 * (quotes.count - 1)
        var captured: [Part] = []
        for quote in quotes {
            let anchor = quote.anchor
            guard anchor.chapterID == chapter.id, (quote.origin == "translation") == isTranslation,
                  let index = chapter.passages.firstIndex(where: { $0.id == anchor.passageID }),
                  index > previous, chapter.passages[index].resourcePath == nil else { throw CaptureError.invalidSelection }
            let original = chapter.passages[index].text
            let source: String, value: String, start: Int, variant: String
            if isTranslation {
                guard let selectedVariant = quote.variant.flatMap(ReaderTranslationVariant.init(rawValue:)),
                      let translation = translations[anchor.passageID], translation.original.utf16.elementsEqual(original.utf16),
                      (translation.targetLanguage ?? .zh) == targetLanguage, let text = translation.text(selectedVariant),
                      let offset = quote.translationOffset else { throw CaptureError.invalidSelection }
                source = text
                value = quote.text
                start = offset
                variant = selectedVariant.rawValue
            } else {
                let offsets = SourceTextOffsets(original)
                guard (0...offsets.scalarCount).contains(anchor.characterOffset) else { throw CaptureError.invalidSelection }
                source = original
                value = quote.sourceText ?? quote.text
                start = offsets.utf16Offset(forScalarOffset: anchor.characterOffset)
                variant = ReaderTranslationVariant.interpretive.rawValue
            }
            let length = value.utf16.count
            let units = source.utf16
            guard length > 0, (0...units.count).contains(start), length <= units.count - start else {
                throw CaptureError.invalidSelection
            }
            let begin = units.index(units.startIndex, offsetBy: start)
            let end = units.index(begin, offsetBy: length)
            guard units[begin..<end].elementsEqual(value.utf16) else { throw CaptureError.invalidSelection }
            size += length
            guard size <= 4000 else { throw CaptureError.invalidSelection }
            captured.append(.init(passageId: anchor.passageID, language: isTranslation ? "zh" : "en", variant: variant,
                                  start: start, end: start + length, text: value,
                                  targetLanguage: isTranslation && targetLanguage != .zh ? targetLanguage.rawValue : nil))
            previous = index
        }
        parts = captured
    }

    public func matchesSelection(_ other: Self) -> Bool {
        bookId == other.bookId && contentVersion == other.contentVersion && chapterId == other.chapterId && parts == other.parts
    }
}

public struct ReaderHighlightReceipt: Decodable, Equatable, Sendable {
    public let id: String
    public let bookId: String
    public let contentVersion: String
    public let chapterId: String
    public let parts: [ReaderHighlightCapture.Part]
    public let deletedAt: String?
}

extension CloudLibraryClient {
    public func saveReaderHighlight(_ capture: ReaderHighlightCapture, ownerID: String) async throws -> ReaderHighlightReceipt {
        let id = capture.bookId
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        guard !id.isEmpty, id.utf8.count <= 128, id.unicodeScalars.allSatisfy(allowed.contains) else {
            throw ReaderHighlightCapture.CaptureError.invalidSelection
        }
        let path = "/api/library/books/" + id + "/highlights"
        let result = try await data(path: path, method: "POST", body: JSONEncoder().encode(capture), ownerID: ownerID)
        let receipt = try JSONDecoder().decode(ReaderHighlightReceipt.self, from: result)
        guard !receipt.id.isEmpty, receipt.bookId == capture.bookId, receipt.contentVersion == capture.contentVersion,
              receipt.chapterId == capture.chapterId, receipt.parts == capture.parts else {
            throw CloudRequestError(status: 502, message: InterfaceCopy.text("无法确认原句已保存。"))
        }
        return receipt
    }
}
