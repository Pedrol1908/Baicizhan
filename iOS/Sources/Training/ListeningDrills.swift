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
            var list = cards.map { Item(en: $0.text, zh: $0.studyMeaning, audio: $0.audioUS ?? $0.audioUK) }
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
    var body: some View {
        List {
            let records = journal.records
            if records.pairs.isEmpty {
                ContentUnavailableView("还没有误选记录", systemImage: "arrow.left.arrow.right",
                    description: Text("新学或复习时选错了具体的干扰词，这里就会记录这两个词。跳过与拼写错误不会被猜成误选。"))
            } else {
                NavigationLink("开始针对性辨析") {
                    ConfusionSession(queue: records.practiceQueue(), journal: journal)
                }
                Section("优先练习常混淆、强化时仍答错的词") {
                    ForEach(records.ranked) { pair in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(pair.target).font(.headline)
                                Image(systemName: "arrow.right")
                                Text(pair.wrong).font(.headline)
                                Spacer()
                                Text("误选 \(pair.mistakes) 次").font(.caption)
                            }
                            Text(pair.meaning + "  /  " + (pair.wrongMeaning ?? "详见词典")).font(.callout)
                            Text("强化答对 \(pair.passes) / \(pair.passes + pair.misses)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }.navigationTitle("智能易混词本")
    }
}

private struct ConfusionSession: View {
    let queue: [Confusion]
    let journal: TrainingJournal
    @State private var offset = 0
    @State private var selected: String?
    @State private var swapped = Bool.random()
    @State private var correct = 0
    @State private var dictionary = false
    var body: some View {
        List {
            if queue.indices.contains(offset) {
                let pair = queue[offset]
                let choices = swapped ? [pair.wrong, pair.target] : [pair.target, pair.wrong]
                Section("第 \(offset + 1) / \(queue.count) 题") {
                    Text(pair.meaning).font(.title2.bold())
                    ForEach(choices, id: \.self) { term in
                        Button(term) {
                            guard selected == nil else { return }
                            selected = term
                            let score = term == pair.target ? 1 : 0
                            correct += score
                            journal.log("易混词辨析", correct: score, count: 1, pair: pair.id)
                        }.disabled(selected != nil)
                    }
                }
                if let selected {
                    Section(selected == pair.target ? "答对了" : "再看一下区别") {
                        Button("\(pair.target)   \(pair.meaning)", systemImage: "speaker.wave.2") { WordSpeech.shared.say(pair.target) }
                        Button("\(pair.wrong)   \(pair.wrongMeaning ?? "")", systemImage: "speaker.wave.2") { WordSpeech.shared.say(pair.wrong) }
                        Button("查误选词") { dictionary = true }
                            .sheet(isPresented: $dictionary) { DictionaryPage(term: pair.wrong) }
                    }
                    Button(offset + 1 == queue.count ? "完成本轮" : "下一题") {
                        WordSpeech.shared.stop()
                        swapped = .random()
                        self.selected = nil
                        offset += 1
                    }
                }
            } else {
                Text("本轮答对 \(correct) / \(queue.count) 题").font(.headline)
                Text("已根据本轮结果调整下次的练习顺序。")
            }
        }.navigationTitle("易混词辨析").onDisappear { WordSpeech.shared.stop() }
    }
}
