import SwiftUI

struct PocketCue: View {
    @Environment(\.studyFonts) private var fonts
    let prompt: StudyPrompt
    let word: VocabularyWord
    let palette: PocketPalette
    let accent: PracticeAccent
    let masked: String?
    let pictures: Bool
    let voice: Bool
    let replay: Bool
    let hint: Int
    let scene: Bool
    let speak: () -> Void

    private var picture: URL? {
        guard pictures, let path = word.imageURL, let url = URL(string: path),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    var body: some View {
        GeometryReader { box in
            let height = box.size.height
            if hint > 0 {
                ScrollView {
                    VStack(spacing: 4) {
                        cue(height * 0.70)
                            .frame(height: height * 0.70)
                        Text(hint == 1 ? GuidedHints.first(word, kind: prompt.kind) :
                                GuidedHints.second(word, kind: prompt.kind))
                            .font(fonts.chinese(13, .footnote.weight(.medium), relativeTo: .footnote)).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("hint.level\(hint)")
                    }.frame(width: box.size.width)
                }.scrollBounceBehavior(.basedOnSize)
            } else {
                cue(height).frame(width: box.size.width, height: height)
            }
        }.padding(.vertical, 3)
    }

    @ViewBuilder private func cue(_ height: CGFloat) -> some View {
        switch prompt.kind {
        case .meaning, .wordPicture:
            HStack(spacing: 5) {
                if let url = picture, scene, prompt.pictures == nil {
                    photo(url, primary: false).frame(width: height * 0.88, height: height * 0.85)
                }
                PocketWord(text: word.text, ipa: accent.phonetic(word), ink: palette.ink, scene: scene && picture == nil)
            }
        case .sentence, .sentencePicture:
            if let line = word.example, !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let text = ExampleText.style(AttributedString(line), text: line, focus: word.text, tint: palette.green)
                ScrollView {
                    let size: CGFloat = line.count > 88 ? 15 : 18
                    Text(text).font(fonts.english(size, .system(size: size, weight: .medium, design: .serif), weight: .medium))
                        .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                        .accessibilityIdentifier("pocket.sentence")
                }.scrollBounceBehavior(.basedOnSize)
            } else {
                PocketWord(text: word.text, ipa: nil, ink: palette.ink, scene: scene)
            }
        case .pictureWord:
            if let url = picture { photo(url, primary: true) } else { gloss(word.studyMeaning) }
        case .sentenceWord:
            gloss(masked ?? word.exampleTranslation ?? word.studyMeaning)
        case .listening, .audioWord:
            if voice {
                Button(action: speak) {
                    VStack(spacing: 5) {
                        SpeechSymbol(symbol: "waveform")
                            .font(.system(size: min(height * 0.46, 40), weight: .medium))
                        Text(replay ? "轻点重播" : "听单词读音").font(fonts.chinese(12, .caption.weight(.semibold), relativeTo: .caption))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
                }.buttonStyle(.plain).disabled(!replay).accessibilityIdentifier("pocket.audio")
            } else {
                gloss(prompt.kind == .listening ? word.text : word.studyMeaning)
            }
        case .spelling:
            EmptyView() // Handled by the keyboard page.
        }
    }

    private func gloss(_ text: String) -> some View {
        ScrollView {
            Text(verbatim: text)
                .font(fonts.choice(text, size: text.count > 26 ? 16 : 22))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("pocket.gloss")
        }.defaultScrollAnchor(.center, for: .alignment).scrollBounceBehavior(.basedOnSize)
    }

    private func photo(_ url: URL, primary: Bool) -> some View {
        LearningImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 7))
            } else if phase.error != nil {
                if primary { gloss(word.studyMeaning) }
                else { Image(systemName: "photo").foregroundStyle(palette.ink.opacity(0.5)) }
            } else {
                if primary { gloss(word.studyMeaning) } else { ProgressView() }
            }
        }.id(url)
    }
}

struct PocketVerdict: View {
    @Environment(\.studyFonts) private var fonts
    let word: VocabularyWord
    let prompt: StudyPrompt
    let feedback: AnswerFeedback
    let title: String
    let correction: Bool
    let choice: StudyChoice?
    let pair: Confusion?
    let palette: PocketPalette
    let accent: PracticeAccent
    let replay: Bool
    let animate: Bool
    @State private var presented = false

    private var correct: Bool { feedback.correct }
    private var tint: Color { correct ? palette.green : palette.red }
    private var headline: String {
        if !correct { return "再试一次" }
        if correction { return "已订正 · 独立答对后计入进度" }
        if feedback.usedHint == true { return "提示后答对 · 稍后回练" }
        return title
    }

    var body: some View {
        VStack(spacing: 0) {
            Label(headline, systemImage: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(fonts.chinese(15, .system(size: 15, weight: .bold))).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.78)
                .frame(maxWidth: .infinity).padding(.vertical, 6)
                .background(tint.opacity(animate && !presented ? 0.24 : 0.09),
                            in: RoundedRectangle(cornerRadius: 8))
                .accessibilityIdentifier(correct ? "pocket.correct" : "pocket.miss")
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if correct { success } else { mistake }
                    if let sentence = word.example, !sentence.isEmpty {
                        ExampleText(sentence: sentence, word: word, revealed: true)
                    }
                    if correct {
                        tip(MemoryCue.tip(for: word))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 7)
            }.scrollBounceBehavior(.basedOnSize)
        }
        .padding(.vertical, 5)
        .opacity(animate && !presented ? 0.72 : 1)
        .offset(x: animate && !correct && !presented ? 6 : 0,
                y: animate && correct && !presented ? 4 : 0)
        .onAppear {
            guard animate else { return }
            withAnimation(.easeOut(duration: correct ? 0.14 : 0.18)) { presented = true }
        }
    }

    private var success: some View {
        VStack(spacing: 4) {
            Text(verbatim: word.text).font(fonts.english(29, .system(size: 29, weight: .bold, design: .rounded), weight: .bold))
                .lineLimit(2).minimumScaleFactor(0.6)
            if let ipa = accent.phonetic(word) {
                StressMark(text: ipa).font(.subheadline)
            }
            Text(verbatim: word.studyMeaning).font(fonts.chinese(17, .body.weight(.semibold), relativeTo: .body))
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    @ViewBuilder private var mistake: some View {
        if let choice {
            let prepared = pair.map { PreparedMistake.make(word, choice: choice, kind: prompt.kind, pair: $0) }
            MistakeWordGrid(target: word.text, wrong: choice.word, meaning: word.studyMeaning,
                            otherGloss: prepared?.otherGloss ?? choice.meaning ?? choice.title)
            if let pair { PronunciationContrast(pair: pair) }
            tip(prepared?.lead ?? MemoryCue.tip(for: word, against: choice.word))
            if let pair, replay { PairPlayback(pair: pair) }
        } else {
            let other = prompt.pictures?.first { String($0.id) == feedback.response }?.meaning ?? feedback.response
            if prompt.kind.selectsEnglish {
                MistakeWordGrid(target: word.text, wrong: other, meaning: word.studyMeaning, otherGloss: nil)
            } else {
                Label(word.text + " · " + word.studyMeaning, systemImage: "checkmark")
                    .foregroundStyle(palette.green)
                Label(other, systemImage: "xmark").foregroundStyle(palette.red)
            }
            tip(MemoryCue.tip(for: word))
        }
    }

    private func tip(_ line: String) -> some View {
        Text(line).font(fonts.chinese(13, .footnote.weight(.medium), relativeTo: .footnote)).lineSpacing(1.5)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("memory.tip")
    }
}
