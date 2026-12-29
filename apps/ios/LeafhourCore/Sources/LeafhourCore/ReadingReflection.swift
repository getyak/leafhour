import Foundation

/// The source is a snapshot. It may survive a removed book or a later edition.
/// Never use an AI excerpt as the reader's first entry.
public struct ReadingReflection: Codable, Equatable, Identifiable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        public let text: String
        public let origin: String
        public let createdAt: String
    }

    public let id: String
    public let bookId: String
    public let contentVersion: String
    public let passageId: String?
    public let sourceKind: String
    public let sourceId: String?
    public let excerpt: String?
    public let question: String?
    public let sourceLayer: String?
    public let quote: String?
    public let text: String
    public let origin: String
    public let createdAt: String
    public internal(set) var updatedAt: String
    public internal(set) var revisit: Bool
    public internal(set) var entries: [Entry]

    public var history: [Entry] {
        text.isEmpty ? entries : [Entry(id: id, text: text, origin: origin, createdAt: createdAt)] + entries
    }
    public func matches(_ query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || ([question ?? "", excerpt ?? "", quote ?? ""] + history.map(\.text)).contains {
            $0.localizedStandardContains(term)
        }
    }
}

/// A draft keeps its UUID through local save and any ambiguous network retries.
public struct ReflectionMutation: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let action: String
    public var text: String
    public private(set) var reflectionId: String?
    public private(set) var bookId: String?
    public private(set) var contentVersion: String?
    public private(set) var passageId: String?
    public private(set) var sourceKind: String?
    public private(set) var sourceId: String?
    public private(set) var excerpt: String?
    public private(set) var question: String?
    public private(set) var sourceLayer: String?
    public private(set) var quote: String?
    public private(set) var revisit: Bool?

    public static func create(id: String = UUID().uuidString.lowercased(), bookId: String, contentVersion: String,
                              passageId: String? = nil, sourceKind: String, sourceId: String? = nil,
                              excerpt: String? = nil, question: String? = nil, sourceLayer: String? = nil,
                              quote: String? = nil, text: String, revisit: Bool = true) -> Self {
        Self(id: id, action: "create", text: text, bookId: bookId, contentVersion: contentVersion,
             passageId: passageId, sourceKind: sourceKind, sourceId: sourceId, excerpt: excerpt, question: question,
             sourceLayer: sourceLayer, quote: quote, revisit: revisit)
    }
    public static func append(id: String = UUID().uuidString.lowercased(), reflectionId: String, text: String, bookId: String? = nil) -> Self {
        Self(id: id, action: "append", text: text, reflectionId: reflectionId, bookId: bookId)
    }
    public static func revisit(id: String = UUID().uuidString.lowercased(), reflectionId: String, revisit: Bool, bookId: String? = nil) -> Self {
        Self(id: id, action: "revisit", text: "", reflectionId: reflectionId, bookId: bookId, revisit: revisit)
    }
    public static func excerpt(_ text: String) -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        guard clean.utf16.count > 12_000 else { return clean }
        var count = 0
        return String(clean.prefix { character in
            count += character.utf16.count
            return count <= 12_000
        })
    }

    var target: String { reflectionId ?? id }
    func confirms(_ item: ReadingReflection) -> Bool {
        guard item.id == target, bookId == nil || bookId == item.bookId else { return false }
        switch action {
        case "create":
            return item.contentVersion == contentVersion && item.sourceKind == sourceKind &&
                item.sourceId == sourceId && item.passageId == passageId &&
                item.text == text && item.origin == "user" && item.excerpt == excerpt && item.question == question &&
                item.sourceLayer == sourceLayer && item.quote == quote
        case "append":
            return item.entries.contains { $0.id == id && $0.text == text && $0.origin == "user" }
        case "revisit": return item.revisit == revisit
        default: return false
        }
    }
}

private struct ReflectionListResponse: Decodable { let items: [ReadingReflection] }
private struct ReflectionResponse: Decodable { let item: ReadingReflection }

public extension CloudLibraryClient {
    func addToShelf(bookID: String, ownerID: String) async throws -> Int {
        let response = try CloudJSON.decode(await data(path: "/api/library/shelf/add", method: "POST",
            body: CloudJSON.encode(["bookId": .string(bookID)]), ownerID: ownerID))
        guard response["bookId"].string == bookID, response["inMyShelf"].boolean == true,
              let revision = response["shelfRevision"].number, revision >= 0, revision.rounded() == revision,
              revision < 9_007_199_254_740_991 else { throw LibraryError.invalid("添加书籍的回执无法核对。") }
        return Int(revision)
    }

    func reflections(ownerID: String, bookID: String? = nil) async throws -> [ReadingReflection] {
        let path = "/api/library/reflections" + (bookID.map { "?bookId=" + CloudJSON.component($0) } ?? "")
        let items = try JSONDecoder().decode(ReflectionListResponse.self, from: await data(path: path, ownerID: ownerID)).items
        guard Set(items.map(\.id)).count == items.count,
              items.allSatisfy({ bookID == nil || $0.bookId == bookID }) else { throw LibraryError.invalid("思考记录与书籍不符。") }
        return items
    }

    func saveReflection(_ mutation: ReflectionMutation, ownerID: String) async throws -> ReadingReflection {
        var payload = try CloudJSON.decode(JSONEncoder().encode(mutation)).object
        if mutation.action == "revisit" { payload["text"] = nil }
        let bytes = try await data(path: "/api/library/reflections", method: "POST", body: CloudJSON.encode(payload), ownerID: ownerID)
        let item = try JSONDecoder().decode(ReflectionResponse.self, from: bytes).item
        guard mutation.confirms(item) else { throw LibraryError.invalid("思考记录回执无法核对，待同步内容仍保留。") }
        return item
    }
}
