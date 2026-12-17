import NaturalLanguage
import SwiftUI
import UIKit

/// Display the remote card image with a memory-only session.
private struct LearningImage<Content: View>: View {
    let url: URL
    @ViewBuilder let content: (AsyncImagePhase) -> Content
    @State private var phase: AsyncImagePhase = .empty

    var body: some View {
        content(phase)
            .task(id: url) {
                phase = .empty
                do {
                    let data = try await PracticeMedia.shared.load(.image(url))
                    try Task.checkCancellation()
                    guard let bitmap = UIImage(data: data) else {
                        await PracticeMedia.shared.discard(.image(url))
                        throw URLError(.cannotDecodeContentData)
                    }
                    phase = .success(Image(uiImage: bitmap))
                } catch {
                    if !Task.isCancelled { phase = .failure(error) }
                }
            }
    }
}

/// Measure each label at its final column width, then give every tile the tallest height.
private struct ChoiceGridLayout: Layout {
    private let gap: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = proposed
        } else {
            let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
            width = ideal * 2 + gap
        }
        let column = ProposedViewSize(width: max(0, (width - gap) / 2), height: nil)
        let height = (subviews.map { $0.sizeThatFits(column).height }.max() ?? 0).rounded(.up)
        let rows = CGFloat((subviews.count + 1) / 2)
        return CGSize(width: width, height: rows * height + (rows - 1) * gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let rows = CGFloat((subviews.count + 1) / 2)
        let width = max(0, (bounds.width - gap) / 2)
        let height = max(0, (bounds.height - (rows - 1) * gap) / rows)
        for (index, tile) in subviews.enumerated() {
            let x = bounds.minX + CGFloat(index % 2) * (width + gap)
            let y = bounds.minY + CGFloat(index / 2) * (height + gap)
            tile.place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                       proposal: ProposedViewSize(width: width, height: height))
        }
    }
}

/// A turn belongs to an accepted advance, not just a redraw of the current question.
struct QuestionTurn: Equatable {
    let destination: UUID
    let reduceMotion: Bool
    var duration: TimeInterval { reduceMotion ? 0.10 : 0.19 }

    init(destination: UUID, reduceMotion: Bool) {
        self.destination = destination
        self.reduceMotion = reduceMotion
    }

    init?(from before: StudyRound, to after: StudyRound?, reduceMotion: Bool) {
        guard before.feedback?.correct == true, let old = before.current,
              let after, before.id == after.id, after.feedback == nil,
              let next = after.current, next.id != old.id else { return nil }
        destination = next.id
        self.reduceMotion = reduceMotion
    }

    var animation: Animation {
        reduceMotion ? .easeOut(duration: duration) : .timingCurve(0.17, 0.74, 0.26, 1, duration: duration)
    }
}

struct PracticeView: View {
    @Environment(\.studyAppearance) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var spellingFocused: Bool
    @AppStorage("study.answerTouch") private var answerTouch = true
    @AppStorage("study.choiceMotion") private var choiceMotion = true
    @AppStorage("study.preload") private var preload = true
    @AppStorage(PracticeAccent.preference) private var accent = PracticeAccent.us
    @State private var spelling = ""
    @State private var hintVisible = false
    @State private var mistakeEntranceID: UUID?
    @State private var turn: QuestionTurn?
    @AppStorage(RecallDelay.preference) private var delay = RecallDelay.off
    @State private var revealedID: UUID?
    @State private var reaction = AnswerClock()
    @State private var grammar: String?
    @State private var useTextChoices = false
    @State private var nextLoading = false
    @State private var submitting = false
    @State private var syncFailure: String?
    @State private var answeringID: UUID?
    @State private var displayedPromptID: UUID?
    @State private var startedAnswerAt: TimeInterval?
    @State private var live = RoundActivity()
    @AppStorage(RoundActivity.preference) private var showLive = true
    let store: StudyStore
    let account: AccountSession
    let roundID: UUID
    let openRound: (UUID) -> Void

    private var round: StudyRound? {
        guard store.state.round?.id == roundID else { return nil }
        return store.state.round
    }

    private var receipt: StudyReceipt? {
        store.state.receipts.last { $0.id == roundID }
    }

    private var visiblePromptID: UUID? {
        guard scenePhase == .active, turn == nil, round?.feedback == nil else { return nil }
        return round?.current?.id
    }

    private var hidden: Bool {
        guard let round else { return false }
        return delay.hidesChoices(in: round) && revealedID != round.current?.id
    }

    private var timing: Bool {
        visiblePromptID != nil && !hidden && !WordSpeech.shared.activity.busy
    }

    var body: some View {
        NavigationStack {
            Group {
                if let round, let prompt = round.current, let word = word(for: prompt) {
                    VStack(spacing: 0) {
                        header(round)
                        questionPages(round, prompt: prompt, word: word)
                    }
                } else if let receipt {
                    result(receipt)
                } else {
                    ContentUnavailableView("练习无法继续", systemImage: "exclamationmark.circle")
                }
            }
            .background(theme.practiceCanvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .tint(theme.accent)
        .onChange(of: timing, initial: true) { _, active in reaction.run(active) }
        .sheet(isPresented: Binding(get: { grammar != nil }, set: { if !$0 { grammar = nil } })) {
            if let grammar { GrammarSheet(sentence: grammar) }
        }
        .interactiveDismissDisabled(nextLoading)
        .onChange(of: round?.progressCompleted, initial: true) { _, _ in
            if showLive { live.update(round) }
        }
        .onChange(of: round?.current?.id, initial: true) { _, id in
            displayedPromptID = id
            let draft = round?.pausedDraft.flatMap { $0.promptID == id ? $0 : nil }
            spelling = round?.current?.kind == .spelling ? (round?.feedback?.response ?? draft?.spelling ?? "") : ""
            hintVisible = round?.pausedHint == true
            useTextChoices = draft?.useTextChoices == true
            spellingFocused = false
        }
        .onChange(of: visiblePromptID, initial: true) { _, id in
            startTiming(id)
            if let id, let prompt = round?.current, prompt.id == id, let word = word(for: prompt) {
                WordSpeech.shared.stop()
                if [.audioWord, .listening, .meaning, .wordPicture].contains(prompt.kind) { pronounce(word, automatic: true) }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                WordSpeech.shared.stop()
                PracticeWrites.flush()
            }
        }
        .onDisappear {
            live.end()
            startTiming(nil)
            PracticeWrites.flush()
            WordSpeech.shared.stop()
        }
        .task(id: visiblePromptID) {
            guard preload, visiblePromptID != nil, let round else { return }
            let assets = PracticeAsset.upcoming(round, state: store.state, accent: accent)
            await PracticeMedia.shared.warm(assets)
        }
        .task(id: receipt?.id) {
            guard let receipt, receipt.nativeRound != nil, receipt.synced != true else { return }
            await sync(receipt)
        }
        .alert("操作未完成", isPresented: Binding(
            get: { store.alert != nil },
            set: { shown in if !shown { store.alert = nil } }
        )) {
            Button("好", role: .cancel) { store.alert = nil }
        } message: {
            Text(store.alert ?? "")
        }
    }

    private func word(for prompt: StudyPrompt) -> VocabularyWord? {
        store.state.word(withID: prompt.wordID, in: roundID)
    }

    private func elapsedMS() -> Int {
        guard let start = startedAnswerAt else { return 0 }
        let seconds = ProcessInfo.processInfo.systemUptime - start
        return Int(min(30, max(0, seconds)) * 1_000)
    }

    private func startTiming(_ promptID: UUID?) {
        guard promptID != answeringID else { return }
        if let previous = answeringID, round?.current?.id == previous, round?.feedback == nil {
            savePresentation(for: previous, elapsedMilliseconds: elapsedMS())
            let ms = reaction.milliseconds()
            if ms > 0 && round?.mode != .spelling && round?.needsCorrection != true {
                store.training.personal { data in data.partial[previous, default: 0] += ms }
            }
        }
        reaction = AnswerClock()
        reaction.run(promptID != nil && timing)
        answeringID = promptID
        startedAnswerAt = promptID == nil ? nil : ProcessInfo.processInfo.systemUptime
    }

    private func savePresentation(for promptID: UUID, elapsedMilliseconds: Int) {
        guard promptID == displayedPromptID, round?.current?.id == promptID else { return }
        let draft = AnswerDraft(promptID: promptID, spelling: spelling, useTextChoices: useTextChoices)
        store.pauseAnswer(roundID: roundID, promptID: promptID, elapsedMilliseconds: elapsedMilliseconds,
                          usedHint: hintVisible, draft: draft)
    }

    private func pronounce(_ word: VocabularyWord, automatic: Bool = false) {
        guard scenePhase == .active, (automatic ? store.state.playsAutomatically : store.state.allowsReplay) else { return }
        WordSpeech.shared.sayWord(word, accent: accent)
    }

    private func submitAnswer(_ response: String) {
        guard let id = visiblePromptID else { return }
        let milliseconds = answeringID == id ? elapsedMS() : 0
        store.answer(response, roundID: roundID, elapsedMilliseconds: milliseconds, usedHint: hintVisible,
                     responseMS: reaction.milliseconds(), backgroundSave: true)
        // Immediate corrections reuse the question ID. Only a new mistake starts a new entrance.
        mistakeEntranceID = round?.showMistakeTip == true ? UUID() : nil
        if round?.current?.id == id, let feedback = round?.feedback {
            // Fire on an accepted tap only, never on restoration or redraw.
            if answerTouch {
                if feedback.correct {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                }
            }
            if let prompt = round?.current, [.pictureWord, .sentence, .sentenceWord, .spelling].contains(prompt.kind),
               let word = word(for: prompt) { pronounce(word, automatic: true) }
            startedAnswerAt = nil
            answeringID = nil
        }
    }

    @ViewBuilder
    private func stageTitle(_ round: StudyRound) -> some View {
        if let title = round.stageTitle {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(theme.accent)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("practice.stage")
        }
    }

    @ViewBuilder
    private func header(_ round: StudyRound) -> some View {
        let completed = round.progressCompleted
        let percent = Int((Double(completed) / Double(max(1, round.progressTotal))) * 100)
        if theme != .standard {
            HStack(spacing: 16) {
                Button {
                    startTiming(nil)
                    dismiss()
                } label: {
                    Label(round.mode.title, systemImage: "chevron.left")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 32)
                }
                .buttonStyle(.glass)
                .accessibilityLabel("返回今天")
                VStack(spacing: 4) {
                    Text("\(completed) / \(round.progressTotal)")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                    ProgressView(value: Double(completed), total: Double(max(1, round.progressTotal)))
                        .tint(theme.accent)
                }
                .frame(maxWidth: 110)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                stageTitle(round)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
        } else {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Button {
                        startTiming(nil)
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 34, alignment: .leading)
                    }
                    .accessibilityLabel("返回今天")
                    Text("\(round.mode.title) · \(round.wordIDs.count) 词")
                        .font(.headline)
                    Spacer()
                    stageTitle(round)
                    Text("\(percent)%")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .accessibilityLabel("本组进度 \(percent)%")
                }
                ProgressView(value: Double(completed), total: Double(max(1, round.progressTotal)))
                    .tint(theme.accent)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .background(StudyTheme.background)
        }
    }

    private func questionPages(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> some View {
        let reduced = turn?.reduceMotion ?? reduceMotion
        let transition: AnyTransition = reduced ? .opacity :
            .asymmetric(insertion: .offset(x: 32).combined(with: .opacity),
                        removal: .offset(x: -24).combined(with: .opacity))
        return ZStack {
            practice(round, prompt: prompt, word: word)
                .id(prompt.id)
                .transition(transition)
        }
        .allowsHitTesting(turn == nil)
        .accessibilityHidden(turn != nil)
    }

    private func practice(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> some View {
        // The glass controls reserve their own height. Neither long choices nor scroll
        // bounce can draw underneath the answer summary or its buttons.
        VStack(spacing: 0) {
            questionContent(round, prompt: prompt, word: word)
                .clipped()
            if let feedback = round.feedback {
                VStack(spacing: 6) {
                    if round.showMistakeTip {
                        let choice = round.mistakenChoice
                        let pair = choice.flatMap { store.training.records.pairs[Confusion.key(word, $0)] }
                        MistakeTipView(word: word, choice: choice, pair: pair,
                                       audio: store.state.allowsReplay)
                    }
                    if round.mode != .spelling {
                        FeedbackActions(store: store, account: account, word: word, round: round, prompt: prompt)
                    }
                    feedbackBar(feedback, round: round)
                }
                .padding(.top, 8)
                .layoutPriority(1)
                .modifier(MistakeEntrance(play: round.showMistakeTip && mistakeEntranceID != nil))
                .id(mistakeEntranceID)
            } else {
                actionBar(word, prompt: prompt, compact: round.mode == .review)
            }
        }
    }

    private func questionContent(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> some View {
        let showingBack = round.feedback?.correct == true && showsDetail(round, prompt: prompt, word: word)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if showingBack {
                    detailCard(word, status: round.correctFeedbackTitle)
                } else {
                    questionCard(prompt: prompt, word: word, feedback: round.feedback)
                    if prompt.kind == .spelling {
                        spellingInput(feedback: round.feedback)
                    } else if hidden {
                        Button("显示选项", systemImage: "eye") { revealedID = prompt.id }
                            .buttonStyle(.glassProminent).controlSize(.large)
                            .frame(maxWidth: .infinity).padding(.vertical, 32)
                            .accessibilityIdentifier("review.reveal")
                            .task(id: visiblePromptID) {
                                guard delay == .timed, visiblePromptID == prompt.id else { return }
                                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                                guard !Task.isCancelled, visiblePromptID == prompt.id else { return }
                                revealedID = prompt.id
                            }
                    } else {
                        optionGrid(prompt, word: word, feedback: round.feedback)
                    }
                    if let feedback = round.feedback {
                        Label(feedback.correct ? round.correctFeedbackTitle : "正确答案是 \(prompt.pictures == nil ? prompt.title(for: feedback.expected, word: word) : word.studyMeaning)",
                              systemImage: feedback.correct ? "checkmark.circle.fill" : "xmark.circle")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(feedback.correct ? theme.accent : Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        if feedback.correct && round.mode == .review {
                            memoryTip(word)
                        }
                        if prompt.kind == .spelling, !feedback.correct,
                           let correction = word.spellingCorrection(feedback.response) {
                            Text(correction).font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("practice.correction")
                        }
                    }
                }
                if round.feedback?.correct == true, let card = store.training.insights.cards[word.key], !card.note.isEmpty {
                    Label(card.note, systemImage: "note.text").font(.callout).foregroundStyle(.secondary)
                }
                if round.feedback?.correct == true && round.needsCorrection == true {
                    Text("稍后独立答对这题才计入进度。").font(.subheadline).foregroundStyle(.secondary)
                } else if round.feedback?.correct == true && round.feedback?.usedHint == true {
                    Text("本题用过提示，稍后会再练一次。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 600)
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .id(showingBack)
    }

    private func questionCard(prompt: StudyPrompt, word: VocabularyWord, feedback: AnswerFeedback?) -> some View {
        let leftAligned = theme == .sky
        let alignment: HorizontalAlignment = leftAligned ? .leading : .center
        let cueAlignment: Alignment = leftAligned ? .leading : .center
        let compact = prompt.kind == .meaning && theme != .standard
        return VStack(alignment: alignment, spacing: compact ? 8 : (theme == .standard ? 14 : 20)) {
            Text(instruction(prompt, word: word))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            if store.state.showLearningPictures, prompt.kind != .pictureWord, word.imageURL != nil {
                media(word)
            }
            switch prompt.kind {
            case .pictureWord:
                if store.state.showLearningPictures, word.imageURL != nil {
                    media(word, fallback: word.studyMeaning)
                } else {
                    Text(word.studyMeaning).font(.title2.weight(.semibold))
                }
            case .sentenceWord:
                Text(maskedSentence(word) ?? word.exampleTranslation ?? word.studyMeaning)
                    .font(.title2.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                if hintVisible { Text(word.studyMeaning).foregroundStyle(.secondary) }
            case .audioWord, .listening:
                if store.state.hasPracticeVoice {
                    if store.state.allowsReplay {
                        Button { pronounce(word) } label: {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.system(size: 34, weight: .medium))
                                .frame(width: 78, height: 78)
                                .background(theme.accent.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("播放发音")
                    } else {
                        Label("听单词读音", systemImage: "waveform").font(.headline)
                    }
                    if hintVisible { Text(word.studyMeaning).font(.headline) }
                } else {
                    Text(prompt.kind == .listening ? word.text : word.studyMeaning).font(.title2.weight(.semibold))
                }
            case .spelling:
                Text(word.studyMeaning)
                    .font(.title2.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if hintVisible { Text("\(word.text.count) 个字符").foregroundStyle(.secondary) }
            case .sentence:
                if let sentence = word.example, !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    highlightedSentence(sentence, word: word.text)
                        .font(theme == .standard ? .title2.weight(.semibold) : .largeTitle.weight(.bold))
                        .multilineTextAlignment(leftAligned ? .leading : .center)
                        .fixedSize(horizontal: false, vertical: true)
                    if (hintVisible || feedback?.correct == false), let translation = word.exampleTranslation {
                        Text(translation).foregroundStyle(.secondary)
                    }
                } else {
                    Text(word.text).font(.largeTitle.bold())
                }
            case .sentencePicture:
                EmptyView()
            case .meaning, .wordPicture:
                Text(word.text)
                    .font(.system(size: 36, weight: .bold))
                    .foregroundStyle(theme == .ivory ? theme.emphasis : Color.primary)
                    .multilineTextAlignment(leftAligned ? .leading : .center)
                    .frame(maxWidth: .infinity, alignment: cueAlignment)
                phoneticRow(word)
            }
            if (prompt.kind == .sentencePicture ||
                ((prompt.kind == .meaning || prompt.kind == .wordPicture) && (hintVisible || feedback?.correct == false))),
               let sentence = word.example {
                VStack(alignment: .leading, spacing: 8) {
                    highlightedSentence(sentence, word: word.text)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                    if (hintVisible || feedback?.correct == false), let translation = word.exampleTranslation {
                        Text(translation)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, compact ? 8 : 18)
        .frame(maxWidth: .infinity, minHeight: theme == .standard || compact ? nil : 235, alignment: cueAlignment)
        .background(theme == .standard ? Color(.systemBackground) : .clear, in: RoundedRectangle(cornerRadius: 22))
    }

    private func media(_ word: VocabularyWord, fallback: String? = nil) -> some View {
        Group {
            if let imageURL = word.imageURL, let url = URL(string: imageURL) {
                LearningImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if let fallback {
                        Text(fallback).font(.title2.weight(.medium)).multilineTextAlignment(.center)
                    } else if phase.error != nil {
                        mediaPlaceholder
                    } else {
                        ZStack {
                            mediaPlaceholder
                            ProgressView()
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 18))
            } else {
                mediaPlaceholder
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
            }
        }
    }

    private var mediaPlaceholder: some View {
        ZStack {
            LinearGradient(colors: [theme.accent.opacity(0.12), Color(.secondarySystemBackground)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "photo")
                .font(.largeTitle)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
    }

    private func phoneticRow(_ word: VocabularyWord) -> some View {
        HStack(spacing: 8) {
            if let phonetic = word.phoneticUS {
                Text("美 \(phonetic)")
            }
            if store.state.allowsReplay {
                Button {
                    pronounce(word)
                } label: {
                    Image(systemName: "speaker.wave.2")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放单词发音")
            }
            if let phonetic = word.phoneticUK {
                Text("英 \(phonetic)")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: theme == .sky ? .leading : .center)
    }

    private func instruction(_ prompt: StudyPrompt, word: VocabularyWord) -> String {
        if prompt.kind == .pictureWord && (!store.state.showLearningPictures || word.imageURL == nil) {
            return "根据释义选择单词"
        }
        if prompt.kind == .sentence, word.example?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            return "选择正确释义"
        }
        if !store.state.hasPracticeVoice {
            if prompt.kind == .audioWord { return "根据释义选择单词" }
            if prompt.kind == .listening { return "选择正确释义" }
        }
        return prompt.kind.instruction
    }

    private func maskedSentence(_ word: VocabularyWord) -> String? {
        guard let original = word.example else { return nil }
        let pattern = #"(?i)(?<![a-z])"# + NSRegularExpression.escapedPattern(for: word.text) + #"(?![a-z])"#
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = original
        var ranges: [Range<String.Index>] = []
        tagger.enumerateTags(in: original.startIndex..<original.endIndex, unit: .word, scheme: .lemma,
                             options: [.omitWhitespace, .omitPunctuation]) { lemma, range in
            if let lemma, VocabularyWord.normalized(lemma.rawValue) == word.key { ranges.append(range) }
            return true
        }
        var text = original
        for range in ranges.reversed() { text.replaceSubrange(range, with: "____") }
        text = text.replacingOccurrences(of: pattern, with: "____", options: .regularExpression)
        return text.contains("____") ? text : nil
    }

    private func highlightedSentence(_ sentence: String, word: String) -> Text {
        let escaped = NSRegularExpression.escapedPattern(for: word)
        let exact = sentence.range(of: #"(?<![a-z])"# + escaped + #"(?![a-z])"#,
                                   options: [.regularExpression, .caseInsensitive])
        var range = exact
        if range == nil {
            let tagger = NLTagger(tagSchemes: [.lemma])
            tagger.string = sentence
            tagger.enumerateTags(in: sentence.startIndex..<sentence.endIndex, unit: .word, scheme: .lemma,
                                 options: [.omitWhitespace, .omitPunctuation]) { lemma, token in
                if lemma?.rawValue.lowercased() == word.lowercased() { range = token; return false }
                return true
            }
        }
        guard let range else { return Text(sentence) }
        var content = AttributedString(sentence)
        if let span = Range(range, in: content) {
            content[span].foregroundColor = theme.emphasis
            content[span].inlinePresentationIntent = .stronglyEmphasized
            if theme == .sky { content[span].backgroundColor = theme.accent.opacity(0.14) }
        }
        return Text(content)
    }

    private func optionGrid(_ prompt: StudyPrompt, word: VocabularyWord, feedback: AnswerFeedback?) -> some View {
        VStack(spacing: 10) {
            ChoiceGridLayout {
                if let pictures = prompt.pictures {
                    ForEach(pictures) { picture in
                        option(String(picture.id), feedback: feedback, picture: picture)
                    }
                } else {
                    ForEach(prompt.visibleChoices(for: word), id: \.self) { choice in
                        option(choice, feedback: feedback, title: prompt.title(for: choice, word: word))
                    }
                }
            }
            .padding(theme == .sky ? 12 : 0)
            if prompt.pictures != nil && store.state.showLearningPictures {
                Button(useTextChoices ? "显示图片选项" : "显示文字选项") {
                    useTextChoices.toggle()
                    savePresentation(for: prompt.id, elapsedMilliseconds: 0)
                }
                    .font(.subheadline)
            }
        }
    }

    private func option(_ choice: String, feedback: AnswerFeedback?, picture: PictureChoice? = nil, title: String? = nil) -> some View {
        let isExpected = feedback?.expected == choice
        let isMiss = feedback?.response == choice && feedback?.correct == false
        let animate = choiceMotion && !reduceMotion
        return Button {
            submitAnswer(choice)
        } label: {
            let centered = theme != .standard
            HStack(alignment: .center, spacing: centered ? 0 : 8) {
                Group {
                    if let picture, !useTextChoices, store.state.showLearningPictures {
                        LearningImage(url: picture.url) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFit().frame(height: 104)
                            case .failure:
                                Text(StudyMeaning.compact(picture.meaning))
                            case .empty:
                                ProgressView().frame(height: 104)
                            @unknown default:
                                Text(StudyMeaning.compact(picture.meaning))
                            }
                        }
                    } else {
                        Text(picture.map { StudyMeaning.compact($0.meaning) } ?? title ?? choice)
                    }
                }
                    .font(.body.weight(.medium))
                    .multilineTextAlignment(centered ? .center : .leading)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
            }
            // A mark is an overlay. Revealing it never narrows the label or
            // invalidates the measured height shared by all four choices.
            .padding(.horizontal, 14)
            .padding(.vertical, 21)
            .frame(maxWidth: .infinity, minHeight: 88, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .studyTile(theme, corner: 16,
                       fallback: isExpected ? theme.accent.opacity(0.12) :
                         (isMiss ? Color.red.opacity(0.12) : Color(.secondarySystemGroupedBackground)),
                       feedback: isMiss ? .red : (isExpected ? theme.accent : nil))
            .overlay(alignment: .topTrailing) {
                let lit = isExpected || isMiss
                let ink = isMiss ? Color.red : theme.accent
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(ink.opacity(lit ? 0.72 : 0), lineWidth: 1.4)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: isMiss ? "xmark.circle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(ink).padding(.top, 5).padding(.trailing, 8)
                            .scaleEffect(lit || !animate ? 1 : 0.65)
                            .opacity(lit ? 1 : 0)
                    }
                    .animation(animate ? .snappy(duration: 0.23) : nil, value: lit)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(AnswerTileStyle(animate: animate))
        .disabled(feedback != nil)
        .accessibilityLabel(Text(picture.map { StudyMeaning.compact($0.meaning) } ?? title ?? choice))
        .accessibilityValue(isExpected ? "正确答案" : (isMiss ? "答错" : ""))
        .accessibilityIdentifier("practice.choice")
    }

    private func spellingInput(feedback: AnswerFeedback?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("输入英文单词", text: $spelling)
                .font(.title3.monospaced())
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($spellingFocused)
                .disabled(feedback != nil)
                .padding(14)
                .background(.background, in: RoundedRectangle(cornerRadius: 14))
                .onSubmit { submitSpelling() }
                .id(feedback != nil)
                .task(id: visiblePromptID) {
                    // An immediate retry reuses the prompt but needs an editable field again.
                    guard feedback == nil, round?.needsCorrection == true else { return }
                    await Task.yield()
                    guard !Task.isCancelled, scenePhase == .active,
                          round?.current?.kind == .spelling, round?.feedback == nil else { return }
                    spellingFocused = true
                }
            if feedback == nil {
                Button("确认拼写") { submitSpelling() }
                    .buttonStyle(.glassProminent)
                    .disabled(spelling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func submitSpelling() {
        guard !spelling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        submitAnswer(spelling)
        spellingFocused = false
    }

    private func actionBar(_ word: VocabularyWord, prompt: StudyPrompt, compact: Bool) -> some View {
        let hasHint: Bool
        switch prompt.kind {
        case .spelling: hasHint = true
        case .sentence, .sentencePicture: hasHint = word.exampleTranslation != nil
        case .meaning, .wordPicture: hasHint = word.example != nil
        case .audioWord, .listening: hasHint = store.state.hasPracticeVoice && prompt.kind == .audioWord
        case .pictureWord: hasHint = false
        case .sentenceWord: hasHint = true
        }
        let canPlay = store.state.allowsReplay && ![.pictureWord, .sentenceWord, .audioWord, .listening, .spelling].contains(prompt.kind)
        let controls = HStack(spacing: compact ? 12 : 28) {
            if hasHint {
                practiceTool("提示", symbol: compact ? "lightbulb.max" : "lightbulb", compact: compact) {
                    hintVisible = true
                }
                .disabled(hintVisible)
            }
            if canPlay {
                practiceTool("发音", symbol: compact ? "speaker.wave.2.fill" : "speaker.wave.2", compact: compact) {
                    if (prompt.kind == .sentence || prompt.kind == .sentencePicture), let sentence = word.example {
                        WordSpeech.shared.say(sentence, audioURL: word.sentenceAudioURL)
                    } else {
                        pronounce(word)
                    }
                }
            }
        }
        return Group {
            if compact {
                if hasHint || canPlay {
                    controls.padding(.bottom, 4)
                }
            } else {
                controls
                    .padding(.horizontal, 42)
                    .padding(.vertical, 10)
                    .background(.regularMaterial)
            }
        }
        .font(.system(size: 20, weight: .medium))
        .foregroundStyle(theme.accent)
    }

    private func practiceTool(_ title: String, symbol: String, compact: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if compact {
                Image(systemName: symbol)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            } else {
                VStack(spacing: 3) {
                    Image(systemName: symbol)
                    Text(title).font(.caption)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityLabel(Text(title))
    }

    private func feedbackBar(_ feedback: AnswerFeedback, round: StudyRound) -> some View {
        Button {
            guard turn == nil, self.round?.current?.id == round.current?.id,
                  self.round?.feedback != nil else { return }
            spelling = ""
            hintVisible = false
            mistakeEntranceID = nil
            useTextChoices = false
            // No timer after the tap. Only a real page transition holds input,
            // audio, and the next answer clock until SwiftUI finishes it.
            guard feedback.correct, round.prompts.indices.contains(round.position + 1) else {
                store.advance(roundID: roundID, backgroundSave: true)
                return
            }
            let destination = round.prompts[round.position + 1].id
            let effect = QuestionTurn(destination: destination, reduceMotion: reduceMotion)
            withAnimation(effect.animation, completionCriteria: .logicallyComplete) {
                store.advance(roundID: roundID, backgroundSave: true)
                turn = QuestionTurn(from: round, to: self.round, reduceMotion: reduceMotion)
            } completion: {
                // A corrected card can replace the queued retry with a fresh ID.
                // No other advance is accepted until this completion runs.
                turn = nil
            }
        } label: {
            Text(!feedback.correct && round.needsCorrection == true ? "重新作答" :
                (round.position + 1 == round.prompts.count ? "结算本组" : "下一题"))
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .accessibilityIdentifier("practice.advance")
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.regularMaterial)
    }

    private func showsDetail(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> Bool {
        if prompt.kind == .sentence || prompt.kind == .sentencePicture || prompt.kind == .sentenceWord || prompt.kind == .pictureWord || prompt.kind == .audioWord { return true }
        return round.missedWords.contains(word.id)
    }

    private func memoryTip(_ word: VocabularyWord) -> some View {
        let previous = store.training.insights.previousMistake(word: word.key, excluding: round?.current?.id)
        return MemoryTipView(word, pastError: previous?.mistaken)
    }

    private func detailCard(_ word: VocabularyWord, status: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(word.text)
                    .font(.system(size: 38, weight: .bold))
                    .onLongPressGesture { store.training.toggleStar(word) }
                Spacer()
                Label(status, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.accent)
            }
            phoneticRow(word)
            Text(word.studyMeaning)
                .font(.title3)
                .fixedSize(horizontal: false, vertical: true)
            memoryTip(word)
            if let sentence = word.example {
                VStack(alignment: .leading, spacing: 8) {
                    Button { grammar = sentence } label: {
                        highlightedSentence(sentence, word: word.text).font(.body)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("查看语法拆解")
                    .accessibilityIdentifier("answer.grammar")
                    if store.state.allowsReplay {
                        SentenceSpeechButton(sentence: sentence, audio: word.sentenceAudioURL)
                            .buttonStyle(.glass)
                    }
                    if let translation = word.exampleTranslation {
                        Text(translation).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if store.state.showLearningPictures, word.imageURL != nil { media(word) }
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .padding(20)
        .background(.background, in: RoundedRectangle(cornerRadius: 22))
    }

    private func result(_ receipt: StudyReceipt) -> some View {
        let cards = ReceiptCards(receipt: receipt, state: store.state)
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label("\(receipt.mode.title)完成", systemImage: "checkmark.seal.fill")
                    .font(.title.weight(.semibold))
                    .foregroundStyle(theme.accent)
                LabeledContent("本组单词", value: "\(receipt.wordCount) 词")
                LabeledContent("答对", value: "\(receipt.correctAnswers) / \(receipt.attempts) 题")
                LabeledContent("答错过的词", value: "\(receipt.missedWords) 词")
                if let best = receipt.maxCombo {
                    LabeledContent("最长连续独立答对", value: "\(best) 题")
                }
                if account.planIsCurrent, let plan = account.plan,
                   let book = plan.refreshedBook(after: receipt, at: .now) {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 20))
                    layout {
                        PlanMeter(title: "今日新学", groups: book.learning)
                        PlanMeter(title: "今日复习", groups: book.review)
                    }
                    .padding(16)
                    .background { PlanCardFill(corner: 18) }
                }
                if !cards.missed.isEmpty {
                    RecallButton(title: "回看错词", words: cards.missed, pronunciation: store.state.allowsReplay)
                }
                ReportCard(receipt: receipt, store: store, cards: cards)
                if !cards.words.isEmpty {
                    Divider()
                    ForEach(cards.words) { word in
                        LabeledContent {
                            Text(word.studyMeaning)
                        } label: {
                            if cards.missedIDs.contains(word.id) {
                                Label(word.text, systemImage: "arrow.counterclockwise.circle")
                                    .foregroundStyle(theme.accent)
                                    .accessibilityLabel("\(word.text)，答错过")
                            } else { Text(word.text) }
                        }
                    }
                }
                if receipt.topics != nil {
                    if receipt.nativeRound == nil && receipt.synced != true {
                        Text("旧版组记录已保存在此 iPhone。").font(.footnote).foregroundStyle(.secondary)
                    } else if receipt.synced == true {
                        Label("已同步到百词斩账号", systemImage: "checkmark.icloud")
                            .font(.footnote).foregroundStyle(theme.accent)
                    } else if submitting {
                        ProgressView("正在同步到百词斩账号…").font(.footnote)
                    } else {
                        Text(syncFailure ?? "本组已保存在此 iPhone，等待同步。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("重试同步") { Task { await sync(receipt) } }
                            .disabled(account.busy || !account.signedIn)
                    }
                } else {
                    Text("本组进度已保存在此 iPhone")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let mode = nextMode(after: receipt) {
                    Button {
                        Task { await startNext(receipt, mode: mode) }
                    } label: {
                        if nextLoading {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text(mode == receipt.mode ? "继续下一组" : "进入今日复习").frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("practice.result.next")
                    .disabled(nextLoading || (receipt.topics != nil && account.busy))
                } else if receipt.synced == true, !account.planIsCurrent, account.signedIn {
                    Button("重新读取今日计划") { Task { await account.refresh() } }
                        .disabled(account.busy)
                }
                Button { dismiss() } label: {
                    Text("休息一下").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(nextLoading)
            }
            .padding(24)
            .frame(maxWidth: 460, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 24))
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }

    private func nextMode(after receipt: StudyReceipt) -> StudyMode? {
        if receipt.topics == nil {
            return store.state.available(receipt.mode, now: .now).isEmpty ? nil : receipt.mode
        }
        let now = Date.now
        guard let mode = account.plan?.continuation(after: receipt, at: now),
              account.nextPracticeGroup(mode, in: store, at: now) != nil else { return nil }
        return mode
    }

    private func startNext(_ receipt: StudyReceipt, mode: StudyMode) async {
        guard !nextLoading, nextMode(after: receipt) == mode else { return }
        if receipt.topics == nil {
            if let id = store.begin(mode) { openRound(id) }
            return
        }
        guard let plan = account.plan else { return }
        nextLoading = true
        defer { nextLoading = false }
        do {
            if let id = try await account.prepareGroup(mode, expected: plan, store: store) { openRound(id) }
        } catch {
            store.alert = "载入下一组失败：\(error.localizedDescription)"
        }
    }

    private func sync(_ receipt: StudyReceipt) async {
        guard !submitting else { return }
        submitting = true
        defer { submitting = false }
        syncFailure = nil
        if !(await account.sync(receipt, store: store)) {
            syncFailure = account.syncReport ?? account.message ?? "本组已保存在此 iPhone，尚未同步。"
        }
    }
}
