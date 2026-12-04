import AVFoundation
import XCTest
@testable import LeafhourMac

final class DesktopAtmosphereTests: XCTestCase {
    @MainActor
    func testSceneBackdropAndBothVolumesPersistWithPlaybackOff() throws {
        let domain = "leafhour-atmosphere-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        let state = DesktopAtmosphere(defaults: defaults, resources: .main)
        XCTAssertEqual(state.scene, .rain)
        XCTAssertFalse(state.showsBackdrop)
        XCTAssertFalse(state.wantsPlayback)
        state.select(.sea)
        state.showsBackdrop = true
        state.natureVolume = 0
        state.musicVolume = 0.43

        let restored = DesktopAtmosphere(defaults: defaults, resources: .main)
        XCTAssertEqual(restored.scene, .sea)
        XCTAssertTrue(restored.showsBackdrop)
        XCTAssertEqual(restored.natureVolume, 0)
        XCTAssertEqual(restored.musicVolume, 0.43)
        XCTAssertFalse(restored.wantsPlayback)
    }

    @MainActor
    func testNarrationCancelsBackgroundPreparationAndRequiresManualRestart() async throws {
        let domain = "leafhour-atmosphere-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(domain + ".bundle")
        defer { try? FileManager.default.removeItem(at: fixture) }
        let resources = fixture.appendingPathComponent("Contents/Resources/atmospheres")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": domain], format: .xml, options: 0)
        try info.write(to: fixture.appendingPathComponent("Contents/Info.plist"))
        let repo = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        try FileManager.default.copyItem(at: repo.appendingPathComponent("app/assets/atmospheres/rain.mp3"),
                                         to: resources.appendingPathComponent("rain.mp3"))
        let state = DesktopAtmosphere(defaults: defaults, resources: try XCTUnwrap(Bundle(url: fixture)))
        state.showsBackdrop = true
        state.togglePlayback()
        XCTAssertEqual(state.phase, .loading)

        state.setNarrating(true)
        state.togglePlayback()
        XCTAssertEqual(state.phase, .paused)
        state.setNarrating(false)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(state.phase, .paused)
        XCTAssertTrue(state.showsBackdrop)
        state.togglePlayback()
        XCTAssertEqual(state.phase, .loading)
        state.stop()
    }

    func testBundledRecordingsAndOriginalScoreRenderQuietContinuousLoops() throws {
        let repository = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let resources = repository.appendingPathComponent("app/assets/atmospheres", isDirectory: true)
        for scene in DesktopAtmosphereScene.allCases {
            let music = try DesktopAtmosphereMusic.render(scene)
            XCTAssertGreaterThan(Double(music.frameLength) / music.format.sampleRate, 50)
            try assertContinuousOutput(music)
            for track in scene.recordings {
                let loop = try DesktopAtmosphereLoop.read(resources.appendingPathComponent(track.name + ".mp3"))
                XCTAssertEqual(loop.format.channelCount, 2)
                XCTAssertEqual(Double(loop.frameLength) / loop.format.sampleRate, 28.5, accuracy: 0.1)
                try assertContinuousOutput(loop)
            }
        }
    }

    private func assertContinuousOutput(_ buffer: AVAudioPCMBuffer) throws {
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength))
            let peak = try XCTUnwrap(samples.map { abs($0) }.max())
            XCTAssertTrue(samples.allSatisfy(\.isFinite))
            XCTAssertGreaterThan(peak, 0.01)
            XCTAssertLessThan(peak, 1)
            XCTAssertEqual(try XCTUnwrap(samples.first), try XCTUnwrap(samples.last), accuracy: 0.04)
        }
    }
}
