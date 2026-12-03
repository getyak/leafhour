import Foundation
import CryptoKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Content links are intents, never instructions to fetch a supplied URL with an account cookie.
public enum NativeBookLink: Equatable, Sendable, Identifiable {
    case gift(String)
    case read(bookID: String, passageID: String?, contentVersion: String? = nil)
    public var id: String {
        switch self { case .gift(let token): return "gift:" + token; case .read(let id, let passage, let version): return "read:" + id + ":" + (passage ?? "") + ":" + (version ?? "") }
    }
    public init(_ url: URL, origin: URL = URL(string: "https://leafhour.com")!) throws {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), url.user == nil, url.password == nil,
              parts.fragment == nil, url.absoluteString.utf8.count <= 2048 else { throw Self.invalid() }
        let isCustom = parts.scheme?.lowercased() == "leafhour"
        if isCustom {
            guard parts.port == nil else { throw Self.invalid() }
        } else {
            guard parts.scheme == "https", parts.host?.lowercased() == origin.host?.lowercased(),
                  parts.port == origin.port, origin.scheme == "https" else { throw Self.invalid() }
        }
        let path = isCustom ? "/" + (parts.host ?? "") + parts.percentEncodedPath : parts.percentEncodedPath
        let query = parts.queryItems ?? []
        guard Set(query.map(\.name)).count == query.count,
              query.allSatisfy({ ["ui", "book", "passage", "contentVersion", "layer"].contains($0.name) }),
              query.first(where: { $0.name == "ui" }).map({ ["en", "zh-Hans", "zh-Hant", "ja"].contains($0.value ?? "") }) ?? true else { throw Self.invalid() }
        if path.hasPrefix("/gift/") {
            let token = String(path.dropFirst(6))
            guard Self.isGiftToken(token), query.allSatisfy({ $0.name == "ui" }) else { throw Self.invalid() }
            self = .gift(token)
        } else if path == "/read" {
            guard let book = query.first(where: { $0.name == "book" })?.value, Self.isContentID(book) else { throw Self.invalid() }
            let passage = query.first(where: { $0.name == "passage" })?.value
            guard query.first(where: { $0.name == "passage" }) == nil || passage.map(Self.isPassageID) == true else { throw Self.invalid() }
            let version = query.first(where: { $0.name == "contentVersion" })?.value
            guard query.first(where: { $0.name == "contentVersion" }) == nil || version.map(Self.isContentVersion) == true,
                  query.first(where: { $0.name == "layer" }).map({ $0.value == "original" }) ?? true,
                  (version == nil && !query.contains(where: { $0.name == "layer" })) || passage != nil else { throw Self.invalid() }
            self = .read(bookID: book, passageID: passage, contentVersion: version)
        } else { throw Self.invalid() }
    }
    public static func isGiftToken(_ value: String) -> Bool { value.utf8.count == 43 && value.utf8.allSatisfy(isIDByte) }
    public static func isContentID(_ value: String) -> Bool { !value.isEmpty && value.utf8.count <= 128 && value.utf8.allSatisfy(isIDByte) }
    public static func isPassageID(_ value: String) -> Bool { !value.isEmpty && value.utf8.count <= 256 && value.utf8.allSatisfy { isIDByte($0) || $0 == 46 || $0 == 58 } }
    public static func isContentVersion(_ value: String) -> Bool { !value.isEmpty && value.utf8.count <= 256 && !value.unicodeScalars.contains { $0.value < 32 || $0.value == 127 } }
    private static func isIDByte(_ byte: UInt8) -> Bool { (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 45 || byte == 95 }
    private static func invalid() -> LibraryError { .invalid("此链接无法在书房中导入。请使用 Leafhour 赠书链接或支持的书籍文件。") }
}

public extension CloudShelfBook {
    func publicReadingURL(origin: URL = URL(string: "https://leafhour.com")!, passageID: String? = nil) -> URL? {
        guard visibility == "public", NativeBookLink.isContentID(id), origin.scheme == "https", origin.user == nil, origin.password == nil,
              passageID == nil || NativeBookLink.isContentID(passageID!) else { return nil }
        var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false)
        parts?.path = "/read"; parts?.fragment = nil
        parts?.queryItems = [URLQueryItem(name: "book", value: id)] + (passageID.map { [URLQueryItem(name: "passage", value: $0)] } ?? [])
        return parts?.url
    }
}

public struct BookGiftQuote: Sendable {
    public let text: String
    public let chapterTitle: String
    public let isAISelected: Bool
    fileprivate let receipt: String?

    fileprivate init(json: CloudJSON, requireReceipt: Bool = false) throws {
        let receipt = json["receipt"].string
        guard let text = json["text"].string, !text.isEmpty, text.unicodeScalars.count <= 240,
              text == text.trimmingCharacters(in: .whitespacesAndNewlines), !BookGift.hasControlCharacters(text),
              let chapterTitle = json["chapterTitle"].string, chapterTitle.utf16.count <= 200,
              let selection = json["selection"].string, ["ai-selected", "original-excerpt"].contains(selection),
              !requireReceipt || receipt?.range(of: #"^[A-Za-z0-9_-]{32}$"#, options: .regularExpression) != nil else {
            throw LibraryError.invalid("赠书摘录无法核对，请重新选取。")
        }
        self.text = text
        self.chapterTitle = chapterTitle
        self.isAISelected = selection == "ai-selected"
        self.receipt = requireReceipt ? receipt : nil
    }
}

/// A bounded projection of the existing Web gift. It cannot contain notes or a book manifest.
public struct BookGift: Identifiable, Sendable {
    public let token: String
    public let bookID: String
    public let title: String
    public let author: String
    public let description: String
    public let publicRead: Bool
    public let sender: String
    public let message: String
    public let recipient: String
    public let quote: BookGiftQuote?
    public let createdAt: Date?
    public let revoked: Bool
    public let includeTranslations: Bool
    public var id: String { token }
    public init(json: CloudJSON) throws {
        guard let token = json["token"].string, NativeBookLink.isGiftToken(token),
              let book = json["bookId"].string, NativeBookLink.isContentID(book),
              json["shareUrl"].string == nil || json["shareUrl"].string == "/gift/" + token,
              case .bool(let includes) = json["includeTranslations"] else { throw LibraryError.invalid("赠书回执无法核对，请重新打开链接。") }
        let title = CloudShelfBook.title(json["title"])
        guard title.utf8.count <= 4096 else { throw LibraryError.invalid("赠书书名较长，暂时无法显示。") }
        self.token = token; bookID = book; self.title = title; includeTranslations = includes
        author = String((json["author"].string ?? "").prefix(500))
        description = String((json["description"].string ?? "").prefix(2000))
        publicRead = json["readUrl"].string == "/read?book=" + CloudJSON.component(book)
        sender = String((json["sender"].string ?? "一位读者").prefix(200))
        message = String((json["message"].string ?? "").prefix(500))
        recipient = String((json["recipient"].string ?? "").prefix(80))
        quote = try? BookGiftQuote(json: json["quote"])
        createdAt = json["createdAt"].string.flatMap { try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) }
        revoked = json["revoked"] == .bool(true)
    }
    public static func validDraft(recipient: String, message: String) -> Bool {
        recipient.utf16.count <= 80 && message.utf16.count <= 500 && !hasControlCharacters(recipient + message)
    }

    fileprivate static func hasControlCharacters(_ value: String) -> Bool {
        value.unicodeScalars.contains { $0.value < 32 && ![9, 10, 13].contains($0.value) }
    }

    public func url(origin: URL = URL(string: "https://leafhour.com")!) -> URL {
        var parts = URLComponents(url: origin, resolvingAgainstBaseURL: false)!
        parts.path = "/gift/" + token; parts.query = nil; parts.fragment = nil
        return parts.url!
    }
}

public struct AcceptedBookGift: Sendable {
    public let bookID: String
    public let alreadyOwned: Bool
}

public extension CloudLibraryClient {
    /// Archiving affects shelf presentation; the content service remains the access authority.
    func readableBook(bookID: String, ownerID: String) async throws -> CloudShelfBook {
        guard NativeBookLink.isContentID(bookID) else { throw LibraryError.invalid("书籍链接无效。") }
        let value = try CloudJSON.decode(await data(path: "/api/library/books/" + CloudJSON.component(bookID) + "/reading-manifest", ownerID: ownerID))
        guard let book = CloudShelfBook(json: value), book.id == bookID else { throw LibraryError.invalid("书籍来源无法核对，请重新打开分享链接。") }
        return book
    }
    func bookGiftSession(ownerID: String) throws -> UUID {
        try readingDownloadGeneration(ownerID: ownerID)
    }

    func validateBookGiftSession(ownerID: String, session: UUID) throws {
        try validateReadingDownload(ownerID: ownerID, generation: session)
    }

    func createBookGift(bookID: String, ownerID: String, includeTranslations: Bool, message: String = "",
                        recipient: String = "", quote: BookGiftQuote? = nil, session: UUID? = nil) async throws -> BookGift {
        if let session { try validateBookGiftSession(ownerID: ownerID, session: session) }
        guard NativeBookLink.isContentID(bookID), BookGift.validDraft(recipient: recipient, message: message),
              quote == nil || quote?.receipt != nil else { throw LibraryError.invalid("书籍或赠书留言无效。") }
        let recipient = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: CloudJSON] = ["includeTranslations": .bool(includeTranslations), "message": .string(message), "recipient": .string(recipient)]
        if let receipt = quote?.receipt { body["quoteReceipt"] = .string(receipt) }
        let value = try CloudJSON.decode(await data(path: "/api/library/books/" + CloudJSON.component(bookID) + "/gifts", method: "POST",
            body: CloudJSON.encode(body), ownerID: ownerID, timeout: 120))
        let gift = try BookGift(json: value)
        guard gift.bookID == bookID, gift.includeTranslations == includeTranslations, gift.message == message, gift.recipient == recipient,
              gift.quote?.text == quote?.text, gift.quote?.chapterTitle == quote?.chapterTitle, gift.quote?.isAISelected == quote?.isAISelected,
              value["shareUrl"].string == "/gift/" + gift.token else {
            throw LibraryError.invalid("分享回执与预览范围不一致，请在已送记录中核对。")
        }
        return gift
    }

    func prepareBookGiftQuote(bookID: String, ownerID: String, contentVersion: String? = nil, session: UUID? = nil) async throws -> BookGiftQuote? {
        if let session { try validateBookGiftSession(ownerID: ownerID, session: session) }
        guard NativeBookLink.isContentID(bookID) else { throw LibraryError.invalid("书籍链接无效。") }
        let value = try CloudJSON.decode(await data(path: "/api/library/books/" + CloudJSON.component(bookID) + "/gift-quote",
            method: "POST", body: CloudJSON.encode([:]), ownerID: ownerID))
        guard value["kind"].string == "marginalia-gift-quote", value["schemaVersion"].number == 1,
              value["bookId"].string == bookID, let version = value["contentVersion"].string,
              contentVersion == nil || version == contentVersion else { throw LibraryError.invalid("书籍版本已变更，请重新打开赠书。") }
        guard value["quote"] != .null else { return nil }
        return try BookGiftQuote(json: value["quote"], requireReceipt: true)
    }

    func sentBookGifts(bookID: String, ownerID: String, session: UUID? = nil) async throws -> [BookGift] {
        if let session { try validateBookGiftSession(ownerID: ownerID, session: session) }
        guard NativeBookLink.isContentID(bookID) else { throw LibraryError.invalid("书籍链接无效。") }
        let value = try CloudJSON.decode(await data(path: "/api/library/books/" + CloudJSON.component(bookID) + "/gifts", ownerID: ownerID))
        guard case .array(let rows) = value["gifts"] else { throw LibraryError.invalid("已送记录暂时无法读取。") }
        return try rows.map {
            let gift = try BookGift(json: $0)
            guard gift.bookID == bookID else { throw LibraryError.invalid("已送记录与当前书籍无法对应。") }
            return gift
        }
    }

    func bookGift(token: String) async throws -> BookGift {
        let transport = giftTransport()
        defer { transport.invalidateAndCancel() }
        let value = try await publicGiftJSON(token: token, transport: transport)
        let gift = try BookGift(json: value)
        guard gift.token == token else { throw LibraryError.invalid("赠书链接与预览无法对应。") }
        return gift
    }

    func downloadGiftPackage(token: String, onProgress: @Sendable (Double) async -> Void) async throws -> Data {
        let transport = giftTransport()
        defer { transport.invalidateAndCancel() }
        let invalid = LibraryError.invalid("阅读包校验未通过，请重新下载。")
        var package = Data()
        var snapshot: String?
        var total: Int?
        for _ in 0..<32 {
            var query = [URLQueryItem(name: "offset", value: String(package.count))]
            if let snapshot { query.append(URLQueryItem(name: "snapshot", value: snapshot)) }
            let part = try await publicGiftJSON(token: token, transport: transport, packageQuery: query)
            guard part["kind"].string == "marginalia-book-gift-part", part["schemaVersion"].number == 1,
                  part["offset"].number == Double(package.count),
                  let byteCount = part["totalBytes"].number, (1...20 * 1024 * 1024).contains(byteCount),
                  byteCount.rounded() == byteCount, total == nil || total == Int(byteCount),
                  let digest = part["snapshot"].string, digest.utf8.count == 64,
                  digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  snapshot == nil || snapshot == digest,
                  let base64 = part["data"].string, base64.utf8.count <= 1_000_000,
                  let bytes = Data(base64Encoded: base64), bytes.base64EncodedString() == base64,
                  (1...700 * 1024).contains(bytes.count),
                  Self.giftPackageDigest(bytes) == part["sha256"].string else { throw invalid }
            let end = package.count + bytes.count
            guard end <= Int(byteCount),
                  part["nextOffset"] == (end < Int(byteCount) ? .number(Double(end)) : .null) else { throw invalid }
            snapshot = digest
            total = Int(byteCount)
            package.append(bytes)
            await onProgress(Double(end) / byteCount)
            if end == total {
                try Task.checkCancellation()
                guard Self.giftPackageDigest(package) == digest,
                      let document = try? CloudJSON.decode(package), document["kind"].string == "marginalia-library",
                      document["schemaVersion"].number == 1, document["books"].array.count == 1 else { throw invalid }
                return package
            }
        }
        throw invalid
    }

    // The same public transport serves letter previews and reading-package exports.
    // Neither path forwards the current account cookie, even if the app is signed in.
    private func giftTransport() -> URLSession {
        URLSession(configuration: publicPreviewConfiguration.copy() as! URLSessionConfiguration,
                   delegate: BookGiftRedirectPolicy(), delegateQueue: nil)
    }

    private func publicGiftJSON(token: String, transport: URLSession, packageQuery: [URLQueryItem]? = nil) async throws -> CloudJSON {
        guard NativeBookLink.isGiftToken(token), baseURL.scheme == "https" || ["localhost", "127.0.0.1"].contains(baseURL.host ?? ""),
              var parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw LibraryError.invalid("赠书链接无效。")
        }
        parts.path = "/api/book-gifts/" + token + (packageQuery == nil ? "" : "/download-part")
        parts.queryItems = packageQuery
        parts.fragment = nil
        var request = URLRequest(url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await transport.data(for: request)
        try Task.checkCancellation()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 502
        guard status == 200 else {
            throw CloudRequestError(status: status, message: "赠书信已收回，或暂时无法打开。可稍后重试。")
        }
        guard bytes.count <= (packageQuery == nil ? 64 * 1024 : 1_024_000) else {
            throw LibraryError.invalid("赠书内容较大，请在网页中查看。")
        }
        return try CloudJSON.decode(bytes)
    }

    private static func giftPackageDigest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    func acceptBookGift(token: String, ownerID: String) async throws -> AcceptedBookGift {
        guard NativeBookLink.isGiftToken(token) else { throw LibraryError.invalid("赠书链接无效。") }
        let value = try CloudJSON.decode(await data(path: "/api/book-gifts/" + token + "/accept", method: "POST", body: CloudJSON.encode([:]), ownerID: ownerID))
        guard let book = value["bookId"].string, NativeBookLink.isContentID(book),
              value["readUrl"].string == "/read?book=" + CloudJSON.component(book), case .bool(let owned) = value["alreadyOwned"] else { throw LibraryError.invalid("收书结果尚未确认，请刷新书房核对；已有书籍与记录仍保留。") }
        return AcceptedBookGift(bookID: book, alreadyOwned: owned)
    }
    func revokeBookGift(token: String, ownerID: String, session: UUID? = nil) async throws {
        if let session { try validateBookGiftSession(ownerID: ownerID, session: session) }
        guard NativeBookLink.isGiftToken(token) else { throw LibraryError.invalid("赠书链接无效。") }
        let value = try CloudJSON.decode(await data(path: "/api/book-gifts/" + token + "/revoke", method: "POST", body: CloudJSON.encode([:]), ownerID: ownerID))
        guard value["revoked"] == .bool(true) else { throw LibraryError.invalid("赠书链接尚未确认收回，请在网页中核对。") }
    }
}

private final class BookGiftRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

public struct PublicReadingExcerpt: Sendable {
    public let url: URL
    public init(json: CloudJSON, bookID: String, passageID: String, contentVersion: String, chapterID: String?) throws {
        guard json["schemaVersion"].number == 1, json["bookId"].string == bookID,
              json["passageId"].string == passageID, json["contentVersion"].string == contentVersion,
              chapterID == nil || json["chapterId"].string == chapterID,
              let raw = json["readUrl"].string, raw.hasPrefix("/read?"),
              let url = URL(string: raw, relativeTo: URL(string: "https://leafhour.com")!)?.absoluteURL,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "leafhour.com", parts.port == nil,
              parts.path == "/read", parts.fragment == nil, parts.user == nil, parts.password == nil else {
            throw LibraryError.invalid("公版段落的分享回执无法核对。")
        }
        let expected = ["book": bookID, "passage": passageID, "contentVersion": contentVersion, "layer": "original"]
        let query = parts.queryItems ?? []
        guard query.count == expected.count, Set(query.map(\.name)).count == expected.count,
              query.allSatisfy({ expected[$0.name] == $0.value }) else { throw LibraryError.invalid("分享链接包含未选择的信息。") }
        self.url = url
    }
}

public extension CloudLibraryClient {
    /// No account credential, private source text, notes or filename enters this request.
    func publicReadingExcerpt(bookID: String, passageID: String, contentVersion: String, chapterID: String? = nil) async throws -> PublicReadingExcerpt {
        guard NativeBookLink.isContentID(bookID), NativeBookLink.isPassageID(passageID), NativeBookLink.isContentVersion(contentVersion), baseURL.scheme == "https" else { throw LibraryError.invalid("段落来源无法核对。") }
        let configuration = publicPreviewConfiguration.copy() as! URLSessionConfiguration
        let transport = URLSession(configuration: configuration, delegate: BookGiftRedirectPolicy(), delegateQueue: nil)
        defer { transport.invalidateAndCancel() }
        var parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        parts.path = "/api/public-excerpts/" + bookID + "/" + passageID
        parts.queryItems = [URLQueryItem(name: "contentVersion", value: contentVersion)]; parts.fragment = nil
        var request = URLRequest(url: parts.url!); request.timeoutInterval = 20; request.cachePolicy = .reloadIgnoringLocalCacheData
        let (bytes, response) = try await transport.data(for: request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200, bytes.count <= 8192 else { throw LibraryError.invalid("此段落没有可核验的公版试读链接。") }
        return try PublicReadingExcerpt(json: CloudJSON.decode(bytes), bookID: bookID, passageID: passageID, contentVersion: contentVersion, chapterID: chapterID)
    }
}
