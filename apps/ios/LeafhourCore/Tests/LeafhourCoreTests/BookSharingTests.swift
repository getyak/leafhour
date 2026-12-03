import XCTest
import CryptoKit
@testable import LeafhourCore

final class BookSharingTests: XCTestCase {
    private let owner = "11111111-1111-4111-8111-111111111111"
    override func tearDown() { BookSharingTransport.handler = nil; super.tearDown() }
    private func client() -> CloudLibraryClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BookSharingTransport.self]
        configuration.httpAdditionalHeaders = ["Authorization": "must-not-enter-public-preview"]
        return CloudLibraryClient(baseURL: URL(string: "https://sharing.fixture.invalid")!, credential: CloudCredential(account: CloudAccount(id: owner, email: "reader@example.invalid"), token: "fixture-session"), configuration: configuration)
    }
    private func giftJSON() -> [String: Any] {
        let token = String(repeating: "a", count: 43)
        return ["token": token, "bookId": "book", "title": ["en": "A book"], "author": "Author", "includeTranslations": false, "shareUrl": "/gift/" + token]
    }
    func testRecognizedGiftLinksKeepOnlyTheExactOpaqueToken() throws {
        let token = String(repeating: "a", count: 43)
        XCTAssertEqual(try NativeBookLink(URL(string: "https://leafhour.com/gift/" + token)!), .gift(token))
        XCTAssertEqual(try NativeBookLink(URL(string: "leafhour://gift/" + token)!), .gift(token))
        XCTAssertEqual(try NativeBookLink(URL(string: "https://leafhour.com/gift/" + token + "?ui=ja")!), .gift(token))
    }

    func testRejectsOtherHostsCredentialsAmbiguousParametersAndUnexpectedPaths() {
        for raw in ["https://leafhour.com.evil.invalid/gift/" + String(repeating: "a", count: 43),
                    "https://user@leafhour.com/read?book=alice", "https://leafhour.com/read?book=alice&book=other",
                    "http://leafhour.com/read?book=alice", "leafhour://auth/callback?code=private",
                    "leafhour://gift/short", "https://leafhour.com/read?book=alice&redirect=https://evil.invalid",
                    "https://leafhour.com/read?book=alice#private", "https://leafhour.com:444/read?book=alice"] {
            XCTAssertThrowsError(try NativeBookLink(URL(string: raw)!), raw)
        }
    }

    func testPublicReaderLinkRetainsAnExactSourceAnchor() throws {
        XCTAssertEqual(try NativeBookLink(URL(string: "https://leafhour.com/read?book=gutenberg-alice&passage=ch01-p002&contentVersion=v1&layer=original")!), .read(bookID: "gutenberg-alice", passageID: "ch01-p002", contentVersion: "v1"))
        XCTAssertThrowsError(try NativeBookLink(URL(string: "https://leafhour.com/read?book=gutenberg-alice&passage=ch01-p002&contentVersion=v1&layer=literal")!))

        XCTAssertEqual(try NativeBookLink(URL(string: "https://leafhour.com/read?book=gutenberg-alice&passage=ch01-p002&ui=zh-Hans")!),
                       .read(bookID: "gutenberg-alice", passageID: "ch01-p002"))
        XCTAssertEqual(try NativeBookLink(URL(string: "leafhour://read?book=gutenberg-alice&passage=ch01-p002")!),
                       .read(bookID: "gutenberg-alice", passageID: "ch01-p002"))
    }

    func testOnlyExplicitPublicShelfMetadataProducesAReaderShareURL() throws {
        let unknown = CloudShelfBook(id: "private-book", title: "Private", author: "Author", contentVersion: "v1")
        XCTAssertNil(unknown.publicReadingURL())
        let privateBook = try CloudShelfBook(json: CloudJSON.decode(Data(#"{"bookId":"private-book","title":"Private","contentVersion":"v1","visibility":"private"}"#.utf8)))
        XCTAssertNil(privateBook?.publicReadingURL())
        let publicBook = try XCTUnwrap(CloudShelfBook(json: CloudJSON.decode(Data(#"{"bookId":"gutenberg-alice","title":"Alice","contentVersion":"v1","visibility":"public"}"#.utf8))))
        XCTAssertEqual(publicBook.publicReadingURL()?.absoluteString, "https://leafhour.com/read?book=gutenberg-alice")
        let decoded = try JSONDecoder().decode(CloudShelfBook.self, from: JSONEncoder().encode(publicBook))
        XCTAssertEqual(decoded.publicReadingURL(), publicBook.publicReadingURL())
    }

    func testGiftReceiptsCannotSubstituteAnArbitraryLinkOrAnotherToken() throws {
        let token = String(repeating: "a", count: 43)
        let raw: [String: CloudJSON] = ["token": .string(token), "shareUrl": .string("/gift/" + token), "bookId": .string("book"), "title": .string("Book"), "includeTranslations": .bool(false)]
        let gift = try BookGift(json: .object(raw))
        XCTAssertEqual(gift.url().absoluteString, "https://leafhour.com/gift/" + token)
        var wrong = raw; wrong["shareUrl"] = .string("https://evil.invalid/gift/" + token)
        XCTAssertThrowsError(try BookGift(json: .object(wrong)))
        wrong["shareUrl"] = .string("/gift/" + String(repeating: "b", count: 43))
        XCTAssertThrowsError(try BookGift(json: .object(wrong)))
    }

    func testPublicPreviewUsesTheConfiguredTransportWithoutAnyAccountCredentials() async throws {
        let cloud = client(), token = String(repeating: "a", count: 43)
        BookSharingTransport.handler = { [self] transport, request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.path, "/api/book-gifts/" + token)
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Reader-Owner"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            transport.reply(giftJSON())
        }
        let preview = try await cloud.bookGift(token: token)
        XCTAssertEqual(preview.token, token)
        let active = await cloud.activeAccount()
        XCTAssertEqual(active?.id, owner)
    }

    func testGiftPackageChecksBothPartsAndUsesNoAccountCredentials() async throws {
        let cloud = client(), token = String(repeating: "a", count: 43)
        let package = Data(#"{"kind":"marginalia-library","schemaVersion":1,"books":[{}]}"#.utf8)
        let split = 18
        func digest(_ bytes: Data) -> String {
            SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        }
        for tampered in [false, true] {
            BookSharingTransport.handler = { transport, request in
                XCTAssertEqual(request.url?.path, "/api/book-gifts/" + token + "/download-part")
                XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                XCTAssertNil(request.value(forHTTPHeaderField: "X-Reader-Owner"))
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
                let first = query?.first?.value == "0"
                XCTAssertEqual(query?.last?.value, first ? "0" : digest(package))
                let bytes = first ? Data(package.prefix(split)) : Data(package.dropFirst(split))
                transport.reply(["kind": "marginalia-book-gift-part", "schemaVersion": 1, "offset": first ? 0 : split,
                                 "totalBytes": package.count, "snapshot": digest(package),
                                 "data": bytes.base64EncodedString(), "sha256": !first && tampered ? digest(Data()) : digest(bytes),
                                 "nextOffset": first ? split as Any : NSNull()])
            }
            do {
                let received = try await cloud.downloadGiftPackage(token: token) { _ in }
                XCTAssertFalse(tampered, "A corrupted part must never be exported")
                XCTAssertEqual(received, package)
            } catch {
                XCTAssertTrue(tampered, "A valid multi-part package should export: \(error)")
            }
        }
    }

    func testCreateAcceptAndRevokeUseTheExistingAuthenticatedGiftContracts() async throws {
        let cloud = client(), token = String(repeating: "a", count: 43)
        var paths: [String] = []
        BookSharingTransport.handler = { [self] transport, request in
            let path = request.url!.path; paths.append(path)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), owner)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "marginalia_session=fixture-session")
            if path == "/api/library/books/book/gifts" {
                do {
                    let body = try BookSharingTransport.body(request)
                    XCTAssertEqual(body["includeTranslations"] as? Bool, false)
                    XCTAssertEqual(Set(body.keys), ["includeTranslations", "message", "recipient"])
                    transport.reply(giftJSON())
                } catch { transport.fail(error) }
            } else if path.hasSuffix("/accept") { transport.reply(["bookId": "book", "alreadyOwned": true, "readUrl": "/read?book=book"]) }
            else if path.hasSuffix("/revoke") { transport.reply(["revoked": true]) }
            else { transport.reply(["error": "Unexpected path"], status: 404) }
        }
        _ = try await cloud.createBookGift(bookID: "book", ownerID: owner, includeTranslations: false)
        let accepted = try await cloud.acceptBookGift(token: token, ownerID: owner)
        XCTAssertTrue(accepted.alreadyOwned)
        try await cloud.revokeBookGift(token: token, ownerID: owner)
        XCTAssertEqual(paths, ["/api/library/books/book/gifts", "/api/book-gifts/" + token + "/accept", "/api/book-gifts/" + token + "/revoke"])
    }

    func testGiftComposerUsesTheWebQuoteAndHistoryContracts() async throws {
        let cloud = client()
        let receipt = String(repeating: "q", count: 32)
        let quote: [String: Any] = ["receipt": receipt, "text": "The original text.", "chapterTitle": "One", "passageId": "p1", "selection": "original-excerpt"]
        BookSharingTransport.handler = { [self] transport, request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Reader-Owner"), owner)
            var gift = giftJSON()
            gift["recipient"] = "Lin"
            gift["message"] = "For a quiet evening."
            var publicQuote = quote
            publicQuote.removeValue(forKey: "receipt")
            gift["quote"] = publicQuote
            if request.url?.path.hasSuffix("/gift-quote") == true {
                XCTAssertEqual(request.httpMethod, "POST")
                transport.reply(["kind": "marginalia-gift-quote", "schemaVersion": 1, "bookId": "book", "contentVersion": "v1", "quote": quote])
            } else if request.httpMethod == "POST" {
                do {
                    let body = try BookSharingTransport.body(request)
                    XCTAssertEqual(body["recipient"] as? String, "Lin")
                    XCTAssertEqual(body["message"] as? String, "For a quiet evening.")
                    XCTAssertEqual(body["quoteReceipt"] as? String, receipt)
                    XCTAssertNil(body["quote"])
                    transport.reply(gift)
                } catch { transport.fail(error) }
            } else {
                gift["revoked"] = false
                transport.reply(["gifts": [gift]])
            }
        }
        let prepared = try await cloud.prepareBookGiftQuote(bookID: "book", ownerID: owner, contentVersion: "v1")
        XCTAssertEqual(prepared?.text, "The original text.")
        let gift = try await cloud.createBookGift(bookID: "book", ownerID: owner, includeTranslations: false,
            message: " For a quiet evening. ", recipient: " Lin ", quote: prepared)
        XCTAssertEqual(gift.recipient, "Lin")
        XCTAssertEqual(gift.quote?.chapterTitle, "One")
        let history = try await cloud.sentBookGifts(bookID: "book", ownerID: owner)
        XCTAssertEqual(history.map(\.token), [gift.token])
    }

    func testGiftDraftMatchesTheWebUTF16Limits() {
        XCTAssertTrue(BookGift.validDraft(recipient: String(repeating: "🍃", count: 40), message: "First line\nSecond line"))
        XCTAssertFalse(BookGift.validDraft(recipient: String(repeating: "🍃", count: 41), message: ""))
        XCTAssertFalse(BookGift.validDraft(recipient: "", message: String(repeating: "a", count: 501)))
    }

    func testAnArchivedBookIsAuthorizedByItsManifestWithoutRestoringOrListingTheShelf() async throws {
        let cloud = client()
        BookSharingTransport.handler = { transport, request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.path, "/api/library/books/archived-public/reading-manifest")
            transport.reply(["bookId": "archived-public", "contentVersion": "v1", "title": "Archived public book", "visibility": "public"])
        }
        let book = try await cloud.readableBook(bookID: "archived-public", ownerID: owner)
        XCTAssertEqual(book.id, "archived-public")
        XCTAssertEqual(book.visibility, "public")
    }

    func testAnAcceptResponseCannotSurviveAnAccountGenerationChange() async throws {
        let cloud = client(), token = String(repeating: "a", count: 43)
        let started = expectation(description: "accept request is in flight")
        var held: BookSharingTransport?
        BookSharingTransport.handler = { transport, request in
            if request.url!.path.hasSuffix("/accept") { held = transport; started.fulfill() }
            else { transport.reply(["ok": true]) }
        }
        let pending = Task { try await cloud.acceptBookGift(token: token, ownerID: owner) }
        await fulfillment(of: [started], timeout: 3)
        await cloud.signOut()
        held?.reply(["bookId": "book", "alreadyOwned": false, "readUrl": "/read?book=book"])
        do { _ = try await pending.value; XCTFail("A stale owner accepted the gift response") }
        catch let error as CloudRequestError { XCTAssertEqual(error.status, 409) }
    }
    func testPublicExcerptResolverSendsNoCredentialsOrPrivateText() async throws {
        let cloud = client()
        BookSharingTransport.handler = { transport, request in
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.url?.path, "/api/public-excerpts/gutenberg-alice/ch01-p002")
            transport.reply(["schemaVersion": 1, "bookId": "gutenberg-alice", "passageId": "ch01-p002", "contentVersion": "v1", "chapterId": "c1", "readUrl": "/read?book=gutenberg-alice&passage=ch01-p002&contentVersion=v1&layer=original"])
        }
        let receipt = try await cloud.publicReadingExcerpt(bookID: "gutenberg-alice", passageID: "ch01-p002", contentVersion: "v1", chapterID: "c1")
        XCTAssertEqual(receipt.url.host, "leafhour.com")
        XCTAssertEqual(URLComponents(url: receipt.url, resolvingAgainstBaseURL: false)?.queryItems?.count, 4)
    }
    func testPublicExcerptRejectsWrongVersionPrivateParametersAndOtherHosts() throws {
        for raw in ["/read?book=b&passage=p&contentVersion=v2&layer=original", "/read?book=b&passage=p&contentVersion=v1&layer=original&note=secret", "https://evil.invalid/read?book=b&passage=p", "/read?book=b&passage=p&contentVersion=v1&layer=literal"] {
            let value = try CloudJSON.decode(JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "bookId": "b", "passageId": "p", "contentVersion": "v1", "chapterId": "c", "readUrl": raw]))
            XCTAssertThrowsError(try PublicReadingExcerpt(json: value, bookID: "b", passageID: "p", contentVersion: "v1", chapterID: "c"))
        }
    }

}

private final class BookSharingTransport: URLProtocol {
    static var handler: ((BookSharingTransport, URLRequest) -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "sharing.fixture.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handler else { fail(URLError(.unsupportedURL)); return }
        handler(self, request)
    }
    func reply(_ json: [String: Any], status: Int = 200) {
        do {
            let response = try XCTUnwrap(HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"]))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: json)); client?.urlProtocolDidFinishLoading(self)
        } catch { fail(error) }
    }
    func fail(_ error: Error) { client?.urlProtocol(self, didFailWithError: error) }
    override func stopLoading() { }
    static func body(_ request: URLRequest) throws -> [String: Any] {
        if let data = request.httpBody { return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:] }
        guard let stream = request.httpBodyStream else { return [:] }
        stream.open(); defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable { let size = stream.read(&buffer, maxLength: buffer.count); if size <= 0 { break }; data.append(contentsOf: buffer.prefix(size)) }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }
}
