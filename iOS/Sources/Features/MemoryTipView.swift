import SwiftUI

/// Used only when the word has already been revealed.
struct MemoryTipView: View {
    let text: String
    var count: Int?
    @Environment(\.studyAppearance) private var theme

    init(_ word: VocabularyWord) {
        text = MemoryCue.tip(for: word)
    }

    init(text: String, count: Int? = nil) {
        self.text = text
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
            }
            Text(text)
                .font(.callout).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("memory.tip")
        }
        .multilineTextAlignment(.leading)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
    }
}

struct MistakeTipView: View {
    let word: VocabularyWord
    let choice: StudyChoice?
    let pair: Confusion?
    let animate: Bool
    let audio: Bool
    @Environment(\.studyAppearance) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var appeared = false

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let pair {
                ContrastPanel(pair: pair, audio: audio, compact: true)
            } else if let choice {
                HStack(alignment: .top, spacing: 14) {
                    term(word.text, gloss: word.studyMeaning, correct: true)
                    Divider()
                    term(choice.word, gloss: pair?.otherGloss ?? choice.meaning, correct: false)
                }.fixedSize(horizontal: false, vertical: true)
            } else {
                term(word.text, gloss: word.studyMeaning, correct: true)
            }
            MemoryTipView(text: MemoryCue.tip(for: word, against: choice?.word), count: pair?.mistakes)
        }.padding(14)
    }

    private func term(_ text: String, gloss: String?, correct: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(correct ? "正确" : "你选了", systemImage: correct ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundStyle(correct ? theme.accent : Color.secondary)
                .font(.caption.weight(.semibold))
            Text(text).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
            if let gloss, let first = gloss.split(separator: "；").first {
                Text(String(first)).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        let pop = animate && !reduceMotion && !appeared
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .frame(maxWidth: 600, maxHeight: verticalSize == .compact ? 108 : 340)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 16)
        .scaleEffect(pop ? 0.94 : 1, anchor: .bottom)
        .offset(y: pop ? 24 : 0)
        .opacity(pop ? 0 : 1)
        .onAppear {
            if pop {
                withAnimation(.spring(duration: 0.36, bounce: 0.18)) { appeared = true }
            } else { appeared = true }
        }
    }
}
