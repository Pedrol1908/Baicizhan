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
    @Environment(\.pocketFull) private var pocket
    @Environment(\.pocketDeckVisible) private var deckVisible
    @Environment(\.pocketInk) private var lcdInk
    @Environment(\.studyFonts) private var fonts
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pocketQuickSettings) private var settings
    @State private var cursor: Int?
    @State private var secret = false
    @State private var bonusChoice: String?
    @State private var bonusIndex = Int.random(in: 0..<4)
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

    private var unlocked: Bool {
        session.current == nil && session.questions.count - session.errors.count >= 4
    }

    private func answer(_ text: String, card: ContextSense) {
        guard let result = session.choose(text, for: card.id) else { return }
        if pocket { PocketFX.play(result ? .right : .wrong) }
        journal.log("熟词僻义", correct: result ? 1 : 0, count: 1, sense: card.id)
    }

    private func advance() {
        WordSpeech.shared.stop()
        cursor = nil
        session.advance()
    }

    private func handle(_ key: PocketKey) {
        switch key {
        case .back: dismiss()
        case .settings: settings()
        case .speak: if let item = session.current { WordSpeech.shared.say(item.card.en) }
        case .up, .right, .down, .left:
            if session.current != nil && session.response == nil { cursor = key.direction?.rawValue }
        case .confirm:
            if let item = session.current {
                if session.response != nil { advance() }
                else if let cursor, item.options.indices.contains(cursor) {
                    answer(item.options[cursor], card: item.card)
                }
            } else if unlocked && bonusChoice == nil {
                secret = true
            } else {
                start(ContextSense.all, retry: false)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let question = session.current {
                if pocket { handheld(question) } else { standard(question) }
            } else if session.questions.isEmpty {
                ContentUnavailableView("暂无可练习的词", systemImage: "text.book.closed")
            } else {
                results
            }
        }
        .navigationTitle("熟词僻义")
        .arcadeControls(handle)
        .navigationDestination(isPresented: $secret) { bonus }
        .navigationBarTitleDisplayMode(.inline)
        .background {
            if pocket { PocketPalette(dark: scheme == .dark).lcd }
            else { theme.canvas.ignoresSafeArea() }
        }
        .tint(pocket ? lcdInk : theme.accent)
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

    @ViewBuilder private func standard(_ question: ContextSession.Question) -> some View {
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
                    option(choice, card: question.card).id(choice)
                }
                if let answer = session.response {
                    explanation(question.card, correct: answer == question.card.sense).id("sense.solution")
                }
                Text("自编练习 · 只统计本机训练成绩").font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: 600).padding(20).frame(maxWidth: .infinity)
        }
        .id(question.card.id).clipped()
        if session.response != nil {
            Button(action: advance) {
                Text(session.index + 1 == session.questions.count ? "查看结果" : "下一题")
                    .font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent).controlSize(.large).padding(.horizontal, 20).padding(.vertical, 10)
            .accessibilityIdentifier("sense.next")
        }
    }

    private func handheld(_ question: ContextSession.Question) -> some View {
        let card = question.card
        return GeometryReader { area in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(retrying ? "错题重练" : "选出句中义")
                                .font(fonts.chinese(14, .subheadline.bold(), relativeTo: .subheadline))
                            Spacer(minLength: 8)
                            Text("\(session.index + 1) / \(session.questions.count)")
                                .font(.subheadline.monospacedDigit())
                        }
                        Divider().overlay(lcdInk.opacity(0.22))
                        sentence(card)
                            .padding(.vertical, max(0, min(28, (area.size.height - 340) * 0.15)))
                        ArcadeChoicePad(labels: question.options, picked: cursor,
                                        answer: session.response == nil ? nil : question.options.firstIndex(of: card.sense),
                                        identifier: { _ in "sense.choice" }) { direction in
                            guard session.current?.card.id == card.id, session.response == nil else { return }
                            cursor = direction.rawValue
                        }
                        if let response = session.response {
                            explanation(card, correct: response == card.sense).id("sense.solution")
                        }
                    }
                    .frame(maxWidth: 520).padding(10).frame(maxWidth: .infinity)
                }
                .id(card.id)
                .onChange(of: cursor) { _, index in
                    if let index { proxy.scrollTo(index) }
                }
                .onChange(of: session.response) { _, choice in
                    if choice != nil { proxy.scrollTo("sense.solution") }
                }
            }
        }
        .foregroundStyle(lcdInk)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !deckVisible { touchActions(card) }
        }
    }

    private func sentence(_ card: ContextSense) -> some View {
        var text = AttributedString(card.en)
        if let focus = text.range(of: card.word, options: .caseInsensitive) {
            text[focus].underlineStyle = .single
            text[focus].inlinePresentationIntent = .stronglyEmphasized
            text[focus].backgroundColor = lcdInk.opacity(0.13)
        }
        return Text(text)
            .font(fonts.english(18, .body.weight(.medium), weight: .medium, relativeTo: .body))
            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
            .accessibilityLabel("\(card.word) · \(card.en)")
            .accessibilityIdentifier("sense.sentence")
            .accessibilityAction(named: Text("朗读例句")) { WordSpeech.shared.say(card.en) }
    }

    private func touchActions(_ card: ContextSense) -> some View {
        HStack(spacing: 8) {
            Button { WordSpeech.shared.say(card.en) } label: {
                Image(systemName: "speaker.wave.2.fill").frame(width: 44, height: 44).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityLabel("朗读例句").accessibilityIdentifier("sense.speak")
            if session.response == nil {
                Button { handle(.confirm) } label: {
                    Text("确认选择").frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(cursor == nil).accessibilityIdentifier("sense.confirm")
            } else {
                Button(action: advance) {
                    Text(session.index + 1 == session.questions.count ? "查看结果" : "下一题")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.accessibilityIdentifier("sense.next")
            }
        }.padding(8).buttonStyle(.borderedProminent).tint(.blue)
            .background(PocketPalette(dark: scheme == .dark).lcd)
    }

    private func start(_ cards: [ContextSense], retry: Bool) {
        WordSpeech.shared.stop()
        cursor = nil
        bonusChoice = nil
        bonusIndex = Int.random(in: 0..<4)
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
            answer(text, card: card)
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
                  systemImage: correct ? "checkmark.circle.fill" : (pocket ? "sparkles" : "lightbulb.fill"))
                .font(pocket ? fonts.chinese(17, .headline, relativeTo: .headline) : .headline)
                .foregroundStyle(pocket ? lcdInk : theme.emphasis)
                .accessibilityIdentifier("sense.solution")
            Text("常见义 · \(card.common)")
                .font(pocket ? fonts.chinese(15, .subheadline, relativeTo: .subheadline) : .subheadline)
                .foregroundStyle(.secondary)
            Text(card.zh).font(pocket ? fonts.chinese(16, .body, relativeTo: .body) : .body)
            Divider()
            Text(card.clue).font(pocket ? fonts.chinese(15, .callout, relativeTo: .callout) : .callout).lineSpacing(3)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(pocket ? 10 : 16)
            .background((pocket ? lcdInk : theme.accent).opacity(0.09), in: RoundedRectangle(cornerRadius: pocket ? 8 : 18))
    }

    private var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                let total = session.questions.count
                Text("答对 \(total - session.errors.count) / \(total) 题")
                    .font(.title.bold()).accessibilityIdentifier("sense.result")
                Text("词库已练 \(journal.records.senseScores?.count ?? 0) / \(ContextSense.all.count) 词 · 待重练 \(missed.count) 词")
                    .foregroundStyle(.secondary)
                if pocket {
                    if unlocked {
                        Button(bonusChoice == nil ? "隐藏关 · 反向找词" : "查看隐藏关解析") { secret = true }
                            .buttonStyle(.glassProminent)
                    } else { Text("本组答对 4 题可开启反向找词隐藏关。").font(.caption) }
                }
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

    @ViewBuilder private var bonus: some View {
        let cards = Array(session.questions.prefix(4)).map(\.card)
        if cards.indices.contains(bonusIndex) {
            let target = cards[bonusIndex]
            let options = cards.map { card in
                PocketRow(card.word, "diamond", id: "sense.reverse.\(card.word)") {
                    guard bonusChoice == nil else { return }
                    bonusChoice = card.word
                    let correct = card.word == target.word
                    PocketFX.play(correct ? .right : .wrong)
                    journal.log("反向找词", correct: correct ? 1 : 0, count: 1)
                }
            }
            let finish = [PocketRow("返回本组结果", "arrow.uturn.backward") { secret = false }]
            PocketMenu(title: "反向找词", subtitle: "隐藏关", rows: bonusChoice == nil ? options : finish) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(target.zh).font(.headline)
                    if let bonusChoice {
                        Text("你的选择 · \(bonusChoice)")
                        Text(target.en)
                        explanation(target, correct: bonusChoice == target.word)
                    } else { Text("哪个词在本句中表示「\(target.sense)」？") }
                }.padding(8)
            }
        }
    }
}
