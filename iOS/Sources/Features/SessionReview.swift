import SwiftUI

struct SessionReview: View {
    let entries: [AnswerTrace]
    let resume: () -> Void
    @Environment(\.studyAppearance) private var theme

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("本题计时已暂停", systemImage: "pause.circle.fill").foregroundStyle(theme.accent)
                    Text("本题作答前会隐藏可能泄露答案的记录。返回后可手动继续自动切题。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("本组回顾 · \(entries.count) 次作答") {
                    if entries.isEmpty { Text("本组暂无可回顾的答案").foregroundStyle(.secondary) }
                    ForEach(entries.reversed()) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: item.correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(item.correct ? theme.correct : theme.incorrect)
                                Text(item.term).font(.headline)
                                Spacer()
                                Text(String(format: "%.1f s", Double(item.milliseconds) / 1000)).monospacedDigit()
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(item.meaning)
                            if !item.correct { Text("你的答案  " + item.picked).foregroundStyle(theme.incorrect) }
                            Text((item.cue ?? item.kind.instruction) + (item.correction ? " · 订正" : "") + (item.assisted ? " · 已提示" : ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 3)
                    }
                }
            }
            .navigationTitle("暂停学习").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("继续学习", action: resume).accessibilityIdentifier("session.continue") }
        }
    }
}

extension MissReason {
    static func explanation(_ word: VocabularyWord, choice: StudyChoice?, kind: QuestionKind,
                            observations: StudyInsights, now: Date = .now) -> String {
        let previous = PromptHistory.read(observations, word: word, promptID: nil, now: now)
        return explanation(word, choice: choice, kind: kind, previouslyIndependent: previous?.previouslyIndependent == true)
    }

    static func explanation(_ word: VocabularyWord, choice: StudyChoice?, kind: QuestionKind,
                            previouslyIndependent: Bool) -> String {
        let reason = classify(word, picked: choice, kind: kind)
        if kind == .spelling || reason == "拼写相似" { return "拼写 · " + reason }
        if kind == .audioWord || kind == .listening { return "发音 · 听音辨认" }
        if previouslyIndependent { return "可能遗忘 · 此前独立答对" }
        return "语义 · 词义辨认"
    }
}

struct SpeechSymbol: View {
    let symbol: String
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let busy = WordSpeech.shared.activity.busy
        Image(systemName: busy ? "waveform" : symbol)
            .symbolEffect(.variableColor.iterative, options: .repeating,
                          isActive: busy && !reduced && !ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
}

/// Animate color stops inside the tile. An offset child would expand the
/// accessible button bounds even when its pixels are clipped by the overlay.
private struct TileLight: View, Animatable {
    let tint: Color
    var position: CGFloat
    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }
    var body: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(LinearGradient(colors: [.clear, tint.opacity(0.20), .clear],
                                 startPoint: UnitPoint(x: position - 0.7, y: 0.5),
                                 endPoint: UnitPoint(x: position, y: 0.5)))
    }
}

struct AnswerGleam: View {
    @State private var swept = false
    let tint: Color
    var body: some View {
        TileLight(tint: tint, position: swept ? 1.7 : 0)
            .allowsHitTesting(false).accessibilityHidden(true)
            .onAppear { withAnimation(.easeOut(duration: 0.30)) { swept = true } }
    }
}

/// Immutable per-prompt preparation. The option order and source values are part of
/// the lookup, so a correction or a regenerated distractor cannot reuse stale text.
final class PreparedChoices: @unchecked Sendable {
    let choices: [String]
    let labels: [String: String]
    let densities: [String: Double]
    private static let cache: NSCache<NSString, PreparedChoices> = {
        let result = NSCache<NSString, PreparedChoices>()
        result.countLimit = 12
        return result
    }()
    static func clear() { cache.removeAllObjects() }
    static func make(_ prompt: StudyPrompt, word: VocabularyWord) -> PreparedChoices {
        let values = [prompt.id.uuidString, word.meaning, word.exampleTranslation ?? ""] +
            prompt.choices.flatMap { [$0, prompt.labels?[$0] ?? ""] }
        let key = values.map { String($0.utf8.count) + "|" + $0 }.joined() as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let result = PreparedChoices(prompt, word)
        cache.setObject(result, forKey: key)
        return result
    }

    private init(_ prompt: StudyPrompt, _ word: VocabularyWord) {
        let values = prompt.visibleChoices(for: word)
        let titles = prompt.displayLabels(for: word, visible: values)
        labels = titles
        choices = values
        densities = Dictionary(uniqueKeysWithValues: values.map { value in
            (value, (titles[value] ?? value).reduce(0.0) { $0 + ($1.isASCII ? 0.56 : 1.0) })
        })
    }
}
