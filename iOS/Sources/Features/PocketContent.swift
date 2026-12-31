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
                        cue(height * 0.70, width: box.size.width)
                            .frame(height: height * 0.70)
                        let hintLine = hint == 1 ? GuidedHints.first(word, kind: prompt.kind) : GuidedHints.second(word, kind: prompt.kind)
                        fonts.mixed(hintLine, size: 13, original: .footnote.weight(.medium), relativeTo: .footnote)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("hint.level\(hint)")
                    }.frame(width: box.size.width)
                }.scrollBounceBehavior(.basedOnSize)
            } else {
                cue(height, width: box.size.width).frame(width: box.size.width, height: height)
            }
        }.padding(.vertical, 3)
    }

    @ViewBuilder private func cue(_ height: CGFloat, width: CGFloat) -> some View {
        switch prompt.kind {
        case .meaning, .wordPicture:
            HStack(spacing: 5) {
                if let url = picture, scene, prompt.pictures == nil {
                    let share: CGFloat = word.text.count > 12 ? 0.30 : 0.45
                    photo(url, primary: false).frame(width: min(width * share, height * 0.88), height: height * 0.85)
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

/// Repeated presses of the same direction must scroll independently.
struct PocketReviewMove: Equatable {
    let direction: PocketDirection
    private(set) var id = UUID()
}

private struct PocketVerdictMark: Shape {
    let correct: Bool
    func path(in rect: CGRect) -> Path {
        let pixels: [Int] = correct ?
            [0, 0x003, 0x007, 0x00e, 0x11c, 0x1b8, 0x0f0, 0x060, 0] :
            [0, 0x0c6, 0x06c, 0x038, 0x010, 0x038, 0x06c, 0x0c6, 0]
        let unit = min(rect.width, rect.height) / 9
        var path = Path()
        for (y, line) in pixels.enumerated() {
            for x in 0..<9 where line & (1 << (8 - x)) != 0 {
                path.addRect(CGRect(x: rect.minX + CGFloat(x) * unit, y: rect.minY + CGFloat(y) * unit,
                                    width: unit, height: unit))
            }
        }
        return path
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
    let move: PocketReviewMove?
    let animate: Bool
    @State private var presented = false
    @State private var examplePage = false
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var offset: CGFloat = 0

    private var correct: Bool { feedback.correct }
    private var tint: Color { correct ? palette.green : palette.red }
    private var headline: String {
        if !correct { return examplePage ? "错词回顾" : "错词对比" }
        if correction { return "已订正 · 独立答对后计入进度" }
        if feedback.usedHint == true { return "提示后答对 · 稍后回练" }
        return title
    }

    var body: some View {
        VStack(spacing: 0) {
            Label {
                Text(headline)
            } icon: {
                PocketVerdictMark(correct: correct).fill(tint).frame(width: 18, height: 18)
                    .modifier(ShakeTile(amount: !correct && animate && presented ? 1 : 0))
                    .accessibilityHidden(true)
            }
                .font(fonts.chinese(15, .system(size: 15, weight: .bold))).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.78)
                .frame(maxWidth: .infinity).padding(.vertical, 6)
                .accessibilityIdentifier(correct ? "pocket.correct" : "pocket.miss")
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if correct || examplePage {
                        success
                        if let sentence = word.example, !sentence.isEmpty {
                            ExampleText(sentence: sentence, word: word, revealed: true)
                        }
                        tip(MemoryCue.tip(for: word))
                    } else {
                        mistake
                    }
                    if !correct {
                        Button {
                            switchPage(!examplePage)
                        } label: {
                            Text(examplePage ? "← 错词对比" : "单词与助记 →")
                                .font(fonts.chinese(14, .footnote.weight(.semibold), relativeTo: .footnote))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("pocket.contrast.page")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 7)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollPosition($scroll)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, value in
                offset = value
            }
            .onChange(of: move) { _, action in
                guard let action else { return }
                switch action.direction {
                case .up, .down:
                    let next = max(0, offset + (action.direction == .up ? -90 : 90))
                    withAnimation(animate ? .easeOut(duration: 0.12) : nil) { scroll.scrollTo(y: next) }
                case .left, .right:
                    if !correct { switchPage(action.direction == .right) }
                }
            }
        }
        .padding(.vertical, 5)
        .opacity(animate && !presented ? 0.72 : 1)
        .offset(y: animate && !presented ? 5 : 0)
        .onAppear {
            guard animate else { return }
            withAnimation(.easeOut(duration: correct ? 0.12 : 0.18)) { presented = true }
        }
    }

    private func switchPage(_ showExample: Bool) {
        examplePage = showExample
        scroll.scrollTo(edge: .top)
    }

    private var success: some View {
        VStack(spacing: 4) {
            PocketHeadword(text: word.text, size: 29)
            if let ipa = accent.phonetic(word) {
                StressMark(text: ipa).font(fonts.phonetic(16, .subheadline, relativeTo: .subheadline, text: ipa))
            }
            fonts.mixed(word.studyMeaning, size: 17, original: .body.weight(.semibold), relativeTo: .body)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    @ViewBuilder private var mistake: some View {
        if prompt.kind == .spelling {
            // Bound per-letter styling on pasted input. Grading still sees the entire response.
            let response = feedback.response.prefix(96)
            let shown = response.endIndex == feedback.response.endIndex ? String(response) : String(response) + "…"
            MistakeWordGrid(target: word.text, wrong: shown, meaning: word.studyMeaning, otherGloss: nil)
            if let line = word.spellingCorrection(feedback.response) {
                fonts.mixed(line, size: 15, original: .subheadline.weight(.medium), relativeTo: .subheadline)
                    .foregroundStyle(palette.red).accessibilityIdentifier("practice.correction")
            }
            tip(MemoryCue.tip(for: word))
        } else if let choice {
            let prepared = pair.map { PreparedMistake.make(word, choice: choice, kind: prompt.kind, pair: $0) }
            MistakeWordGrid(target: word.text, wrong: choice.word, meaning: word.studyMeaning,
                            otherGloss: prepared?.otherGloss ?? choice.meaning ?? choice.title)
            if let pair { PronunciationContrast(pair: pair) }
            // A generated definition pair just repeats the two columns.
            // Prefer its precomputed spelling cue, preserving curated contrasts.
            if let prepared, prepared.lead.hasPrefix("本题 "), !prepared.extra.isEmpty {
                tip(prepared.extra)
            } else {
                tip(prepared?.lead ?? MemoryCue.tip(for: word, against: choice.word))
            }
            if let pair, replay { PairPlayback(pair: pair) }
        } else {
            let other = prompt.pictures?.first { String($0.id) == feedback.response }?.meaning ?? feedback.response
            if prompt.kind.selectsEnglish {
                MistakeWordGrid(target: word.text, wrong: other, meaning: word.studyMeaning, otherGloss: nil)
            } else {
                Label(word.text + " · " + word.studyMeaning, systemImage: "checkmark")
                    .font(fonts.chinese(17, .body, relativeTo: .body))
                    .foregroundStyle(palette.green)
                Label(other, systemImage: "xmark").font(fonts.choice(other, size: 17)).foregroundStyle(palette.red)
            }
            tip(MemoryCue.tip(for: word))
        }
    }

    private func tip(_ line: String) -> some View {
        fonts.mixed(line, size: 13, original: .footnote.weight(.medium), relativeTo: .footnote).lineSpacing(1.5)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("memory.tip")
    }
}
