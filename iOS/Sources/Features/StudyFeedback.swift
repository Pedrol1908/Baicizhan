import SwiftUI

struct PairPlayback: View {
    let pair: Confusion
    @State private var playing = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Button(playing ? "停止对比" : "交替朗读", systemImage: playing ? "stop.fill" : "waveform") {
            if playing { stop() }
            else {
                playing = true
                play(0)
            }
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.glass)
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

struct ContrastPanel: View {
    let pair: Confusion
    let audio: Bool
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                side(pair.target, other: pair.wrong, meaning: pair.meaning, ipa: pair.targetIPA, correct: true)
                Divider()
                side(pair.wrong, other: pair.target, meaning: pair.otherGloss, ipa: pair.wrongIPA, correct: false)
            }
            .fixedSize(horizontal: false, vertical: true)
            if audio { PairPlayback(pair: pair).frame(maxWidth: .infinity) }
        }
    }

    private func side(_ term: String, other: String, meaning: String?, ipa: String?, correct: Bool) -> some View {
        let entry = WordInsight.lookup(term)
        return VStack(alignment: .leading, spacing: 3) {
            Label(correct ? (compact ? "正确词" : "原正确词") : (compact ? "误选词" : "原误选词"), systemImage: correct ? "checkmark.circle.fill" : "xmark.circle")
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            DifferenceWord(word: term, other: other).font(.title3.bold())
            if let phonetic = ipa ?? entry.i { Text(phonetic).font(.footnote).foregroundStyle(.secondary) }
            if let meaning {
                Text(StudyMeaning.contrast(meaning, against: correct ? pair.otherGloss : pair.meaning))
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if let first = entry.p?.first { Text(first).font(.caption).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MistakeHistory: View {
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
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(matches) { pair in
                    LabeledContent(pair.wrong, value: "累计误选 \(pair.mistakes) 次")
                }
            } header: { Text("历史误选 · 本机") }
        }
    }
}

struct FeedbackActions: View {
    let store: StudyStore
    let account: AccountSession
    let word: VocabularyWord
    let round: StudyRound
    let prompt: StudyPrompt
    @Environment(\.studyAppearance) private var theme
    @State private var panel = false
    var body: some View {
        let journal = store.training
        let row = journal.insights.rounds[round.id]?.last
        let guessed = row?.guessed == true
        let mastery = WordMastery.read(word, store: store, account: account)
        VStack(spacing: 6) {
            if round.feedback?.correct == true {
                let summary = details(row, mastery: mastery)
                if !summary.isEmpty {
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 4)
                        .accessibilityIdentifier("answer.insight")
                }
            }
            HStack(spacing: 10) {
                Button("单词详解", systemImage: "text.book.closed") { panel = true }
                    .buttonStyle(.glass).accessibilityIdentifier("word.insight")
                StarWord(word: word, journal: journal)
                if round.feedback?.correct == true && row?.promptID == prompt.id {
                    Button(guessed ? "已标记蒙对" : "蒙对了", systemImage: guessed ? "checkmark.circle.fill" : "questionmark.circle") {
                        journal.personal { $0.toggleGuess(round: round.id, prompt: prompt.id) }
                    }
                    .buttonStyle(.glass).tint(guessed ? .orange : theme.accent)
                    .accessibilityIdentifier("answer.guess")
                }
            }
            .font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, 12)
        .sheet(isPresented: $panel) {
            WordInsightSheet(word: word, store: store, mastery: mastery)
        }
    }

    private func details(_ row: StudyMoment?, mastery: WordMastery?) -> String {
        var parts: [String] = []
        if let row, let ms = row.ms {
            parts.append((row.speed ?? "") + " " + String(format: "%.1f 秒", Double(ms) / 1000))
        }
        if let mastery { parts.append(mastery.level + " · 上次学习 " + mastery.previous + "（" + mastery.source + "）") }
        if let previous = store.training.insights.previousMistake(word: word.key, excluding: prompt.id),
           let wrong = previous.mistaken {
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
                        Text("各阶段仅取第一次作答。独立答对要求该词各阶段首答均正确，且未用提示或标记蒙对。仅对可直接选择的题计时，排除例句、拼写、收起选项、后台和语音时间。2 秒内为较快，超过 5 秒仅提示可能犹豫。")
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
