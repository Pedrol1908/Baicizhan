import Foundation
import Observation

@MainActor
@Observable
final class StudyStore {
    private(set) var state: StudyState
    var alert: String?

    @ObservationIgnored private let stateURL: URL
    @ObservationIgnored private let unreadable: Bool

    init(stateURL: URL = URL.applicationSupportDirectory
        .appending(path: "VocabularyPractice", directoryHint: .isDirectory)
        .appending(path: "progress.json")) {
        self.stateURL = stateURL
        do {
            let data = try Data(contentsOf: stateURL)
            state = try JSONDecoder().decode(StudyState.self, from: data)
            unreadable = false
        } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
            state = StudyState(words: StarterDeck.words)
            unreadable = false
        } catch {
            state = StudyState(words: [])
            unreadable = true
            alert = "已有学习记录无法读取。原来的文件仍保存在此设备上。"
        }
    }

    func begin(_ mode: StudyMode) -> UUID? {
        perform { $0.start(mode, now: .now) } ?? nil
    }

    func answer(_ value: String, roundID: UUID) {
        perform { $0.answer(value, roundID: roundID) }
    }

    func advance(roundID: UUID) {
        perform { $0.advance(roundID: roundID, now: .now) }
    }

    func setGoal(_ value: Int) {
        perform { $0.dailyGoal = value }
    }

    func setReviewSpelling(_ enabled: Bool) {
        perform { $0.reviewSpelling = enabled }
    }

    func importWords(from url: URL) async -> ImportReport? {
        do {
            let words = try await Task.detached(priority: .userInitiated) {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                let separator: Character = url.pathExtension.lowercased() == "csv" ? "," : "\t"
                return try WordFile.decode(data, separator: separator)
            }.value
            return perform { $0.add(words) }
        } catch {
            alert = (error as? WordFile.Problem)?.errorDescription ?? "无法读取这个词表。"
            return nil
        }
    }

    @discardableResult
    private func perform<Result>(_ action: (inout StudyState) -> Result) -> Result? {
        guard !unreadable else {
            alert = "请先恢复原有学习记录，再保存新的进度。"
            return nil
        }
        var next = state
        let result = action(&next)
        do {
            let directory = stateURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: stateURL, options: .atomic)
            state = next
            return result
        } catch {
            alert = "保存学习进度失败。请稍后重试。"
            return nil
        }
    }
}
