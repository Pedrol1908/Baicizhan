import SwiftUI

enum DrillFocus: String, CaseIterable, Identifiable {
    case hesitate = "犹豫词"
    case guess = "蒙对词"
    case evening = "睡前回顾"
    case risk = "遗忘预警"
    case reverse = "逆向回忆"
    case synonyms = "近义词辨析"
    case phrases = "固定搭配"
    case hearing = "听力混淆词"
    case frequent = "四六级高频词"
    var id: String { rawValue }
    var hint: String {
        switch self {
        case .hesitate: "独立首答超过同题型个人阈值，样本不足时使用 5 秒"
        case .guess: "主动标记为蒙对的词"
        case .evening: "今天答错、犹豫或标记蒙对的词"
        case .risk: "最近 3 次首答中至少 2 次未独立答对或犹豫"
        case .reverse: "看中文，回想原词"
        case .synonyms: "根据 WordNet 对照不同词的例句和释义"
        case .phrases: "从词头回想常用搭配"
        case .hearing: "听实际误选词对或相近音标，辨别原词"
        case .frequent: "按内置 26 套阅读样本中的原词形次数排序"
        }
    }
}

struct DrillItem: Identifiable, Sendable {
    let word: VocabularyWord
    var second: String?
    var pairID: String?
    var details: String?
    var id: String { word.key + "|" + (second ?? "") }

    static func build(_ focus: DrillFocus, words: [VocabularyWord], records: TrainingRecords,
                      now: Date = .now) -> [Self] {
        let history = (records.insights ?? StudyInsights()).rounds.values.flatMap { $0 }.sorted { $0.when > $1.when }
        let byID = Dictionary(grouping: history, by: \.wordID)
        var keys = Set<String>()
        let unique = words.filter { !$0.key.isEmpty && !$0.meaning.isEmpty && keys.insert($0.key).inserted }
        var result = [Self]()
        switch focus {
        case .hearing:
            for pair in records.ranked.prefix(12) {
                let word = VocabularyWord(text: pair.target, meaning: pair.meaning, audioUS: pair.targetAudio, audioUK: pair.targetBritishAudio)
                result.append(Self(word: word, second: pair.wrong, pairID: pair.id, details: pair.otherGloss))
                if let other = pair.otherGloss {
                    let reverse = VocabularyWord(text: pair.wrong, meaning: other, audioUS: pair.wrongAudio, audioUK: pair.wrongBritishAudio)
                    result.append(Self(word: reverse, second: pair.target, pairID: pair.id, details: pair.meaning))
                }
            }
            var endings = [String: VocabularyWord]()
            for word in unique.prefix(1200) {
                guard let ipa = word.phoneticUS ?? WordInsight.lookup(word.key).i else { continue }
                let sound = ipa.filter(\.isLetter)
                guard sound.count >= 3 else { continue }
                let suffix = String(sound.suffix(2))
                if let other = endings[suffix], let otherIPA = other.phoneticUS ?? WordInsight.lookup(other.key).i,
                   otherIPA.filter(\.isLetter) != sound {
                    result.append(Self(word: word, second: other.text, details: other.studyMeaning))
                }
                endings[suffix] = word
                if result.count >= 24 { break }
            }
            result.shuffle()
        case .frequent:
            let ordered = unique.compactMap { word -> (VocabularyWord, Int)? in
                guard let count = WordInsight.lookup(word.key).c?.reduce(0, +), count > 0 else { return nil }
                return (word, count)
            }.sorted { $0.1 > $1.1 }
            result = ordered.prefix(20).map { Self(word: $0.0, details: WordInsight.lookup($0.0.key).sample) }
        case .synonyms, .phrases:
            for word in unique.shuffled() {
                let entry = WordInsight.lookup(word.key)
                if focus == .phrases, let phrases = entry.p, !phrases.isEmpty {
                    result.append(Self(word: word, details: phrases.joined(separator: "\n")))
                } else if focus == .synonyms, let synonym = entry.s?.first(where: {
                    WordSource.lookup($0)?.zh != nil && VocabularyWord.normalized($0) != word.key
                }) {
                    var examples: [String] = []
                    if let sentence = WordSource.lookup(word.key)?.usage(for: word.studyMeaning) {
                        examples.append("WordNet · " + sentence)
                    }
                    let other = WordSource.lookup(synonym)
                    if let gloss = other?.zh { examples.append("ECDICT · " + synonym + "\n" + gloss) }
                    if let sentence = other?.use { examples.append("WordNet · " + sentence) }
                    result.append(Self(word: word, second: synonym, details: examples.joined(separator: "\n")))
                }
                if result.count == 20 { break }
            }
        case .reverse: result = unique.shuffled().prefix(20).map { Self(word: $0) }
        default:
            let index = Dictionary(words.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var used = Set<UUID>()
            for row in history {
                guard let word = index[row.wordID], word.key == row.wordKey, !used.contains(row.wordID) else { continue }
                let include: Bool
                switch focus {
                case .hesitate: include = row.hesitant && !row.guessed
                case .guess: include = row.guessed
                case .evening:
                    include = Calendar.current.isDate(row.when, inSameDayAs: now) && (!row.correct || row.hesitant || row.guessed)
                case .risk:
                    let first = (byID[row.wordID] ?? []).filter(\.first).prefix(3)
                    include = first.filter { !$0.independent || $0.hesitant }.count >= 2
                default: include = false
                }
                if include {
                    used.insert(row.wordID)
                    result.append(Self(word: word))
                    if result.count == 20 { break }
                }
            }
        }
        return Array(result.prefix(20))
    }
}

struct TargetedPractice: View {
    let words: [VocabularyWord]
    let journal: TrainingJournal
    let audio: Bool
    var body: some View {
        List {
            Section {
                ForEach(DrillFocus.allCases) { focus in
                    NavigationLink {
                        DrillSession(focus: focus, words: words, journal: journal, audio: audio)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(focus.rawValue).font(.headline)
                            Text(focus.hint).font(.caption).foregroundStyle(.secondary)
                        }
                    }.accessibilityIdentifier("drill." + focus.rawValue)
                }
            } header: { Text("只记入英语训练") }
            footer: { Text("按当前可用的词卡和本机记录出题。遗忘预警是复习建议，不改变账号的到期日。") }
            Section("拼写薄弱字母 · 本机") {
                let slips = journal.records.spellingSlips ?? [:]
                if slips.isEmpty { Text("暂无可定位的拼写错误") }
                ForEach(slips.keys.sorted { slips[$0, default: 0] > slips[$1, default: 0] }, id: \.self) { key in
                    LabeledContent(key, value: "\(slips[key, default: 0]) 次")
                }
            }
        }.navigationTitle("专项强化")
    }
}

private struct DrillSession: View {
    let focus: DrillFocus
    let words: [VocabularyWord]
    let journal: TrainingJournal
    let audio: Bool
    @State private var deck: [DrillItem]?
    @State private var index = 0
    @State private var revealed = false
    @State private var result: Bool?
    @State private var score = 0
    @State private var targets = [String]()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            if focus == .hearing && !audio {
                Text("请先开启练习读音和手动播放。")
            } else if let deck {
                if deck.isEmpty {
                    ContentUnavailableView("暂无匹配的词", systemImage: "books.vertical", description: Text(focus.hint))
                } else if deck.indices.contains(index) {
                    let item = deck[index]
                    Section("第 \(index + 1) / \(deck.count) 题") {
                        question(item)
                    }
                    if revealed {
                        Section("对照答案") {
                            Text(item.word.text).font(.title2.bold())
                            Text(item.word.studyMeaning)
                            if let other = item.second { Text(other).bold() }
                            if let detail = item.details { Text(detail) }
                            if let example = item.word.example { ReadAlong(sentence: example, playable: audio) }
                            if audio {
                                Button("朗读原词") { WordSpeech.shared.sayWord(item.word) }
                                if let other = item.second { Button("朗读对照词") { WordSpeech.shared.say(other) } }
                            }
                        }
                        if let result {
                            Text(result ? "答对了" : "再听一次，留意读音差异")
                            Button("继续") { next() }
                        } else {
                            Button("想起来了") { log(item, true); next() }.accessibilityIdentifier("drill.yes")
                            Button("还要再练") { log(item, false); next() }
                        }
                    }
                } else {
                    Label("本轮答对 \(score) / \(deck.count)", systemImage: "checkmark.circle")
                    Text("仅计入本机专项训练")
                }
            } else { ProgressView("整理词卡…") }
        }
        .navigationTitle(focus.rawValue)
        .task {
            guard deck == nil else { return }
            let records = journal.records
            let cards = await Task.detached(priority: .userInitiated) { [focus, words] in
                DrillItem.build(focus, words: words, records: records)
            }.value
            guard !Task.isCancelled else { return }
            deck = cards
            prepare()
        }
        .onDisappear { WordSpeech.shared.stop() }
        .onChange(of: phase) { _, value in if value != .active { WordSpeech.shared.stop() } }
    }

    @ViewBuilder private func question(_ item: DrillItem) -> some View {
        if focus == .hearing {
            Button("播放发音", systemImage: "speaker.wave.2") { WordSpeech.shared.sayWord(item.word) }
            ForEach(targets, id: \.self) { answer in
                Button(answer) {
                    guard !revealed else { return }
                    let correct = answer == item.word.text
                    result = correct
                    revealed = true
                    log(item, correct)
                }.disabled(revealed)
            }
        } else {
            if focus == .synonyms || focus == .phrases {
                Text([item.word.text, item.second].compactMap { $0 }.joined(separator: " / ")).font(.title.bold())
            } else { Text(item.word.studyMeaning).font(.title2.bold()) }
            if !revealed {
                Button("显示答案") { revealed = true }.accessibilityIdentifier("drill.show")
            }
        }
    }

    private func log(_ item: DrillItem, _ correct: Bool) {
        journal.log(focus.rawValue, correct: correct ? 1 : 0, count: 1, pair: item.pairID)
        if correct { score += 1 }
    }

    private func prepare() {
        guard let deck, deck.indices.contains(index), focus == .hearing, audio else { return }
        let item = deck[index]
        targets = [item.word.text, item.second].compactMap { $0 }.shuffled()
        if phase == .active { WordSpeech.shared.sayWord(item.word) }
    }

    private func next() {
        WordSpeech.shared.stop()
        index += 1
        revealed = false
        result = nil
        prepare()
    }
}
