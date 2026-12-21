import SwiftUI

/// Keep drag samples inside this modifier. The page and the option grid
/// receive one commit at the end, independent of animation completion.
enum ReviewSwipe {
    static func offset(for motion: CGSize, reduced: Bool) -> CGFloat {
        guard !reduced, -motion.width > abs(motion.height) * 1.5 else { return 0 }
        let distance = -motion.width
        // Progressively resist long drags. A hard stop made the page freeze
        // under the finger well before the gesture ended.
        return -160 * (distance / (200 + distance))
    }

    static func accepts(_ motion: CGSize) -> Bool {
        motion.width < -70 && -motion.width > abs(motion.height) * 1.5
    }
}

struct PracticeDrag: ViewModifier {
    let nextEnabled: Bool
    let expandEnabled: Bool
    let reduced: Bool
    let commit: () -> Void
    let expand: () -> Void
    // Only rejected drags return to the original position. Reusing that
    // animation for a committed drag pulls the next word in from the left.
    @GestureState(reset: { motion, transaction in
        transaction.animation = ReviewSwipe.accepts(motion) ? nil : .easeOut(duration: 0.12)
    })
    private var motion = CGSize.zero

    func body(content: Content) -> some View {
        content
            .offset(x: nextEnabled ? ReviewSwipe.offset(for: motion, reduced: reduced) : 0)
            .animation(nil, value: nextEnabled)
            .simultaneousGesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .updating($motion) { value, sample, transaction in
                    guard nextEnabled, !reduced else { return }
                    transaction.animation = nil
                    sample = value.translation
                }
                .onEnded { value in
                    let drag = value.translation
                    if nextEnabled && ReviewSwipe.accepts(drag) {
                        commit()
                    } else if expandEnabled && drag.height < -42 && -drag.height > abs(drag.width) * 1.6 {
                        expand()
                    }
                }, including: nextEnabled || expandEnabled ? .all : .subviews)
    }
}

/// The first 16 points belong exclusively to the grip. While collapsed the
/// page gesture handles expansion, so a tap always reaches the disclosure row.
/// Only this modifier tracks drag samples. The grid never resizes mid-drag.
struct DrawerHandle: ViewModifier {
    let enabled: Bool
    let expanded: Bool
    let reduced: Bool
    let collapse: () -> Void
    @GestureState(resetTransaction: Transaction(animation: .easeOut(duration: 0.13)))
    private var drag: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if enabled {
                    Capsule().fill(.secondary.opacity(0.38))
                        .frame(width: 36, height: 4)
                        .frame(width: 110, height: 16)
                        .contentShape(.rect)
                        .accessibilityHidden(true)
                        .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                            .updating($drag) { value, offset, transaction in
                                guard expanded, !reduced else { return }
                                transaction.animation = nil
                                offset = min(56, max(0, value.translation.height * 0.65))
                            }
                            .onEnded { value in
                                guard expanded, value.translation.height > 42,
                                      value.translation.height > abs(value.translation.width) else { return }
                                collapse()
                            })
                        .allowsHitTesting(expanded)
                }
            }
            .offset(y: expanded && !reduced ? drag : 0)
    }
}

/// Precompute both history queries for one prompt. Cancellation and identity
/// checks prevent a late result from following a learner to another word.
struct PromptHistory: Sendable {
    let promptID: UUID?
    let lastMistake: String?
    let previouslyIndependent: Bool

    static func read(_ data: StudyInsights, word: VocabularyWord, promptID: UUID?,
                     now: Date = .now) -> Self? {
        read(data.rounds.values, word: word, promptID: promptID, now: now)
    }

    static func read<Groups: Sequence>(_ groups: Groups, word: VocabularyWord, promptID: UUID?,
                                       now: Date) -> Self? where Groups.Element == [StudyMoment] {
        let key = word.key
        let midnight = Calendar.current.startOfDay(for: now)
        var last: StudyMoment?
        var previous: StudyMoment?
        for rows in groups {
            if Task.isCancelled { return nil }
            for row in rows.reversed() where row.wordKey == key && row.promptID != promptID {
                if row.mistaken != nil && row.when > (last?.when ?? .distantPast) { last = row }
                if row.wordID == word.id && row.first && row.when < midnight &&
                    row.when > (previous?.when ?? .distantPast) {
                    previous = row
                }
            }
        }
        return Self(promptID: promptID, lastMistake: last?.mistaken,
                    previouslyIndependent: previous?.independent == true)
    }
}

/// Closed groups cannot change during one practice session. Keep only their
/// relevant rows and always read this group's live attempts from the new snapshot.
actor RoundHistoryLookup {
    private var indexedRound: UUID?
    private var archived = [String: [StudyMoment]]()

    func history(_ data: StudyInsights, state: StudyState, word: VocabularyWord, promptID: UUID,
                 now: Date = .now) -> PromptHistory? {
        guard let current = state.round, !Task.isCancelled else { return nil }
        _ = word.studyMeaning
        if indexedRound != current.id {
            let keys = Set(current.wordIDs.compactMap { state.word(withID: $0, in: current.id)?.key })
            var index = [String: [StudyMoment]]()
            for (group, rows) in data.rounds where group != current.id {
                if Task.isCancelled { return nil }
                for row in rows where keys.contains(row.wordKey) && (row.first || row.mistaken != nil) {
                    index[row.wordKey, default: []].append(row)
                }
            }
            archived = index
            indexedRound = current.id
        }
        let rows = [data.rounds[current.id] ?? [], archived[word.key] ?? []]
        return PromptHistory.read(rows, word: word, promptID: promptID, now: now)
    }
}

/// The tab layer reads the full word book only while visible or when a
/// completed group needs to be published. Suspending never clears a widget.
enum PracticeWidgetUpdate: Equatable {
    case suspended
    case publish(StudySnapshot?)

    static func select(inPractice: Bool, roundActive: Bool, foreground: Bool,
                       compute: () -> StudySnapshot?) -> Self {
        if inPractice && roundActive && foreground { return .suspended }
        return .publish(compute())
    }
}

/// An immediate retry uses the same prompt ID. Check the attempt as well so
/// a late button or drag cannot open the next attempt's explanation.
struct DrawerRequest {
    let expanded: Bool
    private let round: UUID
    private let prompt: UUID
    private let attempt: Int

    init?(_ expanded: Bool, from source: StudyRound) {
        guard let id = source.current?.id, source.feedback?.correct == false,
              source.showsAnalysisDrawer else { return nil }
        self.expanded = expanded
        round = source.id
        prompt = id
        attempt = source.attempts
    }

    func applies(to current: StudyRound?, expanded now: Bool, interrupted: Bool) -> Bool {
        guard !interrupted, now != expanded, let current else { return false }
        return current.id == round && current.current?.id == prompt && current.attempts == attempt &&
            current.feedback?.correct == false && current.showsAnalysisDrawer
    }
}
