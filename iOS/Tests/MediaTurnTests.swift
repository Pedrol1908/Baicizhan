import XCTest
import UIKit
@testable import VocabularyPractice

final class MediaTurnTests: XCTestCase {
    @MainActor private func imageSource() -> PracticeMedia {
        let bytes = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        return PracticeMedia { url in
            let headers = ["Content-Type": "image/png",
                           "Cache-Control": url.path == "/private" ? "no-store" : "max-age=60"]
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!
            return (bytes, response)
        }
    }

    @MainActor func testWarmThumbnailUsesSameImageAndResetsWithMedia() async throws {
        let media = imageSource()
        let url = try XCTUnwrap(URL(string: "https://example.org/word.png"))
        XCTAssertNil(media.cachedThumbnail(url, pixels: 1080))
        await media.warm([.image(url)], pixels: 1200)
        let prepared = try XCTUnwrap(media.cachedThumbnail(url, pixels: 1080))
        let displayed = try await media.thumbnail(url, pixels: 1200)
        XCTAssertTrue(prepared === displayed)
        XCTAssertNil(media.cachedThumbnail(url, pixels: 480))
        await media.reset()
        XCTAssertNil(media.cachedThumbnail(url, pixels: 1080))
    }

    @MainActor func testDirectThumbnailReadRespectsNoStoreAndDiscard() async throws {
        let media = imageSource()
        let url = try XCTUnwrap(URL(string: "https://example.org/private"))
        _ = try await media.thumbnail(url, pixels: 400)
        XCTAssertNil(media.cachedThumbnail(url, pixels: 400))
        let shared = try XCTUnwrap(URL(string: "https://example.org/public"))
        _ = try await media.thumbnail(shared, pixels: 400)
        XCTAssertNotNil(media.cachedThumbnail(shared, pixels: 400))
        await media.discard(.image(shared))
        XCTAssertNil(media.cachedThumbnail(shared, pixels: 400))
    }
}
