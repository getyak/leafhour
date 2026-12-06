import Foundation
import XCTest
@testable import LeafhourMac

final class DesktopReleaseUpdaterTests: XCTestCase {
    func testComparesReleaseComponentsNumericallyAndRejectsInvalidVersions() throws {
        let current = try XCTUnwrap(DesktopReleaseVersion("0.9.0"))
        let newer = try XCTUnwrap(DesktopReleaseVersion("0.10.0"))
        XCTAssertLessThan(current, newer)
        for value in ["", "v0.9.0", "0.9", "0.9.0.beta", "00.9.0", "0.9.0-beta", " 0.9.0", "0.9.99999999999999999999"] {
            XCTAssertNil(DesktopReleaseVersion(value))
        }
    }

    @MainActor
    func testWarmCacheAndManualCheckAfterAReleaseIsWithdrawn() async throws {
        let suite = "DesktopReleaseUpdaterTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let time = Date(timeIntervalSince1970: 10_000)
        var calls = 0
        var published = "0.10.0"

        func makeUpdater(current: String) -> DesktopReleaseUpdater {
            DesktopReleaseUpdater(currentVersion: current, defaults: defaults, now: { time }) {
                calls += 1
                return published
            }
        }

        let updater = makeUpdater(current: "0.9.0")
        let first = await updater.check()
        XCTAssertEqual(first, .available("0.10.0"))

        let restarted = makeUpdater(current: "0.9.0")
        XCTAssertEqual(restarted.availableVersion, "0.10.0")
        let cached = await restarted.check()
        XCTAssertNil(cached)
        XCTAssertEqual(calls, 1)
        XCTAssertNil(makeUpdater(current: "0.10.0").availableVersion)

        published = "0.9.0"
        let rechecked = await restarted.check(manually: true)
        XCTAssertEqual(rechecked, .current)
        XCTAssertNil(restarted.availableVersion)
        XCTAssertEqual(calls, 2)
    }

    @MainActor
    func testNetworkFailureKeepsTheNoticeAndThrottlesBackgroundRetries() async throws {
        let suite = "DesktopReleaseUpdaterTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var time = Date(timeIntervalSince1970: 10_000)
        var calls = 0
        var offline = false
        let updater = DesktopReleaseUpdater(currentVersion: "0.9.0", defaults: defaults, now: { time }) {
            calls += 1
            if offline { throw URLError(.notConnectedToInternet) }
            return "0.10.0"
        }

        await updater.check()
        time.addTimeInterval(60 * 60)
        offline = true
        let failure = await updater.check()
        XCTAssertEqual(failure, .unavailable)
        XCTAssertEqual(updater.availableVersion, "0.10.0")

        await updater.check()
        XCTAssertEqual(calls, 2)
        time.addTimeInterval(15 * 60)
        let retry = await updater.check()
        XCTAssertEqual(retry, .unavailable)
        XCTAssertEqual(calls, 3)
    }
}
