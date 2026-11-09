import XCTest
import SwiftUI
import UIKit
import LeafhourCore
@testable import Leafhour

@MainActor final class ReaderAIVoiceDrawerTests: XCTestCase {
    func testRenderingAnArmedPullDoesNotStartTheMicrophone() async throws {
        let recorder = DrawerProbeRecorder(), capture = ReaderQuickCapture(recorder: recorder)
        let preview = ReaderAIVoiceDrawer(capture: capture,
            visual: ReaderAIPullVisual(distance: 80, isArmed: true, isTracking: true),
            isPresented: false, paper: .white, onCancel: {}, onSend: {})
            .environment(\.colorScheme, .light)
            .frame(width: 320, height: 568)
        let renderer = ImageRenderer(content: preview)
        XCTAssertNotNil(renderer.uiImage)
        for _ in 0..<4 { await Task.yield() }
        XCTAssertEqual(recorder.starts, 0, "A visual preview cannot become microphone permission or recording intent")
        XCTAssertEqual(capture.phase, .idle)
    }

    func testDrawerRendersInsideNarrowAndLandscapeAccessibilityViewports() async throws {
        for size in [CGSize(width: 320, height: 568), CGSize(width: 844, height: 300)] {
            let recorder = DrawerProbeRecorder(), capture = ReaderQuickCapture(recorder: recorder)
            capture.start(entryMode: .latched) { _, _ in XCTFail("The layout check does not send a recording") }
            for _ in 0..<10 { await Task.yield() }
            XCTAssertEqual(capture.phase, .recording)
            let drawer = ReaderAIVoiceDrawer(capture: capture, visual: .idle, isPresented: true,
                                            paper: .white, onCancel: { capture.cancel() }, onSend: {})
                .environment(\.colorScheme, .light)
                .environment(\.dynamicTypeSize, .accessibility5)
                .environment(\.verticalSizeClass, size.width > size.height ? .compact : .regular)
                .frame(width: size.width, height: size.height)
            let image = try XCTUnwrap(ImageRenderer(content: drawer).uiImage)
            XCTAssertEqual(image.size.width, size.width, accuracy: 0.5)
            XCTAssertEqual(image.size.height, size.height, accuracy: 0.5)
            let shot = XCTAttachment(image: image); shot.name = "GET454-drawer-\(Int(size.width))x\(Int(size.height))-AX5"; shot.lifetime = .keepAlways; add(shot)
            capture.cancel()
        }
    }

}

@MainActor private final class DrawerProbeRecorder: ReaderVoiceRecording {
    var recording = false
    var error: String?
    var starts = 0
    func start(draft: String, update: @escaping (String) -> Void) async {
        starts += 1; recording = true
        update("A synthetic transcript used only to check drawer layout.")
    }
    func finish() async throws -> ChatRecordedVoice {
        recording = false
        return ChatRecordedVoice(id: UUID(), url: URL(fileURLWithPath: "/tmp/get454-synthetic-drawer.caf"), durationMs: 1000, transcript: "Synthetic drawer transcript")
    }
    @discardableResult func cancel() -> String { recording = false; return "" }
}
