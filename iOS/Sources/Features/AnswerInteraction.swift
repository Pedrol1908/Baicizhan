import SwiftUI
import AudioToolbox

/// Old buttons may finish their gestures after settings, a correction or an
/// automatic advance. A correction reuses the question id but not the attempt.
struct PracticeInput: Equatable {
    let roundID: UUID
    let promptID: UUID
    let attempts: Int
    let presentation: UUID

    init?(_ round: StudyRound?, presentation: UUID) {
        guard let round, round.feedback == nil, let prompt = round.current else { return nil }
        roundID = round.id
        promptID = prompt.id
        attempts = round.attempts
        self.presentation = presentation
    }

    func valid(in round: StudyRound?, presentation: UUID) -> Bool {
        self == PracticeInput(round, presentation: presentation)
    }
}

/// Only this invisible marker changes identity on a turn. The scroll view,
/// layout, glass surfaces and gesture hosts stay mounted and can accept input
/// without waiting for an animation or an asynchronous preparation task.
struct QuestionArrival: ViewModifier {
    let prompt: UUID
    let turn: QuestionTurn?
    let started: TimeInterval?
    @State private var arrived: UUID?

    func body(content: Content) -> some View {
        let entering = turn?.destination == prompt && arrived != prompt
        content
            .opacity(entering && turn?.reduceMotion == true ? 0.76 : 1)
            .offset(x: entering && turn?.reduceMotion == false ? 14 : 0)
            .background {
                if let started {
                    Color.clear.frame(width: 1, height: 1)
                        .allowsHitTesting(false).accessibilityHidden(true)
                        .onAppear {
                            guard arrived != prompt else { return }
                            StudyTrace.event("Question visible")
                            PracticeMetrics.shared.finish(since: started)
                            if let turn { withAnimation(turn.animation) { arrived = prompt } }
                        }
                        .id(prompt)
                }
            }
    }
}

/// Keep scrolling local to this view. Reuse the normal top position and only
/// reset it when the learner has moved down into a long explanation.
struct PracticeScroll: ViewModifier {
    let prompt: UUID
    @State private var position = ScrollPosition(edge: .top)

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onChange(of: prompt) { _, _ in
                if position.isPositionedByUser || position.edge != .top {
                    position.scrollTo(edge: .top)
                }
            }
    }
}

/// Speech starts and stops several times per prompt. Only this observer and
/// the waveform need to redraw for those events.
struct PracticeReactionObserver: View {
    let eligible: Bool
    let update: (Bool) -> Void
    var body: some View {
        Color.clear.frame(width: 1, height: 1)
            .allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: eligible && !WordSpeech.shared.activity.busy, initial: true) { _, active in
                update(active)
            }
    }
}

/// Keep the accessibility button and keyboard activation. A completed hold consumes
/// the touch that started it, even if its presentation is dismissed immediately.
struct HoldAction: ViewModifier {
    let title: String
    let active: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if active {
            content
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.48, maximumDistance: 12)
                    .onEnded { _ in action() })
                .accessibilityAction(named: Text(title), action)
        } else { content }
    }
}

struct StudyHeadword: View {
    let word: VocabularyWord
    let enabled: Bool
    @AppStorage(PracticeAccent.preference) private var accent = PracticeAccent.us
    @AppStorage("study.speed") private var speed = 1.0
    var body: some View {
        // Keep a real, selectable accessibility label for the headword. The clear
        // touch target must not coerce the text into an unnamed action element.
        Text(word.text)
            .overlay {
                if enabled {
                    Color.clear.contentShape(.rect)
                        .gesture(LongPressGesture(minimumDuration: 0.45).exclusively(before: TapGesture())
                            .onEnded { event in
                                switch event {
                                case .first: speak(0.70)
                                case .second: speak(Float(speed))
                                }
                            })
                        .accessibilityHidden(true)
                }
            }
    }

    private func speak(_ rate: Float) {
        WordSpeech.shared.say(word.text, audioURL: accent.recording(word), language: accent.language, speed: rate)
    }
}

struct StressMark: View {
    let text: String
    @Environment(\.studyAppearance) private var theme
    private final class Entry {
        let value: Text
        init(_ value: Text) { self.value = value }
    }
    private static let formats: NSCache<NSString, Entry> = {
        let storage = NSCache<NSString, Entry>()
        storage.countLimit = 64
        return storage
    }()

    static func clear() { formats.removeAllObjects() }

    var body: some View { formatted() }

    private func formatted() -> Text {
        let key = (theme.rawValue + "|" + text) as NSString
        if let hit = Self.formats.object(forKey: key) { return hit.value }
        var value = AttributedString()
        let levels = IPAStress.levels(text)
        for (index, symbol) in text.enumerated() {
            var part = AttributedString(String(symbol))
            if levels[index] != 0 {
                part.foregroundColor = theme.accent.opacity(levels[index] == 2 ? 1 : 0.74)
                if levels[index] == 2 { part.inlinePresentationIntent = .stronglyEmphasized }
            }
            value.append(part)
        }
        let label = Text(value)
        Self.formats.setObject(Entry(label), forKey: key)
        return label
    }
}

struct AccentLine: View {
    let word: VocabularyWord
    let playable: Bool
    @AppStorage(PracticeAccent.preference) private var accent = PracticeAccent.us

    var body: some View {
        let us = PracticeAccent.us.phonetic(word)
        let uk = PracticeAccent.uk.phonetic(word)
        if us != nil || uk != nil {
            Button {
                accent = accent == .us ? .uk : .us
                if playable { WordSpeech.shared.sayWord(word, accent: accent) }
            } label: {
                HStack(spacing: 8) {
                    Text(accent == .us ? "美" : "英").font(.caption.bold()).foregroundStyle(.secondary)
                    StressMark(text: (accent == .us ? us : uk) ?? "暂无音标")
                        .font(.title2).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityIdentifier("practice.phonetic")
             .accessibilityHint("切换英美口音")
             .accessibilityAction(named: "慢速发音") {
                 if playable { WordSpeech.shared.say(word.text, audioURL: accent.recording(word), language: accent.language, speed: 0.70) }
             }
        }
    }
}

struct GlossPreview: Identifiable {
    let id = UUID()
    let text: String

    static func safe(_ raw: String) -> String? {
        // Whitelist Chinese, typography, numbers and known POS. No English
        // examples, bracketed spelling, links or the identity of the option.
        let cleaned = raw.replacingOccurrences(of: #"(?i)\b(adj|adv|vt|vi|prep|conj|pron|n|v|a|r)\."#,
                                               with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[^\p{Han}，；、。（）【】！？…\s0-9;,.]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"（\s*）|【\s*】"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.range(of: #"\p{Han}"#, options: .regularExpression) == nil ? nil : cleaned
    }
}

struct MeaningLabel: View, Equatable {
    let text: String
    let fontSize: CGFloat
    var fonts = StudyFonts()
    /// Most choices have one sense and no part-of-speech prefix. Keep the
    /// same line break protection without constructing an attributed string.
    nonisolated static func plainLabel(_ text: String) -> String? {
        guard !text.contains("；"), !text.contains("、"), !text.contains(".") else { return nil }
        var term = text.trimmingCharacters(in: .whitespaces)
        if term.count >= 2, term.last?.isASCII == false {
            term.insert("\u{2060}", at: term.index(before: term.endIndex))
        }
        return term
    }

    private final class Entry {
        let value: Text
        init(_ value: Text) { self.value = value }
    }

    private static let formats: NSCache<NSString, Entry> = {
        let storage = NSCache<NSString, Entry>()
        storage.countLimit = 120
        return storage
    }()

    static func clear() { formats.removeAllObjects() }

    var body: some View { formatted() }

    func formatted() -> Text {
        let key = "\(fonts.cacheKey)|\(Double(fontSize).bitPattern)|\(text)" as NSString
        if let cached = Self.formats.object(forKey: key) { return cached.value }
        let label = makeText().font(fonts.choice(text, size: fontSize))
        Self.formats.setObject(Entry(label), forKey: key)
        return label
    }

    private func makeText() -> Text {
        if let plain = Self.plainLabel(text) { return Text(verbatim: plain) }
        var rich = AttributedString()
        let parts = text.components(separatedBy: "；")
        for (index, value) in parts.enumerated() {
            if index > 0 { rich.append(AttributedString(text.count > 11 ? "\n" : "；")) }
            var part = value.trimmingCharacters(in: .whitespaces)
            if let span = part.range(of: #"^(adj|adv|vt|vi|prep|conj|pron|num|aux|int|det|art|[nvar])\.\s*"#,
                                     options: [.regularExpression,.caseInsensitive]) {
                var tag = AttributedString(part[span].trimmingCharacters(in: .whitespaces) + "\u{00A0}")
                tag.font = fonts.english(fontSize * 0.73, .system(size: fontSize * 0.73, weight: .medium), weight: .medium)
                tag.foregroundColor = .secondary
                rich.append(tag)
                part.removeSubrange(span)
            }
            let groups = part.components(separatedBy: "、")
            for (i, group) in groups.enumerated() {
                if i > 0 { rich.append(AttributedString(part.count > 7 && groups.count == 2 ? "\n" : "、")) }
                var term = group
                if term.count >= 2, term.last?.isASCII == false {
                    term.insert("\u{2060}", at: term.index(before: term.endIndex))
                }
                rich.append(AttributedString(term))
            }
        }
        return Text(rich)
    }
}

struct ShakeTile: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 4 * sin(amount * .pi * 4), y: 0))
    }
}

struct ReadAlong: View {
    @Environment(\.studyFonts) private var fonts
    let sentence: String
    let playable: Bool
    var focus: String? = nil
    @Environment(\.studyAppearance) private var theme
    @State private var term: String?
    @State private var system = false
    var body: some View {
        Text(WordSpeech.shared.cursor.mark(
            ExampleText.style(Self.links(sentence), text: sentence, focus: focus, tint: theme.emphasis),
            text: sentence, color: theme.accent))
            .font(fonts.english(17, .body, relativeTo: .body))
            .tint(.primary)
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "studyword" else { return .discarded }
                term = url.lastPathComponent
                return .handled
            })
            .sheet(isPresented: Binding(get: { term != nil }, set: { if !$0 { term = nil } })) {
                if let term {
                    let key = VocabularyWord.normalized(term)
                    let entry = WordInsight.lookup(key)
                    let exact = WordSource.lookup(key)
                    let lemma = entry.f?["0"]
                    let gloss = exact?.zh ?? lemma.flatMap { WordSource.lookup($0)?.zh }
                    NavigationStack {
                        List {
                            if let ipa = PaperIndex.pronunciation(key, accent: .current) {
                                StressMark(text: ipa).font(fonts.phonetic(17, .body, relativeTo: .body, text: ipa))
                            }
                            if let lemma { fonts.mixed("原形  \(lemma)", size: 17, original: .body, relativeTo: .body) }
                            if let gloss {
                                fonts.mixed(gloss, size: 17, original: .body, relativeTo: .body)
                                Text("ECDICT" + (exact?.zh == nil ? " · 原形释义" : "")).font(fonts.chinese(12, .caption, relativeTo: .caption)).foregroundStyle(.secondary)
                            } else { Text("内置词典暂未收录") }
                            if playable {
                                Button("发音", systemImage: "speaker.wave.2") { WordSpeech.shared.say(term) }
                            }
                            Button("系统词典") { system = true }
                        }
                        .font(fonts.chinese(17, .body, relativeTo: .body))
                        .navigationTitle(term)
                        .toolbar { Button("完成") { self.term = nil } }
                        .sheet(isPresented: $system) { DictionaryPage(term: term) }
                    }.presentationDetents([.medium, .large])
                     .onDisappear { WordSpeech.shared.stop() }
                }
            }
    }

    static func links(_ sentence: String) -> AttributedString {
        var value = AttributedString(sentence)
        for token in sentence.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }) {
            if let span = Range(token.startIndex..<token.endIndex, in: value) {
                value[span].link = URL(string: "studyword://lookup/" + String(token))
            }
        }
        return value
    }
}

struct AutoTurnKey: Equatable {
    let id: UUID
    let delay: Double
    static func make(_ round: StudyRound?, accepted: UUID?, enabled: Bool, paused: Bool, delay: Double) -> Self? {
        guard enabled, !paused, let round, let id = round.current?.id, accepted == id,
              round.feedback?.correct == true, round.position + 1 < round.prompts.count else { return nil }
        return Self(id: id, delay: min(5, max(0, delay)))
    }
}

struct FinishMotion: ViewModifier {
    let reduced: Bool
    @State private var visible = false
    func body(content: Content) -> some View {
        content.scaleEffect(visible || reduced ? 1 : 0.92, anchor: .leading)
            .opacity(visible || reduced ? 1 : 0.35)
            .onAppear { withAnimation(.spring(duration: 0.45)) { visible = true } }
    }
}
