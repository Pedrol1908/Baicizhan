import SwiftUI

struct TranscriptCheck {
    let distance: Int
    let expected: [String]
    let missing: Set<Int>
    let extra: [String]
    var matched: Bool { distance == 0 && !expected.isEmpty }
    var accuracy: Int { max(0, expected.count - distance) * 100 / max(1, expected.count) }

    static func split(_ value: String) -> [String] {
        ReadingLibrary.key(value).split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "'")) }.filter { !$0.isEmpty }
    }

    init(_ reference: String, _ input: String) {
        let target = Self.split(reference)
        let actual = Array(Self.split(input).prefix(target.count + 80))
        var cost = [[Int](0...actual.count)]
        for (i, word) in target.enumerated() {
            var row = [i + 1]
            for (j, spoken) in actual.enumerated() {
                row.append(min(row[j] + 1, cost[i][j + 1] + 1, cost[i][j] + (word == spoken ? 0 : 1)))
            }
            cost.append(row)
        }
        var i = target.count, j = actual.count
        var misses = Set<Int>()
        var surplus: [String] = []
        distance = cost[i][j]
        while i > 0 || j > 0 {
            if i > 0, j > 0, target[i - 1] == actual[j - 1] {
                i -= 1
                j -= 1
            } else if i > 0, j > 0, cost[i][j] == cost[i - 1][j - 1] + 1 {
                i -= 1
                j -= 1
                misses.insert(i)
                surplus.append(actual[j])
            } else if i > 0, cost[i][j] == cost[i - 1][j] + 1 {
                i -= 1
                misses.insert(i)
            } else {
                j -= 1
                surplus.append(actual[j])
            }
        }
        expected = target
        missing = misses
        extra = surplus.reversed()
    }
}

struct TranscriptFeedback: View {
    let result: TranscriptCheck
    var body: some View {
        let marked = result.expected.enumerated().reduce(into: AttributedString()) { text, entry in
            var term = AttributedString((entry.offset == 0 ? "" : " ") + entry.element)
            if result.missing.contains(entry.offset) {
                term.foregroundColor = .orange
                term.underlineStyle = .single
            }
            text += term
        }
        if !result.matched {
            if !result.missing.isEmpty {
                Text(marked).font(.headline).lineSpacing(5)
                Text("橙色下划线标出需要核对的词。").font(.caption).foregroundStyle(.secondary)
            }
            if !result.extra.isEmpty { Text("多出或不同的词  " + result.extra.joined(separator: " ")).font(.callout) }
        }
    }
}

struct DictationView: View {
    private struct Item {
        let en, zh: String
        var audio: String?
    }
    let words: [VocabularyWord]
    let stories: [StudyReading]
    let journal: TrainingJournal
    @State private var sentence = false
    @State private var items: [Item] = []
    @State private var index = 0
    @State private var typed = ""
    @State private var result: TranscriptCheck?
    @FocusState private var editing: Bool
    @Environment(\.scenePhase) private var phase
    var body: some View {
        List {
            Picker("听写内容", selection: $sentence) {
                Text("单词").tag(false)
                Text("整句").tag(true)
            }.pickerStyle(.segmented)
            if items.indices.contains(index) {
                let item = items[index]
                Section {
                    Button("播放原音", systemImage: "speaker.wave.2.fill") { play(item) }
                        .frame(maxWidth: .infinity).buttonStyle(.glassProminent).controlSize(.large)
                    TextField("输入听到的英文", text: $typed, axis: .vertical)
                        .lineLimit(2...10).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($editing).disabled(result != nil)
                        .accessibilityIdentifier("dictation.input")
                    if result == nil {
                        Button("核对答案") {
                            editing = false
                            let check = TranscriptCheck(item.en, typed)
                            result = check
                            journal.log(sentence ? "整句听写" : "单词听写", correct: check.matched ? 1 : 0, count: 1)
                        }.disabled(TranscriptCheck.split(typed).isEmpty)
                    }
                } header: { Text("\(index + 1) / \(items.count)") }
                footer: { Text("忽略大小写与标点，保留词序、数字和词内撇号。") }
                if let result {
                    Section(result.matched ? "完全正确" : "核对原文") {
                        Text(item.en).font(.headline)
                        Text(item.zh).foregroundStyle(.secondary)
                        TranscriptFeedback(result: result)
                    }
                    Button(index + 1 < items.count ? "下一题" : "再练一轮") {
                        if index + 1 < items.count {
                            index += 1
                            resetInput()
                        } else { prepare() }
                        if items.indices.contains(index) { play(items[index]) }
                    }
                }
            }
        }
        .navigationTitle("听写训练")
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: sentence, initial: true) { _, _ in prepare() }
        .onChange(of: phase) { _, value in if value != .active { WordSpeech.shared.stop() } }
        .onDisappear { WordSpeech.shared.stop() }
    }

    private func prepare() {
        resetInput()
        index = 0
        let lines = stories.flatMap(\.sentences)
        if sentence {
            items = lines.map { Item(en: $0.en, zh: $0.zh) }.shuffled()
        } else {
            var seen = Set<String>()
            let cards = words.filter { !$0.key.isEmpty && $0.key.count < 100 && seen.insert($0.key).inserted }
            var list = cards.map { Item(en: $0.text, zh: $0.studyMeaning, audio: PracticeAccent.current.recording($0)) }
            if list.isEmpty {
                for term in lines.flatMap({ ReadingLibrary.words($0.en) }) where term.count >= 5 && seen.insert(term).inserted {
                    list.append(Item(en: term, zh: ReadingLibrary.lexicon[term]?.zh ?? ""))
                }
            }
            items = Array(list.shuffled().prefix(20))
        }
    }
    private func play(_ item: Item) { WordSpeech.shared.say(item.en, audioURL: item.audio) }
    private func resetInput() {
        WordSpeech.shared.stop()
        typed = ""
        result = nil
    }
}

struct ConfusionView: View {
    let journal: TrainingJournal
    @Environment(\.studyAppearance) private var theme
    @State private var byCount = true

    private var ordered: [Confusion] {
        let list = journal.records.ranked
        return byCount ? list.sorted { $0.mistakes > $1.mistakes } : list
    }

    var body: some View {
        let records = journal.records
        let queue = records.practiceQueue()
        List {
            NavigationLink("混淆关系图") { ConfusionGraph(journal: journal) }
            if records.pairs.isEmpty {
                ContentUnavailableView("还没有误选记录", systemImage: "arrow.left.arrow.right",
                    description: Text("新学或复习时点错选项，这里会记下正确词和你选的词。拼写错误不会生成词对。"))
            } else {
                Section {
                    NavigationLink {
                        ConfusionSession(queue: queue, journal: journal)
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "rectangle.stack.fill").font(.title2)
                                .foregroundStyle(theme.accent)
                            VStack(alignment: .leading, spacing: 5) {
                                Text("开始针对性辨析").font(.headline)
                                Text("本轮 \(queue.count) 题 · 优先强化常错词对")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 6)
                    }.accessibilityIdentifier("confusion.start")
                } footer: {
                    Text("误选次数只来自新学和复习。辨析练习单独计分，答对后会降低下轮优先级。")
                }
                Section {
                    Picker("词对排序", selection: $byCount) {
                        Text("误选次数").tag(true)
                        Text("强化优先级").tag(false)
                    }.pickerStyle(.segmented)
                    ForEach(ordered) { pair in
                        NavigationLink {
                            ConfusionSession(queue: [pair], journal: journal)
                        } label: { row(pair) }
                        .accessibilityIdentifier("confusion.pair")
                    }
                } header: { Text("\(records.pairs.count) 对易混词 · 轻点单独练习") }
            }
        }.navigationTitle("智能易混词本")
    }

    private func row(_ pair: Confusion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                definition("正确单词", pair.target, pair.meaning)
                definition("你误选了", pair.wrong, pair.otherGloss ?? "暂无释义")
            }
            HStack {
                Text("误选 \(pair.mistakes) 次")
                    .fontWeight(.semibold).foregroundStyle(theme.accent)
                Spacer()
                Text(pair.attempts == 0 ? "尚未强化" : "强化答对 \(pair.passes) / \(pair.attempts)")
                    .foregroundStyle(.secondary)
            }.font(.caption.monospacedDigit())
        }.padding(.vertical, 7)
    }

    private func definition(_ label: String, _ text: String, _ meaning: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(text).font(.headline).fixedSize(horizontal: false, vertical: true)
            Text(meaning).font(.subheadline).lineLimit(2)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ConfusionSession: View {
    let journal: TrainingJournal
    @Environment(\.studyAppearance) private var theme
    @State private var questions: [ConfusionQuestion]
    @State private var offset = 0
    @State private var selected: String?
    @State private var correct = 0
    @State private var dictionary = false

    init(queue: [Confusion], journal: TrainingJournal) {
        self.journal = journal
        _questions = State(initialValue: ConfusionQuestion.deck(queue))
    }

    var body: some View {
        List {
            if questions.indices.contains(offset) {
                let question = questions[offset]
                let pair = question.pair
                Section("第 \(offset + 1) / \(questions.count) 题") {
                    Text(question.prompt).font(.title2.bold())
                    ForEach(question.choices, id: \.self) { term in
                        Button {
                            guard selected == nil else { return }
                            selected = term
                            let score = term == question.answer ? 1 : 0
                            correct += score
                            journal.log("易混词辨析", correct: score, count: 1, pair: pair.id)
                        } label: {
                            HStack {
                                Text(term).font(.headline).foregroundStyle(.primary)
                                Spacer()
                                if selected != nil {
                                    Image(systemName: term == question.answer ? "checkmark.circle.fill" : "xmark.circle")
                                        .foregroundStyle(term == question.answer ? theme.accent : Color.secondary)
                                } else { Image(systemName: "circle").foregroundStyle(.secondary) }
                            }
                        }.disabled(selected != nil).accessibilityIdentifier("confusion.choice")
                    }
                }
                if let selected {
                    Section(selected == question.answer ? "答对了" : "再看一下区别") {
                        ContrastPanel(pair: pair, audio: true)
                        MemoryTipView(text: pair.cue, count: pair.mistakes)
                        Button("\(pair.target)   \(pair.meaning)", systemImage: "speaker.wave.2") { WordSpeech.shared.say(pair.target) }
                        Button("\(pair.wrong)   \(pair.otherGloss ?? "")", systemImage: "speaker.wave.2") { WordSpeech.shared.say(pair.wrong) }
                        Button("查误选词") { dictionary = true }
                            .sheet(isPresented: $dictionary) { DictionaryPage(term: pair.wrong) }
                    }
                    Button(offset + 1 == questions.count ? "完成本轮" : "下一题") {
                        WordSpeech.shared.stop()
                        self.selected = nil
                        offset += 1
                    }.accessibilityIdentifier("confusion.advance")
                }
            } else {
                Text("本轮答对 \(correct) / \(questions.count) 题").font(.headline)
                Text("已根据本轮结果调整下次的练习顺序。")
                Button("再练一轮") {
                    questions = ConfusionQuestion.deck(journal.records.practiceQueue())
                    correct = 0
                    offset = 0
                }
            }
        }.navigationTitle("易混词辨析").onDisappear { WordSpeech.shared.stop() }
    }
}
