#if DEBUG && targetEnvironment(simulator)
import AVFoundation

enum SimulatorAudio {
    /// An offline, silent PCM file with known duration. No bundled exam recordings.
    static func silentTrack() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".caf")
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000),
              let channel = buffer.floatChannelData?[0] else { throw PlanError.invalidData }
        buffer.frameLength = buffer.frameCapacity
        channel.update(repeating: 0, count: Int(buffer.frameLength))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        for _ in 0..<30 { try file.write(from: buffer) }
        return url
    }
}
#endif
