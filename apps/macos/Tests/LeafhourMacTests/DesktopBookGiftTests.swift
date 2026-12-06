import LeafhourCore
import XCTest
@testable import LeafhourMac

final class DesktopBookGiftTests: XCTestCase {
    func testBundledClassicsTargetThePublishedCatalogEditions() {
        XCTAssertEqual(DesktopClassic.allCases.map { ShelfEntry.sample($0).giftBookID },
                       ["gutenberg-alice", "gutenberg-meditations", "gutenberg-walden"])
    }

    func testGiftUsesCloudBookIdentityAndRequiresACatalogOrCloudBook() {
        let remote = CloudShelfBook(id: "a-cloud-book", title: "A book", author: "A reader", contentVersion: "v1")
        XCTAssertEqual(ShelfEntry(id: "tile", local: nil, remote: remote).giftBookID, remote.id)
        XCTAssertNil(ShelfEntry(id: "local-only", local: nil, remote: nil).giftBookID)
    }
}
