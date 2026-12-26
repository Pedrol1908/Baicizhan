import SwiftUI

/// Used only when the word has already been revealed.
struct MemoryTipView: View {
    let text: String
    var count: Int?
    private let extras: [String]
    @State private var expanded = false
    @Environment(\.studyAppearance) private var theme

    init(_ word: VocabularyWord, pastError: String? = nil) {
        let prepared = PreparedTip.make(word, pastError: pastError)
        text = prepared.primary
        extras = prepared.extras
    }

    init(text: String, count: Int? = nil, word: VocabularyWord? = nil) {
        self.text = text
        extras = word.map { MemoryCue.more(for: $0, primary: text, pastError: nil) } ?? []
        self.count = count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Label("助记小技巧", systemImage: "lightbulb.fill")
                    .foregroundStyle(theme.accent)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                if let count, count > 0 {
                    Text("误选 \(count) 次").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if !extras.isEmpty {
                    Button(expanded ? "收起" : "更多", systemImage: expanded ? "chevron.up" : "chevron.down") {
                        expanded.toggle()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderless).tint(theme.accent)
                    .accessibilityIdentifier("memory.more")
                }
            }
            Text(text)
                .font(.callout).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("memory.tip")
            if expanded {
                Divider()
                ForEach(extras, id: \.self) { line in
                    Text(line).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("memory.line")
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
    }
}

/// Animate the whole bottom inset, using its measured height even for long definitions.
/// Only the panel overshoots. The prompt settles when the panel reaches its peak.
struct MistakePanelSlide: GeometryEffect {
    static let duration: TimeInterval = 0.26
    static let peak: CGFloat = 0.74

    static func promptMotion(opening: Bool, reduced: Bool) -> Animation? {
        guard !reduced else { return nil }
        // Matches t + t² - t³ in the rising part of the geometry effect.
        return opening
            ? .timingCurve(1.0 / 3, 1.0 / 3, 2.0 / 3, 1, duration: duration * Double(peak))
            : .easeOut(duration: 0.15)
    }
    var animatableData: CGFloat
    let reduceMotion: Bool

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard !reduceMotion else { return ProjectionTransform(CGAffineTransform.identity) }
        // Start underneath the home indicator. Ease past the final position once, then settle.
        let height = size.height + 56
        let rebound = min(8, size.height * 0.018)
        let phase = min(1, max(0, animatableData))
        let peak = Self.peak
        let t = phase < peak ? phase / peak : (phase - peak) / (1 - peak)
        let eased = phase < peak ? t * (1 + t - t * t) : t * t * (3 - 2 * t)
        let y = phase < peak ? height - (height + rebound) * eased : -rebound * (1 - eased)
        return ProjectionTransform(CGAffineTransform(translationX: 0, y: y))
    }
}

struct MistakeEntrance: ViewModifier {
    let play: Bool
    let lightweight: Bool
    @AppStorage("study.motionLevel") private var level = 2
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var entered = false

    @ViewBuilder func body(content: Content) -> some View {
        let simplified = reduceMotion || level < 2 || ProcessInfo.processInfo.isLowPowerModeEnabled
        if play && level > 0 && lightweight {
            // Translate the final-size panel on the compositor. Never interpolate
            // its layout or run a custom GeometryEffect on each display tick.
            let fraction: CGFloat = entered || simplified ? 0 : 1
            content
                .visualEffect { surface, geometry in
                    surface.offset(y: (geometry.size.height + 56) * fraction)
                }
                .opacity(simplified && !entered ? 0 : 1)
                .onAppear {
                    guard !entered else { return }
                    StudyTrace.event("Mistake visible")
                    let motion: Animation = simplified ? .easeOut(duration: 0.12)
                        // Let the grid lead. The panel uses the same curve
                        // over the full duration without a second overshoot.
                        : .timingCurve(1.0 / 3, 1.0 / 3, 2.0 / 3, 1, duration: MistakePanelSlide.duration)
                    withAnimation(motion) { entered = true }
                }
        } else if play && level > 0 {
            content
                .modifier(MistakePanelSlide(animatableData: entered ? 1 : 0, reduceMotion: reduceMotion || level < 2 || ProcessInfo.processInfo.isLowPowerModeEnabled))
                .opacity((reduceMotion || level < 2 || ProcessInfo.processInfo.isLowPowerModeEnabled) && !entered ? 0 : 1)
                .onAppear {
                    guard !entered else { return }
                    StudyTrace.event("Mistake visible")
                    let motion: Animation = simplified ? .easeOut(duration: 0.12) : .linear(duration: MistakePanelSlide.duration)
                    withAnimation(motion) { entered = true }
                }
        } else {
            content
        }
    }
}

extension StudyRound {
    var showsAnalysisDrawer: Bool {
        showMistakeTip || (mode == .learning && feedback?.correct == false && current != nil)
    }
}

struct MistakeTipView: View {
    let word: VocabularyWord
    let choice: StudyChoice?
    let pair: Confusion?
    let expanded: Bool
    let comparisonOnly: Bool
    var explanation: String? = nil
    var prepared: PreparedMistake? = nil
    let expand: () -> Void
    @Environment(\.studyAppearance) private var theme

    var body: some View {
        VStack(spacing: comparisonOnly ? 0 : 3) {
            Button(action: expand) {
                HStack(spacing: 6) {
                    Text(explanation ?? pair?.reason ?? "本题解析").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    Text(expanded ? "收起辨析" : "展开辨析")
                    Image(systemName: expanded ? "chevron.down" : "chevron.up").font(.caption2.bold())
                }
                .font(.caption.bold()).foregroundStyle(theme.accent)
                // Leave room for fractional coordinates in scaled layouts.
                .frame(minHeight: 46).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityIdentifier("contrast.expand")
            .accessibilityValue(expanded ? "已展开" : "已收起")
            ScrollView { content }
                .defaultScrollAnchor(.top, for: .sizeChanges)
                .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: comparisonOnly ? 4 : 9) {
            if let pair {
                MistakeWordGrid(target: word.text, wrong: pair.wrong, meaning: word.studyMeaning,
                                otherGloss: prepared == nil ? pair.otherGloss : prepared?.otherGloss)
                PronunciationContrast(pair: pair)
            } else if let choice {
                MistakeWordGrid(target: word.text, wrong: choice.word, meaning: word.studyMeaning,
                                otherGloss: choice.meaning ?? choice.title)
            } else {
                term(word.text, gloss: word.studyMeaning, correct: true)
            }
            if !comparisonOnly {
                VStack(alignment: .leading, spacing: 5) {
                    Text(prepared?.lead ?? pair?.distinction ?? MemoryCue.tip(for: word, against: choice?.word))
                        .font(.subheadline).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("memory.tip")
                    if expanded {
                        if let pair {
                            let extra = prepared?.extra ?? pair.extraTip(MemoryCue.tip(for: word, against: choice?.word))
                            if !extra.isEmpty { Text(extra).foregroundStyle(.secondary) }
                        }
                        if let sentence = word.example {
                            Divider()
                            ExampleText(sentence: sentence, word: word, revealed: true)
                        }
                    }
                    if let pair, let left = (prepared == nil ? WordInsight.lookup(word.text).p?.first : prepared?.leftPhrase),
                       let right = (prepared == nil ? WordInsight.lookup(pair.wrong).p?.first : prepared?.rightPhrase) {
                        Divider()
                        Text(left).foregroundStyle(theme.correct)
                        Text(right).foregroundStyle(theme.incorrect)
                    }
                }
                .font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(11)
                .background(theme.accent.opacity(0.065), in: RoundedRectangle(cornerRadius: 14))
            }
        }.padding(.vertical, comparisonOnly ? 2 : 5)
    }

    private func term(_ text: String, gloss: String?, correct: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(correct ? "正确词" : "误选词", systemImage: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(correct ? theme.correct : theme.incorrect)
                .font(.caption.weight(.semibold))
            DifferenceWord(word: text, other: correct ? choice?.word : word.text)
                .font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
            if let gloss {
                Text(StudyMeaning.contrast(gloss, against: correct ? (choice?.meaning ?? choice?.title) : word.studyMeaning))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

}
