import SwiftUI

struct ExampleText: View {
    @Environment(\.studyFonts) private var fonts
    let sentence: String
    let word: VocabularyWord
    let revealed: Bool
    var interactive: Bool = false
    var playable: Bool = false
    var large: Bool = false
    @Environment(\.studyAppearance) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduced

    static func style(_ input: AttributedString, text: String, focus: String?, tint: Color) -> AttributedString {
        guard let focus else { return input }
        var result = input
        for range in SentenceMatch.english(text, word: focus) {
            if let span = Range(range, in: result) {
                result[span].foregroundColor = tint
                result[span].inlinePresentationIntent = .stronglyEmphasized
                result[span].underlineStyle = .single
            }
        }
        return result
    }

    private func paired(_ text: String) -> AttributedString {
        var value = AttributedString(text)
        if !SentenceMatch.english(sentence, word: word.text).isEmpty,
           let range = SentenceMatch.chinese(text, gloss: word.meaning), let span = Range(range, in: value) {
            value[span].foregroundColor = theme.emphasis
            value[span].inlinePresentationIntent = .stronglyEmphasized
            value[span].underlineStyle = .single
        }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: large ? 12 : 7) {
            if interactive {
                ReadAlong(sentence: sentence, playable: playable, focus: word.text)
            } else {
                Text(WordSpeech.shared.cursor.mark(
                    Self.style(AttributedString(sentence), text: sentence, focus: word.text, tint: theme.emphasis),
                    text: sentence, color: theme.accent))
                    .font(fonts.english(large ? 28 : 17, .system(large ? .title : .body, design: .serif, weight: .medium),
                                        weight: .medium, relativeTo: large ? .title : .body))
                    .tracking(large && fonts.en == .original ? -0.35 : 0).lineSpacing(large ? 7 : 3)
            }
            if let zh = word.exampleTranslation, !zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // Reserve the same space without exposing a hidden answer to VoiceOver.
                Text(paired(zh)).font(fonts.chinese(large ? 17 : 15, large ? .body : .subheadline, relativeTo: large ? .body : .subheadline))
                    .foregroundStyle(.secondary).lineSpacing(3)
                    .opacity(revealed ? 1 : 0).accessibilityHidden(!revealed)
                    .accessibilityIdentifier("example.translation")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if WordSpeech.shared.cursor.estimated && WordSpeech.shared.cursor.sentence == sentence {
                Text("逐词位置估算").font(fonts.chinese(11, .caption2, relativeTo: .caption2)).foregroundStyle(.secondary)
                    .offset(y: 14).allowsHitTesting(false)
            }
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
