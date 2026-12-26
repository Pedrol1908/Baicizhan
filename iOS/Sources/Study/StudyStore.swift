import Foundation
import Observation

@MainActor
@Observable
final class StudyStore {
    private(set) var state: StudyState
    let training: TrainingJournal
    var alert: String?

    @ObservationIgnored private let stateURL: URL
    @ObservationIgnored private let unreadable: Bool
    @ObservationIgnored private var archive: RoundArchive?

    init(stateURL: URL = URL.applicationSupportDirectory
        .appending(path: "VocabularyPractice", directoryHint: .isDirectory)
        .appending(path: "progress.json"), initialWords: [VocabularyWord] = StarterDeck.words) {
        PracticeWrites.flush()
        self.stateURL = stateURL
        training = TrainingJournal(file: stateURL.deletingPathExtension().appendingPathExtension("training.json"))
        do {
            let data = try Data(contentsOf: stateURL)
            var restored = try JSONDecoder().decode(StudyState.self, from: data)
            restored.restoreWordIdentities()
            state = restored
            unreadable = false
        } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
            state = StudyState(words: initialWords)
            unreadable = false
        } catch {
            state = StudyState(words: [])
            unreadable = true
            alert = "已有学习记录无法读取。原来的文件仍保存在此设备上。"
        }
    }

    func begin(_ mode: StudyMode) -> UUID? {
        perform { $0.start(mode, now: .now, optionHistory: training.records.insights) } ?? nil
    }

    func resume(group: AccountStudyGroup) -> UUID? {
        guard state.activeRound(for: group) != nil else { return nil }
        return perform { $0.resume(group: group) } ?? nil
    }

    /// Starts a round from words already fetched from the official word book.
    /// The topic ids are the exact server sequence and are submitted as one group.
    func begin(_ group: AccountStudyGroup, words: [VocabularyWord], optionPool: StudyOptionPool = .init()) -> UUID? {
        guard words.count == group.topics.count, !words.isEmpty else {
            alert = "无法从官方词书载入这组单词，请稍后重试。"
            return nil
        }
        guard words.compactMap(\.topicID) == group.topics else {
            alert = "词条与当前计划的顺序不符，请刷新后重试。"
            return nil
        }
        return perform { $0.start(group: group, selectedWords: words, optionPool: optionPool, optionHistory: training.records.insights) } ?? nil
    }

    /// Legacy entry point retained for local fixtures and older saved screens.
    /// The online path above passes the exact official words instead of guessing.
    func begin(_ group: AccountStudyGroup, plan: AccountPlan) -> UUID? {
        let selected = plan.words(for: group.topics, in: state.words)
        guard selected.count == group.topics.count else {
            alert = "本地词库无法对应这组 topic。请先在「词库」载入当前官方词书。"
            return nil
        }
        if state.sourceBookID != plan.bookId && selected.contains(where: { $0.topicID == nil }) {
            alert = "当前词库不是从官方词书载入的，不能提交这组 topic。请先在「词库」载入当前官方词书。"
            return nil
        }
        return perform { $0.start(group: group, selectedWords: selected, optionHistory: training.records.insights) } ?? nil
    }

    func answer(_ value: String, roundID: UUID, elapsedMilliseconds: Int = 0, usedHint: Bool = false,
                responseMS: Int? = nil, backgroundSave: Bool = false) {
        guard let current = state.round, current.id == roundID, current.feedback == nil else { return }
        let before = state.round
        perform(backgroundSave: backgroundSave, roundOnly: true) {
            $0.answer(value, roundID: roundID, elapsedMilliseconds: elapsedMilliseconds, usedHint: usedHint)
        }
        guard let before, before.id == roundID, before.feedback == nil,
              let prompt = before.current, let round = state.round, round.id == roundID,
              round.current?.id == prompt.id, round.feedback != nil,
              let word = state.word(withID: prompt.wordID, in: roundID) else { return }
        if prompt.kind == .spelling {
            if !prompt.isRetry, before.needsCorrection != true, let answer = round.feedback {
                training.update(backgroundSave: backgroundSave) { data in
                    if data.spellings == nil { data.spellings = [] }
                    data.spellings?.append(SpellingSample(wordID: word.id, key: word.key, when: .now,
                        independent: answer.correct && answer.usedHint != true, promptID: prompt.id))
                }
            }
            if round.feedback?.correct == false, let slip = MissReason.letters(word.text, typed: value) {
                training.update(backgroundSave: backgroundSave) { data in
                    if data.spellingSlips == nil { data.spellingSlips = [:] }
                    data.spellingSlips?[slip, default: 0] += 1
                }
            }
            return
        }
        training.update(backgroundSave: backgroundSave) { data in
            if let picked = round.mistakenChoice {
                data.register(word, choice: picked, english: prompt.kind.selectsEnglish, kind: prompt.kind)
            }
            if data.insights == nil { data.insights = StudyInsights() }
            data.insights?.record(before: before, after: round, word: word, elapsed: responseMS, voice: state.hasPracticeVoice)
        }
    }

    /// Persist an in-progress composition without charging usage time or
    /// carrying the partial clock twice on a later scene transition.
    func checkpointDraft(roundID: UUID, promptID: UUID, spelling: String, hint: Bool) {
        guard let round = state.round, round.id == roundID, round.current?.id == promptID,
              round.current?.kind == .spelling, round.feedback == nil else { return }
        let draft = AnswerDraft(promptID: promptID, spelling: spelling, useTextChoices: false)
        guard (round.pausedDraft?.spelling ?? "") != spelling || (hint && round.pausedHint != true) else { return }
        perform(backgroundSave: true, roundOnly: true) {
            $0.pauseAnswer(roundID: roundID, promptID: promptID, elapsedMilliseconds: 0, usedHint: hint, draft: draft)
        }
    }

    func pauseAnswer(roundID: UUID, promptID: UUID, elapsedMilliseconds: Int, usedHint: Bool,
                     draft: AnswerDraft? = nil) {
        perform(roundOnly: true) {
            $0.pauseAnswer(roundID: roundID, promptID: promptID, elapsedMilliseconds: elapsedMilliseconds,
                           usedHint: usedHint, draft: draft)
        }
    }

    @discardableResult
    func advance(roundID: UUID, backgroundSave: Bool = false) -> StudyReceipt? {
        perform(backgroundSave: backgroundSave, roundOnly: true) { $0.advance(roundID: roundID, now: .now) } ?? nil
    }

    func markSynced(_ receiptID: UUID, synced: Bool) {
        perform { $0.markSynced(receiptID, synced: synced) }
    }

    func replaceWords(_ words: [VocabularyWord], bookID: Int32?) {
        perform { $0.replaceWords(words, bookID: bookID) }
    }

    func setGoal(_ value: Int) {
        perform { $0.dailyGoal = value }
    }

    func setReviewSpelling(_ enabled: Bool) {
        perform { $0.reviewSpelling = enabled }
    }

    func setDistractorStyle(_ style: DistractorStyle, for mode: StudyMode) {
        perform { $0.setDistractorStyle(style, for: mode) }
    }

    func setAdaptiveOptions(_ enabled: Bool) {
        perform { $0.adaptiveOptions = enabled }
    }

    func setAutomaticVoice(_ enabled: Bool) {
        perform { $0.automaticVoice = enabled }
        if !state.playsAutomatically { WordSpeech.shared.stop() }
    }

    func setManualVoice(_ enabled: Bool) {
        perform { $0.manualVoice = enabled }
        if !state.allowsReplay { WordSpeech.shared.stop() }
    }

    func setShowLearningPictures(_ enabled: Bool) {
        perform { $0.showLearningPictures = enabled }
    }

    func setAutoPronounce(_ enabled: Bool) {
        perform { $0.autoPronounce = enabled }
        if !state.autoPronounce { WordSpeech.shared.stop() }
    }

    func setNewWordStyle(_ style: NewWordStyle) {
        perform { $0.newWordStyle = style }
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
    private func perform<Result>(backgroundSave: Bool = false, roundOnly: Bool = false,
                                 _ action: (inout StudyState) -> Result) -> Result? {
        guard !unreadable else {
            alert = "请先恢复原有学习记录，再保存新的进度。"
            return nil
        }
        var next = state
        let result = action(&next)
        do {
            // A completed receipt can trigger account sync as soon as it is
            // observed. Publish it only after all pending saves have committed.
            let failure: @MainActor @Sendable () -> Void = { [weak self] in
                self?.alert = "这次作答尚未保存到设备，请检查储存空间。下一次保存会重试。"
            }
            if roundOnly, let round = next.round, state.round?.id == round.id {
                if archive?.id != round.id { archive = RoundArchive(next) }
                if let archive {
                    try PracticeWrites.saveData(to: stateURL, background: backgroundSave, encode: {
                        try archive.encode(round)
                    }, onFailure: failure)
                } else {
                    try PracticeWrites.save(next, to: stateURL, background: backgroundSave, onFailure: failure)
                }
            } else {
                // Any settings, book, profile or receipt edit invalidates the
                // cache, even if a resumed round retains the same identifier.
                archive = nil
                try PracticeWrites.save(next, to: stateURL, background: backgroundSave && next.round != nil, onFailure: failure)
            }
            state = next
            return result
        } catch {
            alert = "保存学习进度失败。请稍后重试。"
            return nil
        }
    }
}
