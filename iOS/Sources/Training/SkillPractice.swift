import SwiftUI

struct SkillQuestion: Identifiable, Sendable {
    let id = UUID()
    let cue: String
    let answer: String
    let choices: [String]
    let note: String
    var listen = false

    struct Phrase {
        let english, meaning: String
        let key: String
        let frequency: Int
    }

    static func phrases(preferred: Set<String>) -> [Self] {
        var candidates = [Phrase]()
        for (key, entry) in WordInsight.entries {
            let frequency = entry.c?.reduce(0, +) ?? 0
            guard frequency > 0 else { continue }
            for pair in entry.p ?? [] {
                guard let index = pair.firstIndex(where: { !$0.isASCII && $0.isLetter }) else { continue }
                let phrase = String(pair[..<index]).trimmingCharacters(in: .whitespaces)
                let gloss = String(pair[index...]).trimmingCharacters(in: .whitespaces)
                guard phrase.contains(" "), !gloss.isEmpty else { continue }
                candidates.append(Phrase(english: phrase, meaning: gloss, key: key, frequency: frequency))
            }
        }
        candidates.sort {
            if preferred.contains($0.key) != preferred.contains($1.key) { return preferred.contains($0.key) }
            if $0.frequency != $1.frequency { return $0.frequency > $1.frequency }
            return $0.english < $1.english
        }
        var used = Set<String>()
        let deck = candidates.filter { used.insert($0.english).inserted }
        return deck.prefix(60).shuffled().prefix(10).compactMap { q in
            var options = [q.english]
            var taken = StudyMeaning.senseKeys(q.meaning)
            for other in deck.shuffled() where other.key != q.key && other.meaning != q.meaning {
                let keys = StudyMeaning.senseKeys(other.meaning)
                guard keys.isDisjoint(with: taken) else { continue }
                options.append(other.english)
                taken.formUnion(keys)
                if options.count == 4 { break }
            }
            guard options.count == 4 else { return nil }
            return Self(cue: q.meaning, answer: q.english, choices: options.shuffled(),
                        note: "\(q.english) · \(q.meaning)\n词头 \(q.key) 在四六级阅读样本中出现 \(q.frequency) 次。")
        }
    }

    static let minimalPairs = [
        ["ship","sheep"], ["full","fool"], ["bit","beat"], ["bag","beg"], ["thin","thing"],
        ["fan","van"], ["rice","rise"], ["lose","loose"], ["bed","bad"], ["bet","bat"],
        ["pull","pool"], ["heart","hurt"], ["desk","disk"], ["price","prize"], ["coat","goat"],
        ["seat","sit"], ["wash","watch"], ["light","right"], ["cap","cab"], ["safe","save"],
        ["west","vest"], ["leak","lick"], ["pat","pet"], ["cheap","chip"], ["lock","rock"],
        ["fill","feel"], ["heel","hill"], ["sell","shell"], ["sink","think"], ["face","phase"]
    ]

    static func sounds(preferred: Set<String>) -> [Self] {
        let ranked = minimalPairs.shuffled().sorted {
            $0.contains(where: preferred.contains) && !$1.contains(where: preferred.contains)
        }
        return ranked.prefix(10).map { pair in
            let answer = pair.randomElement() ?? pair[0]
            let other = pair[0] == answer ? pair[1] : pair[0]
            return Self(cue: "听音选词", answer: answer, choices: pair.shuffled(), note: other, listen: true)
        }
    }

    static func reinforce(_ words: [VocabularyWord]) -> [Self] {
        var seen = Set<String>()
        return words.filter { seen.insert($0.key).inserted }.map { word in
            Self(cue: word.studyMeaning, answer: word.text, choices: [],
                 note: word.example ?? MemoryCue.tip(for: word))
        }
    }
}

struct SkillPractice: View {
    enum Mode: String { case phrase = "高频搭配", sound = "近音词辨析", weak = "组末薄弱词强化" }
    let mode: Mode
    let words: [VocabularyWord]
    let journal: TrainingJournal
    let playable: Bool
    @Environment(\.studyAppearance) private var theme
    @State private var questions = [SkillQuestion]()
    @State private var position = 0
    @State private var correct = 0
    @State private var ready = false
    @State private var answered: String?
    @State private var spelling = ""
    @State private var pass = 1
    @State private var mistakes = [SkillQuestion]()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if mode == .sound && !playable {
                    ContentUnavailableView("请开启手动播放", systemImage: "speaker.slash",
                        description: Text("请在学习设置中打开练习读音和手动播放。"))
                } else if !ready { ProgressView() }
                else if questions.isEmpty { ContentUnavailableView("暂无可练习的词卡", systemImage: "book") }
                else if questions.indices.contains(position) {
                    let q = questions[position]
                    Text("第 \(pass) 轮 · \(position + 1) / \(questions.count)").font(.subheadline).foregroundStyle(.secondary)
                    ProgressView(value: Double(position), total: Double(questions.count))
                    if mode == .phrase {
                        Text("根据中文选搭配 · 按词头样本频率选材").font(.footnote).foregroundStyle(.secondary)
                    }
                    Text(q.cue).font(.title2.bold()).accessibilityIdentifier("skill.cue")
                    if q.listen {
                        Button("播放读音", systemImage: "speaker.wave.2.fill") { WordSpeech.shared.say(q.answer) }
                            .buttonStyle(.glassProminent).accessibilityIdentifier("skill.play")
                    }
                    if q.choices.isEmpty {
                        TextField("拼出英文单词", text: $spelling).textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never).keyboardType(.asciiCapable).autocorrectionDisabled()
                            .onSubmit { check(q, value: spelling) }.disabled(answered != nil)
                        if answered == nil {
                            Button("核对拼写") { check(q, value: spelling) }.buttonStyle(.glassProminent)
                                .disabled(spelling.trimmingCharacters(in: .whitespaces).isEmpty)
                            Button("想不起来") { check(q, value: "…") }
                        }
                    } else {
                        ForEach(q.choices, id: \.self) { option in
                            Button { check(q, value: option) } label: {
                                HStack {
                                    Text(option).font(.headline)
                                    Spacer()
                                    if answered != nil && option == q.answer {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.correct)
                                    } else if answered == option {
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(theme.incorrect)
                                    }
                                }.padding(16).frame(minHeight: 60)
                                    .studyTile(theme, corner: 19, fallback: Color(.secondarySystemGroupedBackground))
                                    .contentShape(.rect)
                            }.buttonStyle(.plain).accessibilityIdentifier("skill.option")
                        }
                    }
                    if let answered {
                        let good = VocabularyWord.normalized(answered) == VocabularyWord.normalized(q.answer)
                        Text(good ? "答对了" : "正确答案是 \(q.answer)").font(.headline)
                            .foregroundStyle(good ? theme.correct : theme.incorrect)
                        if q.listen {
                            let pair = Confusion(id: q.id.uuidString, target: q.answer,
                                meaning: WordSource.lookup(q.answer)?.zh ?? "", wrong: q.note,
                                wrongMeaning: WordSource.lookup(q.note)?.zh)
                            MistakeWordGrid(target: q.answer, wrong: q.note, meaning: pair.meaning, otherGloss: pair.otherGloss,
                                            alternative: true)
                            PronunciationContrast(pair: pair)
                            HStack {
                                ForEach(q.choices, id: \.self) { term in
                                    Button(term, systemImage: "speaker.wave.2") { WordSpeech.shared.say(term) }.buttonStyle(.glass)
                                }
                            }
                        } else { Text(q.note).foregroundStyle(.secondary) }
                        Button(position + 1 == questions.count ? "查看结果" : "下一题") {
                            WordSpeech.shared.stop()
                            position += 1
                            self.answered = nil
                            spelling = ""
                        }.buttonStyle(.glassProminent).accessibilityIdentifier("skill.next")
                    }
                } else {
                    Text("本轮答对 \(correct) / \(questions.count)").font(.title2.bold())
                    if !mistakes.isEmpty {
                        Button("再练错题 · \(mistakes.count) 题") {
                            questions = mistakes.shuffled()
                            mistakes = []
                            pass += 1
                            position = 0
                            correct = 0
                        }.buttonStyle(.glassProminent)
                    }
                }
                Text("独立训练 · 仅在本机统计，不改变账号进度。").font(.footnote).foregroundStyle(.secondary)
            }.padding(22).frame(maxWidth: 580).frame(maxWidth: .infinity)
        }
        .navigationTitle(mode.rawValue).navigationBarTitleDisplayMode(.inline)
        .task {
            guard !ready else { return }
            let input = words, kind = mode
            let result = await Task.detached(priority: .userInitiated) { () -> [SkillQuestion] in
                let preferred = Set(input.map(\.key))
                switch kind {
                case .phrase: return SkillQuestion.phrases(preferred: preferred)
                case .sound: return SkillQuestion.sounds(preferred: preferred)
                case .weak: return SkillQuestion.reinforce(input)
                }
            }.value
            guard !Task.isCancelled else { return }
            questions = result
            ready = true
        }.onDisappear { WordSpeech.shared.stop() }
    }

    private func check(_ q: SkillQuestion, value: String) {
        guard answered == nil, questions.indices.contains(position), q.id == questions[position].id,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        answered = value
        let good = VocabularyWord.normalized(value) == VocabularyWord.normalized(q.answer)
        if good { correct += 1 } else { mistakes.append(q) }
        journal.log(mode.rawValue, correct: good ? 1 : 0, count: 1)
    }
}
