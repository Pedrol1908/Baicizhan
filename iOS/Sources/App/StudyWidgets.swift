import ActivityKit
import WidgetKit
import Foundation

extension StudySnapshot {
    static func make(state: StudyState, signedIn: Bool, plan: AccountPlan?, at now: Date) -> Self? {
        let fallback = daily(at: now)
        let learning, review: Int
        var expiration = fallback.expires
        let cards: [VocabularyWord]
        if signedIn {
            guard let plan, plan.isCurrent(at: now), let book = plan.book else { return nil }
            learning = book.learning.map { max(0, $0.total - $0.done) } ?? 0
            review = book.review.map { max(0, $0.total - $0.done) } ?? 0
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = plan.studyTimeZone
            if let end = calendar.dateInterval(of: .day, for: book.studyDay)?.end {
                expiration = min(expiration, plan.readAt.addingTimeInterval(end.timeIntervalSince(book.studyDay)))
            }
            let due = Set(plan.selection.due)
            let pool = state.words.filter { $0.bookID == plan.bookId }
            let selected = pool.filter { due.contains($0.topicID ?? -1) }
            cards = selected.isEmpty ? pool : selected
        } else {
            let newGroups = state.groups(.learning, on: now)
            let reviewGroups = state.groups(.review, on: now)
            learning = max(0, newGroups.total - newGroups.done)
            review = max(0, reviewGroups.total - reviewGroups.done)
            cards = state.words
        }
        let word = cards.isEmpty ? nil : cards[abs(ReadingLibrary.day(now)) % cards.count]
        return Self(word: word?.text ?? fallback.word, meaning: word?.studyMeaning ?? fallback.meaning,
                    learning: learning, review: review, expires: expiration, guest: !signedIn)
    }

    static func publish(_ data: Self?) {
        guard let file = location else { return }
        if let data {
            do {
                try JSONEncoder().encode(data).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch { try? FileManager.default.removeItem(at: file) }
        } else { try? FileManager.default.removeItem(at: file) }
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}

@MainActor
final class RoundActivity {
    static let preference = "practice.liveActivity"
    private var activity: Activity<PracticeAttributes>?
    private var scheduled: Task<Void, Never>?
    private var pending: PracticeAttributes.ContentState?

    static func endPrevious() {
        let stale = Activity<PracticeAttributes>.activities
        Task {
            for live in stale { await live.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func update(_ round: StudyRound?, progress: RoundProgress?) {
        guard let round, let progress, progress.total > 0 else {
            end()
            return
        }
        let state = PracticeAttributes.ContentState(done: progress.completed, total: progress.total)
        if let current = activity, current.attributes.roundID == round.id {
            // Coalesce fast turns. Never request authorization or schedule
            // a lock-screen refresh during the initial animation frames.
            pending = state
            scheduled?.cancel()
            scheduled = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(310)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.flush()
            }
        } else {
            end()
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            let content = ActivityContent(state: state, staleDate: Date.now.addingTimeInterval(900))
            let attributes = PracticeAttributes(roundID: round.id, title: round.mode.title)
            activity = try? Activity.request(attributes: attributes, content: content, pushType: nil)
        }
    }

    func flush() {
        scheduled?.cancel()
        scheduled = nil
        guard let current = activity, let state = pending else { return }
        pending = nil
        let content = ActivityContent(state: state, staleDate: Date.now.addingTimeInterval(900))
        Task { await current.update(content) }
    }

    func end() {
        scheduled?.cancel()
        scheduled = nil
        pending = nil
        guard let current = activity else { return }
        activity = nil
        Task { await current.end(nil, dismissalPolicy: .immediate) }
    }
}
