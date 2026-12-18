import SwiftUI

struct ContextPairDrill {
    struct Example: Decodable {
        let en, zh: String
        static let all: [String: Self] = {
            guard let url = Bundle.main.url(forResource: "ContextPairs", withExtension: "json"),
                  let bytes = try? Data(contentsOf: url) else { return [:] }
            return (try? JSONDecoder().decode([String: Self].self, from: bytes)) ?? [:]
        }()
    }

    struct Question: Identifiable {
        let id = UUID()
        let word, sentence, translation, meaning, note: String
        let choices: [String]
    }

    let deck: [Question]
    private(set) var index = 0
    private(set) var selected: String?
    private(set) var correct = 0
    var current: Question? { deck.indices.contains(index) ? deck[index] : nil }

    init(records: TrainingRecords, preferred: Set<String>, only: String? = nil) {
        let attempted = records.contextPractice ?? [:]
        let missed = Set(records.pairs.values.map { VocabularyWord.normalized($0.target) })
        func rank(_ key: String) -> (Int, Int, Int) {
            let score = attempted[key] ?? SkillCount()
            let priority = missed.contains(key) || records.senseScores?[key]?.missed == true
            return (score.total, priority ? 0 : preferred.contains(key) ? 1 : 2, score.correct)
        }
        let groups = ContextSense.all.shuffled().filter {
            (only == nil || $0.word == only) && Example.all[$0.word] != nil
        }.sorted { rank($0.word) < rank($1.word) }.prefix(5)
        var first: [Question] = [], second: [Question] = []
        for card in groups {
            guard let common = Example.all[card.word] else { continue }
            let a = Question(word: card.word, sentence: common.en, translation: common.zh,
                             meaning: card.common, note: "另一种用法是“\(card.sense)”", choices: card.meanings.shuffled())
            let b = Question(word: card.word, sentence: card.en, translation: card.zh, meaning: card.sense,
                             note: card.clue, choices: card.meanings.shuffled())
            if Bool.random() { first.append(a); second.append(b) }
            else { first.append(b); second.append(a) }
        }
        deck = first + second
    }

    mutating func submit(_ choice: String, for id: UUID) -> Bool? {
        guard selected == nil, let question = current, question.id == id, question.choices.contains(choice) else { return nil }
        selected = choice
        let hit = question.meaning == choice
        if hit { correct += 1 }
        return hit
    }

    mutating func advance(_ id: UUID) {
        guard selected != nil, id == current?.id else { return }
        selected = nil
        index += 1
    }
}

struct ContextPairs: View {
    let journal: TrainingJournal
    let preferred: Set<String>
    let only: String?
    @State private var drill: ContextPairDrill
    @Environment(\.studyAppearance) private var theme

    init(journal: TrainingJournal, preferred: Set<String>, only: String? = nil) {
        self.journal = journal
        self.preferred = preferred
        self.only = only
        _drill = State(initialValue: ContextPairDrill(records: journal.records, preferred: preferred, only: only))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let q = drill.current {
                    Text("第 \(drill.index + 1) / \(drill.deck.count) 题 · 选择句中含义")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ProgressView(value: Double(drill.index), total: Double(drill.deck.count))
                    example(q, show: drill.selected != nil)
                    ForEach(q.choices, id: \.self) { choice in
                        option(choice, question: q)
                    }
                    if drill.selected != nil {
                        Text(drill.selected == q.meaning ? "答对了 · \(q.meaning)" : "本句指「\(q.meaning)」")
                            .font(.headline).foregroundStyle(theme.accent)
                        Text(q.note).font(.callout)
                        if let prior = drill.deck.prefix(drill.index).first(where: { $0.word == q.word }) {
                            Divider()
                            Text("对照 · \(prior.meaning)").font(.headline)
                            example(prior, show: true)
                        }
                    }
                } else if drill.deck.isEmpty {
                    ContentUnavailableView("暂无配套例句", systemImage: "text.book.closed")
                } else {
                    Text("独立答对 \(drill.correct) / \(drill.deck.count)").font(.title.bold())
                    Text("本次只计入本机多语境训练。")
                    Button(only == nil ? "再练一组" : "再练一次") {
                        drill = ContextPairDrill(records: journal.records, preferred: preferred, only: only)
                    }.buttonStyle(.glassProminent)
                }
            }.frame(maxWidth: 560).padding(22).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            if let q = drill.current, drill.selected != nil {
                Button { drill.advance(q.id) } label: {
                    Text(drill.index + 1 == drill.deck.count ? "查看结果" : "下一题")
                        .frame(maxWidth: 540, minHeight: 44)
                }.buttonStyle(.glassProminent).padding(.horizontal).accessibilityIdentifier("contexts.next")
            }
        }
        .background(theme.practiceCanvas.ignoresSafeArea()).navigationTitle("多语境记忆")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func example(_ q: ContextPairDrill.Question, show: Bool) -> some View {
        let word = VocabularyWord(text: q.word, meaning: q.meaning, example: q.sentence, exampleTranslation: q.translation)
        return ExampleText(sentence: q.sentence, word: word, revealed: show, large: true)
    }

    private func option(_ choice: String, question q: ContextPairDrill.Question) -> some View {
        let ink = drill.selected == nil ? theme.ink :
            (choice == q.meaning ? theme.correct : (choice == drill.selected ? theme.incorrect : theme.ink))
        return Button {
            guard let correct = drill.submit(choice, for: q.id) else { return }
            journal.log("多语境记忆", correct: correct ? 1 : 0, count: 1, context: q.word)
        } label: {
            HStack {
                Text(choice).font(.headline)
                Spacer()
                if drill.selected != nil && (choice == q.meaning || drill.selected == choice) {
                    Image(systemName: choice == q.meaning ? "checkmark.circle.fill" : "xmark.circle.fill")
                }
            }.padding(.horizontal, 16).frame(minHeight: 56).foregroundStyle(ink)
                .studyTile(theme, corner: 18, fallback: Color(.secondarySystemGroupedBackground))
        }.buttonStyle(.plain).disabled(drill.selected != nil).accessibilityIdentifier("contexts.choice")
    }
}
