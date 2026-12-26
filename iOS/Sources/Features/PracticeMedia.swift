import Foundation
import ImageIO
import AVFoundation
import os

enum StudyTrace {
    private static let log = OSLog(subsystem: "com.pedrol1908.vocabularypractice", category: "Practice")
    static func event(_ name: StaticString) { os_signpost(.event, log: log, name: name) }
}

enum PracticeAccent: String, CaseIterable {
    case us, uk
    static let preference = "study.voiceAccent"
    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: preference) ?? "") ?? .us
    }
    var language: String { self == .uk ? "en-GB" : "en-US" }
    var label: String { self == .uk ? "英音" : "美音" }

    func recording(_ word: VocabularyWord) -> String? {
        self == .uk ? word.audioUK : word.audioUS
    }
}

enum PracticeAsset: Hashable, Sendable {
    case image(URL), audio(URL)

    var url: URL {
        switch self {
        case .image(let url), .audio(let url): return url
        }
    }

    static func audioLink(_ path: String?) -> Self? {
        guard let path, let url = URL(string: path), url.scheme?.lowercased() == "https",
              url.host != nil else { return nil }
        return .audio(url)
    }

    var cacheKey: NSString {
        switch self {
        case .image(let url): return ("picture|" + url.absoluteString) as NSString
        case .audio(let url): return ("sound|" + url.absoluteString) as NSString
        }
    }

    /// Derive the next two from the real queue, including an inserted independent retry.
    static func upcoming(_ round: StudyRound, state: StudyState, accent: PracticeAccent) -> [Self] {
        var items: [Self] = []
        func add(_ item: Self?) {
            if let item, !items.contains(item) { items.append(item) }
        }
        for prompt in round.prompts.dropFirst(round.position + 1).prefix(2) {
            guard let word = state.word(withID: prompt.wordID, in: round.id) else { continue }
            if state.showLearningPictures {
                if let path = word.imageURL, let url = URL(string: path), url.scheme?.lowercased() == "https" {
                    add(.image(url))
                }
                for choice in prompt.pictures ?? [] where choice.url.scheme?.lowercased() == "https" {
                    add(.image(choice.url))
                }
            }
            if state.hasPracticeVoice {
                add(audioLink(accent.recording(word)))
                if state.allowsReplay, word.example != nil { add(audioLink(word.sentenceAudioURL)) }
            }
        }
        return items
    }
}

/// NSCache allows synchronous reads on the rendering thread. All mutations
/// remain on the PracticeMedia actor. A cache miss never decodes inline.
private final class DecodedThumbnails: @unchecked Sendable {
    private let memory = NSCache<NSString, CGImage>()

    init() {
        memory.countLimit = 8
        memory.totalCostLimit = 16 * 1024 * 1024
    }

    private func key(_ url: URL, pixels: Int) -> NSString {
        ("\(PracticeMedia.thumbnailSize(pixels))|" + url.absoluteString) as NSString
    }

    func read(_ url: URL, pixels: Int) -> CGImage? {
        memory.object(forKey: key(url, pixels: pixels))
    }

    func store(_ image: CGImage, url: URL, pixels: Int) {
        memory.setObject(image, forKey: key(url, pixels: pixels), cost: image.bytesPerRow * image.height)
    }

    func clear() { memory.removeAllObjects() }
}

/// Private, purgeable memory only. A foreground request joins an in-flight prefetch.
/// No disk files, cookies or audio session activation during prefetch.
actor PracticeMedia {
    static let shared = PracticeMedia()
    typealias Fetch = @Sendable (URL) async throws -> (Data, URLResponse)
    private let fetch: Fetch
    private let cache: NSCache<NSString, NSData> = {
        let storage = NSCache<NSString, NSData>()
        storage.totalCostLimit = 32 * 1024 * 1024
        storage.countLimit = 96
        return storage
    }()
    private var flights: [PracticeAsset: Task<Data, Error>] = [:]
    private nonisolated let bitmaps = DecodedThumbnails()
    private let audio: NSCache<NSString, AVAudioPlayer> = {
        let memory = NSCache<NSString, AVAudioPlayer>()
        memory.countLimit = 4
        memory.totalCostLimit = 4 * 1024 * 1024
        return memory
    }()
    private var generation = 0
    private var keys = Set<PracticeAsset>()
    private var failed = 0

    func usage() -> PracticeUsage {
        var bytes = PracticeUsage()
        bytes.failed = failed
        for key in keys {
            guard let data = cache.object(forKey: key.cacheKey) else { continue }
            switch key {
            case .audio: bytes.sounds += data.length
            case .image: bytes.images += data.length
            }
        }
        for name in ["StudyLexicon", "ReadingLexicon", "WordSources", "MorphyNet", "ExamSenseCounts", "BritishIPA", "PaperCounts"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "json"),
               let count = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                bytes.dictionary += count
            }
        }
        return bytes
    }
    static let maximumItemBytes = 6 * 1024 * 1024

    init(fetch: Fetch? = nil) {
        if let fetch { self.fetch = fetch }
        else {
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.httpMaximumConnectionsPerHost = 4
            config.timeoutIntervalForRequest = 4
            config.timeoutIntervalForResource = 10
            let session = URLSession(configuration: config)
            self.fetch = { url in try await session.data(from: url) }
        }
    }

    func reset() async {
        generation += 1
        cache.removeAllObjects()
        keys.removeAll()
        bitmaps.clear()
        audio.removeAllObjects()
        PreparedChoices.clear()
        StudyMeaning.resetTiles()
        SentenceMatch.clear()
        for flight in flights.values { flight.cancel() }
        flights.removeAll()
        PreparedMistake.clear()
        PreparedTip.clear()
        ChoiceHeights.clear()
        await MainActor.run { MeaningLabel.clear(); StressMark.clear() }
    }

    func discard(_ item: PracticeAsset) {
        cache.removeObject(forKey: item.cacheKey)
        audio.removeObject(forKey: item.cacheKey)
        if case .image = item { bitmaps.clear() }
        keys.remove(item)
    }

    static func thumbnailSize(_ pixels: Int) -> Int {
        pixels <= 512 ? 512 : pixels <= 850 ? 850 : pixels <= 1280 ? 1280 : 1600
    }

    nonisolated func cachedThumbnail(_ url: URL, pixels: Int) -> CGImage? {
        bitmaps.read(url, pixels: pixels)
    }

    func thumbnail(_ url: URL, pixels: Int) async throws -> CGImage {
        let item = PracticeAsset.image(url)
        let size = Self.thumbnailSize(pixels)
        if let hit = cachedThumbnail(url, pixels: pixels) { return hit }
        let token = generation
        let data = try await load(item)
        try Task.checkCancellation()
        guard token == generation else { throw CancellationError() }
        if let hit = cachedThumbnail(url, pixels: pixels) { return hit }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            discard(item)
            throw URLError(.cannotDecodeContentData)
        }
        if cache.object(forKey: item.cacheKey) != nil {
            bitmaps.store(image, url: url, pixels: pixels)
        }
        return image
    }

    func player(_ item: PracticeAsset) async throws -> AVAudioPlayer {
        let token = generation
        try Task.checkCancellation()
        if let hit = takeAudio(item) { return hit }
        let data = try await load(item)
        try Task.checkCancellation()
        guard token == generation else { throw CancellationError() }
        // The prefetcher may have populated the decoder cache while we
        // awaited the same transfer. A decoder is handed to one player only.
        if let hit = takeAudio(item) { return hit }
        return try AVAudioPlayer(data: data)
    }

    private func takeAudio(_ item: PracticeAsset) -> AVAudioPlayer? {
        let key = item.cacheKey
        guard let hit = audio.object(forKey: key) else { return nil }
        audio.removeObject(forKey: key)
        return hit
    }

    func load(_ item: PracticeAsset) async throws -> Data {
        try Task.checkCancellation()
        if let hit = cache.object(forKey: item.cacheKey) { return hit as Data }
        if let task = flights[item] { return try await task.value }
        let token = generation
        let task = Task<Data, Error> {
            let url = item.url
            guard url.scheme?.lowercased() == "https", url.host != nil, url.user == nil,
                  url.password == nil else { throw URLError(.badURL) }
            let (data, response) = try await fetch(url)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.scheme?.lowercased() == "https",
                  !data.isEmpty, data.count <= Self.maximumItemBytes,
                  http.mimeType?.hasPrefix("text/") != true else { throw URLError(.badServerResponse) }
            switch item {
            case .image:
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let meta = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let w = meta[kCGImagePropertyPixelWidth] as? Int,
                      let h = meta[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0,
                      w <= 24_000_000 / h else { throw URLError(.cannotDecodeContentData) }
            case .audio:
                guard http.mimeType?.hasPrefix("image/") != true else { throw URLError(.cannotDecodeContentData) }
            }
            let control = http.value(forHTTPHeaderField: "Cache-Control")?.lowercased() ?? ""
            if generation == token && !control.contains("no-store") {
                if keys.count >= 96 { keys = keys.filter { cache.object(forKey: $0.cacheKey) != nil } }
                keys.insert(item)
                cache.setObject(data as NSData, forKey: item.cacheKey, cost: data.count)
            }
            return data
        }
        flights[item] = task
        defer { if generation == token { flights[item] = nil } }
        do { return try await task.value }
        catch {
            if generation == token && !Task.isCancelled { failed += 1 }
            throw error
        }
    }

    func warm(_ items: [PracticeAsset], pixels: Int = 1280) async {
        // One speculative transfer at a time leaves room for the visible card.
        for item in items {
            guard !Task.isCancelled else { return }
            switch item {
            case .image(let url):
                _ = try? await thumbnail(url, pixels: pixels)
            case .audio:
                let token = generation
                guard audio.object(forKey: item.cacheKey) == nil,
                      let data = try? await load(item), !Task.isCancelled, generation == token,
                      audio.object(forKey: item.cacheKey) == nil, cache.object(forKey: item.cacheKey) != nil,
                      let decoder = try? AVAudioPlayer(data: data) else { continue }
                // Prepare/play only in WordSpeech after the user asks for audio.
                audio.setObject(decoder, forKey: item.cacheKey, cost: data.count)
            }
        }
    }
}
