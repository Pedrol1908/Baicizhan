import SwiftUI

/// One replacement after an accepted turn, including a correction which
/// has the same prompt ID. Interrupted sessions alone restore saved drafts.
struct PracticePresentation {
    var displayedPromptID: UUID?
    var accepted: UUID?
    var countdown: TurnCountdown?
    var spelling = ""
    var hintLevel = 0
    var useTextChoices = false
    var drawerExpanded = false
    var revealedID: UUID?
    var mistakeEntranceID: UUID?
    var arrival: QuestionTurn?
    var turnStarted: TimeInterval?

    init(restoring round: StudyRound? = nil) {
        guard let round, let prompt = round.current else { return }
        displayedPromptID = prompt.id
        let draft = round.pausedDraft.flatMap { $0.promptID == prompt.id ? $0 : nil }
        spelling = prompt.kind == .spelling ? (round.feedback?.response ?? draft?.spelling ?? "") : ""
        hintLevel = round.pausedHint == true ? 1 : 0
        useTextChoices = draft?.useTextChoices == true
    }

    init(from before: StudyRound, to after: StudyRound?, reduced: Bool, started: TimeInterval) {
        displayedPromptID = after?.current?.id
        arrival = QuestionTurn(from: before, to: after, reduceMotion: reduced)
        turnStarted = arrival == nil ? nil : started
    }
}

/// Keep the actual queue authoritative. Preparation never chooses an answer,
/// creates a retry, changes a position, or takes an audio session.
struct PracticeLookahead: Equatable {
    let next: UUID
    let following: UUID?
    let choices: [String]
    let pictures: Bool
    let voice: Bool
    let replay: Bool
    let accent: PracticeAccent

    init?(_ round: StudyRound?, state: StudyState, accent: PracticeAccent) {
        guard let round, round.prompts.indices.contains(round.position + 1) else { return nil }
        let prompt = round.prompts[round.position + 1]
        next = prompt.id
        following = round.prompts.indices.contains(round.position + 2) ? round.prompts[round.position + 2].id : nil
        choices = prompt.choices
        pictures = state.showLearningPictures
        voice = state.hasPracticeVoice
        replay = state.allowsReplay
        self.accent = accent
    }
}

/// Text sizes depend on presentation and environment, never feedback color.
/// Picture downloads and fallbacks have volatile heights and bypass this cache.
struct ChoiceTypography: Equatable {
    let size: CGFloat
    let dense: Bool
    let tight: Bool
    let type: DynamicTypeSize
    let bold: Bool
    let locale: String
    let rtl: Bool
    let scale: CGFloat

    var minimum: CGFloat { tight ? 70 : (dense ? 80 : 92) }

    func fontSize(density: Double) -> CGFloat {
        size * (type.isAccessibilitySize ? 1 : (density > 20 ? 0.86 : density > 12 ? 0.93 : 1))
    }

    func signature(_ labels: [String]) -> String {
        let prefix = "\(Double(size).bitPattern)|\(dense)|\(tight)|\(type)|\(bold)|\(locale)|\(rtl)|\(scale)|"
        // All columns have equal width. Reordering the same labels is safe.
        return prefix + labels.sorted().map { "\($0.utf8.count):\($0)" }.joined()
    }
}

enum ChoiceHeights {
    private static let values: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 48
        return cache
    }()
    static func clear() { values.removeAllObjects() }

    static func height(signature: String?, width: CGFloat, measure: () -> CGFloat) -> CGFloat {
        guard let signature, width.isFinite, width > 12 else { return measure() }
        let key = "\(Double(width).bitPattern)|\(signature)" as NSString
        if let cached = values.object(forKey: key) { return CGFloat(cached.doubleValue) }
        let actual = measure()
        if actual > 0 && actual.isFinite { values.setObject(NSNumber(value: Double(actual)), forKey: key) }
        return actual
    }
}

struct ChoiceSurface<Content: View>: View {
    let style: ChoiceTypography
    let size: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            content()
                .font(.system(size: size, weight: .semibold, design: .default))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 12)
        .padding(.top, style.dense || style.tight ? 16 : 20)
        .padding(.bottom, style.dense || style.tight ? 10 : 14)
        .frame(maxWidth: .infinity, minHeight: style.minimum, maxHeight: .infinity)
    }
}

/// The glass material has a stable identity. Border, checkmark and mistake tint
/// are foreground content and never enter a shared blur or rasterized group.
struct AnswerGlass: View, Equatable {
    let theme: StudyAppearance
    let lightweight: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        Group {
            if lightweight {
                let tint = theme == .standard ? Color(.secondarySystemGroupedBackground) : theme.tile
                shape.fill(tint.opacity(theme == .standard ? 0.96 : 0.31))
                    .overlay { shape.strokeBorder(theme.ink.opacity(0.09), lineWidth: 0.75) }
            } else {
                Color.clear.studyTile(theme, corner: 24, fallback: Color(.secondarySystemGroupedBackground))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension PreparedChoices {
    var visibleLabels: [String] { choices.map { labels[$0] ?? $0 } }
}

/// Prepare one passive text surface after the incoming animation. No actions,
/// voice, answers, gesture recognizers or accessibility elements in this tree.
struct NextChoiceLayout: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.prompt.id == rhs.prompt.id && lhs.prompt.choices == rhs.prompt.choices &&
        lhs.prompt.labels == rhs.prompt.labels && lhs.prompt.kind == rhs.prompt.kind &&
        lhs.word.text == rhs.word.text && lhs.word.meaning == rhs.word.meaning &&
        lhs.word.exampleTranslation == rhs.word.exampleTranslation &&
        lhs.style == rhs.style && lhs.headline == rhs.headline && lhs.theme == rhs.theme
    }

    let prompt: StudyPrompt
    let word: VocabularyWord
    let style: ChoiceTypography
    let headline: CGFloat
    let theme: StudyAppearance
    @State private var prepared: PreparedChoices?
    @State private var readyID: UUID?

    var body: some View {
        VStack(spacing: 12) {
            if readyID == prompt.id, let prepared {
                if prompt.kind == .meaning || prompt.kind == .wordPicture {
                    let fit = min(1, max(0.62, 9.5 / CGFloat(max(1, word.text.count))))
                    Text(verbatim: word.text)
                        .font(.system(size: headline * (style.type.isAccessibilitySize ? 1 : fit),
                                      weight: .bold, design: theme == .ivory ? .serif : .default))
                        .tracking(-1.2).minimumScaleFactor(0.53).lineLimit(2)
                        .multilineTextAlignment(.center).padding(.horizontal, 7)
                }
                ChoiceGridLayout(signature: style.signature(prepared.visibleLabels)) {
                    ForEach(prepared.choices.indices, id: \.self) { index in
                        let choice = prepared.choices[index]
                        let size = style.fontSize(density: prepared.densities[choice] ?? 0)
                        ChoiceSurface(style: style, size: size) {
                            MeaningLabel(text: prepared.labels[choice] ?? choice, fontSize: size).equatable()
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .hidden().accessibilityElement(children: .ignore).accessibilityHidden(true).allowsHitTesting(false)
        .transaction { $0.animation = nil }
        .task(id: prompt.id) {
            // Do not mount a second grid while the visible one is arriving.
            do { try await Task.sleep(for: .milliseconds(285)) } catch { return }
            let values = await Task.detached(priority: .utility) { [prompt, word] in
                PreparedChoices.make(prompt, word: word)
            }.value
            guard !Task.isCancelled else { return }
            prepared = values
            readyID = prompt.id
        }
    }
}

/// Only the visible controls contribute height. Both slots remain mounted.
struct PracticeDock: Layout {
    let feedback: Bool
    private var selected: Int { feedback ? 1 : 0 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.indices.contains(selected) else { return .zero }
        return subviews[selected].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, child) in subviews.enumerated() {
            child.place(at: CGPoint(x: bounds.midX, y: bounds.maxY), anchor: .bottom,
                        proposal: ProposedViewSize(width: bounds.width, height: index == selected ? bounds.height : nil))
        }
    }
}

extension View {
    func dockSlot(active: Bool) -> some View {
        // The inactive slot contains no buttons. Do not disable the parent
        // gesture host and then try to re-enable it as a new button mounts.
        self.opacity(active ? 1 : 0)
            .accessibilityHidden(!active)
    }
}

/// Content only. Include the exact previous error, sense and sentence so
/// two versions of the same headword cannot share the wrong tip.
final class PreparedTip: Sendable {
    let primary: String
    let extras: [String]

    private static let cache: NSCache<NSString, PreparedTip> = {
        let result = NSCache<NSString, PreparedTip>()
        result.countLimit = 24
        return result
    }()
    static func clear() { cache.removeAllObjects() }

    static func make(_ word: VocabularyWord, pastError: String?) -> PreparedTip {
        let fields = [word.text, word.meaning, word.example, word.exampleTranslation, pastError]
        let key = fields.map { field in field.map { "\($0.utf8.count)|\($0)" } ?? "-" }.joined() as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let result = PreparedTip(word, pastError: pastError)
        cache.setObject(result, forKey: key)
        return result
    }

    private init(_ word: VocabularyWord, pastError: String?) {
        let tip = MemoryCue.tip(for: word)
        primary = tip
        extras = MemoryCue.more(for: word, primary: tip, pastError: pastError)
    }
}

/// Cache display material only. Never cache a mistake count, today's history
/// or a live record. Existing saved pairs may use a different definition.
final class PreparedMistake: Sendable {
    let lead: String
    let extra: String
    let otherGloss: String?
    let ordinary: String
    let returning: String
    let leftPhrase: String?
    let rightPhrase: String?

    private static let cache: NSCache<NSString, PreparedMistake> = {
        let entries = NSCache<NSString, PreparedMistake>()
        entries.countLimit = 32
        return entries
    }()
    static func clear() { cache.removeAllObjects() }

    static func warm(_ prompt: StudyPrompt, word: VocabularyWord) {
        for choice in prompt.distractors {
            if Task.isCancelled { return }
            let meaning = prompt.kind.selectsEnglish ? choice.meaning : choice.title
            let pair = Confusion(id: Confusion.key(word, choice), target: word.text, meaning: word.studyMeaning,
                                 wrong: choice.word, wrongMeaning: meaning)
            _ = make(word, choice: choice, kind: prompt.kind, pair: pair)
        }
    }

    static func make(_ word: VocabularyWord, choice: StudyChoice, kind: QuestionKind, pair: Confusion) -> PreparedMistake {
        let fields = [kind.rawValue, word.text, word.meaning, word.example ?? "", pair.target,
                      pair.meaning, pair.wrong, pair.wrongMeaning ?? "", choice.word]
        let key = fields.map { "\($0.utf8.count)|\($0)" }.joined() as NSString
        if let value = cache.object(forKey: key) { return value }
        let value = PreparedMistake(word, choice, kind, pair)
        cache.setObject(value, forKey: key)
        return value
    }

    private init(_ word: VocabularyWord, _ choice: StudyChoice, _ kind: QuestionKind, _ pair: Confusion) {
        otherGloss = pair.otherGloss
        lead = pair.distinction
        extra = pair.extraTip(MemoryCue.tip(for: word, against: choice.word))
        ordinary = MissReason.explanation(word, choice: choice, kind: kind, previouslyIndependent: false)
        returning = MissReason.explanation(word, choice: choice, kind: kind, previouslyIndependent: true)
        leftPhrase = WordInsight.lookup(word.text).p?.first
        rightPhrase = WordInsight.lookup(pair.wrong).p?.first
        _ = StudyMeaning.tile(StudyMeaning.contrast(word.studyMeaning, against: otherGloss))
        if let otherGloss { _ = StudyMeaning.tile(StudyMeaning.contrast(otherGloss, against: word.studyMeaning)) }
    }
}
