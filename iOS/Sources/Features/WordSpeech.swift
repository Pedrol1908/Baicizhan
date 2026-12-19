import AVFoundation
import SwiftUI
import Observation
import os

// Accessed exclusively on the serial audio queue. No callbacks onto the main
// thread while the queue owns the audio session.
private final class SpeechSession: @unchecked Sendable {
    private var active = false

    func activate(_ recording: AVAudioPlayer?, rate: Float, cancelled: () -> Bool) -> (Bool, Bool) {
        guard !cancelled() else { return (false, false) }
        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.playback, mode: .default, options: [.mixWithOthers, .duckOthers])
            guard !cancelled() else { return (false, false) }
            try audio.setActive(true)
            active = true
            guard !cancelled(), let recording else { return (true, false) }
            recording.enableRate = true
            recording.rate = rate
            let prepared = recording.prepareToPlay()
            if cancelled() { recording.stop(); return (true, false) }
            return (true, prepared)
        } catch { return (false, false) }
    }

    func release() {
        guard active else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        active = false
    }
}

@Observable @MainActor
final class SpeechActivity {
    var busy = false
}

@Observable @MainActor
final class SpokenRange {
    var sentence = ""
    var estimated = false
    var range: NSRange?
    func clear() { sentence = ""; estimated = false; range = nil }

    func mark(_ input: AttributedString, text: String, color: Color) -> AttributedString {
        guard sentence == text, let range, let span = Range(range, in: text),
              let styled = Range(span, in: input) else { return input }
        var result = input
        result[styled].backgroundColor = color.opacity(0.24)
        return result
    }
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
    let cursor = SpokenRange()
    private var following: Task<Void, Never>?
    private var language = "en-US"
    private var speed: Float = 1

    private let synthesizer = AVSpeechSynthesizer()
    private let session = AVAudioSession.sharedInstance()
    private var loading: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var utterance: AVSpeechUtterance?
    private var fallbackText: String?
    // Session activation can wait on the audio server. Keep all changes in
    // request order, including cancellation while activation is in flight.
    private let sessionQueue = DispatchQueue(label: "practice.speech.session", qos: .userInitiated)
    private let sessionOwner = SpeechSession()
    private var sessionRequested = false
    private var voices = [String: AVSpeechSynthesisVoice]()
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

    func sayWord(_ word: VocabularyWord, accent: PracticeAccent = .current) {
        say(word.text, audioURL: accent.recording(word), language: accent.language)
    }

    func say(_ text: String, audioURL: String? = nil, language: String = PracticeAccent.current.language,
             speed: Float = 1, finished: (() -> Void)? = nil) {
        stop()
        guard !text.isEmpty else { return }
        activity.busy = true
        self.language = language
        self.speed = speed
        completion = finished
        let asset = PracticeAsset.audioLink(audioURL)
        loading = Task {
            var recording: AVAudioPlayer?
            if let asset {
                do { recording = try await PracticeMedia.shared.player(asset) }
                catch {
                    guard !Task.isCancelled else { return }
                    await PracticeMedia.shared.discard(asset)
                }
            }
            guard !Task.isCancelled else { return }
            // Buffer before ducking. The session queue owns the decoder until
            // preparation has completed. Only the main actor starts playback.
            let ready = await activate(recording, rate: speed)
            guard !Task.isCancelled else { return }
            self.loading = nil
            guard ready.active else { stop(); return }
            if let recording, ready.prepared {
                recording.delegate = self
                player = recording
                fallbackText = text
                if recording.play() {
                    follow(recording, text: text)
                    return
                }
                player = nil
                fallbackText = nil
            }
            if let asset, recording != nil { Task { await PracticeMedia.shared.discard(asset) } }
            speak(text)
        }
    }

    private func follow(_ recording: AVAudioPlayer, text: String) {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count > 1, recording.duration.isFinite, recording.duration > 0 else { return }
        cursor.sentence = text
        cursor.estimated = true
        let ranges = words.map { NSRange($0.startIndex..<$0.endIndex, in: text) }
        following = Task { [weak self, weak recording] in
            while !Task.isCancelled, let self, let recording, self.player === recording {
                let position = Double(text.utf16.count) * recording.currentTime / recording.duration
                let match = ranges.first { Double(NSMaxRange($0)) > position }
                if self.cursor.range != match { self.cursor.range = match }
                do { try await Task.sleep(for: .milliseconds(60)) } catch { break }
            }
        }
    }

    private func activate(_ recording: AVAudioPlayer?, rate: Float) async -> (active: Bool, prepared: Bool) {
        sessionRequested = true
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let owner = sessionOwner
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                sessionQueue.async {
                    let ready = owner.activate(recording, rate: rate) { cancelled.withLock { $0 } }
                    continuation.resume(returning: (active: ready.0, prepared: ready.1))
                }
            }
        } onCancel: { cancelled.withLock { $0 = true } }
    }

    func readLine(_ text: String, speed: Float, finished: @escaping () -> Void) {
        say(text, speed: speed, finished: finished)
    }

    private func speak(_ text: String) {
        guard sessionRequested else { stop(); return }
        let speech = AVSpeechUtterance(string: text)
        if voices[language] == nil { voices[language] = AVSpeechSynthesisVoice(language: language) }
        speech.voice = voices[language]
        speech.rate = 0.45 * speed
        cursor.sentence = text
        utterance = speech
        synthesizer.speak(speech)
    }

    func stop() {
        guard activity.busy || sessionRequested || loading != nil || player != nil || utterance != nil else { return }
        following?.cancel()
        following = nil
        cursor.clear()
        activity.busy = false
        completion = nil
        loading?.cancel()
        loading = nil
        player?.stop()
        player = nil
        fallbackText = nil
        if utterance != nil {
            utterance = nil
            synthesizer.stopSpeaking(at: .immediate)
        }
        releaseSession()
    }

    private func releaseSession() {
        guard sessionRequested else { return }
        sessionRequested = false
        sessionQueue.async { [sessionOwner] in sessionOwner.release() }
    }

    /// A separate player/recorder must not inherit a queued deactivation.
    /// This barrier is used on switching audio features, never between cards.
    func yieldSession() {
        stop()
        sessionQueue.sync {}
    }

    private func finish(_ completed: Bool) {
        following?.cancel()
        following = nil
        cursor.clear()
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
                self.following?.cancel()
                self.cursor.clear()
                self.speak(text)
            } else {
                self.finish(true)
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.utterance === utterance else { return }
            self.cursor.range = range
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
