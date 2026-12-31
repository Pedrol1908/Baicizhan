import SwiftUI

struct PairPlayback: View {
    @Environment(\.studyFonts) private var fonts
    let pair: Confusion
    var compact = false
    @State private var playing = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Button {
            if playing { stop() }
            else {
                playing = true
                play(0)
            }
        } label: {
            if compact {
                Image(systemName: playing ? "stop.fill" : "waveform")
                    .font(.title3.weight(.medium)).frame(width: 32, height: 32)
            } else {
                Label(playing ? "停止对比" : "交替朗读", systemImage: playing ? "stop.fill" : "waveform")
            }
        }
        .font(fonts.chinese(15, .subheadline.weight(.medium), relativeTo: .subheadline))
        .buttonStyle(.glass).buttonBorderShape(.capsule)
        .accessibilityLabel(playing ? "停止对比" : "交替朗读")
        .accessibilityIdentifier("pair.listen")
        .onDisappear { if playing { stop() } }
        .onChange(of: phase) { _, next in if next != .active && playing { stop() } }
        .onChange(of: WordSpeech.shared.activity.busy) { _, active in if !active { playing = false } }
    }

    private func stop() {
        playing = false
        WordSpeech.shared.stop()
    }

    private func play(_ index: Int) {
        guard index < 4, phase == .active else { playing = false; return }
        let target = index.isMultiple(of: 2)
        let british = PracticeAccent.current == .uk
        let audio = target ? (british ? pair.targetBritishAudio : pair.targetAudio)
                           : (british ? pair.wrongBritishAudio : pair.wrongAudio)
        WordSpeech.shared.say(target ? pair.target : pair.wrong, audioURL: audio,
                              speed: 0.9) {
            if playing { play(index + 1) }
        }
    }
}

/// Both words share the same three rows. Extra lines in either gloss grow
/// downwards without moving its heading or the highlighted spelling.
struct MistakeWordGrid: View {
    @Environment(\.studyFonts) private var fonts
    let target: String
    let wrong: String
    let meaning: String?
    let otherGloss: String?
    var alternative = false
    @Environment(\.studyAppearance) private var theme

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 5) {
            GridRow(alignment: .top) {
                heading(correct: true)
                heading(correct: false)
            }
            GridRow(alignment: .firstTextBaseline) {
                spelling(target, against: wrong, color: theme.correct)
                spelling(wrong, against: target, color: theme.incorrect)
            }
            GridRow(alignment: .top) {
                gloss(meaning, against: otherGloss, correct: true)
                gloss(otherGloss, against: meaning, correct: false)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .overlay { Rectangle().fill(.quaternary).frame(width: 1).accessibilityHidden(true) }
    }

    private func heading(correct: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                .accessibilityHidden(true)
            Text(correct ? "正确答案" : (alternative ? "对照词" : "你的选择"))
                .accessibilityIdentifier(correct ? "contrast.target.title" : "contrast.wrong.title")
        }
        .font(fonts.chinese(12, .caption.weight(.semibold), relativeTo: .caption))
        .foregroundStyle(correct ? theme.correct : theme.incorrect)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func spelling(_ term: String, against other: String, color: Color) -> some View {
        DifferenceWord(word: term, other: other, highlight: color)
            .font(fonts.english(28, .system(.title, design: .serif, weight: .bold), weight: .bold, relativeTo: .title))
            .foregroundStyle(theme.ink)
            .minimumScaleFactor(0.72)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func gloss(_ text: String?, against other: String?, correct: Bool) -> some View {
        let distinct = text.map { StudyMeaning.contrast($0, against: other) } ?? ""
        return Text(StudyMeaning.tile(distinct))
            .font(fonts.chinese(15, .subheadline, relativeTo: .subheadline))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(correct ? "contrast.target.gloss" : "contrast.wrong.gloss")
    }
}

struct ContrastPanel: View {
    @Environment(\.studyFonts) private var fonts
    let pair: Confusion
    let audio: Bool
    var compact = false
    @AppStorage(PracticeAccent.preference) private var accent = PracticeAccent.us
    @Environment(\.studyAppearance) private var theme

    var body: some View {
        if compact {
            HStack(alignment: .center, spacing: 8) {
                MistakeWordGrid(target: pair.target, wrong: pair.wrong, meaning: pair.meaning,
                                otherGloss: pair.otherGloss)
                if audio { PairPlayback(pair: pair, compact: true).fixedSize() }
            }
        } else {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top, spacing: 10) {
                    side(pair.target, other: pair.wrong, meaning: pair.meaning, ipa: pair.targetIPA, correct: true)
                    Divider()
                    side(pair.wrong, other: pair.target, meaning: pair.otherGloss, ipa: pair.wrongIPA, correct: false)
                }
                .fixedSize(horizontal: false, vertical: true)
                PronunciationContrast(pair: pair)
                fonts.mixed(pair.distinction, size: 15, original: .subheadline, relativeTo: .subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if audio { PairPlayback(pair: pair).frame(maxWidth: .infinity) }
            }
        }
    }

    private func side(_ term: String, other: String, meaning: String?, ipa: String?, correct: Bool) -> some View {
        let entry = WordInsight.lookup(term)
        return VStack(alignment: .leading, spacing: 3) {
            Label(correct ? "原正确词" : "原误选词", systemImage: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(fonts.chinese(12, .caption.weight(.medium), relativeTo: .caption))
                .foregroundStyle(correct ? theme.correct : theme.incorrect)
            DifferenceWord(word: term, other: other).font(fonts.english(22, .title2.bold(), weight: .bold, relativeTo: .title2))
                .foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
            if let phonetic = accent == .uk ? PaperIndex.pronunciation(term, accent: accent) : (ipa ?? entry.i) {
                StressMark(text: phonetic).font(fonts.phonetic(13, .footnote, relativeTo: .footnote, text: phonetic))
                    .foregroundStyle(.secondary)
            }
            if let meaning {
                Text(StudyMeaning.contrast(meaning, against: correct ? pair.otherGloss : pair.meaning))
                    .font(fonts.chinese(15, .subheadline, relativeTo: .subheadline)).fixedSize(horizontal: false, vertical: true)
            }
            if let first = entry.p?.first {
                fonts.mixed(first, size: 12, original: .caption, relativeTo: .caption).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MistakeHistory: View {
    @Environment(\.studyFonts) private var fonts
    let journal: TrainingJournal
    let word: VocabularyWord
    var audio = true
    var excluding: UUID?
    var body: some View {
        let seen = journal.insights.previousMistake(word: word.key, excluding: excluding)
        let matches = journal.records.ranked.filter { VocabularyWord.normalized($0.target) == word.key }
        let previous = seen.flatMap { value in matches.first { $0.wrong == value.mistaken } }
        if !matches.isEmpty {
            Section {
                if let previous, let seen {
                    ContrastPanel(pair: previous, audio: audio)
                    Text("上次误选 \(previous.wrong) · \(seen.when.formatted(date: .abbreviated, time: .shortened))")
                        .font(fonts.chinese(13, .footnote, relativeTo: .footnote)).foregroundStyle(.secondary)
                }
                ForEach(matches) { pair in
                    LabeledContent(pair.wrong, value: "累计误选 \(pair.mistakes) 次")
                }
            } header: { Text("历史误选 · 本机").font(fonts.insightHeader) }
        }
    }
}

/// The moving dock is already on an opaque surface. Avoid installing a
/// second live backdrop for each button on every answer.
struct FeedbackCircle: ViewModifier {
    let lightweight: Bool
    let tint: Color
    @ViewBuilder func body(content: Content) -> some View {
        if lightweight {
            content.background(tint.opacity(0.09), in: Circle())
        } else {
            content.glassEffect(.regular.interactive(), in: Circle())
        }
    }
}

struct FeedbackActions<Next: View>: View {
    let store: StudyStore
    let account: AccountSession
    let word: VocabularyWord
    let round: StudyRound
    let prompt: StudyPrompt
    let lastMistake: String?
    let lightweight: Bool
    @Binding var panel: Bool
    @ViewBuilder let next: () -> Next
    @Environment(\.studyAppearance) private var theme
    @AppStorage("study.leftHand") private var leftHand = false
    @State private var expanded = false

    private var verdict: String {
        if round.needsCorrection == true { return "订正正确，稍后独立答对才计进度" }
        if round.feedback?.usedHint == true { return "提示后答对，稍后再练一次" }
        return "\(round.correctFeedbackTitle) · \(word.text)  \(word.studyMeaning)"
    }

    var body: some View {
        let journal = store.training
        let row = journal.insights.rounds[round.id]?.last
        let guessed = row?.guessed == true
        VStack(spacing: 18) {
            if round.feedback?.correct == true {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(theme.correct)
                        .accessibilityHidden(true)
                    Text(verdict)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(theme.correct)
                        .lineLimit(expanded ? nil : 2).minimumScaleFactor(0.82)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                        .onTapGesture { expanded.toggle() }
                        .accessibilityIdentifier("answer.insight")
                        .accessibilityHint("轻点查看完整释义和作答记录")
                    if round.mode == .learning, let sentence = word.example, store.state.allowsReplay {
                        SentenceSpeechButton(sentence: sentence, audio: word.sentenceAudioURL)
                            .labelStyle(.iconOnly).frame(minWidth: 34, minHeight: 44)
                    }
                    if row?.promptID == prompt.id {
                        Button(guessed ? "已标记蒙对" : "蒙对了") {
                            journal.personal { $0.toggleGuess(round: round.id, prompt: prompt.id) }
                        }.font(.subheadline).tint(guessed ? .orange : theme.accent)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("answer.guess")
                    }
                }
                .frame(minHeight: 50)
                if expanded {
                    let summary = details(row, mastery: WordMastery.read(word, store: store, account: account))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(word.text)  \(word.studyMeaning)").font(.subheadline)
                            Text(summary).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 80)
                }
            } else if round.feedback != nil && !round.showsAnalysisDrawer {
                HStack(spacing: 8) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(theme.incorrect)
                    Text("\(word.text)  \(word.studyMeaning)").lineLimit(3).minimumScaleFactor(0.84)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.font(.subheadline.weight(.semibold))
            }
            HStack(spacing: 12) {
                if leftHand { next() }
                Button { panel = true } label: {
                    Image(systemName: "book").frame(width: 48, height: 48).contentShape(.circle)
                }
                .buttonStyle(.plain).modifier(FeedbackCircle(lightweight: lightweight, tint: theme.accent))
                .accessibilityLabel("单词详解").accessibilityIdentifier("word.insight")
                StarWord(word: word, journal: journal, circular: true, lightweight: lightweight)
                if !leftHand { next() }
            }
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(theme.accent)
        }
        .onChange(of: round.feedback == nil) { _, inactive in
            if inactive && expanded { expanded = false }
        }
        .accessibilityAction(named: "展开单词详解") { panel = true }
    }

    private func details(_ row: StudyMoment?, mastery: WordMastery?) -> String {
        var parts: [String] = []
        if let row, let ms = row.ms {
            parts.append((row.speed ?? "") + " " + String(format: "%.1f 秒", Double(ms) / 1000))
        }
        if let threshold = row?.cutoffMS {
            parts.append(String(format: "本题犹豫阈值 %.1f 秒", Double(threshold) / 1000))
        }
        if let mastery { parts.append(mastery.level + " · 上次学习 " + mastery.previous + "（" + mastery.source + "）") }
        if let wrong = lastMistake {
            let count = store.training.records.pairs[word.key + "|" + wrong]?.mistakes ?? 1
            parts.append("上次误选 \(wrong) · 共 \(count) 次")
        }
        return parts.joined(separator: " · ")
    }
}

struct ReportCard: View {
    let receipt: StudyReceipt
    let store: StudyStore
    let cards: ReceiptCards
    @Environment(\.studyAppearance) private var theme

    var body: some View {
        if let entries = store.training.insights.rounds[receipt.id], !entries.isEmpty {
            let report = GroupReport(entries)
            let weak = report.weak(in: cards.words)
            VStack(alignment: .leading, spacing: 14) {
                Label("本组学习表现", systemImage: "chart.bar.xaxis").font(.headline)
                    .accessibilityIdentifier("report.title")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], alignment: .leading, spacing: 12) {
                    score("首次正确率", report.firstAccuracy.map { "\($0)%" } ?? "—")
                    score("平均反应", report.average.map { String(format: "%.1f 秒", $0) } ?? "—")
                    score("独立答对", "\(report.independent.count) 词")
                    score("可能犹豫", "\(report.slow.count) 词")
                    score("蒙对", "\(report.guessed.count) 词")
                    score("易混词对", "\(report.pairs) 对")
                }
                if entries.count != receipt.attempts {
                    Text("部分作答没有本机明细，统计只覆盖可用记录。").font(.caption)
                }
                if !weak.isEmpty {
                    RecallButton(title: "强化薄弱词", words: weak, pronunciation: store.state.allowsReplay,
                                 identifier: "report.recall")
                    NavigationLink {
                        SkillPractice(mode: .weak, words: weak, journal: store.training, playable: store.state.allowsReplay)
                    } label: {
                        Label("拼写自测与错题再练", systemImage: "keyboard")
                    }.accessibilityIdentifier("result.reinforce")
                    ForEach(weak) { word in
                        LabeledContent(word.text, value: report.reasons(word.id)).font(.subheadline)
                    }
                }
                DisclosureGroup("逐题反应与统计口径") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(report.first, id: \.promptID) { moment in
                            let duration = moment.ms.map { String(format: "%.1f 秒", Double($0) / 1000) } ?? "未计时"
                            LabeledContent(moment.wordKey, value: (moment.correct ? "答对 · " : "答错 · ") + duration)
                        }
                        Text("各阶段仅取第一次作答。独立答对要求该词各阶段首答均正确，且未用提示或标记蒙对。仅对可直接选择的题计时，排除例句、拼写、收起选项、后台和语音时间。2 秒内为较快。同题型累计 12 次有效独立首答后，按近 60 次的中位数和波动估算犹豫阈值，此前为 5 秒。")
                            .foregroundStyle(.secondary)
                    }.font(.footnote)
                }.font(.subheadline)
            }
            .padding(16)
            .background { PlanCardFill(corner: 20) }
        }
    }

    private func score(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold()).monospacedDigit().foregroundStyle(theme.accent)
        }
    }
}
