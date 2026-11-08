#if canImport(AVFoundation)
import Foundation
import AVFoundation

/// The upload derivative is separate from the verified original CAF. Sample
/// rate conversion requires the input-block API, not convert(to:from:).
/// Source: https://developer.apple.com/documentation/technotes/tn3136-avaudioconverter-performing-sample-rate-conversions
public enum ChatVoiceWAV {
    public static let maximumBytes = 3 * 1024 * 1024
    public static func convert(_ original: URL) throws -> Data {
        try Task.checkCancellation()
        let source = try AVAudioFile(forReading: original)
        let input = source.processingFormat
        guard input.sampleRate > 0, source.length > 0,
              Double(source.length) / input.sampleRate * 32_000 + 44 <= Double(maximumBytes) else {
            throw LibraryError.invalid("这段录音较长，暂不支持自动识别；原录音已保留，可导出或手动输入。")
        }
        guard let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input, to: output),
              let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 4096) else {
            throw LibraryError.invalid("录音格式暂无法转换，原录音已保留。")
        }
        var pcm = Data(), readError: Error?
        while true {
            try Task.checkCancellation()
            var conversionError: NSError?
            let status = converter.convert(to: converted, error: &conversionError) { requested, flag in
                guard source.framePosition < source.length else { flag.pointee = .endOfStream; return nil }
                guard let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: max(1, requested)) else { flag.pointee = .noDataNow; return nil }
                do {
                    try source.read(into: buffer, frameCount: min(buffer.frameCapacity, AVAudioFrameCount(source.length - source.framePosition)))
                    flag.pointee = buffer.frameLength > 0 ? .haveData : .endOfStream
                    return buffer.frameLength > 0 ? buffer : nil
                } catch { readError = error; flag.pointee = .endOfStream; return nil }
            }
            if let readError { throw readError }
            if let conversionError { throw conversionError }
            if status == .error { throw LibraryError.invalid("录音转换未完成，原录音已保留。") }
            if converted.frameLength > 0, let samples = converted.int16ChannelData {
                pcm.append(UnsafeBufferPointer(start: UnsafeRawPointer(samples[0]).assumingMemoryBound(to: UInt8.self), count: Int(converted.frameLength) * 2))
            }
            guard pcm.count + 44 <= maximumBytes else { throw LibraryError.invalid("这段录音较长，原录音已保留，可导出或手动输入。") }
            if status == .endOfStream { break }
            if status == .inputRanDry, converted.frameLength == 0 { throw LibraryError.invalid("录音转换未完成，原录音已保留。") }
        }
        guard !pcm.isEmpty else { throw LibraryError.invalid("录音中没有可识别的声音，原录音已保留。") }
        var wav = Data("RIFF".utf8)
        func append(_ value: UInt32, bytes: Int) { for shift in 0..<bytes { wav.append(UInt8(truncatingIfNeeded: value >> (shift * 8))) } }
        append(UInt32(pcm.count + 36), bytes: 4); wav.append(Data("WAVEfmt ".utf8))
        append(16, bytes: 4); append(1, bytes: 2); append(1, bytes: 2); append(16_000, bytes: 4)
        append(32_000, bytes: 4); append(2, bytes: 2); append(16, bytes: 2)
        wav.append(Data("data".utf8)); append(UInt32(pcm.count), bytes: 4); wav.append(pcm)
        return wav
    }
}
#endif
