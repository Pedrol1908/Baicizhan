import NaturalLanguage
import SwiftUI
import UIKit
import AudioToolbox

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

/// Size the two rows of choices before allocating optional space to the cue.
/// A long answer takes space from the blank area above it, not from the tools.
struct PracticePromptLayout: Layout {
    let preferredCue: CGFloat
    let availableHeight: CGFloat
    private let spacing: CGFloat = 12

    static func cueHeight(ideal: CGFloat, minimum: CGFloat, grid: CGFloat, available: CGFloat,
                          spacing: CGFloat = 12) -> CGFloat {
        max(minimum, min(ideal, available - grid - spacing))
    }

    private func measure(_ width: CGFloat, _ subviews: Subviews) -> (cue: CGFloat, options: CGFloat) {
        guard subviews.count == 2 else { return (0, 0) }
        let proposal = ProposedViewSize(width: width, height: nil)
        let minimum = subviews[0].sizeThatFits(proposal).height.rounded(.up)
        let grid = subviews[1].sizeThatFits(proposal).height.rounded(.up)
        let height = Self.cueHeight(ideal: preferredCue, minimum: minimum, grid: grid,
                                    available: availableHeight, spacing: spacing)
        return (height, grid)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 600
        let amounts = measure(width, subviews)
        return CGSize(width: width, height: amounts.cue + spacing + amounts.options)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let amounts = measure(bounds.width, subviews)
        subviews[0].place(at: bounds.origin, anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: amounts.cue))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + amounts.cue + spacing),
                          anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: amounts.options))
    }
}

/// A turn belongs to an accepted advance, not just a redraw of the current question.
struct QuestionTurn: Equatable {
    let destination: UUID
    let reduceMotion: Bool
    var duration: TimeInterval { reduceMotion ? 0.10 : 0.18 }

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
    @AppStorage("study.autoNext") private var autoNext = false
    @AppStorage("study.holdSeconds") private var holdSeconds = 0.0
    @AppStorage("study.repeatCount") private var repeatCount = 1
    @AppStorage("study.speed") private var speed = 1.0
    @AppStorage("study.sentenceVoice") private var sentenceVoice = false
    @AppStorage("study.missVoice") private var missVoice = false
    @AppStorage("study.pairVoice") private var pairVoice = false
    @AppStorage("study.goodSound") private var goodSound = false
    @AppStorage("study.badSound") private var badSound = false
    @AppStorage("study.leftHand") private var leftHand = false
    @AppStorage("study.typeScale") private var typeScale = 1.0
    @AppStorage("study.dense") private var dense = false
    @AppStorage("study.motionLevel") private var motionLevel = 2
    @ScaledMetric(relativeTo: .body) private var answerSize: CGFloat = 19
    @ScaledMetric(relativeTo: .largeTitle) private var headSize: CGFloat = 56
    @State private var accepted: UUID?
    @State private var held = false
    @State private var peek: GlossPreview?
    @State private var more = false
    @State private var spelling = ""
    @State private var hintVisible = false
    @State private var mistakeEntranceID: UUID?
    @State private var turn: QuestionTurn?
    @AppStorage(RecallDelay.preference) private var delay = RecallDelay.off
    @State private var revealedID: UUID?
    @State private var reaction = AnswerClock()
    @State private var grammar: String?
    @State private var showingAppearance = false
    @AppStorage(StudyAppearance.preference) private var selectedAppearance = StudyAppearance.standard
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

    private var subdued: Bool {
        reduceMotion || motionLevel < 2 || ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private var autoKey: AutoTurnKey? {
        AutoTurnKey.make(round, accepted: accepted, enabled: autoNext,
                         paused: scenePhase != .active || showingAppearance || more || grammar != nil ||
                         turn != nil || peek != nil || store.alert != nil,
                         delay: holdSeconds)
    }

    private var visiblePromptID: UUID? {
        guard scenePhase == .active, !showingAppearance, peek == nil, !held, turn == nil, round?.feedback == nil else { return nil }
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
        .sheet(isPresented: $showingAppearance) {
            NavigationStack {
                Form {
                    Section("外观") {
                        Picker("主题", selection: $selectedAppearance) {
                            ForEach(StudyAppearance.allCases, id: \.self) { item in
                                Text(item.title).tag(item)
                            }
                        }.pickerStyle(.segmented).accessibilityIdentifier("practice.theme")
                    }
                    Section {
                        Toggle("学习图片", isOn: Binding(get: { store.state.showLearningPictures },
                                                      set: { store.setShowLearningPictures($0) }))
                        Toggle("练习读音", isOn: Binding(get: { store.state.autoPronounce },
                                                      set: { store.setAutoPronounce($0) }))
                        NavigationLink("发音与答题体验") { PracticePreferences(store: store) }
                    }
                }
                .navigationTitle("学习设置").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { showingAppearance = false }.accessibilityIdentifier("practice.settings.done") }
            }
            .tint(selectedAppearance.accent)
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $peek, onDismiss: { held = false }) { item in
            NavigationStack {
                ScrollView {
                    Text(item.text).font(.title3).frame(maxWidth: .infinity, alignment: .leading).padding(24)
                        .accessibilityIdentifier("practice.fullGloss")
                }
                .navigationTitle("完整释义").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { peek = nil }.accessibilityIdentifier("practice.closeGloss") }
            }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $more) {
            if let prompt = round?.current, let word = word(for: prompt), round?.feedback != nil {
                WordInsightSheet(word: word, store: store, mastery: WordMastery.read(word, store: store, account: account),
                                 comparison: currentPair, question: prompt)
                    .presentationDetents([.large]).presentationDragIndicator(.visible)
            }
        }
        .task(id: autoKey) {
            guard let key = autoKey, let before = round, let feedback = before.feedback else { return }
            if key.delay > 0 {
                do { try await Task.sleep(for: .seconds(key.delay)) } catch { return }
            } else { await Task.yield() }
            guard !Task.isCancelled, autoKey == key else { return }
            advance(feedback, from: before)
        }
        .interactiveDismissDisabled(nextLoading)
        .onChange(of: round?.progressCompleted, initial: true) { _, _ in
            if showLive { live.update(round) }
        }
        .onChange(of: round?.current?.id, initial: true) { _, id in
            displayedPromptID = id
            if accepted != id { accepted = nil }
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
                accepted = nil
                WordSpeech.shared.stop()
                PracticeWrites.flush()
            }
        }
        .onDisappear {
            accepted = nil
            live.end()
            startTiming(nil)
            PracticeWrites.flush()
            WordSpeech.shared.stop()
        }
        .task(id: visiblePromptID) {
            guard preload, !ProcessInfo.processInfo.isLowPowerModeEnabled, visiblePromptID != nil, let round else { return }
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

    private var currentPair: Confusion? {
        guard let prompt = round?.current, let card = word(for: prompt), let picked = round?.mistakenChoice else { return nil }
        return store.training.records.pairs[Confusion.key(card, picked)]
    }

    private func pronounce(_ word: VocabularyWord, automatic: Bool = false, remaining: Int? = nil) {
        guard scenePhase == .active, (automatic ? store.state.playsAutomatically : store.state.allowsReplay) else { return }
        let count = remaining ?? (automatic ? min(3, max(1, repeatCount)) : 1)
        let id = round?.current?.id
        WordSpeech.shared.say(word.text, audioURL: accent.recording(word), language: accent.language,
                              speed: Float(speed)) {
            guard scenePhase == .active, round?.current?.id == id, automatic, store.state.playsAutomatically else { return }
            if count > 1 {
                pronounce(word, automatic: true, remaining: count - 1)
            } else if sentenceVoice, round?.feedback != nil, let sentence = word.example {
                WordSpeech.shared.say(sentence, audioURL: word.sentenceAudioURL, speed: Float(speed))
            }
        }
    }

    private func playFeedback(_ feedback: AnswerFeedback, word: VocabularyWord, prompt: StudyPrompt) {
        if feedback.correct ? goodSound : badSound { AudioServicesPlaySystemSound(feedback.correct ? 1057 : 1053) }
        guard store.state.playsAutomatically else { return }
        if !feedback.correct, pairVoice, let pair = currentPair {
            WordSpeech.shared.say(word.text, audioURL: accent.recording(word), speed: Float(speed)) {
                guard round?.current?.id == prompt.id, round?.feedback?.correct == false,
                      scenePhase == .active, store.state.playsAutomatically else { return }
                WordSpeech.shared.say(pair.wrong, audioURL: accent == .uk ? pair.wrongBritishAudio : pair.wrongAudio,
                                      speed: Float(speed))
            }
        } else if (!feedback.correct && missVoice) ||
                    (feedback.correct && [.pictureWord, .sentence, .sentenceWord, .spelling].contains(prompt.kind)) {
            pronounce(word, automatic: true)
        } else if sentenceVoice, let sentence = word.example {
            WordSpeech.shared.say(sentence, audioURL: word.sentenceAudioURL, speed: Float(speed))
        }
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
            if let prompt = round?.current, let word = word(for: prompt) {
                playFeedback(feedback, word: word, prompt: prompt)
            }
            accepted = feedback.correct ? id : nil
            startedAnswerAt = nil
            answeringID = nil
        }
    }

    private func header(_ round: StudyRound) -> some View {
        let completed = round.progressCompleted
        return HStack(spacing: 16) {
            Button {
                startTiming(nil)
                dismiss()
            } label: {
                Image(systemName: "chevron.left").font(.body.weight(.semibold))
                    .frame(width: 46, height: 46).contentShape(.circle)
            }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel("返回今天")
            VStack(spacing: 7) {
                HStack(spacing: 4) {
                    if round.needsCorrection != true {
                        Text(round.mode.title)
                        if round.stageTitle != nil { Text("·").accessibilityHidden(true) }
                    }
                    if let title = round.stageTitle {
                        Text(title).accessibilityIdentifier("practice.stage")
                    }
                    Spacer(minLength: 2)
                    Text("\(completed) / \(round.progressTotal)")
                        .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.semibold)).monospacedDigit()
                .minimumScaleFactor(0.82)
                ProgressView(value: Double(completed), total: Double(max(1, round.progressTotal)))
                    .tint(round.needsCorrection == true ? .orange : (round.current?.isRetry == true ? .teal : theme.accent))
                    .animation(subdued ? nil : .easeOut(duration: 0.25), value: completed)
            }
            Button {
                WordSpeech.shared.stop()
                showingAppearance = true
            } label: {
                Image(systemName: "gearshape").font(.title3.weight(.medium))
                    .frame(width: 46, height: 46).contentShape(.circle)
            }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel("学习设置").accessibilityIdentifier("practice.settings")
        }
        .foregroundStyle(theme.ink)
        .padding(.horizontal, 20).padding(.vertical, 9)
    }

    private func questionPages(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> some View {
        let reduced = turn?.reduceMotion ?? subdued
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
        // The cue uses the full page height, so feedback never moves a correct answer.
        // A clipped scroll area handles large fonts, long meanings and the keyboard.
        GeometryReader { proxy in
            VStack(spacing: 0) {
                GeometryReader { viewport in
                    questionContent(round, prompt: prompt, word: word, height: proxy.size.height,
                                    visibleHeight: viewport.size.height)
                        .frame(width: viewport.size.width, height: viewport.size.height)
                        .clipped()
                }
                .padding(.bottom, 16)
                if let feedback = round.feedback {
                    feedbackPanel(round, prompt: prompt, word: word, feedback: feedback, height: proxy.size.height)
                        .layoutPriority(1)
                        .modifier(MistakeEntrance(play: motionLevel != 0 && round.showMistakeTip && mistakeEntranceID != nil))
                        .id(mistakeEntranceID)
                } else {
                    actionBar(word, prompt: prompt)
                        .padding(.bottom, proxy.size.height > 575 ? 32 : 8)
                }
            }.frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func feedbackPanel(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord,
                               feedback: AnswerFeedback, height: CGFloat) -> some View {
        VStack(spacing: 15) {
            if round.showMistakeTip {
                let choice = round.mistakenChoice
                let pair = choice.flatMap { store.training.records.pairs[Confusion.key(word, $0)] }
                MistakeTipView(word: word, choice: choice, pair: pair, audio: store.state.allowsReplay)
                    .frame(maxHeight: min(246, max(82, height * 0.35)))
            }
            if round.mode != .spelling {
                FeedbackActions(store: store, account: account, word: word, round: round, prompt: prompt, panel: $more) {
                    feedbackBar(feedback, round: round)
                }
            } else {
                feedbackBar(feedback, round: round)
            }
        }
        .overlay(alignment: .top) {
            if !feedback.correct {
                Capsule().fill(.tertiary).frame(width: 36, height: 4).offset(y: -8)
                    .accessibilityHidden(true)
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            if !feedback.correct, drag.translation.height < -52,
               abs(drag.translation.width) < -drag.translation.height { more = true }
        })
        .frame(maxWidth: 580)
        .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 7)
        .frame(maxWidth: .infinity)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 36, topTrailingRadius: 36)
                .fill(theme.feedbackSurface).ignoresSafeArea(edges: .bottom)
                .shadow(color: .black.opacity(0.055), radius: 15, y: -4)
        }
    }

    private func questionContent(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord,
                                 height: CGFloat, visibleHeight: CGFloat) -> some View {
        let compact = round.showMistakeTip && prompt.kind != .spelling
        // Reserve the regular answer panel before tapping so a correct tap doesn't shift the choices.
        let safeHeight = max(0, compact ? visibleHeight : min(visibleHeight, height - 164))
        let ideal = prompt.kind == .spelling ? min(190, height * 0.28) : height * (compact ? 0.19 : 0.45)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                PracticePromptLayout(preferredCue: ideal, availableHeight: safeHeight - 8) {
                    questionCard(prompt: prompt, word: word, feedback: round.feedback, compact: compact)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(spacing: 0) {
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
                    }
                    .frame(maxWidth: .infinity)
                }
                if let feedback = round.feedback {
                    if prompt.kind == .spelling {
                        Label(feedback.correct ? round.correctFeedbackTitle : "正确答案是 \(word.text)",
                              systemImage: feedback.correct ? "checkmark.circle.fill" : "xmark.circle")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(feedback.correct ? theme.correct : theme.incorrect)
                            .fixedSize(horizontal: false, vertical: true)
                        if !feedback.correct, let correction = word.spellingCorrection(feedback.response) {
                            Text(correction).font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("practice.correction")
                        }
                    }
                    if feedback.correct {
                        if showsDetail(round, prompt: prompt, word: word) {
                            detailCard(word, status: round.correctFeedbackTitle).padding(.top, 24)
                        } else if round.mode == .review {
                            memoryTip(word).padding(.top, 24)
                        }
                    } else if let sentence = word.example, prompt.kind != .spelling {
                        VStack(alignment: .leading, spacing: 6) {
                            if prompt.kind != .sentence && prompt.kind != .sentencePicture {
                                ReadAlong(sentence: sentence, playable: store.state.allowsReplay)
                            }
                            if let translation = word.exampleTranslation {
                                Text(translation).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }.padding(.top, 12)
                    }
                }
                if round.feedback?.correct == true, let card = store.training.insights.cards[word.key], !card.note.isEmpty {
                    Label(card.note, systemImage: "note.text").font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 600)
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func questionCard(prompt: StudyPrompt, word: VocabularyWord, feedback: AnswerFeedback?, compact: Bool) -> some View {
        let leftAligned = prompt.kind == .sentence || prompt.kind == .sentencePicture
        let alignment: HorizontalAlignment = leftAligned ? .leading : .center
        let cueAlignment: Alignment = leftAligned ? .leading : .center
        return VStack(alignment: alignment, spacing: compact ? 5 : 12) {
            if !compact {
                Text(instruction(prompt, word: word))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            if !compact, store.state.showLearningPictures, prompt.kind != .pictureWord, word.imageURL != nil {
                media(word)
            }
            switch prompt.kind {
            case .pictureWord:
                if !compact, store.state.showLearningPictures, word.imageURL != nil {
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
                        .font(.system(.largeTitle, design: theme == .ivory ? .serif : .default, weight: .bold))
                        .tracking(-0.65).lineSpacing(2)
                        .multilineTextAlignment(leftAligned ? .leading : .center)
                        .fixedSize(horizontal: false, vertical: true)
                    if hintVisible && feedback?.correct != false, let translation = word.exampleTranslation {
                        Text(translation).foregroundStyle(.secondary)
                    }
                } else {
                    Text(word.text).font(.largeTitle.bold())
                }
            case .sentencePicture:
                EmptyView()
            case .meaning, .wordPicture:
                StudyHeadword(word: word, enabled: store.state.allowsReplay)
                    .font(.system(size: min(96, headSize * typeScale) * (compact ? 0.71 : (word.text.count > 12 ? 0.76 : 1)), weight: .bold, design: theme == .ivory ? .serif : .default))
                    .tracking(-1.2).minimumScaleFactor(0.53).lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                phoneticRow(word)
            }
            if (prompt.kind == .sentencePicture ||
                ((prompt.kind == .meaning || prompt.kind == .wordPicture) && hintVisible && !compact)),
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
        .foregroundStyle(theme.ink)
        .padding(.horizontal, 7)
        .padding(.vertical, compact ? 5 : 12)
        .frame(maxWidth: .infinity, alignment: cueAlignment)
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
        AccentLine(word: word, playable: store.state.allowsReplay)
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
            content[span].underlineStyle = .single
        }
        return Text(content)
    }

    private func optionGrid(_ prompt: StudyPrompt, word: VocabularyWord, feedback: AnswerFeedback?) -> some View {
        VStack(spacing: 10) {
            ChoiceGridLayout {
                if let pictures = prompt.pictures {
                    ForEach(pictures) { picture in
                        option(String(picture.id), for: prompt.id, canPeek: useTextChoices || !store.state.showLearningPictures, feedback: feedback, picture: picture)
                    }
                } else {
                    let labels = prompt.displayLabels(for: word)
                    ForEach(prompt.visibleChoices(for: word), id: \.self) { choice in
                        option(choice, for: prompt.id, canPeek: !prompt.kind.selectsEnglish, feedback: feedback, title: labels[choice] ?? choice)
                    }
                }
            }
            if prompt.pictures != nil && store.state.showLearningPictures {
                Button(useTextChoices ? "显示图片选项" : "显示文字选项") {
                    useTextChoices.toggle()
                    savePresentation(for: prompt.id, elapsedMilliseconds: 0)
                }
                    .font(.subheadline)
            }
        }
    }

    private func option(_ choice: String, for promptID: UUID, canPeek: Bool, feedback: AnswerFeedback?, picture: PictureChoice? = nil, title: String? = nil) -> some View {
        let isExpected = feedback?.expected == choice
        let isMiss = feedback?.response == choice && feedback?.correct == false
        let animate = choiceMotion && !subdued
        let compact = feedback?.correct == false && round?.showMistakeTip == true
        let size = answerSize * typeScale * (compact ? 0.90 : 1)
        let label = picture.map { StudyMeaning.tile(StudyMeaning.compact($0.meaning)) } ?? title ?? choice
        return Button {
            guard visiblePromptID == promptID, !held else { return }
            submitAnswer(choice)
        } label: {
            let labelInk = isExpected ? theme.correct : (isMiss ? theme.incorrect : theme.ink)
            HStack(spacing: 0) {
                Group {
                    if let picture, !useTextChoices, store.state.showLearningPictures {
                        LearningImage(url: picture.url) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFit().frame(height: 104)
                            case .failure:
                                Text(StudyMeaning.tile(StudyMeaning.compact(picture.meaning)))
                            case .empty:
                                ProgressView().frame(height: 104)
                            @unknown default:
                                Text(StudyMeaning.tile(StudyMeaning.compact(picture.meaning)))
                            }
                        }
                    } else {
                        MeaningLabel(text: label, fontSize: size)
                    }
                }
                    .font(.system(size: size, weight: .semibold, design: .default))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(labelInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
            // The symbol occupies the padding. Never shrink the measured text on feedback.
            .padding(.horizontal, 12)
            .padding(.top, dense ? 18 : 22)
            .padding(.bottom, (dense || compact) ? 12 : 16)
            .frame(maxWidth: .infinity, minHeight: compact ? 70 : (dense ? 80 : 98), maxHeight: .infinity)
            .contentShape(Rectangle())
            .studyTile(theme, corner: 24, fallback: Color(.secondarySystemGroupedBackground),
                       feedback: isMiss ? theme.incorrect : (isExpected ? theme.correct : nil))
            .overlay(alignment: .topTrailing) {
                let lit = isExpected || isMiss
                let ink = isMiss ? theme.incorrect : theme.correct
                RoundedRectangle(cornerRadius: 24)
                    .strokeBorder(ink.opacity(lit ? 0.72 : 0), lineWidth: 1.4)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: isMiss ? "xmark.circle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(ink).padding(.top, 5).padding(.trailing, 8)
                            .scaleEffect(lit || !animate ? 1 : 0.65)
                            .opacity(lit ? 1 : 0)
                    }
                    .animation(animate ? .easeOut(duration: isMiss ? 0.20 : 0.16) : nil, value: lit)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(AnswerTileStyle(animate: animate))
        .modifier(ShakeTile(amount: animate && isMiss ? 1 : 0))
        .animation(animate ? .linear(duration: 0.20) : nil, value: isMiss)
        .modifier(HoldAction(title: "完整中文释义", active: canPeek && feedback == nil, action: {
            guard round?.current?.id == promptID, round?.feedback == nil,
                  let full = GlossPreview.safe(picture?.meaning ?? choice) else { held = false; return }
            WordSpeech.shared.stop()
            peek = GlossPreview(text: full)
        }, held: $held))
        .disabled(feedback != nil)
        .accessibilityLabel(Text(label))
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
                .onChange(of: spelling) { _, value in
                    guard let id = visiblePromptID, displayedPromptID == id, round?.current?.kind == .spelling else { return }
                    store.checkpointDraft(roundID: roundID, promptID: id, spelling: value, hint: hintVisible)
                }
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

    private func actionBar(_ word: VocabularyWord, prompt: StudyPrompt) -> some View {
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
        return Group {
            if hasHint || canPlay {
                HStack(spacing: 12) {
                    if hasHint {
                        practiceTool("提示", symbol: "lightbulb.max") {
                            hintVisible = true
                            savePresentation(for: prompt.id, elapsedMilliseconds: 0)
                        }
                            .disabled(hintVisible)
                    }
                    if hasHint && canPlay { Divider().frame(height: 22) }
                    if canPlay {
                        practiceTool("发音", symbol: "speaker.wave.2.fill") {
                            if (prompt.kind == .sentence || prompt.kind == .sentencePicture), let sentence = word.example {
                                WordSpeech.shared.say(sentence, audioURL: word.sentenceAudioURL)
                            } else {
                                pronounce(word)
                            }
                        }
                    }
                }
                .environment(\.layoutDirection, leftHand ? .rightToLeft : .leftToRight)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(theme.accent)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .glassEffect(.regular, in: Capsule())
            }
        }
    }

    private func practiceTool(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }

    private func advance(_ feedback: AnswerFeedback, from before: StudyRound) {
        guard turn == nil, round?.current?.id == before.current?.id,
              round?.feedback?.response == feedback.response, before.position == round?.position else { return }
        accepted = nil
        spelling = ""
        hintVisible = false
        mistakeEntranceID = nil
        useTextChoices = false
        WordSpeech.shared.stop()
        guard feedback.correct, before.prompts.indices.contains(before.position + 1) else {
            if feedback.correct || subdued || motionLevel == 0 {
                store.advance(roundID: roundID, backgroundSave: true)
            } else {
                withAnimation(.easeInOut(duration: 0.20)) {
                    _ = store.advance(roundID: roundID, backgroundSave: true)
                }
            }
            return
        }
        let destination = before.prompts[before.position + 1].id
        let effect = QuestionTurn(destination: destination, reduceMotion: subdued)
        let started = ProcessInfo.processInfo.systemUptime
        withAnimation(motionLevel == 0 ? nil : effect.animation, completionCriteria: .logicallyComplete) {
            store.advance(roundID: roundID, backgroundSave: true)
            turn = QuestionTurn(from: before, to: round, reduceMotion: subdued)
        } completion: {
            if turn != nil { PracticeMetrics.shared.finish(since: started) }
            turn = nil
        }
    }

    private func feedbackBar(_ feedback: AnswerFeedback, round: StudyRound) -> some View {
        Button {
            advance(feedback, from: round)
        } label: {
            Text(!feedback.correct && round.needsCorrection == true ? "重新作答" :
                (round.position + 1 == round.prompts.count ? "结算本组" : "下一题"))
                .font(.headline).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(theme.solid, in: Capsule())
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("practice.advance")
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
                StudyHeadword(word: word, enabled: store.state.allowsReplay)
                    .font(.largeTitle.bold()).minimumScaleFactor(0.65)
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
                    ReadAlong(sentence: sentence, playable: store.state.allowsReplay)
                    Button { grammar = sentence } label: {
                        Label("语法拆解", systemImage: "text.magnifyingglass").font(.subheadline)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("查看语法拆解")
                    .accessibilityIdentifier("answer.grammar")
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
                    .modifier(FinishMotion(reduced: subdued))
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
