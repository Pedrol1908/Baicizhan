import ActivityKit
import Foundation

struct PracticeAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let done: Int
        let total: Int
        var fraction: Double { min(1, max(0, Double(done) / Double(max(total, 1)))) }
    }
    let roundID: UUID
    let title: String
}

struct StudySnapshot: Codable, Equatable {
    static let kind = "DailyVocabulary"
    let word: String
    let meaning: String
    let learning: Int?
    let review: Int?
    let expires: Date
    let guest: Bool

    static var location: URL? {
        guard let name = Bundle.main.object(forInfoDictionaryKey: "VocabularyGroup") as? String,
              name.hasPrefix("group.") else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: name)?
            .appending(path: "DailyVocabulary.json")
    }
    static func load(at date: Date) -> StudySnapshot {
        guard let file = location, let data = try? Data(contentsOf: file),
              let snapshot = try? JSONDecoder().decode(Self.self, from: data),
              snapshot.expires > date else { return daily(at: date) }
        return snapshot
    }
    static func daily(at date: Date) -> Self {
        let words = [("reflect","反思"), ("steady","稳定的"), ("adapt","适应"), ("expand","扩大"), ("approach","方法"),
                     ("reliable","可靠的"), ("clarify","澄清"), ("recall","回忆"), ("evidence","证据"), ("efficient","高效的"),
                     ("observe","观察"), ("preserve","保护"), ("contribute","贡献"), ("gradual","逐渐的"), ("insight","洞察力"),
                     ("perspective","视角"), ("accurate","准确的"), ("achieve","实现"), ("pursue","追求"), ("brief","简短的")]
        let index = Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 1
        let entry = words[index % words.count]
        return Self(word: entry.0, meaning: entry.1, learning: nil, review: nil,
                    expires: Calendar.current.dateInterval(of: .day, for: date)?.end ?? date.addingTimeInterval(3600),
                    guest: false)
    }
}
