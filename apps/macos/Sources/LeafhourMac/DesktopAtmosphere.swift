import AppKit
import AVFoundation
import Observation

enum DesktopAtmosphereScene: String, CaseIterable, Identifiable {
    case forest, rain, hearth, sea

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .forest: "Forest"
        case .rain: "Rain on the Window"
        case .hearth: "Hearth"
        case .sea: "Seaside"
        }
    }

    var recordings: [(name: String, gain: Float)] {
        switch self {
        case .forest: [("wind", 1), ("birds", 0.22)]
        case .rain: [("rain", 1)]
        case .hearth: [("fire", 1)]
        case .sea: [("waves", 1)]
        }
    }
}

@MainActor @Observable
final class DesktopAtmosphere {
    enum Phase { case paused, loading, playing, unavailable }

    private(set) var scene: DesktopAtmosphereScene
    private(set) var phase: Phase = .paused
    var showsBackdrop: Bool { didSet { defaults.set(showsBackdrop, forKey: "readingAtmosphereBackdrop") } }
    var natureVolume: Double {
        didSet {
            defaults.set(natureVolume, forKey: "readingAtmosphereNatureVolume")
            applyVolume()
        }
    }
    var musicVolume: Double {
        didSet {
            defaults.set(musicVolume, forKey: "readingAtmosphereMusicVolume")
            applyVolume()
        }
    }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let resources: Bundle
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var naturePlayers: [(node: AVAudioPlayerNode, gain: Float)] = []
    @ObservationIgnored private var musicPlayer: AVAudioPlayerNode?
    private(set) var narrationActive = false
    @ObservationIgnored private var artwork: [DesktopAtmosphereScene: NSImage] = [:]

    init(defaults: UserDefaults, resources: Bundle) {
        self.defaults = defaults
        self.resources = resources
        scene = defaults.string(forKey: "readingAtmosphereScene").flatMap(DesktopAtmosphereScene.init(rawValue:)) ?? .rain
        showsBackdrop = defaults.bool(forKey: "readingAtmosphereBackdrop")
        natureVolume = Self.savedVolume(defaults, key: "readingAtmosphereNatureVolume", fallback: 0.32)
        musicVolume = Self.savedVolume(defaults, key: "readingAtmosphereMusicVolume", fallback: 0.28)
    }

    var wantsPlayback: Bool { phase == .playing || phase == .loading }

    func image(for scene: DesktopAtmosphereScene) -> NSImage? {
        if let image = artwork[scene] { return image }
        guard let url = resources.url(forResource: scene.rawValue, withExtension: "jpg", subdirectory: "atmospheres"),
              let image = NSImage(contentsOf: url) else { return nil }
        artwork[scene] = image
        return image
    }

    func select(_ choice: DesktopAtmosphereScene) {
        guard scene != choice else { return }
        let wasPlaying = wantsPlayback
        stop()
        scene = choice
        defaults.set(choice.rawValue, forKey: "readingAtmosphereScene")
        if wasPlaying { play() }
    }

    func togglePlayback() {
        if wantsPlayback { stop() } else { play() }
    }

    func stop() {
        startTask?.cancel()
        startTask = nil
        engine?.stop()
        engine = nil
        naturePlayers = []
        musicPlayer = nil
        phase = .paused
    }

    func setNarrating(_ value: Bool) {
        guard narrationActive != value else { return }
        narrationActive = value
        if value { stop() }
    }

    func audioConfigurationChanged(_ object: Any?) {
        guard let engine, (object as? AVAudioEngine) === engine, !engine.isRunning else { return }
        stop()
    }

    private func applyVolume() {
        for track in naturePlayers { track.node.volume = track.gain * Float(natureVolume) }
        musicPlayer?.volume = Float(musicVolume)
    }

    private static func savedVolume(_ defaults: UserDefaults, key: String, fallback: Double) -> Double {
        guard let value = defaults.object(forKey: key) as? Double, value.isFinite, (0...1).contains(value) else {
            return fallback
        }
        return value
    }

    private func play() {
        guard !narrationActive else { return }
        let scene = scene
        let tracks = scene.recordings.compactMap { recording in
            resources.url(forResource: recording.name, withExtension: "mp3", subdirectory: "atmospheres")
                .map { (url: $0, gain: recording.gain) }
        }
        guard tracks.count == scene.recordings.count else { phase = .unavailable; return }
        phase = .loading
        startTask = Task {
            do {
                let decoding = Task.detached(priority: .userInitiated) {
                    let nature = try tracks.map { track in
                        try Task.checkCancellation()
                        return (buffer: try DesktopAtmosphereLoop.read(track.url), gain: track.gain)
                    }
                    return (nature: nature, music: try DesktopAtmosphereMusic.render(scene))
                }
                let prepared = try await withTaskCancellationHandler {
                    try await decoding.value
                } onCancel: {
                    decoding.cancel()
                }
                try Task.checkCancellation()
                let output = AVAudioEngine()
                let mixer = output.mainMixerNode
                func loop(_ buffer: AVAudioPCMBuffer) -> AVAudioPlayerNode {
                    let player = AVAudioPlayerNode()
                    output.attach(player)
                    output.connect(player, to: mixer, format: buffer.format)
                    player.scheduleBuffer(buffer, at: nil, options: [.loops])
                    return player
                }
                let nature = prepared.nature.map { (node: loop($0.buffer), gain: $0.gain) }
                let music = loop(prepared.music)
                engine = output
                naturePlayers = nature
                musicPlayer = music
                applyVolume()
                try output.start()
                nature.forEach { $0.node.play() }
                music.play()
                startTask = nil
                phase = .playing
            } catch {
                guard !Task.isCancelled else { return }
                stop()
                phase = .unavailable
            }
        }
    }
}

enum DesktopAtmosphereMusic {
    private enum Failure: Error { case bufferUnavailable }

    // The four note palettes and their pacing are from the Web reader's score.
    // Render ahead off the UI thread and let decays wrap through the loop seam.
    static func render(_ scene: DesktopAtmosphereScene) throws -> AVAudioPCMBuffer {
        let notes: [Int]
        let spacing: Double
        switch scene {
        case .forest: (notes, spacing) = ([48, 55, 60, 64, 67, 72, 76], 3.6)
        case .rain: (notes, spacing) = ([45, 52, 57, 60, 64, 69, 72], 4.6)
        case .hearth: (notes, spacing) = ([43, 50, 55, 59, 62, 67, 71], 3.8)
        case .sea: (notes, spacing) = ([50, 57, 62, 66, 69, 74, 78], 5.2)
        }
        let phrase = [0, 3, 4, 2, 5, 3, 1, 4, 2, 6, 4, 3, 1, 3, 5, 2]
        let sampleRate = 24_000.0
        let count = Int(((Double(phrase.count) * spacing + 4.8) * sampleRate).rounded())
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let samples = buffer.floatChannelData?[0] else { throw Failure.bufferUnavailable }
        buffer.frameLength = AVAudioFrameCount(count)
        samples.initialize(repeating: 0, count: count)

        let attack = scene == .sea ? 0.7 : 0.035
        let decay = scene == .sea ? 1.7 : scene == .hearth ? 0.65 : 1.1
        let duration = decay * 5
        let noteFrames = Int(duration * sampleRate)
        func addNote(_ midi: Int, at start: Int, gain: Double) {
            let step = 2 * Double.pi * 440 * pow(2.0, Double(midi - 69) / 12) / sampleRate
            for frame in 0..<noteFrames {
                let time = Double(frame) / sampleRate
                let envelope = min(1, time / attack) * exp(-time / decay) * min(1, (duration - time) / 0.12)
                let angle = Double(frame) * step
                let tone = sin(angle) + (scene == .hearth ? 0.24 : 0.13) * sin(angle * 2)
                samples[(start + frame) % count] += Float(tone * envelope * gain)
            }
        }
        for (index, degree) in phrase.enumerated() {
            try Task.checkCancellation()
            let start = Int(((Double(index) * spacing + Double(index / 4) * 1.2) * sampleRate).rounded())
            addNote(notes[degree], at: start, gain: index.isMultiple(of: 4) ? 0.16 : 0.11)
            if index.isMultiple(of: 4) { addNote(notes[(index / 4) % 3] - 12, at: start, gain: 0.085) }
        }
        return buffer
    }
}

enum DesktopAtmosphereLoop {
    private enum Failure: Error { case invalidRecording }

    static func read(_ url: URL) throws -> AVAudioPCMBuffer {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard file.length > 0, file.length <= AVAudioFramePosition(AVAudioFrameCount.max),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw Failure.invalidRecording
        }
        try file.read(into: input)
        return try prepare(input)
    }

    // The same overlap used by the Web reader. Trim the bundled fades, then
    // join the tail to the head so AVAudioEngine can loop on its render thread.
    static func prepare(_ input: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        let frameCount = Int(input.frameLength)
        let sampleRate = input.format.sampleRate
        let trim = min(Int((sampleRate * 0.75).rounded()), frameCount / 8)
        let length = frameCount - 2 * trim
        let overlap = min(Int((sampleRate * 2).rounded()), length / 4)
        let body = length - 2 * overlap
        guard overlap > 1, let source = input.floatChannelData, !input.format.isInterleaved,
              let output = AVAudioPCMBuffer(pcmFormat: input.format, frameCapacity: AVAudioFrameCount(length - overlap)),
              let destination = output.floatChannelData else { throw Failure.invalidRecording }
        output.frameLength = output.frameCapacity
        for channel in 0..<Int(input.format.channelCount) {
            destination[channel].update(from: source[channel] + trim + overlap, count: body)
        }
        for index in 0..<overlap {
            let angle = Double(index) / Double(overlap - 1) * .pi / 2
            let tailGain = Float(cos(angle)), headGain = Float(sin(angle))
            for channel in 0..<Int(input.format.channelCount) {
                let samples = source[channel]
                destination[channel][body + index] = samples[trim + length - overlap + index] * tailGain
                    + samples[trim + index] * headGain
            }
        }
        return output
    }
}
