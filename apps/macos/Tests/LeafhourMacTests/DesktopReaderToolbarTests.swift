import XCTest
@testable import LeafhourMac

final class DesktopReaderToolbarTests: XCTestCase {
    @MainActor func testToolbarRespondsToReadingDirectionAndIgnoresRestores() {
        let visibility = DesktopReaderToolbarVisibility()
        visibility.update(offset: 0, userDriven: false)
        visibility.update(offset: 420, userDriven: false)
        XCTAssertFalse(visibility.isDimmed, "Restoring a passage keeps the toolbar prominent.")

        visibility.update(offset: 453, userDriven: true)
        XCTAssertFalse(visibility.isDimmed, "Small adjustments do not change the toolbar.")
        visibility.update(offset: 482, userDriven: true)
        XCTAssertTrue(visibility.isDimmed)
        visibility.update(offset: 476, userDriven: true)
        XCTAssertTrue(visibility.isDimmed, "A slight reversal does not make the toolbar flicker.")
        visibility.update(offset: 450, userDriven: true)
        XCTAssertFalse(visibility.isDimmed)

        visibility.update(offset: 520, userDriven: true)
        XCTAssertTrue(visibility.isDimmed)
        visibility.update(offset: 8, userDriven: true)
        XCTAssertFalse(visibility.isDimmed, "Returning to the top restores the toolbar.")
    }
}
