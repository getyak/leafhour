import XCTest
import LeafhourCore
@testable import Leafhour

final class LibraryPublicPresentationTests: XCTestCase {
    func testPublicShelfDisplayAndSearchKeepSourceSharingUntouched() throws {
        let metadata = try CloudJSON.decode(Data(#"{"bookId":"gutenberg-alice","title":{"zh":"爱丽丝梦游仙境"},"author":"Lewis Carroll","contentVersion":"v1","visibility":"public","source":{"structure":"source_chapters"}}"#.utf8))
        let cloud = try XCTUnwrap(CloudShelfBook(json: metadata))
        let local = try localBook()
        let item = try XCTUnwrap(LibraryPresentation.items(local: [local], cloud: [cloud]).first)
        XCTAssertEqual(item.displayIdentity(language: .english).title, "Alice’s Adventures in Wonderland")
        XCTAssertEqual(item.displayIdentity(language: .japanese).author, "ルイス・キャロル")
        XCTAssertEqual(item.title, "爱丽丝梦游仙境")
        XCTAssertEqual(item.shareText, "爱丽丝梦游仙境\nLewis Carroll")
        XCTAssertEqual(item.sourceShareText, "爱丽丝梦游仙境\nLewis Carroll\n\n掉进兔子洞\n\nOriginal passage")
        for query in ["爱丽丝", "Alice", "不思議", "ルイス"] {
            XCTAssertEqual(LibraryPresentation.items(local: [local], cloud: [cloud], query: query).map(\.id), [item.id])
        }
        XCTAssertEqual(item.displayResumeLabel("第 1 章 · 掉进兔子洞", language: .english), "Chapter 1 · Down the Rabbit-Hole")
        XCTAssertEqual(item.displayResumeLabel("My own label", language: .english), "My own label")
    }

    func testLocalOverridesPrivateAndMismatchedVersionsKeepRawNames() throws {
        let local = try localBook()
        var cloud = CloudShelfBook(id: "gutenberg-alice", title: "爱丽丝梦游仙境", author: "Lewis Carroll", contentVersion: "v1")
        cloud.visibility = "private"
        var item = LibraryShelfItem(id: "fixture", local: local, cloud: cloud)
        XCTAssertEqual(item.displayIdentity(language: .english).title, local.title)
        cloud.visibility = "public"; cloud.contentVersion = "v2"
        item = LibraryShelfItem(id: "fixture", local: local, cloud: cloud)
        XCTAssertEqual(item.displayIdentity(language: .english).title, local.title)
        cloud.contentVersion = "v1"
        var custom = local; custom.title = "My custom title"; custom.author = "My custom author"
        item = LibraryShelfItem(id: "fixture", local: custom, cloud: cloud)
        XCTAssertEqual(item.displayIdentity(language: .japanese).title, custom.title)
        XCTAssertEqual(item.displayIdentity(language: .japanese).author, custom.author)
        XCTAssertEqual(item.shareText, "My custom title\nMy custom author")
        custom.cloud = nil
        item = LibraryShelfItem(id: "fixture", local: custom, cloud: cloud)
        XCTAssertNil(item.publicCatalogBook)
    }

    private func localBook() throws -> LocalBook {
        let bytes = Data(#"{"id":"fixture-local","title":"爱丽丝梦游仙境","author":"Lewis Carroll","kind":"txt","sourceVersion":"fixture-version","originalFilename":"fixture.txt","importedAt":0,"chapters":[{"id":"ch01","title":"掉进兔子洞","sourcePath":"ch01","passages":[{"id":"p1","text":"Original passage","heading":false}]}],"cloud":{"ownerID":"isolated-account","bookID":"gutenberg-alice","contentVersion":"v1","sourceFormat":"txt"}}"#.utf8)
        return try JSONDecoder().decode(LocalBook.self, from: bytes)
    }
}
