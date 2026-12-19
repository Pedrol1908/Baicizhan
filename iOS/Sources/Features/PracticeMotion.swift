import SwiftUI

/// Keep drag samples inside this modifier. The page and the option grid
/// receive one commit at the end, independent of animation completion.
enum ReviewSwipe {
    static func offset(for motion: CGSize, reduced: Bool) -> CGFloat {
        guard !reduced, -motion.width > abs(motion.height) * 1.5 else { return 0 }
        let distance = -motion.width
        return -min(96, distance * 0.72)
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
    @GestureState(resetTransaction: Transaction(animation: .easeOut(duration: 0.12)))
    private var translation: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: nextEnabled && !reduced ? translation : 0)
            .simultaneousGesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .updating($translation) { value, offset, transaction in
                    guard nextEnabled, !reduced else { return }
                    transaction.animation = nil
                    offset = ReviewSwipe.offset(for: value.translation, reduced: reduced)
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

/// Precompute both history queries for one prompt. Cancellation and identity
/// checks prevent a late result from following a learner to another word.
struct PromptHistory: Sendable {
    let promptID: UUID?
    let lastMistake: String?
    let previouslyIndependent: Bool

    static func read(_ data: StudyInsights, word: VocabularyWord, promptID: UUID?,
                     now: Date = .now) -> Self? {
        let key = word.key
        let midnight = Calendar.current.startOfDay(for: now)
        var last: StudyMoment?
        var previous: StudyMoment?
        for rows in data.rounds.values {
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
