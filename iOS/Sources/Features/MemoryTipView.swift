import SwiftUI

/// Used only when the word has already been revealed.
struct MemoryTipView: View {
    @Environment(\.studyFonts) private var fonts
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
                    .font(fonts.chinese(15, .subheadline.weight(.semibold), relativeTo: .subheadline))
                Spacer(minLength: 4)
                if let count, count > 0 {
                    Text("误选 \(count) 次").font(fonts.chinese(12, .caption.monospacedDigit(), relativeTo: .caption)).foregroundStyle(.secondary)
                }
                if !extras.isEmpty {
                    Button(expanded ? "收起" : "更多", systemImage: expanded ? "chevron.up" : "chevron.down") {
                        expanded.toggle()
                    }
                    .font(fonts.chinese(12, .caption.weight(.semibold), relativeTo: .caption))
                    .buttonStyle(.borderless).tint(theme.accent)
                    .accessibilityIdentifier("memory.more")
                }
            }
            fonts.mixed(text, size: 16, original: .callout, relativeTo: .callout)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("memory.tip")
            if expanded {
                Divider()
                ForEach(extras, id: \.self) { line in
                    fonts.mixed(line, size: 15, original: .subheadline, relativeTo: .subheadline)
                        .fixedSize(horizontal: false, vertical: true)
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

/// Only the panel moves. The grid keeps its pre-answer geometry.
struct MistakePanelSlide: GeometryEffect {
    static let duration: TimeInterval = 0.18
    static let peak: CGFloat = 0.74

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
                        : .easeOut(duration: MistakePanelSlide.duration)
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
    let journal: TrainingJournal
    let playable: Bool
    @Binding var details: Bool
    let expand: () -> Void
    @Environment(\.studyAppearance) private var theme

    var body: some View {
        VStack(spacing: comparisonOnly ? 0 : 3) {
            HStack(spacing: 6) {
                Button(action: expand) {
                    HStack(spacing: 5) {
                        Text(choice == nil ? "本题解析" : "易混词辨析")
                            .font(.headline.bold()).foregroundStyle(theme.ink)
                            .lineLimit(1).minimumScaleFactor(0.75)
                        Image(systemName: expanded ? "chevron.down" : "chevron.up").font(.caption.bold())
                    }
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityIdentifier("contrast.expand")
                .accessibilityLabel(expanded ? "收起辨析" : "展开辨析")
                .accessibilityValue(expanded ? "已展开" : "已收起")
                if let pair, playable { PairPlayback(pair: pair, compact: true).fixedSize() }
                Button { details = true } label: {
                    Image(systemName: "book").frame(width: 44, height: 44).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityLabel("单词详解").accessibilityIdentifier("word.insight")
                StarWord(word: word, journal: journal, circular: true, lightweight: true)
            }.foregroundStyle(theme.accent).dynamicTypeSize(...DynamicTypeSize.xxLarge)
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
                if !comparisonOnly, let prepared, prepared.leftPhrase != nil || prepared.rightPhrase != nil {
                    HStack(alignment: .top, spacing: 20) {
                        Text(prepared.leftPhrase ?? "").frame(maxWidth: .infinity, alignment: .leading)
                        Text(prepared.rightPhrase ?? "").frame(maxWidth: .infinity, alignment: .leading)
                    }.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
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
                        if let explanation { Text(explanation).foregroundStyle(.secondary) }
                        if let pair {
                            let extra = prepared?.extra ?? pair.extraTip(MemoryCue.tip(for: word, against: choice?.word))
                            if !extra.isEmpty { Text(extra).foregroundStyle(.secondary) }
                        }
                        if let sentence = word.example {
                            Divider()
                            ExampleText(sentence: sentence, word: word, revealed: true)
                        }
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
