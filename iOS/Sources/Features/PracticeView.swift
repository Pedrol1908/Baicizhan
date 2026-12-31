import NaturalLanguage
import ImageIO
import SwiftUI
import UIKit
import AudioToolbox
import QuartzCore

/// Display the remote card image with a memory-only session.
struct LearningImage<Content: View>: View {
    let url: URL
    @ViewBuilder let content: (AsyncImagePhase) -> Content
    @State private var phase: AsyncImagePhase = .empty
    @Environment(\.displayScale) private var scale
    @State private var width: CGFloat = 400

    var body: some View {
        let pixels = Int(width * scale)
        let cached = PracticeMedia.shared.cachedThumbnail(url, pixels: pixels)
        // Both call sites key this view by URL. Show the warm image in the
        // first layout, then keep it if measuring the real width changes bins.
        let display = cached.map { AsyncImagePhase.success(Image(decorative: $0, scale: scale)) } ?? phase
        content(display)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if $0 > 0 { width = $0 } }
            .task(id: "\(url.absoluteString)|\(PracticeMedia.thumbnailSize(pixels))") {
                if cached != nil { phase = display; return }
                do {
                    let bitmap = try await PracticeMedia.shared.thumbnail(url, pixels: pixels)
                    try Task.checkCancellation()
                    phase = .success(Image(decorative: bitmap, scale: scale))
                } catch {
                    if !Task.isCancelled && phase.image == nil { phase = .failure(error) }
                }
            }
    }
}

/// Measure each label at its final column width, then give every tile the tallest height.
struct ChoiceGridLayout: Layout {
    let signature: String?
    init(signature: String?) { self.signature = signature }
    private let gap: CGFloat = 12
    func makeCache(subviews: Subviews) -> [CGFloat: CGFloat] { [:] }
    func updateCache(_ cache: inout [CGFloat: CGFloat], subviews: Subviews) { cache.removeAll(keepingCapacity: true) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat: CGFloat]) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = proposed
        } else {
            let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
            width = ideal * 2 + gap
        }
        let column = ProposedViewSize(width: max(0, (width - gap) / 2), height: nil)
        let height = cache[width] ?? ChoiceHeights.height(signature: signature, width: width) {
            (subviews.map { $0.sizeThatFits(column).height }.max() ?? 0).rounded(.up)
        }
        if width > 0 { cache[width] = height }
        let rows = CGFloat((subviews.count + 1) / 2)
        return CGSize(width: width, height: rows * height + (rows - 1) * gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat: CGFloat]) {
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
    struct Measurements {
        var width: CGFloat = -1
        var cue: CGFloat = 0
        var grid: CGFloat = 0
    }
    func makeCache(subviews: Subviews) -> Measurements { Measurements() }
    func updateCache(_ cache: inout Measurements, subviews: Subviews) { cache = Measurements() }

    static func cueHeight(ideal: CGFloat, minimum: CGFloat, grid: CGFloat, available: CGFloat,
                          spacing: CGFloat = 12) -> CGFloat {
        max(minimum, min(ideal, available - grid - spacing))
    }

    private func measure(_ width: CGFloat, _ subviews: Subviews, _ cache: inout Measurements) -> (cue: CGFloat, options: CGFloat) {
        guard subviews.count == 2 else { return (0, 0) }
        if cache.width != width {
            let proposal = ProposedViewSize(width: width, height: nil)
            cache = Measurements(width: width, cue: subviews[0].sizeThatFits(proposal).height.rounded(.up),
                                 grid: subviews[1].sizeThatFits(proposal).height.rounded(.up))
        }
        let height = Self.cueHeight(ideal: preferredCue, minimum: cache.cue, grid: cache.grid,
                                    available: availableHeight, spacing: spacing)
        return (height, cache.grid)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Measurements) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 600
        let amounts = measure(width, subviews, &cache)
        return CGSize(width: width, height: amounts.cue + spacing + amounts.options)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Measurements) {
        guard subviews.count == 2 else { return }
        let amounts = measure(bounds.width, subviews, &cache)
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
    var duration: TimeInterval { reduceMotion ? 0.10 : 0.14 }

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
    @Environment(\.studyFonts) private var fonts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.legibilityWeight) private var weight
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var direction
    @State private var page = PracticePresentation()
    @FocusState private var spellingFocused: Bool
    @AppStorage("study.answerTouch") private var answerTouch = true
    @AppStorage("study.smoothTransitions") private var smoothTransitions = true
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
    @ScaledMetric(relativeTo: .largeTitle) private var headSize: CGFloat = 58
    @AppStorage("study.adaptiveTurns") private var adaptiveTurns = false
    @AppStorage("study.focusMode") private var focused = false
    @AppStorage(PocketMode.preference) private var pocket = false
    @AppStorage("pocket.full") private var full = false
    @AppStorage(PocketMode.sound) private var pocketSound = false
    @State private var pausedSession = false
    @AppStorage("study.waitSpeech") private var waitSpeech = false
    @AppStorage("study.thumbReach") private var thumbReach = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var scheme
    @State private var presentationID = UUID()
    @State private var pocketAcceptedAt: TimeInterval = 0
    @State private var peek: GlossPreview?
    @State private var more = false
    private var hintVisible: Bool { page.hintLevel > 0 }
    @State private var history: PromptHistory?
    @State private var historyLookup = RoundHistoryLookup()
    @AppStorage(RecallDelay.preference) private var delay = RecallDelay.off
    @State private var reaction = AnswerClock()
    @State private var grammar: String?
    @State private var showingAppearance = false
    @AppStorage(StudyAppearance.preference) private var selectedAppearance = StudyAppearance.standard
    @State private var nextLoading = false
    @State private var submitting = false
    @State private var syncFailure: String?
    @State private var answeringID: UUID?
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
        guard round == nil else { return nil }
        return store.state.receipts.last { $0.id == roundID }
    }

    private var subdued: Bool {
        reduceMotion || motionLevel < 2 || ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private var autoKey: AutoTurnKey? {
        AutoTurnKey.make(round, accepted: page.accepted, enabled: autoNext,
                         paused: interrupted || page.countdown?.paused == true,
                         delay: page.countdown?.remaining ?? holdSeconds)
    }

    private var interrupted: Bool {
        scenePhase != .active || pausedSession || showingAppearance || peek != nil || more || grammar != nil || store.alert != nil
    }

    private var visiblePromptID: UUID? {
        guard !interrupted, round?.feedback == nil else { return nil }
        return round?.current?.id
    }

    private var hidden: Bool {
        guard let round else { return false }
        return delay.hidesChoices(in: round) && page.revealedID != round.current?.id
    }

    private var timing: Bool {
        visiblePromptID != nil && !hidden && !WordSpeech.shared.activity.busy
    }

    var body: some View {
        let progress = round.map { RoundProgress($0) }
        NavigationStack {
            sessionContent(progress)
            .background(theme.practiceCanvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .tint(theme.accent)
        .statusBarHidden(focused && round?.current != nil)
        .onChange(of: interrupted) { _, stopped in
            if stopped { page.countdown?.pause() }
        }
        .onChange(of: autoNext) { _, _ in page.accepted = nil; page.countdown = nil }
        .background {
            PracticeReactionObserver(eligible: visiblePromptID != nil && !hidden) { active in
                reaction.run(active)
            }
        }
        .sheet(isPresented: Binding(get: { grammar != nil }, set: { if !$0 { grammar = nil } })) {
            if let grammar { GrammarSheet(sentence: grammar) }
        }
        .sheet(isPresented: $pausedSession, onDismiss: resumeInput) {
            if let round {
                let card = round.current.flatMap { word(for: $0) }
                let entries = round.reviewableHistory(for: card)
                if pocket && !typeSize.isAccessibilitySize {
                    PocketSessionReview(entries: entries, store: store) { pausedSession = false }
                        .presentationDetents([.large])
                } else {
                    SessionReview(entries: entries) { pausedSession = false }
                        .presentationDetents([.medium, .large])
                }
            }
        }
        .sheet(isPresented: $showingAppearance, onDismiss: resumeInput) {
            if pocket && !typeSize.isAccessibilitySize {
                PocketSessionSettings(store: store, close: { showingAppearance = false })
                    .presentationDetents([.large])
            } else { standardSettings }
        }
        .sheet(item: $peek, onDismiss: resumeInput) { item in
            NavigationStack {
                ScrollView {
                    Text(item.text).font(StudyFonts.containsHan(item.text) ? fonts.chinese(20, .title3, relativeTo: .title3)
                                             : fonts.english(20, .title3, relativeTo: .title3)).frame(maxWidth: .infinity, alignment: .leading).padding(24)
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
            if let key = autoKey { await runAutomatic(key) }
        }
        .interactiveDismissDisabled(nextLoading)
        .onChange(of: progress?.completed, initial: true) { _, _ in
            if showLive { live.update(round, progress: progress) }
        }
        .onChange(of: round?.current?.id, initial: true) { _, id in
            guard page.displayedPromptID != id else { return }
            page = PracticePresentation(restoring: round)
            spellingFocused = false
        }
        .onChange(of: visiblePromptID, initial: true) { _, id in
            startTiming(id)
        }
        .task(id: visiblePromptID) {
            await speakVisiblePrompt()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                PracticeMetrics.shared.stopSampling()
                live.flush()
                page.countdown?.pause()
                WordSpeech.shared.stop()
                PracticeWrites.flush()
            }
        }
        .onDisappear {
            PracticeMetrics.shared.stopSampling()
            page.accepted = nil
            page.countdown = nil
            live.end()
            startTiming(nil)
            PracticeWrites.flush()
            WordSpeech.shared.stop()
        }
        .task(id: round?.current?.id) {
            guard let prompt = round?.current, let card = word(for: prompt) else { return }
            let id = prompt.id
            let result = await historyLookup.history(store.training.insights, state: store.state,
                                                     word: card, promptID: id)
            guard !Task.isCancelled, round?.current?.id == id else { return }
            if result?.previouslyIndependent == true || result?.lastMistake != nil {
                history = result
            }
            let voice = accent
            let warmDifferences = preload && !ProcessInfo.processInfo.isLowPowerModeEnabled
            let warm = Task.detached(priority: .utility) {
                if warmDifferences {
                    _ = PreparedTip.make(card, pastError: result?.lastMistake)
                    ContrastOffsets.prepare(prompt, word: card, accent: voice)
                    PreparedMistake.warm(prompt, word: card)
                }
                if !Task.isCancelled, let sentence = card.example {
                    _ = SentenceMatch.english(sentence, word: card.text)
                    if let translation = card.exampleTranslation {
                        _ = SentenceMatch.chinese(translation, gloss: card.meaning)
                    }
                }
            }
            await withTaskCancellationHandler {
                await warm.value
            } onCancel: { warm.cancel() }
        }
        .task(id: lookahead) {
            if let key = lookahead { await warmNext(key) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            ContrastOffsets.clear()
            Task { await PracticeMedia.shared.reset() }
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

    private func sessionContent(_ progress: RoundProgress?) -> some View {
        Group {
            if let round, let progress, let prompt = round.current, let word = word(for: prompt) {
                if pocket, prompt.kind == .spelling, !typeSize.isAccessibilitySize, let turn = PocketTurn(round) {
                    if round.feedback == nil {
                        pocketSpelling(round, prompt: prompt, word: word, turn: turn, progress: progress)
                    } else {
                        pocketPage(round, prompt: prompt, word: word, turn: turn, progress: progress)
                    }
                } else if pocket, PocketMode.supported(prompt, size: typeSize), let turn = PocketTurn(round) {
                    ViewThatFits(in: [.horizontal, .vertical]) {
                        pocketPage(round, prompt: prompt, word: word, turn: turn, progress: progress)
                            .frame(minWidth: 310, minHeight: 470)
                        standardPage(round, prompt: prompt, word: word, progress: progress)
                    }
                } else {
                    standardPage(round, prompt: prompt, word: word, progress: progress)
                }
            } else if let receipt {
                if pocket && !typeSize.isAccessibilitySize { pocketResult(receipt) }
                else { result(receipt) }
            } else if pocket && !typeSize.isAccessibilitySize {
                PocketSessionFrame(confirmTitle: "返回今天", choose: { _ in }, confirm: { dismiss() },
                                   settings: { showingAppearance = true }, back: { dismiss() }) { _ in
                    VStack(spacing: 18) {
                        Label("练习无法继续", systemImage: "exclamationmark.circle").font(.headline)
                        Button("返回今天") { dismiss() }.buttonStyle(.glass)
                    }
                }
            } else {
                ContentUnavailableView("练习无法继续", systemImage: "exclamationmark.circle")
            }
        }
    }

    private var standardSettings: some View {
        NavigationStack {
            Form {
                Section("外观") {
                    Picker("主题", selection: $selectedAppearance) {
                        ForEach(StudyAppearance.allCases, id: \.self) { item in
                            Text(item.title).tag(item)
                        }
                    }.pickerStyle(.segmented).accessibilityIdentifier("practice.theme")
                    StudyFontLink()
                }
                Section {
                    Toggle("学习图片", isOn: Binding(get: { store.state.showLearningPictures },
                                                  set: { store.setShowLearningPictures($0) }))
                        .accessibilityIdentifier("practice.pictures")
                    Toggle("练习读音", isOn: Binding(get: { store.state.autoPronounce },
                                                  set: { store.setAutoPronounce($0) }))
                        .accessibilityIdentifier("practice.voice")
                    Toggle("掌机模式", isOn: Binding(get: { pocket }, set: {
                        if !$0 { full = false }
                        pocket = $0
                    })).accessibilityIdentifier("practice.pocket")
                    if pocket {
                        Toggle("方向键音效", isOn: $pocketSound).accessibilityIdentifier("practice.pocket.sound")
                    }
                    Toggle("专注学习", isOn: $focused).accessibilityIdentifier("practice.focus")
                    NavigationLink("发音与答题体验") { PracticePreferences(store: store) }
                }
            }
            .navigationTitle("学习设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { showingAppearance = false }.accessibilityIdentifier("practice.settings.done") }
        }
        .tint(selectedAppearance.accent)
        .presentationDetents([.medium, .large])
    }

    private var lookahead: PracticeLookahead? {
        guard preload, scenePhase == .active, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return nil }
        return PracticeLookahead(round, state: store.state, accent: accent)
    }

    private func warmNext(_ key: PracticeLookahead) async {
        guard let round, let next = round.prompts.dropFirst(round.position + 1).first,
              next.id == key.next, let card = word(for: next) else { return }
        let assets = PracticeAsset.upcoming(round, state: store.state, accent: key.accent)
        let work = Task.detached(priority: .utility) {
            if next.pictures == nil && next.kind != .spelling { _ = PreparedChoices.make(next, word: card) }
            _ = card.studyMeaning
            if next.kind == .meaning || next.kind == .wordPicture {
                _ = PracticeAccent.us.phonetic(card)
                _ = PracticeAccent.uk.phonetic(card)
            }
            if !Task.isCancelled, let sentence = card.example {
                _ = SentenceMatch.english(sentence, word: card.text)
                if let translation = card.exampleTranslation {
                    _ = SentenceMatch.chinese(translation, gloss: card.meaning)
                }
            }
            if !Task.isCancelled { PreparedMistake.warm(next, word: card) }
        }
        await withTaskCancellationHandler {
            await PracticeMedia.shared.warm(assets, pixels: Int(displayScale * 400))
            await work.value
        } onCancel: { work.cancel() }
    }

    private func speakVisiblePrompt() async {
        guard let id = visiblePromptID, let prompt = round?.current, prompt.id == id else { return }
        guard [.audioWord, .listening, .meaning, .wordPicture].contains(prompt.kind),
              store.state.playsAutomatically else { WordSpeech.shared.stop(); return }
        // Give the incoming cue a frame before starting the audio engine.
        // Listening cues are time-critical. Manual replay always takes priority.
        if smoothTransitions && page.arrival?.destination == id &&
            prompt.kind != .listening && prompt.kind != .audioWord {
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
        }
        guard !Task.isCancelled, visiblePromptID == id, !WordSpeech.shared.activity.busy,
              let word = word(for: prompt) else { return }
        pronounce(word, automatic: true)
    }

    private func runAutomatic(_ key: AutoTurnKey) async {
        guard let before = round, before.current?.id == key.id, let feedback = before.feedback else { return }
        var late: Int?
        if let clock = page.countdown, clock.prompt == key.id, let start = clock.started {
            let deadline = start + clock.remaining
            do { try await Task.sleep(for: .seconds(clock.left()), tolerance: .milliseconds(2)) }
            catch { return }
            if clock.remaining > 0 {
                late = max(0, Int(((ProcessInfo.processInfo.systemUptime - deadline) * 1000).rounded()))
            }
        } else { await Task.yield() }
        guard !Task.isCancelled, autoKey == key else { return }
        if waitSpeech { await WordSpeech.shared.activity.waitUntilIdle() }
        guard !Task.isCancelled, autoKey == key else { return }
        advance(feedback, from: before, trigger: .automatic, timerLateMS: late)
    }

    private func resumeInput() {
        // Recreate only the gesture hosts. Keep the question, hint, order,
        // draft, paused timing and accepted feedback in the parent.
        presentationID = UUID()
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
        guard promptID == page.displayedPromptID, round?.current?.id == promptID else { return }
        let draft = AnswerDraft(promptID: promptID, spelling: page.spelling, useTextChoices: page.useTextChoices)
        store.pauseAnswer(roundID: roundID, promptID: promptID, elapsedMilliseconds: elapsedMilliseconds,
                          usedHint: hintVisible, draft: draft)
    }

    private var currentPair: Confusion? {
        guard let prompt = round?.current, let card = word(for: prompt), let picked = round?.mistakenChoice else { return nil }
        return store.training.records.pairs[Confusion.key(card, picked)]
    }

    private func slow(_ word: VocabularyWord) {
        guard !interrupted, store.state.allowsReplay else { return }
        WordSpeech.shared.say(word.text, audioURL: accent.recording(word), language: accent.language, speed: 0.7)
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
        if !pocket && (feedback.correct ? goodSound : badSound) { AudioServicesPlaySystemSound(feedback.correct ? 1057 : 1053) }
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
        let tapped = CACurrentMediaTime()
        StudyTrace.event("Answer tap")
        store.answer(response, roundID: roundID, elapsedMilliseconds: milliseconds, usedHint: hintVisible,
                     responseMS: reaction.milliseconds(), backgroundSave: true)
        // Immediate corrections reuse the question ID. Only a new mistake starts a new entrance.
        page.mistakeEntranceID = round?.feedback?.correct == false ? UUID() : nil
        if round?.current?.id == id, let feedback = round?.feedback {
            // Fire on an accepted tap only, never on restoration or redraw.
            if pocket {
                pocketAcceptedAt = ProcessInfo.processInfo.systemUptime
                PocketHub.shared.stopRepeat()
                PocketFX.play(feedback.correct ? .right : .wrong)
            } else if answerTouch {
                if feedback.correct {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                }
            }
            page.accepted = feedback.correct ? id : nil
            if feedback.correct, autoNext, let answered = round, answered.position + 1 < answered.prompts.count {
                let row = store.training.insights.rounds[roundID]?.last
                let context = answered.current?.kind == .sentence || answered.current?.kind == .sentenceWord
                let delay = TurnCountdown.duration(base: holdSeconds, adaptive: adaptiveTurns,
                    row: row?.promptID == id ? row : nil, correction: answered.needsCorrection == true, context: context,
                    streak: answered.independentRun)
                page.countdown = TurnCountdown(prompt: id, seconds: delay)
            } else { page.countdown = nil }
            startedAnswerAt = nil
            answeringID = nil
            if let key = autoKey, key.delay == 0, !waitSpeech, let answered = round {
                // Commit both transitions in the same user event. Building a full
                // explanation for one frame stalls the next question.
                if goodSound && !pocket { AudioServicesPlaySystemSound(1057) }
                advance(feedback, from: answered, trigger: .automatic, since: tapped)
                return
            }
            PracticeMetrics.shared.sampleFrames(feedback.correct ? .correct : .mistake, since: tapped)
            if let prompt = round?.current, let word = word(for: prompt) {
                playFeedback(feedback, word: word, prompt: prompt)
            }
        }
    }

    private func standardPage(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord,
                              progress: RoundProgress) -> some View {
        VStack(spacing: 0) {
            header(round, progress: progress)
            questionPages(round, prompt: prompt, word: word)
        }
    }

    private func pocketPage(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord,
                            turn: PocketTurn, progress: RoundProgress) -> some View {
        let state = store.state
        let stamp = presentationID
        let values = round.feedback == nil ? PocketOption.make(prompt, word: word, pictures: state.showLearningPictures && !page.useTextChoices) : []
        let book = round.bookID == account.plan?.bookId ? account.plan?.book?.title : nil
        return PocketPractice(round: round, prompt: prompt, word: word, turn: turn, progress: progress,
                           book: book, options: values, pair: currentPair, page: page, presentation: stamp,
                           hidden: hidden, timedReveal: delay == .timed ? visiblePromptID : nil,
                           masked: prompt.kind == .sentenceWord ? maskedSentence(word) : nil,
                           accent: accent, pictures: state.showLearningPictures, voice: state.hasPracticeVoice,
                           replay: state.allowsReplay, animated: !subdued, animateChoices: choiceMotion && !subdued,
                           focused: focused, sizeScale: typeScale, back: {
            guard !interrupted, stamp == presentationID, turn == PocketTurn(self.round) else { return }
            startTiming(nil)
            dismiss()
        }, pause: {
            guard !interrupted, stamp == presentationID, turn == PocketTurn(self.round) else { return }
            pausedSession = true
            page.countdown?.pause()
            WordSpeech.shared.stop()
            startTiming(nil)
        }, event: { action in
            pocketEvent(action, source: round, turn: turn, stamp: stamp, word: word)
        }) {
            pocketToolbar(round, prompt: prompt, word: word)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pocketEvent(_ event: PocketEvent, source: StudyRound, turn: PocketTurn, stamp: UUID,
                             word: VocabularyWord) {
        guard pocket, !interrupted, stamp == presentationID, turn == PocketTurn(round),
              let prompt = round?.current, prompt.wordID == word.id else { return }
        switch event {
        case .select:
            guard visiblePromptID == prompt.id, !hidden else { return }
            PocketFX.play(.move)
        case .navigate:
            guard source.feedback != nil else { return }
            PocketFX.play(.move)
        case .reveal:
            guard hidden, visiblePromptID == prompt.id else { return }
            page.revealedID = prompt.id
        case .settings:
            page.countdown?.pause()
            WordSpeech.shared.stop()
            showingAppearance = true
        case .next, .swipe:
            guard let feedback = source.feedback else { return }
            if case .swipe = event { advance(feedback, from: source, trigger: .swipe) }
            else {
                // The spelling keyboard and its feedback have distinct button hosts.
                guard ProcessInfo.processInfo.systemUptime - pocketAcceptedAt > 0.26 else { return }
                if !feedback.correct || source.position + 1 < source.prompts.count {
                    PocketFX.play(.confirm)
                }
                advance(feedback, from: source)
            }
        case .submit(let value):
            guard let input = PracticeInput(source, presentation: stamp),
                  input.valid(in: round, presentation: presentationID),
                  visiblePromptID == input.promptID, !hidden else { return }
            submitAnswer(value)
        case .speak(let candidate):
            guard store.state.allowsReplay else { return }
            if let candidate {
                guard prompt.kind.selectsEnglish, prompt.choices.contains(candidate), !hidden,
                      visiblePromptID == prompt.id else { return }
                // A picture/definition cue must never announce the right answer.
                let option = prompt.distractors.first { $0.value == candidate }
                let recording = candidate == word.text ? accent.recording(word) : (accent == .uk ? option?.uk : option?.us)
                WordSpeech.shared.say(candidate, audioURL: recording,
                                      language: accent.language, speed: Float(speed))
            } else {
                guard source.feedback != nil || (prompt.kind != .pictureWord && prompt.kind != .sentenceWord) else { return }
                pronounce(word)
            }
        case .peek(let value):
            guard !hidden, visiblePromptID == prompt.id else { return }
            let full = prompt.kind.selectsEnglish ? value : GlossPreview.safe(value)
            guard let full else { return }
            WordSpeech.shared.stop()
            peek = GlossPreview(text: full)
        }
    }

    private func pocketToolbar(_ source: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> some View {
        HStack(spacing: 0) {
            if let feedback = source.feedback {
                if let clock = page.countdown, clock.prompt == prompt.id, autoNext, page.accepted == clock.prompt {
                    TurnPauseButton(clock: clock, inline: true) {
                        guard page.countdown?.prompt == prompt.id else { return }
                        if clock.paused { page.countdown?.resume() } else { page.countdown?.pause() }
                    }
                }
                if feedback.correct, let row = store.training.insights.rounds[source.id]?.last, row.promptID == prompt.id {
                    let guessed = row.guessed == true
                    Button {
                        guard PocketTurn(source) == PocketTurn(round) else { return }
                        store.training.personal { $0.toggleGuess(round: source.id, prompt: prompt.id) }
                    } label: {
                        Image(systemName: guessed ? "questionmark.circle.fill" : "questionmark.circle")
                            .frame(width: 44, height: 44).contentShape(.circle)
                    }.accessibilityLabel(guessed ? "已标记蒙对" : "蒙对了").accessibilityIdentifier("answer.guess")
                }
                Button {
                    guard PocketTurn(source) == PocketTurn(round) else { return }
                    page.countdown?.pause()
                    more = true
                } label: {
                    Image(systemName: "book").frame(width: 44, height: 44).contentShape(.circle)
                }.accessibilityLabel("单词详解").accessibilityIdentifier("word.insight")
                StarWord(word: word, journal: store.training, inline: true)
            } else {
                practiceTool("提示", symbol: "sparkles") {
                    page.hintLevel = min(2, page.hintLevel + 1)
                    savePresentation(for: prompt.id, elapsedMilliseconds: 0)
                }
                .accessibilityValue("\(page.hintLevel)/2").disabled(page.hintLevel >= 2)
                if prompt.pictures != nil && store.state.showLearningPictures {
                    practiceTool(page.useTextChoices ? "显示图片选项" : "显示文字选项",
                                 symbol: page.useTextChoices ? "photo" : "textformat") {
                        page.useTextChoices.toggle()
                        savePresentation(for: prompt.id, elapsedMilliseconds: 0)
                    }
                }
            }
            if store.state.allowsReplay, let sentence = word.example,
               source.feedback != nil || prompt.kind == .sentence || prompt.kind == .sentencePicture {
                SentenceSpeechButton(sentence: sentence, audio: word.sentenceAudioURL)
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 18, weight: .semibold))
        .frame(height: 48)
    }

    private func header(_ round: StudyRound, progress: RoundProgress) -> some View {
        let completed = progress.completed
        return HStack(spacing: 8) {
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
                    if let title = progress.title {
                        if round.needsCorrection != true && !focused {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 4) {
                                    Text(round.mode.title)
                                    Text("·").accessibilityHidden(true)
                                    Text(title).accessibilityIdentifier("practice.stage")
                                }.fixedSize()
                                Text(title).accessibilityIdentifier("practice.stage")
                            }
                        } else {
                            Text(title).accessibilityIdentifier("practice.stage")
                        }
                    } else if round.needsCorrection != true && !focused {
                        Text(round.mode.title)
                    }
                    Spacer(minLength: 2)
                    Text("\(completed) / \(progress.total)")
                        .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        .layoutPriority(1)
                }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .font(.subheadline.weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.72)
                StageMeter(parts: progress.stages, activeStage: round.current?.stage,
                           correcting: round.needsCorrection == true, reduced: subdued)
            }
            Button {
                pausedSession = true
                page.countdown?.pause()
                WordSpeech.shared.stop()
                startTiming(nil)
            } label: {
                Image(systemName: "pause.fill").font(.body.weight(.medium))
                    .frame(width: 44, height: 44).contentShape(.circle)
            }.buttonStyle(.plain).accessibilityLabel("暂停与回顾").accessibilityIdentifier("session.pause")
            #if DEBUG && targetEnvironment(simulator)
                .modifier(SimulatorFrameReport())
            #endif
            Button {
                WordSpeech.shared.stop()
                showingAppearance = true
            } label: {
                Image(systemName: "slider.horizontal.3").font(.title3.weight(.medium))
                    .frame(width: 46, height: 46).contentShape(.circle)
            }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel("学习设置").accessibilityIdentifier("practice.settings")
        }
        .foregroundStyle(theme.ink)
        .padding(.horizontal, 20).padding(.vertical, 9)
    }

    private func questionPages(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> some View {
        practice(round, prompt: prompt, word: word)
            .modifier(PracticeDrag(
                nextEnabled: !interrupted && round.feedback?.correct == true && round.position + 1 < round.prompts.count,
                expandEnabled: !interrupted && round.showsAnalysisDrawer && !page.drawerExpanded,
                reduced: subdued,
                commit: {
                    if let feedback = round.feedback { advance(feedback, from: round, trigger: .swipe) }
                },
                expand: { setDrawer(true, from: round) }))
            .transition(.identity)
    }

    private func practice(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> some View {
        GeometryReader { proxy in
            let overlay = round.showsAnalysisDrawer && prompt.kind != .spelling
            ZStack(alignment: .bottom) {
                // The disclosure sits above this stack and never participates in
                // the grid's size proposal. A miss reuses the exact same viewport.
                VStack(spacing: 0) {
                    GeometryReader { viewport in
                        questionContent(round, prompt: prompt, word: word, height: proxy.size.height,
                                        visibleHeight: viewport.size.height)
                            .frame(width: viewport.size.width, height: viewport.size.height)
                            .clipped()
                            .contentShape(.interaction, Rectangle())
                            .scrollDisabled(overlay)
                            .accessibilityHidden(overlay && page.drawerExpanded)
                    }
                    .modifier(arrival(for: prompt, cue: false))
                    .padding(.bottom, 16)
                    VStack(spacing: 0) {
                        if let feedback = round.feedback, !overlay {
                            feedbackPanel(round, prompt: prompt, word: word, feedback: feedback, height: proxy.size.height)
                                .transition(.identity)
                        } else {
                            actionBar(word, prompt: prompt)
                                .frame(maxWidth: .infinity, alignment: thumbReach ? (leftHand ? .leading : .trailing) : .center)
                                .padding(.horizontal, thumbReach ? 24 : 0)
                                .padding(.bottom, !thumbReach && proxy.size.height > 575 ? 32 : 8)
                                .allowsHitTesting(!overlay).accessibilityHidden(overlay)
                                .transition(.identity)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .layoutPriority(1)
                }
                if overlay, let feedback = round.feedback {
                    Color.black.opacity(scheme == .dark ? 0.31 : 0.13)
                        .ignoresSafeArea(edges: .bottom)
                        .accessibilityHidden(true)
                    feedbackPanel(round, prompt: prompt, word: word, feedback: feedback, height: proxy.size.height)
                        .modifier(MistakeEntrance(play: motionLevel != 0 && page.mistakeEntranceID != nil,
                                                  lightweight: smoothTransitions))
                        .id(page.mistakeEntranceID)
                        .transition(.identity)
                }
            }.frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func feedbackPanel(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord,
                               feedback: AnswerFeedback, height: CGFloat) -> some View {
        VStack(spacing: 15) {
            if round.showsAnalysisDrawer {
                let choice = round.mistakenChoice
                let pair = choice.flatMap { store.training.records.pairs[Confusion.key(word, $0)] }
                let compact = min(346, max(118, height * 0.57 - 64))
                let open = max(compact, height * 0.88 - 90)
                let requestExpansion = !page.drawerExpanded
                let prepared = choice.flatMap { picked in
                    pair.map { PreparedMistake.make(word, choice: picked, kind: prompt.kind, pair: $0) }
                }
                let previous = history?.promptID == prompt.id && history?.previouslyIndependent == true
                MistakeTipView(word: word, choice: choice, pair: pair, expanded: page.drawerExpanded,
                               comparisonOnly: !page.drawerExpanded && (height < 575 || typeSize.isAccessibilitySize),
                               explanation: (previous ? prepared?.returning : prepared?.ordinary) ??
                                    MissReason.explanation(word, choice: choice, kind: prompt.kind, previouslyIndependent: previous),
                               prepared: prepared, journal: store.training,
                               playable: store.state.allowsReplay, details: $more) {
                    setDrawer(requestExpansion, from: round)
                }
                .frame(height: page.drawerExpanded ? open : compact, alignment: .top)
                .clipped()
            }
            if round.mode != .spelling && !round.showsAnalysisDrawer {
                FeedbackActions(store: store, account: account, word: word, round: round, prompt: prompt,
                                lastMistake: history?.promptID == prompt.id ? history?.lastMistake : nil,
                                lightweight: smoothTransitions, panel: $more) {
                    feedbackBar(feedback, round: round)
                }
            } else {
                feedbackBar(feedback, round: round)
            }
        }
        .frame(maxWidth: 580)
        .padding(.horizontal, typeSize.isAccessibilitySize ? 12 : 22).padding(.top, 16).padding(.bottom, 7)
        .frame(maxWidth: .infinity)
        .background {
            let shape = UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
            // Both feedback panels move. Avoid a full-width live backdrop
            // and shadow on every swipe sample. Keep the glass controls.
            shape.fill(theme.feedbackSurface)
                .overlay { shape.strokeBorder(theme.ink.opacity(scheme == .dark ? 0.10 : 0.07), lineWidth: 0.75) }
                .ignoresSafeArea(edges: .bottom)
        }
        .modifier(DrawerHandle(enabled: round.showsAnalysisDrawer, expanded: page.drawerExpanded, reduced: subdued) {
            setDrawer(false, from: round)
        })
    }

    private func setDrawer(_ expanded: Bool, from source: StudyRound) {
        guard let action = DrawerRequest(expanded, from: source),
              action.applies(to: round, expanded: page.drawerExpanded, interrupted: interrupted) else { return }
        withAnimation(subdued ? nil : .easeOut(duration: 0.18)) {
            page.drawerExpanded = action.expanded
        }
    }

    private func arrival(for prompt: StudyPrompt, cue: Bool) -> QuestionArrival {
        let active = smoothTransitions == cue && page.arrival?.destination == prompt.id &&
            round?.feedback == nil && round?.needsCorrection != true
        return QuestionArrival(prompt: prompt.id, turn: active && motionLevel != 0 ? page.arrival : nil,
                               started: active ? page.turnStarted : nil)
    }

    private func questionContent(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord,
                                 height: CGFloat, visibleHeight: CGFloat) -> some View {
        let safeHeight = max(0, min(visibleHeight, height - (thumbReach ? 144 : 164)))
        let ideal = prompt.kind == .spelling ? min(190, height * 0.28) : safeHeight - 8
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                PracticePromptLayout(preferredCue: ideal, availableHeight: safeHeight - 8) {
                    questionCard(prompt: prompt, word: word, feedback: round.feedback)
                        .transaction { $0.animation = nil }
                        .geometryGroup()
                        .modifier(arrival(for: prompt, cue: true))
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: prompt.kind == .sentence ? .topLeading : .center)
                    VStack(spacing: 0) {
                        if prompt.kind == .spelling {
                            spellingInput(feedback: round.feedback)
                        } else if hidden {
                            Button("显示选项", systemImage: "eye") { page.revealedID = prompt.id }
                                .buttonStyle(.glassProminent).controlSize(.large)
                                .frame(maxWidth: .infinity).padding(.vertical, 32)
                                .accessibilityIdentifier("review.reveal")
                                .task(id: visiblePromptID) {
                                    guard delay == .timed, visiblePromptID == prompt.id else { return }
                                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                                    guard !Task.isCancelled, visiblePromptID == prompt.id else { return }
                                    page.revealedID = prompt.id
                                }
                        } else {
                            optionGrid(prompt, word: word, feedback: round.feedback,
                                       tight: height < 575 || typeSize.isAccessibilitySize)
                                .id(presentationID)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    // Animate the grid as a unit. Never tween an option to its
                    // new answer slot or let the motion defer input on retry.
                    .transaction { $0.animation = nil }
                    .geometryGroup()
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
        .modifier(PracticeScroll(prompt: prompt.id))
        .background {
            if let key = lookahead, let next = round.prompts.dropFirst(round.position + 1).first,
               next.id == key.next, next.pictures == nil, next.kind != .spelling,
               let nextCard = self.word(for: next) {
                NextChoiceLayout(prompt: next, word: nextCard, style: typography(tight: height < 575 || typeSize.isAccessibilitySize),
                                 headline: min(96, headSize * typeScale), theme: theme)
                    .equatable()
                    .frame(maxWidth: 600).padding(.horizontal, 24)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func questionCard(prompt: StudyPrompt, word: VocabularyWord, feedback: AnswerFeedback?) -> some View {
        let fit = min(1, max(0.62, 9.5 / CGFloat(max(1, word.text.count))))
        let wordSize = min(96, headSize * typeScale) * (typeSize.isAccessibilitySize ? 1 : fit)
        let leftAligned = prompt.kind == .sentence || prompt.kind == .sentencePicture
        let alignment: HorizontalAlignment = leftAligned ? .leading : .center
        let cueAlignment: Alignment = leftAligned ? .leading : .center
        return VStack(alignment: alignment, spacing: leftAligned ? 15 : 12) {
            if !focused {
                Text(instruction(prompt, word: word))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .transition(.identity)
            }
            if !focused, store.state.showLearningPictures, prompt.kind != .pictureWord, word.imageURL != nil {
                media(word)
            }
            switch prompt.kind {
            case .pictureWord:
                if store.state.showLearningPictures, word.imageURL != nil {
                    media(word, fallback: word.studyMeaning)
                } else {
                    Text(word.studyMeaning).font(fonts.chinese(22, .title2.weight(.semibold), relativeTo: .title2))
                }
            case .sentenceWord:
                let cue = maskedSentence(word) ?? word.exampleTranslation ?? word.studyMeaning
                Text(cue)
                    .font(StudyFonts.containsHan(cue) ? fonts.chinese(22, .title2.weight(.medium), relativeTo: .title2)
                          : fonts.english(22, .title2.weight(.medium), weight: .medium, relativeTo: .title2))
                    .fixedSize(horizontal: false, vertical: true)

            case .audioWord, .listening:
                if store.state.hasPracticeVoice {
                    if store.state.allowsReplay {
                        SpeechSymbol(symbol: "speaker.wave.2.fill")
                                .font(.system(size: 34, weight: .medium))
                                .frame(width: 78, height: 78)
                                .background(theme.accent.opacity(0.12), in: Circle())
                                .contentShape(.circle)
                                .gesture(LongPressGesture(minimumDuration: 0.45).exclusively(before: TapGesture())
                                    .onEnded { action in
                                        guard visiblePromptID == prompt.id else { return }
                                        switch action {
                                        case .first: slow(word)
                                        case .second: pronounce(word)
                                        }
                                    })
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { pronounce(word) }
                                .accessibilityAction(named: "慢速发音") { slow(word) }
                                .accessibilityLabel("播放发音")
                    } else {
                        Label("听单词读音", systemImage: "waveform").font(.headline)
                    }

                } else {
                    Text(prompt.kind == .listening ? word.text : word.studyMeaning)
                        .font(prompt.kind == .listening
                              ? fonts.english(22, .title2.weight(.semibold), weight: .semibold, relativeTo: .title2)
                              : fonts.chinese(22, .title2.weight(.semibold), relativeTo: .title2))
                }
            case .spelling:
                Text(word.studyMeaning)
                    .font(fonts.chinese(22, .title2.weight(.semibold), relativeTo: .title2))
                    .fixedSize(horizontal: false, vertical: true)

            case .sentence:
                if let sentence = word.example, !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ExampleText(sentence: sentence, word: word, revealed: page.hintLevel >= 2 || feedback != nil, large: true)
                } else {
                    Text(word.text).font(fonts.english(34, .largeTitle.bold(), weight: .bold, relativeTo: .largeTitle))
                }
            case .sentencePicture:
                EmptyView()
            case .meaning, .wordPicture:
                StudyHeadword(word: word, enabled: store.state.allowsReplay)
                    .font(fonts.english(wordSize, .system(size: wordSize, weight: .bold, design: .serif), weight: .bold))
                    .tracking(fonts.en == .original ? -1.2 : 0).minimumScaleFactor(0.53).lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                phoneticRow(word)
            }
            if (prompt.kind == .sentencePicture ||
                ((prompt.kind == .meaning || prompt.kind == .wordPicture) && page.hintLevel >= 2)),
               let sentence = word.example {
                ExampleText(sentence: sentence, word: word, revealed: page.hintLevel >= 2 || feedback != nil)
            }
            if hintVisible && feedback == nil {
                if page.hintLevel == 1 {
                    Text(GuidedHints.first(word, kind: prompt.kind)).font(fonts.chinese(15, .subheadline, relativeTo: .subheadline))
                        .foregroundStyle(.secondary).accessibilityIdentifier("hint.level1")
                } else if ![.sentence, .sentencePicture, .meaning, .wordPicture].contains(prompt.kind) ||
                            word.example == nil || word.exampleTranslation == nil {
                    Text(GuidedHints.second(word, kind: prompt.kind)).font(fonts.chinese(17, .headline, relativeTo: .headline))
                        .foregroundStyle(theme.accent).accessibilityIdentifier("hint.level2")
                }
            }
        }
        .foregroundStyle(theme.ink)
        .padding(.horizontal, 7)
        .padding(.top, leftAligned ? 28 : 12).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: cueAlignment)
    }

    private func media(_ word: VocabularyWord, fallback: String? = nil) -> some View {
        Group {
            if let imageURL = word.imageURL, let url = URL(string: imageURL) {
                LearningImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if let fallback {
                        Text(fallback).font(fonts.chinese(22, .title2.weight(.medium), relativeTo: .title2)).multilineTextAlignment(.center)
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
                .id(url)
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
        prompt.instruction(for: word, picturesOn: store.state.showLearningPictures, voiceOn: store.state.hasPracticeVoice)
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

    private func typography(tight: Bool) -> ChoiceTypography {
        ChoiceTypography(size: answerSize * typeScale, dense: dense, tight: tight, type: typeSize, bold: weight == .bold,
                         locale: locale.identifier, rtl: direction == .rightToLeft, scale: displayScale, fonts: fonts)
    }

    private func optionGrid(_ prompt: StudyPrompt, word: VocabularyWord, feedback: AnswerFeedback?, tight: Bool) -> some View {
        let stamp = PracticeInput(round, presentation: presentationID)
        let style = typography(tight: tight)
        let values = prompt.pictures == nil ? PreparedChoices.make(prompt, word: word) : nil
        return VStack(spacing: 10) {
            ChoiceGridLayout(signature: values.map { style.signature($0.visibleLabels) }) {
                if let pictures = prompt.pictures {
                    ForEach(pictures) { picture in
                        option(String(picture.id), input: stamp, style: style,
                               canPeek: page.useTextChoices || !store.state.showLearningPictures, feedback: feedback, picture: picture)
                    }
                } else if let prepared = values {
                    ForEach(prepared.choices.indices, id: \.self) { index in
                        let choice = prepared.choices[index]
                        option(choice, input: stamp, style: style, canPeek: !prompt.kind.selectsEnglish, feedback: feedback,
                               title: prepared.labels[choice] ?? choice, premeasured: prepared.densities[choice])
                    }
                }
            }
            if prompt.pictures != nil && store.state.showLearningPictures {
                Button(page.useTextChoices ? "显示图片选项" : "显示文字选项") {
                    page.useTextChoices.toggle()
                    savePresentation(for: prompt.id, elapsedMilliseconds: 0)
                }
                    .font(.subheadline)
            }
        }
    }

    private func option(_ choice: String, input: PracticeInput?, style: ChoiceTypography, canPeek: Bool,
                        feedback: AnswerFeedback?, picture: PictureChoice? = nil, title: String? = nil,
                        premeasured: Double? = nil) -> some View {
        let isExpected = feedback?.expected == choice
        let isMiss = feedback?.response == choice && feedback?.correct == false
        let animate = choiceMotion && !subdued
        let label = picture.map { StudyMeaning.tile(StudyMeaning.compact($0.meaning)) } ?? title ?? choice
        let density = premeasured ?? label.reduce(0.0) { $0 + ($1.isASCII ? 0.56 : 1.0) }
        let size = style.fontSize(density: density)
        return Button {
            guard let input, input.valid(in: round, presentation: presentationID),
                  visiblePromptID == input.promptID, !hidden else { return }
            submitAnswer(choice)
        } label: {
            let labelInk = isExpected ? theme.correct : (isMiss ? theme.incorrect : theme.ink)
            ChoiceSurface(style: style, size: size) {
                Group {
                    if let picture, !page.useTextChoices, store.state.showLearningPictures {
                        LearningImage(url: picture.url) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFit().frame(height: 104)
                            case .failure:
                                Text(label).font(fonts.choice(label, size: size))
                            case .empty:
                                ProgressView().frame(height: 104)
                            @unknown default:
                                Text(label).font(fonts.choice(label, size: size))
                            }
                        }.id(picture.url)
                    } else {
                        MeaningLabel(text: label, fontSize: size, fonts: style.fonts).equatable()
                    }
                }
            }
            .foregroundStyle(labelInk)
            .contentShape(Rectangle())
            .background {
                ChoiceBackground(theme: theme).equatable()
                    .overlay {
                        if isMiss || isExpected {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill((isMiss ? theme.incorrect : theme.correct).opacity(0.09))
                        }
                    }
            }
            .overlay {
                if isExpected && feedback?.correct == true && animate && !smoothTransitions {
                    AnswerGleam(tint: theme.correct)
                }
            }
            .overlay(alignment: .topTrailing) {
                let lit = isExpected || isMiss
                let ink = isMiss ? theme.incorrect : theme.correct
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(ink.opacity(lit ? (isMiss ? 0.90 : 0.72) : 0), lineWidth: isMiss ? 2.2 : 1.4)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: isMiss ? "xmark.circle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(ink).padding(.top, 5).padding(.trailing, 8)
                            .scaleEffect(lit || !animate ? 1 : 0.65)
                            .opacity(lit ? 1 : 0)
                            .animation(animate && isMiss ? .linear(duration: 0.16) : nil) { mark in
                                mark.modifier(ShakeTile(amount: animate && isMiss && !smoothTransitions ? 1 : 0))
                            }
                    }
                    .animation(animate && lit ? .easeOut(duration: isMiss ? 0.20 : 0.16) : nil, value: lit)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        // Keep all four hit targets aligned even on the first frame of a miss.
        .buttonStyle(AnswerTileStyle(animate: animate && feedback == nil, fixedSize: true))
        .modifier(HoldAction(title: "完整中文释义", active: canPeek, action: {
            guard let input, input.valid(in: round, presentation: presentationID),
                  visiblePromptID == input.promptID, !hidden,
                  let full = GlossPreview.safe(picture?.meaning ?? choice) else { return }
            WordSpeech.shared.stop()
            peek = GlossPreview(text: full)
        }))
        .disabled(feedback != nil)
        .accessibilityLabel(Text(label))
        .accessibilityValue(isExpected ? "正确答案" : (isMiss ? "答错" : ""))
        .accessibilityIdentifier("practice.choice")
    }

    private func pocketSpelling(_ source: StudyRound, prompt: StudyPrompt, word: VocabularyWord,
                                turn: PocketTurn, progress: RoundProgress) -> some View {
        let stamp = presentationID
        let submit: () -> Void = {
            guard !interrupted, stamp == presentationID, turn == PocketTurn(round),
                  visiblePromptID == prompt.id else { return }
            if page.spelling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                spellingFocused = true
            } else { submitSpelling() }
        }
        let leave: () -> Void = {
            guard !interrupted, stamp == presentationID, turn == PocketTurn(round) else { return }
            if spellingFocused { spellingFocused = false }
            else { startTiming(nil); dismiss() }
        }
        let settings: () -> Void = {
            spellingFocused = false
            pocketEvent(.settings, source: source, turn: turn, stamp: stamp, word: word)
        }
        return PocketSessionFrame(folded: spellingFocused, enabled: !interrupted,
                                  confirmTitle: "确认拼写", choose: { direction in
            if direction == .up { spellingFocused = true }
            if direction == .down { spellingFocused = false }
        }, confirm: submit, settings: settings, back: leave) { palette in
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    Button(action: leave) {
                        Image(systemName: spellingFocused ? "keyboard.chevron.compact.down" : "chevron.left")
                            .frame(width: 44, height: 44)
                    }.accessibilityLabel(spellingFocused ? "收起键盘" : "返回今天").accessibilityIdentifier("pocket.back")
                    Text("拼写 · \(progress.completed)/\(progress.total)")
                        .font(fonts.chinese(15, .subheadline.bold().monospacedDigit())).accessibilityIdentifier("pocket.stage")
                    Spacer(minLength: 0)
                    if spellingFocused {
                        Button(action: settings) {
                            Image(systemName: "gearshape").frame(width: 44, height: 44)
                        }.accessibilityLabel("学习设置").accessibilityIdentifier("practice.settings")
                    }
                    Button {
                        spellingFocused = false
                        pausedSession = true
                        WordSpeech.shared.stop()
                        startTiming(nil)
                    } label: {
                        Image(systemName: "pause.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel("暂停与回顾").accessibilityIdentifier("session.pause")
                }
                .buttonStyle(.plain)
                Divider()
                ScrollView {
                    VStack(spacing: 12) {
                        Text(word.studyMeaning)
                            .font(fonts.chinese(21, .title3.bold(), relativeTo: .title3))
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        if hintVisible {
                            Text(page.hintLevel == 1 ? GuidedHints.first(word, kind: .spelling)
                                 : GuidedHints.second(word, kind: .spelling))
                                .font(fonts.chinese(15, .subheadline)).accessibilityIdentifier("hint.level\(page.hintLevel)")
                        }
                        spellingInput(feedback: nil, palette: palette)
                    }
                    .padding(16)
                }
                .scrollDismissesKeyboard(.interactively)
                .defaultScrollAnchor(.center, for: .alignment)
                Divider()
                pocketToolbar(source, prompt: prompt, word: word)
                    .foregroundStyle(palette.ink).frame(maxWidth: .infinity)
            }
        }
    }

    private func spellingInput(feedback: AnswerFeedback?, palette: PocketPalette? = nil) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("输入英文单词", text: $page.spelling)
                .font(palette != nil ? fonts.english(20, .title3.monospaced(), relativeTo: .title3) : .title3.monospaced())
                .foregroundStyle(palette?.ink ?? Color.primary)
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($spellingFocused)
                .disabled(feedback != nil)
                .padding(14)
                .background(palette?.ink.opacity(0.09) ?? Color(.systemBackground), in: RoundedRectangle(cornerRadius: 14))
                .onChange(of: page.spelling) { _, value in
                    guard let id = visiblePromptID, page.displayedPromptID == id, round?.current?.kind == .spelling else { return }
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
                    .disabled(page.spelling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func submitSpelling() {
        guard round?.current?.kind == .spelling, round?.feedback == nil,
              visiblePromptID == page.displayedPromptID, visiblePromptID != nil,
              !page.spelling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        submitAnswer(page.spelling)
        spellingFocused = false
    }

    private func actionBar(_ word: VocabularyWord, prompt: StudyPrompt) -> some View {
        let hasHint: Bool
        switch prompt.kind {
        case .spelling: hasHint = true
        case .sentence, .sentencePicture: hasHint = word.exampleTranslation != nil
        case .meaning, .wordPicture: hasHint = true
        case .audioWord, .listening: hasHint = true
        case .pictureWord: hasHint = true
        case .sentenceWord: hasHint = true
        }
        let canPlay = store.state.allowsReplay && ![.pictureWord, .sentenceWord, .audioWord, .listening, .spelling].contains(prompt.kind)
        return Group {
            if hasHint || canPlay {
                HStack(spacing: 7) {
                    if hasHint {
                        practiceTool("提示", symbol: "lightbulb") {
                            page.hintLevel = min(2, page.hintLevel + 1)
                            savePresentation(for: prompt.id, elapsedMilliseconds: 0)
                        }
                            .accessibilityValue("\(page.hintLevel)/2")
                            .disabled(page.hintLevel >= 2)
                    }
                    if hasHint && canPlay { Divider().frame(height: 22) }
                    if canPlay {
                        if prompt.kind == .sentence || prompt.kind == .sentencePicture {
                            practiceTool("单词发音", symbol: "speaker.wave.2") { pronounce(word) }
                            Divider().frame(height: 20)
                        }
                        practiceTool("发音", symbol: prompt.kind == .sentence || prompt.kind == .sentencePicture ? "waveform" : "speaker.wave.2.fill") {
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
                .padding(.horizontal, 10).padding(.vertical, 4)
                // Glass is decoration only. The buttons own their hit regions.
                .background {
                    Color.clear
                        .glassEffect(.regular.tint(theme.accent.opacity(0.045)), in: Capsule())
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func practiceTool(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        let input = PracticeInput(round, presentation: presentationID)
        return Button {
            guard let input, input.valid(in: round, presentation: presentationID),
                  visiblePromptID == input.promptID else { return }
            action()
        } label: {
            Group {
                if title == "提示" { Image(systemName: symbol) }
                else { SpeechSymbol(symbol: symbol) }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }

    private func advance(_ feedback: AnswerFeedback, from before: StudyRound, trigger: PracticeAction = .next,
                         since start: TimeInterval = CACurrentMediaTime(), timerLateMS: Int? = nil) {
        guard !interrupted, let liveRound = round, liveRound.id == before.id,
              liveRound.current?.id == before.current?.id, liveRound.attempts == before.attempts,
              liveRound.position == before.position, liveRound.feedback?.response == feedback.response,
              liveRound.feedback?.correct == feedback.correct else { return }
        let started = ProcessInfo.processInfo.systemUptime
        let action: PracticeAction = feedback.correct ? trigger : .retry
        let sampling = !feedback.correct || liveRound.position + 1 < liveRound.prompts.count
        StudyTrace.event("Advance")
        if pocket { PocketHub.shared.stopRepeat() }
        if sampling { PracticeMetrics.shared.sampleFrames(action, since: start) }
        let stopping = CACurrentMediaTime()
        WordSpeech.shared.stop()
        let stopped = CACurrentMediaTime()
        StudyTrace.event("Speech handed off")
        store.advance(roundID: roundID, backgroundSave: true)
        let destination = round
        guard destination?.feedback == nil else { return }
        if pocket && destination == nil && receipt?.id == roundID { PocketFX.play(.finish) }
        var nextPage = PracticePresentation(from: liveRound, to: destination, reduced: subdued, started: started)
        if !feedback.correct && destination?.current?.id == liveRound.current?.id {
            nextPage.useTextChoices = page.useTextChoices
        }
        if pocket && trigger == .automatic && page.countdown?.remaining == 0 {
            nextPage.pocketSuccess = liveRound.correctFeedbackTitle
        }
        page = nextPage
        if spellingFocused { spellingFocused = false }
        if sampling {
            PracticeMetrics.shared.commit(TurnPhases(action: action, start: started, stopping: stopping,
                stopped: stopped, committed: CACurrentMediaTime(), timerLateMS: timerLateMS))
            StudyTrace.event("Turn committed")
        }
    }

    private func feedbackBar(_ feedback: AnswerFeedback, round: StudyRound) -> some View {
        HStack(spacing: 6) {
            if let clock = page.countdown, clock.prompt == round.current?.id, autoNext, page.accepted == clock.prompt {
                TurnPauseButton(clock: clock) {
                    guard page.countdown?.prompt == clock.prompt else { return }
                    if clock.paused { page.countdown?.resume() } else { page.countdown?.pause() }
                }
            }
            nextButton(feedback, round: round)
        }
    }

    private func nextButton(_ feedback: AnswerFeedback, round: StudyRound) -> some View {
        Button {
            advance(feedback, from: round)
        } label: {
            Text(!feedback.correct && round.needsCorrection == true ? "重新作答" :
                (round.position + 1 == round.prompts.count ? "结算本组" : "下一题"))
                .font(.headline).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.65).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(theme.solid, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("practice.advance")
    }

    private func showsDetail(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> Bool {
        if prompt.kind == .sentence || prompt.kind == .sentencePicture || prompt.kind == .sentenceWord || prompt.kind == .pictureWord || prompt.kind == .audioWord { return true }
        return round.missedWords.contains(word.id)
    }

    private func memoryTip(_ word: VocabularyWord) -> some View {
        let previous = history?.promptID == round?.current?.id ? history?.lastMistake : nil
        return MemoryTipView(word, pastError: previous)
    }

    private func detailCard(_ word: VocabularyWord, status: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                StudyHeadword(word: word, enabled: store.state.allowsReplay)
                    .font(fonts.english(34, .largeTitle.bold(), weight: .bold, relativeTo: .largeTitle)).minimumScaleFactor(0.65)
                Spacer()
                Label(status, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.accent)
            }
            phoneticRow(word)
            Text(word.studyMeaning)
                .font(fonts.chinese(20, .title3, relativeTo: .title3))
                .fixedSize(horizontal: false, vertical: true)
            memoryTip(word)
            if let sentence = word.example {
                VStack(alignment: .leading, spacing: 8) {
                    ExampleText(sentence: sentence, word: word, revealed: true,
                                interactive: true, playable: store.state.allowsReplay)
                    Button { grammar = sentence } label: {
                        Label("语法拆解", systemImage: "text.magnifyingglass").font(.subheadline)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("查看语法拆解")
                    .accessibilityIdentifier("answer.grammar")
                    if store.state.showLearningPictures, word.imageURL != nil { media(word) }
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .padding(20)
        .background(.background, in: RoundedRectangle(cornerRadius: 22))
    }

    private func pocketResult(_ group: StudyReceipt) -> some View {
        let book = account.planIsCurrent ? account.plan?.refreshedBook(after: group, at: .now) : nil
        let action = PocketResultStep.make(group, next: nextMode(after: group),
                                           signedIn: account.signedIn, current: account.planIsCurrent)
        return PocketSettlement(receipt: group, store: store, book: book, action: action,
                                loading: nextLoading, submitting: submitting, accountBusy: account.busy,
                                failure: syncFailure, animated: !subdued,
                                settings: { showingAppearance = true }) { step in
            guard !interrupted, !nextLoading, let saved = receipt, saved.id == group.id else { return }
            WordSpeech.shared.stop()
            if step != .home {
                let current = PocketResultStep.make(saved, next: nextMode(after: saved),
                                                    signedIn: account.signedIn, current: account.planIsCurrent)
                guard step == current else { return }
            }
            switch step {
            case .home: dismiss()
            case .refresh: Task { await account.refresh() }
            case .retry: Task { await sync(saved) }
            case .next(let mode): Task { await startNext(saved, mode: mode) }
            }
        }
        .id(group.id)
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
                            Text(word.studyMeaning).font(fonts.chinese(17, .body, relativeTo: .body))
                        } label: {
                            if cards.missedIDs.contains(word.id) {
                                Label(word.text, systemImage: "arrow.counterclockwise.circle")
                                    .foregroundStyle(theme.accent)
                                    .accessibilityLabel("\(word.text)，答错过")
                            } else { Text(word.text).font(fonts.english(17, .body, relativeTo: .body)) }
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
        guard !nextLoading, self.receipt?.id == receipt.id, store.state.round == nil,
              nextMode(after: receipt) == mode else { return }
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
        guard !submitting, let current = self.receipt, current.id == receipt.id, current.synced != true else { return }
        submitting = true
        defer { submitting = false }
        syncFailure = nil
        if !(await account.sync(current, store: store)) {
            syncFailure = account.syncReport ?? account.message ?? "本组已保存在此 iPhone，尚未同步。"
        }
    }
}
