import Foundation
import XCTest
@testable import LeafhourMac

final class DesktopSourceCheckoutTests: XCTestCase {
    func testCheckFindsTheConfiguredUpstreamAndApplyFastForwardsOnlyThatCheckout() throws {
        try withCheckout { fixture in
            let checkout = fixture.checkout
            let before = try fixture.localGit("rev-parse", "HEAD")
            let trackingBefore = try fixture.localGit("rev-parse", "refs/remotes/upstream/integration")
            XCTAssertEqual(try checkout.check(), .current)
            let target = try fixture.publish("latest")
            let unrelated = checkout.directory.appendingPathComponent("private-note")
            try "my notes".write(to: unrelated, atomically: true, encoding: .utf8)

            let update = try available(checkout)
            XCTAssertEqual(update.commit, target)
            XCTAssertEqual(try fixture.localGit("rev-parse", "HEAD"), before)
            XCTAssertEqual(try fixture.localGit("rev-parse", "refs/remotes/upstream/integration"), trackingBefore)
            XCTAssertFalse(FileManager.default.fileExists(atPath: checkout.directory.appendingPathComponent("latest").path))

            try checkout.apply(update)

            XCTAssertEqual(try fixture.localGit("branch", "--show-current"), "reading")
            XCTAssertEqual(try fixture.localGit("rev-parse", "HEAD"), target)
            XCTAssertEqual(try fixture.localGit("rev-parse", "refs/remotes/upstream/integration"), target)
            XCTAssertTrue(FileManager.default.fileExists(atPath: checkout.directory.appendingPathComponent("latest").path))
            XCTAssertEqual(try String(contentsOf: unrelated, encoding: .utf8), "my notes")
            XCTAssertEqual(try checkout.check(), .current)
        }
    }

    func testDirtyTrackedFilesAndIgnoredFilesInTheWayArePreserved() throws {
        try withCheckout { fixture in
            let checkout = fixture.checkout
            let before = try fixture.localGit("rev-parse", "HEAD")
            _ = try fixture.publish("ignored-local-cache", forceAdd: true)
            let update = try available(checkout)
            let tracked = checkout.directory.appendingPathComponent("base")
            let ignored = checkout.directory.appendingPathComponent("ignored-local-cache")
            try "edited".write(to: tracked, atomically: true, encoding: .utf8)
            try "private cache".write(to: ignored, atomically: true, encoding: .utf8)

            XCTAssertThrowsError(try checkout.apply(update)) {
                XCTAssertEqual($0 as? DesktopSourceCheckout.Failure, .localChanges)
            }
            XCTAssertEqual(try String(contentsOf: tracked, encoding: .utf8), "edited")
            _ = try fixture.localGit("restore", "--", "base")

            XCTAssertThrowsError(try checkout.apply(update)) {
                XCTAssertEqual($0 as? DesktopSourceCheckout.Failure, .mergeRejected)
            }
            XCTAssertEqual(try fixture.localGit("rev-parse", "HEAD"), before)
            XCTAssertEqual(try String(contentsOf: ignored, encoding: .utf8), "private cache")
        }
    }

    func testAheadDivergedAndDetachedBranchesCannotApplyAStaleOffer() throws {
        try withCheckout { fixture in
            let checkout = fixture.checkout
            _ = try fixture.localGit("commit", "--allow-empty", "-m", "Local work")
            XCTAssertEqual(try checkout.check(), .current)
            _ = try fixture.publish("remote-work")
            XCTAssertEqual(try checkout.check(), .diverged)

            _ = try fixture.localGit("switch", "-c", "preview", "--track", "upstream/integration")
            let update = try available(checkout)
            _ = try fixture.localGit("switch", "--detach", "HEAD")
            XCTAssertEqual(try checkout.check(), .current)
            XCTAssertThrowsError(try checkout.apply(update)) {
                XCTAssertEqual($0 as? DesktopSourceCheckout.Failure, .checkoutChanged)
            }
        }
    }

    func testUpstreamMovingBetweenCheckAndClickRequiresANewOffer() throws {
        try withCheckout { fixture in
            let checkout = fixture.checkout
            let before = try fixture.localGit("rev-parse", "HEAD")
            _ = try fixture.publish("first")
            let first = try available(checkout)
            let target = try fixture.publish("second")

            XCTAssertThrowsError(try checkout.apply(first)) {
                XCTAssertEqual($0 as? DesktopSourceCheckout.Failure, .checkoutChanged)
            }
            XCTAssertEqual(try fixture.localGit("rev-parse", "HEAD"), before)
            let latest = try available(checkout)
            XCTAssertEqual(latest.commit, target)
            try checkout.apply(latest)
            XCTAssertEqual(try fixture.localGit("rev-parse", "HEAD"), target)
        }
    }

    private func available(_ checkout: DesktopSourceCheckout) throws -> DesktopSourceCheckout.Update {
        guard case .available(let update) = try checkout.check() else {
            throw FixtureFailure.expectedUpdate
        }
        return update
    }

    private enum FixtureFailure: Error { case expectedUpdate, git }

    private func withCheckout(_ test: (Fixture) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(Fixture(root: root))
    }

    private struct Fixture {
        let origin: URL
        let checkout: DesktopSourceCheckout

        init(root: URL) throws {
            origin = root.appendingPathComponent("remote")
            checkout = DesktopSourceCheckout(directory: root.appendingPathComponent("local"))
            try FileManager.default.createDirectory(at: origin, withIntermediateDirectories: true)
            _ = try Self.git(origin, ["init", "--initial-branch=integration"])
            try "base".write(to: origin.appendingPathComponent("base"), atomically: true, encoding: .utf8)
            try "ignored-local-cache\n".write(to: origin.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
            _ = try Self.git(origin, ["add", "--", ".gitignore", "base"])
            _ = try Self.git(origin, ["commit", "-m", "Base"])
            _ = try Self.git(root, ["clone", "--no-local", "--origin", "upstream", origin.path, checkout.directory.path])
            _ = try localGit("branch", "-m", "reading")
        }

        func localGit(_ arguments: String...) throws -> String {
            try Self.git(checkout.directory, arguments)
        }

        func publish(_ name: String, forceAdd: Bool = false) throws -> String {
            try name.write(to: origin.appendingPathComponent(name), atomically: true, encoding: .utf8)
            _ = try Self.git(origin, forceAdd ? ["add", "--force", "--", name] : ["add", "--", name])
            _ = try Self.git(origin, ["commit", "-m", "Publish \(name)"])
            return try Self.git(origin, ["rev-parse", "HEAD"])
        }

        private static func git(_ directory: URL, _ arguments: [String]) throws -> String {
            let process = Process()
            let output = Pipe()
            process.currentDirectoryURL = directory
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-c", "user.name=Source Update Tests", "-c", "user.email=fixture@example.test",
                                 "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + arguments
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let result = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
            guard process.terminationStatus == 0 else {
                XCTFail("Git fixture command \(arguments) failed: \(result)")
                throw FixtureFailure.git
            }
            return result
        }
    }
}
