import AVFoundation
import SwiftUI
import Observation
import os

// A decoder has one owner at a time. The queue removes it from the slot during
// preparation. Cancellation never waits for prepareToPlay() to return.
final class SpeechRequest<Decoder: AnyObject>: Sendable {
    private struct State {
        var decoder: Decoder?
        var ready = false
        var cancelled = false
    }

    private let slot: OSAllocatedUnfairLock<State>
    init(taking decoder: inout Decoder?) {
        slot = OSAllocatedUnfairLock(uncheckedState: State(decoder: decoder))
        decoder = nil
    }

    var cancelled: Bool { slot.withLock { $0.cancelled } }
    func cancel() { slot.withLock { $0.cancelled = true } }

    func prepare(_ operation: (Decoder) -> Bool) {
        let decoder: Decoder? = slot.withLockUnchecked { state in
            guard !state.cancelled, !state.ready else { return nil }
            defer { state.decoder = nil }
            return state.decoder
        }
        guard let decoder, operation(decoder) else { return }
        slot.withLockUnchecked {
            $0.decoder = decoder
            $0.ready = true
        }
    }

    // After detaching the delegate and invalidating callbacks the main actor
    // gives exclusive ownership back to the serial session queue.
    func retire(_ decoder: inout Decoder?) {
        guard let retired = decoder else { return }
        decoder = nil
        slot.withLockUnchecked {
            $0.cancelled = true
            $0.decoder = retired
            $0.ready = true
        }
    }

    func takePrepared(discarding: Bool = false) -> Decoder? {
        slot.withLockUnchecked { state in
            guard state.ready, discarding || !state.cancelled else { return nil }
            defer { state.decoder = nil }
            return state.decoder
        }
    }
}

// Calls run on the serial session queue. An old release cannot undo a newer
// activation. The injectable operations let tests run without a device session.
final class SpeechSession: Sendable {
    typealias Request = SpeechRequest<AVAudioPlayer>
    private let active = OSAllocatedUnfairLock<Request?>(initialState: nil)

    func activate(_ request: Request, rate: Float, configure: () throws -> Void = {
        let session = AVAudioSession.sharedInstance()
        let options: AVAudioSession.CategoryOptions = [.mixWithOthers, .duckOthers]
        // Other learning tools can change the shared session between words.
        // Consult the live category before asking the audio server to rebuild it.
        if session.category != .playback || session.mode != .default || session.categoryOptions != options {
            try session.setCategory(.playback, mode: .default, options: options)
        }
    }, enable: () throws -> Void = {
        try AVAudioSession.sharedInstance().setActive(true)
    }) -> Bool {
        guard !request.cancelled else { return false }
        do {
            try configure()
            guard !request.cancelled else { return false }
            try enable()
            active.withLock { $0 = request }
            request.prepare { recording in
                recording.enableRate = true
                recording.rate = rate
                return recording.prepareToPlay()
            }
            return !request.cancelled
        } catch { return false }
    }

    func release(_ request: Request, deactivate: () -> Void = {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }) {
        request.takePrepared(discarding: true)?.stop()
        let ownsSession = active.withLock { owner in
            guard owner === request else { return false }
            owner = nil
            return true
        }
        if ownsSession { deactivate() }
    }
}

@Observable @MainActor
final class SpeechActivity {
    @ObservationIgnored private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    var busy = false {
        didSet {
            guard oldValue && !busy else { return }
            let pending = waiters.values
            waiters.removeAll(keepingCapacity: true)
            for waiter in pending { waiter.resume() }
        }
    }

    var waitingCount: Int { waiters.count }

    func waitUntilIdle() async {
        // A completion may synchronously start another word or sentence.
        while busy && !Task.isCancelled {
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    if Task.isCancelled || !busy { continuation.resume() }
                    else { waiters[id] = continuation }
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    self?.waiters.removeValue(forKey: id)?.resume()
                }
            }
        }
    }
}

@Observable @MainActor
final class SpokenRange {
    var sentence = ""
    var estimated = false
    var range: NSRange?
    func clear() {
        if !sentence.isEmpty { sentence = "" }
        if estimated { estimated = false }
        if range != nil { range = nil }
    }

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

    // Reading activity.busy, silent practice and recorded pronunciations
    // should not pay the first-use speech synthesis cost on the UI thread.
    private lazy var synthesizer: AVSpeechSynthesizer = {
        let engine = AVSpeechSynthesizer()
        engine.usesApplicationAudioSession = true
        engine.delegate = self
        return engine
    }()
    private var loading: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var utterance: AVSpeechUtterance?
    private var fallbackText: String?
    // Session activation can wait on the audio server. Keep all changes in
    // request order, including cancellation while activation is in flight.
    private let sessionQueue = DispatchQueue(label: "practice.speech.session", qos: .userInitiated)
    private let sessionOwner = SpeechSession()
    private var sessionRequest: SpeechSession.Request?
    private var voices = [String: AVSpeechSynthesisVoice]()
    private var completion: (() -> Void)?

    private override init() {
        super.init()
        // AVAudioSession posts for the single application audio session.
        // Avoid initializing it on the first rendering of an idle speaker.

        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)),
            name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(routeChanged(_:)),
            name: AVAudioSession.routeChangeNotification, object: nil)
    }

    func sayWord(_ word: VocabularyWord, accent: PracticeAccent = .current) {
        say(word.text, audioURL: accent.recording(word), language: accent.language)
    }

    func say(_ text: String, audioURL: String? = nil, language: String = PracticeAccent.current.language,
             speed: Float = 1, finished: (() -> Void)? = nil) {
        guard !text.isEmpty else { stop(); return }
        cancelCurrent(replacing: true)
        if !activity.busy { activity.busy = true }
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
            let hadRecording = recording != nil
            let request = SpeechSession.Request(taking: &recording)
            sessionRequest = request
            let active = await activate(request, rate: speed)
            guard !Task.isCancelled, sessionRequest === request else { return }
            self.loading = nil
            guard active else { stop(); return }
            if let recording = request.takePrepared() {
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
            if let asset, hadRecording { Task { await PracticeMedia.shared.discard(asset) } }
            speak(text)
        }
    }

    private func follow(_ recording: AVAudioPlayer, text: String) {
        guard text.contains(where: \.isWhitespace) else { return }
        let words = text.split(whereSeparator: \.isWhitespace)
        let duration = recording.duration
        guard words.count > 1, duration.isFinite, duration > 0 else { return }
        let rate = Double(text.utf16.count) / duration
        cursor.sentence = text
        cursor.estimated = true
        let ranges = words.map { NSRange($0.startIndex..<$0.endIndex, in: text) }
        following = Task { [weak self, weak recording] in
            while !Task.isCancelled, let self, let recording, self.player === recording {
                let position = rate * recording.currentTime
                let match = ranges.first { Double(NSMaxRange($0)) > position }
                if self.cursor.range != match { self.cursor.range = match }
                do { try await Task.sleep(for: .milliseconds(60)) } catch { break }
            }
        }
    }

    private func activate(_ request: SpeechSession.Request, rate: Float) async -> Bool {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [sessionOwner] in
                continuation.resume(returning: sessionOwner.activate(request, rate: rate))
            }
        }
    }

    func readLine(_ text: String, speed: Float, finished: @escaping () -> Void) {
        say(text, speed: speed, finished: finished)
    }

    private func speak(_ text: String) {
        guard sessionRequest != nil else { stop(); return }
        let speech = AVSpeechUtterance(string: text)
        if voices[language] == nil { voices[language] = AVSpeechSynthesisVoice(language: language) }
        speech.voice = voices[language]
        speech.rate = 0.45 * speed
        cursor.sentence = text
        utterance = speech
        synthesizer.speak(speech)
    }

    func stop() { cancelCurrent(replacing: false) }

    private func cancelCurrent(replacing: Bool) {
        guard activity.busy || sessionRequest != nil || loading != nil || player != nil || utterance != nil else { return }
        sessionRequest?.cancel()
        following?.cancel()
        following = nil
        cursor.clear()
        // A replacement is already committed to start. Avoid waking every
        // waiter and toggling every waveform between these two recordings.
        if !replacing { activity.busy = false }
        completion = nil
        loading?.cancel()
        loading = nil
        if let request = sessionRequest, player != nil {
            player?.delegate = nil
            request.retire(&player)
        } else {
            player?.stop()
            player = nil
        }
        fallbackText = nil
        if utterance != nil {
            utterance = nil
            synthesizer.stopSpeaking(at: .immediate)
        }
        releaseSession()
    }

    private func releaseSession() {
        guard let request = sessionRequest else { return }
        sessionRequest = nil
        sessionQueue.async { [sessionOwner] in sessionOwner.release(request) }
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
