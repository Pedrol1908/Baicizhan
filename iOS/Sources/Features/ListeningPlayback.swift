import AVFoundation
import Observation

@MainActor
@Observable
final class ListeningPlayback {
    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?
    @ObservationIgnored private var activeSession = false
    @ObservationIgnored private var seekTicket: UUID?
    private(set) var loop = ListeningLoop()
    private(set) var playing = false
    private(set) var ready = false
    private(set) var error: String?
    var speed: Float = 1 {
        didSet { if playing && ready && seekTicket == nil { player.rate = speed } }
    }

    var seeking: Bool { seekTicket != nil }
    var elapsed: Double { player.currentTime().seconds }
    var duration: Double { player.currentItem?.duration.seconds ?? .nan }

    func load(_ url: URL, autoplay: Bool = true) {
        WordSpeech.shared.yieldSession()
        close()
        error = nil
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        statusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            Task { @MainActor in
                guard let self, observed === self.player.currentItem else { return }
                switch observed.status {
                case .readyToPlay:
                    guard !self.ready else { return }
                    self.ready = true
                    if self.playing && self.seekTicket == nil { self.resumeAudio() }
                case .failed: self.fail("官方音频加载失败")
                default: break
                }
            }
        }
        if autoplay { play() }
    }

    func play() {
        guard error == nil, player.currentItem != nil else { return }
        if loop.finished { loop.resetCount() }
        playing = true
        guard ready, seekTicket == nil else { return }
        if let segment = loop.segment, elapsed >= segment.upperBound || elapsed < segment.lowerBound {
            seek(segment.lowerBound)
        } else if duration.isFinite, elapsed >= duration {
            seek(0)
        } else {
            resumeAudio()
        }
    }

    private func resumeAudio() {
        do {
            if !activeSession {
                let audio = AVAudioSession.sharedInstance()
                try audio.setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers, .duckOthers])
                try audio.setActive(true)
                activeSession = true
            }
            player.playImmediately(atRate: speed)
        } catch { fail("无法启动音频播放") }
    }

    func stop() {
        playing = false
        player.pause()
        if activeSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
            activeSession = false
        }
    }

    func close() {
        stop()
        statusObserver?.invalidate()
        statusObserver = nil
        seekTicket = nil
        player.currentItem?.cancelPendingSeeks()
        player.replaceCurrentItem(with: nil)
        ready = false
        loop = ListeningLoop()
    }

    private func fail(_ message: String) {
        stop()
        seekTicket = nil
        error = message
    }

    func failedToPlay(_ item: AVPlayerItem) {
        guard item === player.currentItem else { return }
        fail("音频播放中断，请重新加载")
    }

    func seek(_ seconds: Double) {
        guard let item = player.currentItem, error == nil, ready, seconds.isFinite else { return }
        let target = loop.position(for: max(0, duration.isFinite ? min(duration, seconds) : seconds))
        let ticket = UUID()
        seekTicket = ticket
        player.pause()
        let time = CMTime(seconds: target, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.seekTicket == ticket, item === self.player.currentItem else { return }
                self.seekTicket = nil
                guard finished else { self.stop(); return }
                if self.playing { self.resumeAudio() }
            }
        }
    }

    @discardableResult
    func playLine(_ line: ListeningLine) -> Bool {
        guard ready, error == nil, duration.isFinite, line.start >= 0, line.start < duration,
              line.end <= duration + 0.25, min(duration, line.end) >= line.start + 0.1 else { return false }
        loop.markStart(at: line.start, duration: duration)
        loop.markEnd(at: min(duration, line.end), duration: duration)
        playing = true
        applySegment()
        return true
    }

    func markStart() {
        let position = elapsed
        guard position.isFinite, position >= 0, duration.isFinite, position < duration else { return }
        player.currentItem?.forwardPlaybackEndTime = .invalid
        loop.markStart(at: position, duration: duration)
    }

    func markEnd() {
        let position = elapsed
        guard loop.canEnd(at: position, duration: duration) else { return }
        loop.markEnd(at: position, duration: duration)
        applySegment()
    }

    func adjust(_ marker: ListeningLoop.Marker, by delta: Double) {
        guard let adjusted = loop.adjusting(marker, by: delta, duration: duration) else { return }
        loop = adjusted
        applySegment()
    }

    private func applySegment() {
        guard let segment = loop.segment else { return }
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: segment.upperBound, preferredTimescale: 600)
        seek(segment.lowerBound)
    }

    func clearLoop() {
        player.currentItem?.forwardPlaybackEndTime = .invalid
        loop = ListeningLoop()
    }

    func setLimit(_ value: ListeningLoop.Limit) {
        guard loop.limit != value else { return }
        loop.setLimit(value)
        if let start = loop.segment?.lowerBound { seek(start) }
    }

    func ended(_ item: AVPlayerItem) {
        guard item === player.currentItem, playing, seekTicket == nil, error == nil else { return }
        if let segment = loop.segment {
            guard elapsed >= segment.upperBound - 0.05 else { return }
            loop.reachedEnd()
            if loop.finished { stop() }
            seek(segment.lowerBound)
        } else {
            // Ignore a delayed notification after clearing B or changing the range.
            guard !duration.isFinite || elapsed >= duration - 0.05 else { return }
            stop()
            seek(0)
        }
    }
}
