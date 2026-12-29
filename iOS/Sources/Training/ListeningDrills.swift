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
    @Environment(\.pocketFull) private var handheld
    @Environment(\.pocketQuickSettings) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var combo = 0
    var body: some View {
        List {
            if handheld {
                PocketDrillArt(icon: .keyboard, title: sentence ? "整句挑战" : "拼写挑战",
                               hint: "发音键重听 · 蓝键输入或核对 · \(combo) 连击")
            }
            Picker("听写内容", selection: $sentence) {
                Text("单词").tag(false)
                Text("整句").tag(true)
            }.pickerStyle(.segmented)
                .disabled(handheld && (editing || (!typed.isEmpty && result == nil)))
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
                        Button("核对答案") { check(index) }.disabled(TranscriptCheck.split(typed).isEmpty)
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
                        next()
                    }
                }
            } else if handheld {
                Text("当前没有可听写的内容，请切换模式或补充词库。")
            }
        }
        .navigationTitle("听写训练")
        .arcadeControls(handle)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: sentence, initial: true) { _, _ in prepare() }
        .onChange(of: phase) { _, value in if value != .active { WordSpeech.shared.stop() } }
        .onDisappear { WordSpeech.shared.stop() }
    }

    private func handle(_ key: PocketKey) {
        if editing {
            if key == .back || key == .confirm { editing = false }
            return
        }
        if key == .back { dismiss(); return }
        if key == .settings { settings(); return }
        if key == .left || key == .right {
            if typed.isEmpty || result != nil { sentence = key == .right }
            return
        }
        guard items.indices.contains(index) else { return }
        if key == .speak { play(items[index]) }
        if key == .confirm {
            if result != nil { next() }
            else if TranscriptCheck.split(typed).isEmpty { editing = true }
            else { check(index) }
        }
    }

    private func check(_ position: Int) {
        guard result == nil, position == index, items.indices.contains(index),
              !TranscriptCheck.split(typed).isEmpty else { return }
        editing = false
        let answer = TranscriptCheck(items[index].en, typed)
        result = answer
        combo = answer.matched ? combo + 1 : 0
        if handheld { PocketFX.play(answer.matched ? .right : .wrong) }
        journal.log(sentence ? "整句听写" : "单词听写", correct: answer.matched ? 1 : 0, count: 1)
    }

    private func next() {
        guard result != nil else { return }
        if index + 1 < items.count {
            index += 1
            resetInput()
        } else { prepare() }
        if items.indices.contains(index) { play(items[index]) }
    }

    private func prepare() {
        combo = 0
        editing = false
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
    @Environment(\.pocketFull) private var handheld
    @State private var startDuel = false
    @Environment(\.pocketQuickSettings) private var settings
    @Environment(\.dismiss) private var dismiss

    private var ordered: [Confusion] {
        let list = journal.records.ranked
        return byCount ? list.sorted { $0.mistakes > $1.mistakes } : list
    }

    var body: some View {
        let records = journal.records
        let queue = records.practiceQueue()
        List {
            if handheld {
                PocketDrillArt(icon: .duel, title: "双词对决", hint: "蓝键开始 · 左右切换排序")
            }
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
        .navigationDestination(isPresented: $startDuel) {
            ConfusionSession(queue: queue, journal: journal)
        }
        .arcadeControls { key in
            if key == .back { dismiss() }
            else if key == .settings { settings() }
            else if key == .confirm && !queue.isEmpty { startDuel = true }
            else if key == .left || key == .right { byCount.toggle() }
        }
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
    @Environment(\.pocketFull) private var handheld
    @Environment(\.pocketInk) private var ink
    @Environment(\.pocketQuickSettings) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var pick: Int?
    @State private var combo = 0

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
                    if handheld {
                        duel(question)
                    } else {
                        ForEach(question.choices, id: \.self) { term in
                            Button {
                                submit(term, for: question)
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
                        advance()
                    }.accessibilityIdentifier("confusion.advance")
                }
            } else {
                Text("本轮答对 \(correct) / \(questions.count) 题").font(.headline)
                Text("已根据本轮结果调整下次的练习顺序。")
                Button("再练一轮") {
                    restart()
                }
            }
        }
        .navigationTitle(handheld ? "双词对决" : "易混词辨析")
        .arcadeControls(handle)
        .onDisappear { WordSpeech.shared.stop() }
    }

    @ViewBuilder private func duel(_ question: ConfusionQuestion) -> some View {
        PocketDrillArt(icon: .duel, title: "\(combo) 连击", hint: "左右选词 · 蓝键确认 · 发音键试听")
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            ForEach(question.choices.indices, id: \.self) { i in
                let term = question.choices[i]
                let right = selected != nil && term == question.answer
                let symbol = selected != nil ? (right ? "checkmark" : "xmark") : (i == 0 ? "arrow.left" : "arrow.right")
                Button { choose(i) } label: {
                    VStack(spacing: 6) {
                        Image(systemName: symbol)
                        Text(term).font(.headline).minimumScaleFactor(0.7)
                    }.padding(6).frame(maxWidth: .infinity, minHeight: 68)
                        .foregroundStyle(right ? theme.correct : (selected == term ? theme.incorrect : ink))
                        .background(ink.opacity(pick == i ? 0.16 : 0.04), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(ink, lineWidth: pick == i ? 2 : 0.5))
                }.buttonStyle(.plain).accessibilityIdentifier("confusion.choice")
                    .accessibilityAddTraits(pick == i ? .isSelected : [])
            }
        }
        if selected == nil {
            Button("确认答案") { confirm() }.disabled(pick == nil).accessibilityIdentifier("confusion.confirm")
        }
    }

    private func submit(_ term: String, for question: ConfusionQuestion) {
        guard selected == nil, questions.indices.contains(offset), questions[offset].pair.id == question.pair.id,
              question.choices.contains(term) else { return }
        selected = term
        let score = term == question.answer ? 1 : 0
        correct += score
        combo = score == 1 ? combo + 1 : 0
        if handheld { PocketFX.play(score == 1 ? .right : .wrong) }
        journal.log("易混词辨析", correct: score, count: 1, pair: question.pair.id)
    }

    private func choose(_ i: Int) {
        guard selected == nil, questions.indices.contains(offset), questions[offset].choices.indices.contains(i) else { return }
        pick = i
        PocketFX.play(.move)
    }

    private func confirm() {
        guard questions.indices.contains(offset) else { restart(); return }
        if selected != nil { advance(); return }
        let q = questions[offset]
        if let pick, q.choices.indices.contains(pick) { submit(q.choices[pick], for: q) }
    }

    private func advance() {
        guard selected != nil else { return }
        WordSpeech.shared.stop()
        selected = nil
        pick = nil
        offset += 1
        if handheld && offset == questions.count { PocketFX.play(.finish) }
    }

    private func restart() {
        guard !questions.indices.contains(offset) else { return }
        questions = ConfusionQuestion.deck(journal.records.practiceQueue())
        correct = 0
        combo = 0
        offset = 0
        pick = nil
    }

    private func handle(_ key: PocketKey) {
        guard !dictionary else { return }
        switch key {
        case .left, .up: choose(0)
        case .right, .down: choose(1)
        case .confirm: confirm()
        case .back: dismiss()
        case .settings: settings()
        case .speak:
            guard questions.indices.contains(offset) else { return }
            let q = questions[offset]
            if let pick, q.choices.indices.contains(pick) { WordSpeech.shared.say(q.choices[pick]) }
            else { WordSpeech.shared.say(q.prompt, language: "zh-CN") }
        }
    }
}
