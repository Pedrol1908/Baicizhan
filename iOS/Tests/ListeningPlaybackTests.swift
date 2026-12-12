import AVFoundation
import XCTest
@testable import VocabularyPractice

final class ListeningLoopTests: XCTestCase {
    func testHalfSecondAdjustmentsDoNotCrossEachOtherOrTheTrackEdges() throws {
        var loop = ListeningLoop()
        loop.markStart(at: 0.2, duration: 10)
        loop.markEnd(at: 0.201, duration: 10)
        XCTAssertNil(loop.b)
        loop.markEnd(at: 9.8, duration: 10)
        loop = try XCTUnwrap(loop.adjusting(.start, by: -0.5, duration: 10))
        XCTAssertEqual(loop.a, 0)
        XCTAssertNil(loop.adjusting(.start, by: -0.5, duration: 10))
        loop = try XCTUnwrap(loop.adjusting(.end, by: 0.5, duration: 10))
        XCTAssertEqual(loop.b, 10)
        XCTAssertNil(loop.adjusting(.end, by: 0.5, duration: 10))
        XCTAssertNil(loop.adjusting(.start, by: 10, duration: 10))
        XCTAssertNil(loop.adjusting(.end, by: -12, duration: 10))
        XCTAssertNil(loop.adjusting(.end, by: .nan, duration: 10))
        XCTAssertNil(loop.adjusting(.end, by: 1, duration: .infinity))
        XCTAssertEqual(loop.segment, 0...10)
    }

    func testFiniteCountStopsExactlyAndResetsAfterChangingMarkers() throws {
        var loop = ListeningLoop()
        loop.setLimit(.three)
        loop.reachedEnd()
        XCTAssertEqual(loop.completed, 0)
        loop.markStart(at: 1, duration: 30)
        loop.markEnd(at: 6, duration: 30)
        loop.reachedEnd()
        loop.reachedEnd()
        XCTAssertFalse(loop.finished)
        loop.reachedEnd()
        loop.reachedEnd()
        XCTAssertTrue(loop.finished)
        XCTAssertEqual(loop.completed, 3)
        loop = try XCTUnwrap(loop.adjusting(.start, by: 0.5, duration: 30))
        XCTAssertEqual(loop.completed, 0)
        XCTAssertEqual(loop.a, 1.5)
        loop.setLimit(.continuous)
        for _ in 0..<20 { loop.reachedEnd() }
        XCTAssertFalse(loop.finished)
        XCTAssertEqual(loop.completed, 20)
        loop.markStart(at: 3, duration: 30)
        XCTAssertNil(loop.b)
        XCTAssertEqual(loop.completed, 0)
    }

    func testMarkerFormattingRollsOverAtOneMinute() {
        XCTAssertEqual(ListeningLoop.timeLabel(59.98, tenths: true), "1:00.0")
        XCTAssertEqual(ListeningLoop.timeLabel(59.98), "0:59")
        XCTAssertEqual(ListeningLoop.timeLabel(3661.2, tenths: true), "61:01.2")
        XCTAssertEqual(ListeningLoop.timeLabel(.nan), "–:––")
    }
}

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ListeningPlaybackTests: XCTestCase {
    private func waitUntil(line: UInt = #line, _ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(30))
        while clock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Timed out waiting for AVPlayer", line: line)
        throw URLError(.timedOut)
    }

    func testFiniteLoopUsesActualPlaybackNotificationsAndStopsAtA() async throws {
        let url = try SimulatorAudio.silentTrack()
        let player = ListeningPlayback()
        defer { player.close(); try? FileManager.default.removeItem(at: url) }
        player.player.isMuted = true
        player.load(url, autoplay: false)
        try await waitUntil { player.ready && player.duration.isFinite }
        let item = try XCTUnwrap(player.player.currentItem)
        let observer = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak player] notification in
            guard let ended = notification.object as? AVPlayerItem else { return }
            Task { @MainActor in player?.ended(ended) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        player.seek(1)
        try await waitUntil { !player.seeking && abs(player.elapsed - 1) < 0.05 }
        player.markStart()
        player.seek(1.6)
        try await waitUntil { !player.seeking && abs(player.elapsed - 1.6) < 0.05 }
        player.markEnd()
        try await waitUntil { !player.seeking && abs(player.elapsed - 1) < 0.05 }
        player.setLimit(.three)
        try await waitUntil { !player.seeking && abs(player.elapsed - 1) < 0.05 }
        player.play()
        try await waitUntil { player.loop.finished && !player.playing && abs(player.elapsed - 1) < 0.05 }
        XCTAssertEqual(player.loop.completed, 3)
        XCTAssertNil(player.error)
        XCTAssertEqual(player.player.rate, 0)
    }

    func testRealItemWhilePausedSeeksRewindsResetsAndRejectsOldFailures() async throws {
        let url = try SimulatorAudio.silentTrack()
        let player = ListeningPlayback()
        defer { player.close(); try? FileManager.default.removeItem(at: url) }
        player.load(url, autoplay: false)
        try await waitUntil { player.ready && player.duration.isFinite }
        XCTAssertEqual(player.duration, 30, accuracy: 0.1)
        let item = try XCTUnwrap(player.player.currentItem)
        player.seek(3)
        try await waitUntil { abs(player.elapsed - 3) < 0.1 }
        player.markStart()
        player.seek(9)
        try await waitUntil { abs(player.elapsed - 9) < 0.1 }
        player.markEnd()
        try await waitUntil { abs(player.elapsed - 3) < 0.1 }
        XCTAssertFalse(player.playing)
        XCTAssertEqual(item.forwardPlaybackEndTime.seconds, 9, accuracy: 0.1)
        player.adjust(.start, by: 0.5)
        try await waitUntil { abs(player.elapsed - 3.5) < 0.1 }
        player.ended(item)
        XCTAssertEqual(player.loop.completed, 0)
        player.clearLoop()
        XCTAssertFalse(item.forwardPlaybackEndTime.isValid)
        XCTAssertNil(player.loop.segment)
        player.load(url, autoplay: false)
        player.failedToPlay(item)
        XCTAssertNil(player.error)
        let replacement = try XCTUnwrap(player.player.currentItem)
        player.failedToPlay(replacement)
        XCTAssertFalse(player.playing)
        XCTAssertNotNil(player.error)
        player.close()
        XCTAssertNil(player.player.currentItem)
    }
}
#endif
