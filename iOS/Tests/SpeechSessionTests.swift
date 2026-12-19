import AVFoundation
import XCTest
@testable import VocabularyPractice

final class SpeechSessionTests: XCTestCase {
    private final class Decoder {
        var prepared = false
    }

    private func voiceRequest() -> SpeechSession.Request {
        var recording: AVAudioPlayer? = nil
        return SpeechSession.Request(taking: &recording)
    }

    func testPreparationHandsOffDecoderOnlyOnce() {
        var source: Decoder? = Decoder()
        let request = SpeechRequest(taking: &source)
        XCTAssertNil(source)
        XCTAssertNil(request.takePrepared())
        request.prepare { decoder in
            XCTAssertNil(request.takePrepared())
            decoder.prepared = true
            return true
        }
        request.prepare { _ in XCTFail("prepared twice"); return true }
        XCTAssertEqual(request.takePrepared()?.prepared, true)
        XCTAssertNil(request.takePrepared())
        XCTAssertNil(request.takePrepared(discarding: true))
    }

    func testCancelledPreparationCanOnlyBeDiscarded() {
        var source: Decoder? = Decoder()
        let request = SpeechRequest(taking: &source)
        request.prepare { _ in
            request.cancel()
            return true
        }
        XCTAssertNil(request.takePrepared())
        XCTAssertNotNil(request.takePrepared(discarding: true))
        XCTAssertNil(request.takePrepared(discarding: true))
    }

    func testCancellationBeforeAndDuringConfigurationSkipsActivation() {
        let session = SpeechSession()
        for before in [true, false] {
            let request = voiceRequest()
            if before { request.cancel() }
            let activated = session.activate(request, rate: 1, configure: {
                XCTAssertFalse(before)
                request.cancel()
            }, enable: { XCTFail("activated a cancelled request") })
            XCTAssertFalse(activated)
            session.release(request) { XCTFail("released an unowned session") }
        }
    }

    func testCancellationDuringActivationRestoresMusicExactlyOnce() {
        let session = SpeechSession()
        let request = voiceRequest()
        var releases = 0
        XCTAssertFalse(session.activate(request, rate: 1, configure: {}, enable: { request.cancel() }))
        session.release(request) { releases += 1 }
        session.release(request) { releases += 1 }
        XCTAssertEqual(releases, 1)
    }

    func testLateReleasesCannotInterruptReplacementVoice() {
        let session = SpeechSession()
        var current = voiceRequest()
        XCTAssertTrue(session.activate(current, rate: 1, configure: {}, enable: {}))
        for _ in 0..<100 {
            let old = current
            old.cancel()
            current = voiceRequest()
            XCTAssertTrue(session.activate(current, rate: 1, configure: {}, enable: {}))
            session.release(old) { XCTFail("stale release interrupted the next voice") }
        }
        var releases = 0
        session.release(current) { releases += 1 }
        XCTAssertEqual(releases, 1)
    }

    func testActivationFailureDoesNotReleaseAnotherSession() {
        enum Failure: Error { case unavailable }
        let session = SpeechSession()
        let request = voiceRequest()
        XCTAssertFalse(session.activate(request, rate: 1, configure: {}, enable: { throw Failure.unavailable }))
        session.release(request) { XCTFail("deactivated after failed activation") }
    }
}
