import AVFoundation
import SwiftUI
import Observation

@Observable @MainActor
final class SpeechActivity {
    var busy = false
}

struct SentenceSpeechButton: View {
    let sentence: String
    let audio: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Button(audio == nil ? "朗读例句" : "播放例句", systemImage: "waveform") {
                guard phase == .active else { return }
                WordSpeech.shared.say(sentence, audioURL: audio)
            }
            .accessibilityIdentifier("word.sentenceAudio")
        }
    }
}

@MainActor
final class WordSpeech: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = WordSpeech()
    let activity = SpeechActivity()
    private var language = "en-US"
    private var speed: Float = 1

    private let synthesizer = AVSpeechSynthesizer()
    private let session = AVAudioSession.sharedInstance()
    private let downloads = URLSession(configuration: .ephemeral)
    private var loading: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var utterance: AVSpeechUtterance?
    private var fallbackText: String?
    private var isActive = false
    private var completion: (() -> Void)?

    private override init() {
        super.init()
        synthesizer.usesApplicationAudioSession = true
        synthesizer.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)),
            name: AVAudioSession.interruptionNotification, object: session)
        NotificationCenter.default.addObserver(self, selector: #selector(routeChanged(_:)),
            name: AVAudioSession.routeChangeNotification, object: session)
    }

    func say(_ text: String, audioURL: String? = nil, language: String = "en-US",
             speed: Float = 1, finished: (() -> Void)? = nil) {
        stop()
        guard !text.isEmpty else { return }
        activity.busy = true
        self.language = language
        self.speed = speed
        completion = finished
        guard let audioURL, let url = URL(string: audioURL),
              url.scheme?.lowercased() == "https" else {
            speak(text)
            return
        }
        // Buffer the short recording before ducking the user's music.
        loading = Task {
            do {
                let request = URLRequest(url: url, timeoutInterval: 4)
                let (data, response) = try await downloads.data(for: request)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode)
                else { throw URLError(.badServerResponse) }
                let recording = try AVAudioPlayer(data: data)
                recording.delegate = self
                recording.enableRate = true
                recording.rate = speed
                // Preparing a player can activate the audio session. Configure ducking first.
                guard activate(), recording.prepareToPlay() else { throw URLError(.cannotDecodeContentData) }
                player = recording
                fallbackText = text
                guard recording.play() else { throw URLError(.cannotDecodeContentData) }
            } catch {
                guard !Task.isCancelled else { return }
                player = nil
                fallbackText = nil
                speak(text)
            }
        }
    }

    private func activate() -> Bool {
        if isActive { return true }
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers])
            try session.setActive(true)
            isActive = true
            return true
        } catch {
            return false
        }
    }

    func readLine(_ text: String, speed: Float, finished: @escaping () -> Void) {
        say(text, speed: speed, finished: finished)
    }

    private func speak(_ text: String) {
        guard activate() else { stop(); return }
        let speech = AVSpeechUtterance(string: text)
        speech.voice = AVSpeechSynthesisVoice(language: language)
        speech.rate = 0.45 * speed
        utterance = speech
        synthesizer.speak(speech)
    }

    func stop() {
        activity.busy = false
        completion = nil
        loading?.cancel()
        loading = nil
        player?.stop()
        player = nil
        fallbackText = nil
        utterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        releaseSession()
    }

    private func releaseSession() {
        guard isActive else { return }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        isActive = false
    }

    private func finish(_ completed: Bool) {
        activity.busy = false
        releaseSession()
        let callback = completion
        completion = nil
        if completed { callback?() }
    }

    @objc private nonisolated func routeChanged(_ note: Notification) {
        guard let value = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: value) == .oldDeviceUnavailable else { return }
        Task { @MainActor in self.stop() }
    }

    @objc private nonisolated func interrupted(_ note: Notification) {
        guard let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: value) == .began else { return }
        Task { @MainActor in self.stop() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        recordingEnded(player, successfully: flag)
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        recordingEnded(player, successfully: false)
    }

    private nonisolated func recordingEnded(_ finished: AVAudioPlayer, successfully: Bool) {
        Task { @MainActor in
            guard self.player === finished else { return }
            let text = self.fallbackText
            self.player = nil
            self.fallbackText = nil
            if !successfully, let text {
                self.speak(text)
            } else {
                self.finish(true)
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        speechEnded(utterance, completed: true)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        speechEnded(utterance, completed: false)
    }

    private nonisolated func speechEnded(_ finished: AVSpeechUtterance, completed: Bool) {
        Task { @MainActor in
            guard self.utterance === finished else { return }
            self.utterance = nil
            self.finish(completed)
        }
    }
}
