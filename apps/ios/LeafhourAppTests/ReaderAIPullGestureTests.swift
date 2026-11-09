import XCTest
import UIKit
import PDFKit
import LeafhourCore
@testable import Leafhour

@MainActor final class ReaderAIPullGestureTests: XCTestCase {
    private func host() -> (UIWindow, UIView) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let controller = UIViewController(); window.rootViewController = controller
        window.makeKeyAndVisible(); controller.view.frame = window.bounds
        addTeardownBlock { await MainActor.run { window.isHidden = true; window.rootViewController = nil } }
        return (window, controller.view)
    }
    private func drain() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in DispatchQueue.main.async { c.resume() } }
    }

    func testLowerBodyStartExcludesSystemEdgesControlsAndLinks() {
        let (window, view) = host()
        let handler = ReaderAIPullGestureHandler(view: view, blocked: { false }, context: { "owner-v1" },
            readingRect: { view.bounds.insetBy(dx: 20, dy: 60) }, onBegin: { true }, onChange: { _ in }, onCommit: {}, onCancel: {})
        handler.configure(enabled: true)
        XCTAssertFalse(handler.prepare(point: CGPoint(x: 150, y: 250), hitView: view))
        XCTAssertFalse(handler.prepare(point: CGPoint(x: 5, y: 700), hitView: view))
        XCTAssertFalse(handler.prepare(point: CGPoint(x: 150, y: window.bounds.maxY - 2), hitView: view))
        let control = UIButton(frame: CGRect(x: 100, y: 650, width: 80, height: 40)); view.addSubview(control)
        XCTAssertFalse(handler.prepare(point: CGPoint(x: 130, y: 670), hitView: control))
        XCTAssertTrue(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view))
        handler.invalidate()
    }

    func testPreviewBeginsOnlyAfterUpwardIntentAndCommitsOnceWithoutMovingTheView() async {
        let (_, view) = host(); var begins = 0, commits = 0, cancels = 0
        let bounds = view.bounds
        let handler = ReaderAIPullGestureHandler(view: view, blocked: { false }, context: { "source-v1" }, readingRect: { view.bounds },
            onBegin: { begins += 1; return true }, onChange: { _ in }, onCommit: { commits += 1 }, onCancel: { cancels += 1 })
        handler.configure(enabled: true)
        XCTAssertTrue(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view)); XCTAssertEqual(begins, 0)
        XCTAssertTrue(handler.start(translation: CGPoint(x: 1, y: -14)))
        handler.consume(state: .changed, translation: CGPoint(x: 2, y: -75))
        XCTAssertEqual(commits, 0); XCTAssertTrue(handler.ownsTouch)
        handler.consume(state: .ended, translation: CGPoint(x: 2, y: -75))
        handler.consume(state: .ended, translation: CGPoint(x: 2, y: -75))
        handler.configure(enabled: false); await drain()
        XCTAssertEqual(begins, 1); XCTAssertEqual(commits, 1); XCTAssertEqual(cancels, 0)
        XCTAssertEqual(view.bounds, bounds)
        handler.invalidate()
    }

    func testHorizontalDownwardShortAndReversedTouchesNeverBecomeAnotherAction() async {
        let (_, view) = host(); var commits = 0, begins = 0, cancels = 0
        let handler = ReaderAIPullGestureHandler(view: view, blocked: { false }, context: { "source" }, readingRect: { view.bounds },
            onBegin: { begins += 1; return true }, onChange: { _ in }, onCommit: { commits += 1 }, onCancel: { cancels += 1 })
        handler.configure(enabled: true)
        for delta in [CGPoint(x: 30, y: -12), CGPoint(x: 0, y: 12), CGPoint(x: 30, y: -30)] {
            XCTAssertTrue(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view))
            XCTAssertFalse(handler.start(translation: delta))
        }
        XCTAssertEqual(begins, 0)
        XCTAssertTrue(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view))
        XCTAssertTrue(handler.start(translation: CGPoint(x: 0, y: -15)))
        handler.consume(state: .ended, translation: CGPoint(x: 0, y: -30)); await drain()
        XCTAssertEqual(commits, 0); XCTAssertEqual(cancels, 1)
        XCTAssertTrue(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view))
        XCTAssertTrue(handler.start(translation: CGPoint(x: 0, y: -15)))
        handler.consume(state: .changed, translation: CGPoint(x: 0, y: -85))
        handler.consume(state: .changed, translation: CGPoint(x: 0, y: -60))
        handler.consume(state: .ended, translation: CGPoint(x: 0, y: -130)); await drain()
        XCTAssertEqual(commits, 0); XCTAssertEqual(cancels, 2)
        handler.invalidate()
    }

    func testGeometryContextMultitouchAndTeardownRevokeAnOwnedPreview() async {
        for reason in ["geometry", "source", "multitouch", "teardown"] {
            let (_, view) = host(); var source = "owner-v1", commits = 0, cancels = 0
            let handler = ReaderAIPullGestureHandler(view: view, blocked: { false }, context: { source }, readingRect: { view.bounds },
                onBegin: { true }, onChange: { _ in }, onCommit: { commits += 1 }, onCancel: { cancels += 1 })
            handler.configure(enabled: true)
            XCTAssertTrue(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view))
            XCTAssertTrue(handler.start(translation: CGPoint(x: 0, y: -15)))
            handler.consume(state: .changed, translation: CGPoint(x: 0, y: -85))
            switch reason {
            case "geometry": view.bounds.size.width = 600; handler.configure(enabled: true)
            case "source": source = "owner-v2"; handler.configure(enabled: true)
            case "multitouch": handler.rejectAdditionalContact()
            default: handler.invalidate()
            }
            handler.consume(state: .ended, translation: CGPoint(x: 0, y: -100)); await drain()
            XCTAssertEqual(commits, 0, reason); XCTAssertEqual(cancels, 1, reason)
            handler.invalidate()
        }
    }

    func testSelectionAndContinuousModeDoNotInstallAnActiveOwner() {
        let (_, view) = host(); var blocked = true, begins = 0
        let handler = ReaderAIPullGestureHandler(view: view, blocked: { blocked }, context: { "source" }, readingRect: { view.bounds },
            onBegin: { begins += 1; return true }, onChange: { _ in }, onCommit: {}, onCancel: {})
        handler.configure(enabled: true)
        XCTAssertFalse(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view))
        blocked = false; handler.configure(enabled: false)
        XCTAssertFalse(handler.recognizer.isEnabled)
        XCTAssertFalse(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view))
        XCTAssertEqual(begins, 0); handler.invalidate()
    }

    func testNativeLinksAndSelectionRecognizersRetainPriority() {
        let (_, root) = host(), text = UITextView(frame: CGRect(x: 20, y: 600, width: 340, height: 150))
        root.addSubview(text)
        text.isEditable = false; text.isSelectable = true
        text.attributedText = NSAttributedString(string: "A real link", attributes: [.font: UIFont.systemFont(ofSize: 24), .link: URL(string: "https://example.com")!])
        text.layoutManager.ensureLayout(for: text.textContainer)
        let handler = ReaderAIPullGestureHandler(view: text, blocked: { text.selectedRange.length > 0 }, context: { "source" },
            readingRect: { text.bounds }, onBegin: { true }, onChange: { _ in }, onCommit: {}, onCancel: {})
        handler.configure(enabled: true)
        let glyph = text.layoutManager.boundingRect(forGlyphRange: NSRange(location: 0, length: 1), in: text.textContainer)
        let linkPoint = CGPoint(x: glyph.midX + text.textContainerInset.left, y: glyph.midY + text.textContainerInset.top)
        XCTAssertTrue(ReaderEdgeTapHandler.isLink(at: linkPoint, in: text))
        XCTAssertFalse(handler.prepare(point: linkPoint, hitView: text))
        let press = UILongPressGestureRecognizer(), pinch = UIPinchGestureRecognizer(), doubleTap = UITapGestureRecognizer()
        doubleTap.numberOfTapsRequired = 2
        for gesture in [press as UIGestureRecognizer, pinch, doubleTap] {
            text.addGestureRecognizer(gesture)
            XCTAssertEqual(handler.gestureRecognizer(handler.recognizer, shouldRequireFailureOf: gesture), !(gesture is UIPinchGestureRecognizer))
        }
        text.selectedRange = NSRange(location: 0, length: 4)
        XCTAssertFalse(handler.prepare(point: CGPoint(x: 160, y: 110), hitView: text))
        handler.invalidate()
    }

    func testReleasePublishesRealVelocityBeforeCommitWithoutArmingFromSpeed() {
        let (_, view) = host(); var events: [String] = [], release = ReaderAIPullVisual.idle
        let handler = ReaderAIPullGestureHandler(view: view, blocked: { false }, context: { "source" }, readingRect: { view.bounds },
            onBegin: { true }, onChange: { release = $0; events.append("visual") }, onCommit: { events.append("commit") }, onCancel: { events.append("cancel") })
        handler.configure(enabled: true)
        XCTAssertTrue(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view))
        XCTAssertTrue(handler.start(translation: CGPoint(x: 0, y: -15)))
        handler.consume(state: .ended, translation: CGPoint(x: 0, y: -80), velocity: CGPoint(x: 0, y: -620))
        XCTAssertEqual(events, ["visual", "commit"])
        XCTAssertEqual(release.distance, 80); XCTAssertEqual(release.velocity, 620); XCTAssertFalse(release.isTracking)
        handler.invalidate()
    }

    func testUIKitCanAskAtZeroTranslationButVelocityNeverReplacesOpeningDistance() async {
        let (_, view) = host(); var commits = 0, cancels = 0
        let handler = ReaderAIPullGestureHandler(view: view, blocked: { false }, context: { "source" }, readingRect: { view.bounds },
            onBegin: { true }, onChange: { _ in }, onCommit: { commits += 1 }, onCancel: { cancels += 1 })
        handler.configure(enabled: true)
        XCTAssertTrue(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view))
        XCTAssertTrue(handler.start(translation: .zero, velocity: CGPoint(x: 0, y: -600)))
        handler.consume(state: .ended, translation: CGPoint(x: 0, y: -35), velocity: CGPoint(x: 0, y: -2000))
        XCTAssertEqual(commits, 0); XCTAssertEqual(cancels, 1)
        XCTAssertTrue(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view))
        XCTAssertFalse(handler.start(translation: .zero, velocity: CGPoint(x: 600, y: -100)))
        XCTAssertTrue(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view))
        XCTAssertTrue(handler.start(translation: CGPoint(x: 0, y: -2.333), velocity: CGPoint(x: 0, y: -600)))
        handler.consume(state: .ended, translation: CGPoint(x: 0, y: -80))
        XCTAssertEqual(commits, 1)
        handler.invalidate()
    }

    func testPinchDoesNotDelayOneFingerPreviewAndSecondContactRevokesVoiceOwnership() async {
        let (_, view) = host(); var commits = 0, cancels = 0
        let handler = ReaderAIPullGestureHandler(view: view, blocked: { false }, context: { "source" }, readingRect: { view.bounds },
            onBegin: { true }, onChange: { _ in }, onCommit: { commits += 1 }, onCancel: { cancels += 1 })
        let pinch = UIPinchGestureRecognizer(); view.addGestureRecognizer(pinch)
        let selection = UILongPressGestureRecognizer(); view.addGestureRecognizer(selection)
        handler.configure(enabled: true)
        XCTAssertFalse(handler.gestureRecognizer(handler.recognizer, shouldRequireFailureOf: pinch))
        XCTAssertTrue(handler.gestureRecognizer(handler.recognizer, shouldRecognizeSimultaneouslyWith: pinch))
        XCTAssertTrue(handler.gestureRecognizer(handler.recognizer, shouldRequireFailureOf: selection))
        XCTAssertFalse(handler.gestureRecognizer(handler.recognizer, shouldRecognizeSimultaneouslyWith: selection))
        let otherReader = UIView(), unrelatedPinch = UIPinchGestureRecognizer(), pagePan = UIPanGestureRecognizer()
        otherReader.addGestureRecognizer(unrelatedPinch); view.addGestureRecognizer(pagePan)
        XCTAssertFalse(handler.gestureRecognizer(handler.recognizer, shouldRecognizeSimultaneouslyWith: unrelatedPinch))
        XCTAssertFalse(handler.gestureRecognizer(handler.recognizer, shouldRecognizeSimultaneouslyWith: pagePan))
        XCTAssertTrue(pinch.isEnabled); XCTAssertNil(pinch.delegate)
        XCTAssertTrue(handler.prepare(point: CGPoint(x: 150, y: 700), hitView: view))
        XCTAssertTrue(handler.start(translation: .zero, velocity: CGPoint(x: 0, y: -300)))
        handler.consume(state: .changed, translation: CGPoint(x: 0, y: -80))
        handler.rejectAdditionalContact(); await drain()
        handler.consume(state: .ended, translation: CGPoint(x: 0, y: -100))
        XCTAssertEqual(commits, 0); XCTAssertEqual(cancels, 1)
        handler.invalidate()
    }

    private func session(pdf: Bool = false) async throws -> ReaderSession {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = try OfflineLibrary(root: root, scope: .device), input = root.appendingPathComponent(pdf ? "gesture.pdf" : "gesture.txt")
        if pdf {
            let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 500))
            try renderer.writePDF(to: input) { context in
                context.beginPage(); ("Synthetic PDF gesture source." as NSString).draw(at: CGPoint(x: 20, y: 30), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
            }
        } else { try Data("Synthetic reading source for gesture ownership.".utf8).write(to: input) }
        let book = try await library.importFile(input)
        let state = try await library.state(book.id), original = try await library.originalURL(book.id), directory = try await library.bookDirectory(book.id)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return ReaderSession(book: book, state: state, original: original, directory: directory, library: library)
    }

    func testTextCoordinatorRegistersOnlyPagedInputAndNeverChangesSourceAnchor() async throws {
        let session = try await session(), (_, root) = host(), text = UITextView(frame: root.bounds)
        var paged = session.state.preferences; paged.navigationMode = .paged; session.changePreferences(paged)
        root.addSubview(text); text.isEditable = false; text.isSelectable = true
        let reading = TextReadingView(session: session, onNote: { _ in }, onSource: { _ in }, onWake: { _ in }, onReadingScroll: {},
            onAIPullBegin: { true }, onAIPullCommit: {})
        let coordinator = reading.makeCoordinator(); coordinator.view = text
        coordinator.updateContent(text); await drain(); await drain()
        coordinator.configureAIPullGesture(text)
        XCTAssertNotNil(coordinator.aiPullGesture)
        let anchor = session.currentAnchor
        var preferences = session.state.preferences; preferences.navigationMode = .scroll; session.changePreferences(preferences)
        coordinator.configureAIPullGesture(text)
        XCTAssertNil(coordinator.aiPullGesture)
        XCTAssertEqual(session.currentAnchor, anchor)
        coordinator.invalidate()
    }

    func testPDFCoordinatorLeavesZoomedAndContinuousNativePansUntouched() async throws {
        let session = try await session(pdf: true), (_, root) = host(), pdf = PDFView(frame: root.bounds)
        var paged = session.state.preferences; paged.navigationMode = .paged; session.changePreferences(paged)
        root.addSubview(pdf); pdf.autoScales = true
        let reading = PDFReadingView(session: session, pageInsets: .zero, selectionDismissalID: UUID(), onSelection: { _ in }, onWake: { _ in }, onReadingScroll: {},
            onAIPullBegin: { true }, onAIPullCommit: {})
        let coordinator = reading.makeCoordinator(); coordinator.view = pdf; coordinator.update(pdf)
        for _ in 0..<4 { await drain() }
        pdf.layoutDocumentView(); pdf.scaleFactor = pdf.scaleFactorForSizeToFit
        coordinator.configureAIPullGesture(pdf); XCTAssertNotNil(coordinator.aiPullGesture)
        let anchor = session.currentAnchor
        pdf.scaleFactor = pdf.scaleFactorForSizeToFit * 1.5
        coordinator.configureAIPullGesture(pdf); XCTAssertNil(coordinator.aiPullGesture)
        var preferences = session.state.preferences; preferences.navigationMode = .scroll; session.changePreferences(preferences)
        pdf.scaleFactor = pdf.scaleFactorForSizeToFit
        coordinator.configureAIPullGesture(pdf); XCTAssertNil(coordinator.aiPullGesture)
        XCTAssertEqual(session.currentAnchor, anchor)
        coordinator.invalidate()
    }
}
