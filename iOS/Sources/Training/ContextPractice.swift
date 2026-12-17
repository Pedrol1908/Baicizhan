import SwiftUI

struct ContextSense: Decodable, Identifiable {
    let word, common, sense: String
    let others: [String]
    let en, zh, clue: String
    var id: String { word }
    var meanings: [String] { [common, sense] + others }
    static let all: [Self] = {
        guard let url = Bundle.main.url(forResource: "ContextSenses", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let cards = try? JSONDecoder().decode([ContextSense].self, from: data) else { return [] }
        return cards.filter { $0.meanings.count == 4 && Set($0.meanings).count == 4 }
    }()
    static let byWord = Dictionary(uniqueKeysWithValues: all.map { ($0.word, $0) })
}

struct ContextScore: Codable, Sendable {
    var attempts = 0
    var correct = 0
    var missed = false
    var last: Date = .distantPast
}

struct ContextSession {
    struct Question {
        let card: ContextSense
        let options: [String]
    }
    let questions: [Question]
    private(set) var index = 0
    private(set) var response: String?
    private(set) var errors: [ContextSense] = []

    init(cards: [ContextSense], scores: [String: ContextScore] = [:]) {
        // Rotate through unseen cards, then prioritise unresolved mistakes and older answers.
        func rank(_ card: ContextSense) -> (Int, Date) {
            guard let item = scores[card.id] else { return (0, .distantPast) }
            return (item.missed ? 1 : 2, item.last)
        }
        questions = cards.shuffled().sorted { rank($0) < rank($1) }.prefix(8)
            .map { Question(card: $0, options: $0.meanings.shuffled()) }
    }

    var current: Question? { questions.indices.contains(index) ? questions[index] : nil }
    @discardableResult mutating func choose(_ option: String, for id: String) -> Bool? {
        guard let question = current, question.card.id == id, response == nil,
              question.options.contains(option) else { return nil }
        response = option
        let correct = option == question.card.sense
        if !correct { errors.append(question.card) }
        return correct
    }

    mutating func advance() {
        guard response != nil else { return }
        response = nil
        index += 1
    }
}

struct ContextPractice: View {
    let journal: TrainingJournal
    @Environment(\.studyAppearance) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("study.choiceMotion") private var motion = true
    @State private var session: ContextSession
    @State private var retrying = false

    init(journal: TrainingJournal) {
        self.journal = journal
        _session = State(initialValue: ContextSession(cards: ContextSense.all,
                                                     scores: journal.records.senseScores ?? [:]))
    }

    private var missed: [ContextSense] {
        ContextSense.all.filter { journal.records.senseScores?[$0.id]?.missed == true }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let question = session.current {
                VStack(spacing: 10) {
                    HStack {
                        Label(retrying ? "错题重练" : "语境辨义", systemImage: "text.book.closed")
                        Spacer()
                        Text("\(session.index + 1) / \(session.questions.count)").monospacedDigit()
                    }.font(.subheadline.bold())
                    ProgressView(value: Double(session.index + (session.response == nil ? 0 : 1)),
                                 total: Double(session.questions.count))
                }.padding(.horizontal, 20).padding(.vertical, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        prompt(question.card)
                        ForEach(question.options, id: \.self) { choice in
                            option(choice, card: question.card)
                        }
                        if let answer = session.response {
                            explanation(question.card, correct: answer == question.card.sense)
                        }
                        Text("自编练习 · 只统计本机训练成绩").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: 600).padding(20).frame(maxWidth: .infinity)
                }
                .id(question.card.id).clipped()
                if session.response != nil {
                    Button {
                        WordSpeech.shared.stop()
                        session.advance()
                    } label: {
                        Text(session.index + 1 == session.questions.count ? "查看结果" : "下一题")
                            .font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent).controlSize(.large).padding(.horizontal, 20).padding(.vertical, 10)
                    .accessibilityIdentifier("sense.next")
                }
            } else if session.questions.isEmpty {
                ContentUnavailableView("暂无可练习的词", systemImage: "text.book.closed")
            } else {
                results
            }
        }
        .navigationTitle("熟词僻义")
        .navigationBarTitleDisplayMode(.inline)
        .background(theme.canvas.ignoresSafeArea())
        .tint(theme.accent)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("新一组", systemImage: "arrow.clockwise") { start(ContextSense.all, retry: false) }
                    Button("重练错题（\(missed.count)）", systemImage: "arrow.uturn.backward") {
                        start(missed, retry: true)
                    }.disabled(missed.isEmpty)
                } label: { Label("练习范围", systemImage: "ellipsis") }
            }
        }
        .onDisappear { WordSpeech.shared.stop() }
    }

    private func start(_ cards: [ContextSense], retry: Bool) {
        WordSpeech.shared.stop()
        retrying = retry
        session = ContextSession(cards: cards, scores: journal.records.senseScores ?? [:])
    }

    private func prompt(_ card: ContextSense) -> some View {
        var text = AttributedString(card.en)
        if let range = text.range(of: card.word, options: .caseInsensitive) {
            text[range].foregroundColor = theme.emphasis
            text[range].inlinePresentationIntent = .stronglyEmphasized
            text[range].backgroundColor = theme.accent.opacity(0.12)
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("选出 \(card.word) 在句中的意思").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button { WordSpeech.shared.say(card.en) } label: {
                    Image(systemName: "speaker.wave.2.fill").frame(minWidth: 28, minHeight: 28)
                }.buttonStyle(.glass).accessibilityLabel("朗读例句")
            }
            Text(text).font(.title3.weight(.medium)).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sense.sentence")
        }.padding(.bottom, 4)
    }

    private func option(_ text: String, card: ContextSense) -> some View {
        let selected = session.response == text
        let correct = session.response != nil && text == card.sense
        let ink: Color? = correct ? theme.accent : (selected ? .red : nil)
        return Button {
            guard let result = session.choose(text, for: card.id) else { return }
            journal.log("熟词僻义", correct: result ? 1 : 0, count: 1, sense: card.id)
        } label: {
            HStack {
                Text(text).font(.body.weight(.medium)).foregroundStyle(.primary)
                Spacer()
                if selected || correct {
                    Image(systemName: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(ink ?? theme.accent)
                }
            }.padding(.horizontal, 18).padding(.vertical, 12).frame(minHeight: 54)
                .contentShape(.rect)
                .studyTile(theme, corner: 16, fallback: ink?.opacity(0.14) ?? Color(.systemBackground), feedback: ink)
        }
        .buttonStyle(AnswerTileStyle(animate: motion && !reduced))
        .disabled(session.response != nil)
        .accessibilityLabel(text)
        .accessibilityValue(correct ? "正确答案" : (selected ? "你的选择" : ""))
        .accessibilityIdentifier("sense.choice")
    }

    private func explanation(_ card: ContextSense, correct: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(correct ? "答对了 · \(card.sense)" : "本句义 · \(card.sense)",
                  systemImage: correct ? "checkmark.circle.fill" : "lightbulb.fill")
                .font(.headline).foregroundStyle(theme.emphasis)
                .accessibilityIdentifier("sense.solution")
            Text("常见义 · \(card.common)").font(.subheadline).foregroundStyle(.secondary)
            Text(card.zh).font(.body)
            Divider()
            Text(card.clue).font(.callout).lineSpacing(3)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(theme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
    }

    private var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                let total = session.questions.count
                Text("答对 \(total - session.errors.count) / \(total) 题")
                    .font(.title.bold()).accessibilityIdentifier("sense.result")
                Text("词库已练 \(journal.records.senseScores?.count ?? 0) / \(ContextSense.all.count) 词 · 待重练 \(missed.count) 词")
                    .foregroundStyle(.secondary)
                if !session.errors.isEmpty {
                    Button("重练本组错题") { start(session.errors, retry: true) }
                        .buttonStyle(.glassProminent)
                }
                Button("继续下一组") { start(ContextSense.all, retry: false) }.buttonStyle(.glass)
                ForEach(session.errors) { card in
                    Text(card.word).font(.title2.bold())
                    explanation(card, correct: false)
                }
            }.frame(maxWidth: 600, alignment: .leading).padding(20).frame(maxWidth: .infinity)
        }
    }
}
