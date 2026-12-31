import SwiftUI
import NaturalLanguage

struct WordShelves: View {
    let word: VocabularyWord
    let journal: TrainingJournal
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("选择收藏词本") {
                    let names = Set((journal.records.shelves ?? [:]).keys).union(["四级", "六级", "易混词"])
                    ForEach(names.sorted(), id: \.self) { title in
                        Button {
                            save(title)
                        } label: {
                            HStack {
                                Text(title)
                                Spacer()
                                if journal.records.shelves?[title]?.contains(word.key) == true {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                Section("新词本") {
                    TextField("输入名称", text: $name)
                    Button("新建并收藏") { save(name) }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("在「词库 → 重点词本」按词本筛选。").font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle(word.text)
            .toolbar { Button("取消") { dismiss() } }
        }
    }
    private func save(_ title: String) {
        journal.update { $0.addToShelf(word, name: title) }
        dismiss()
    }
}

struct HistoryRows: View {
    @Environment(\.studyFonts) private var fonts
    let word: VocabularyWord
    let journal: TrainingJournal
    var body: some View {
        let rows = journal.insights.rounds.values.joined().filter {
            $0.wordID == word.id && $0.wordKey == word.key
        }.sorted { $0.when < $1.when }
        if let first = rows.first {
            Section {
                LabeledContent("首次记录", value: first.when.formatted(date: .numeric, time: .omitted))
                LabeledContent("首次答对率", value: GroupReport(rows).firstAccuracy.map { "\($0)%" } ?? "—")
                LabeledContent("复习首答 / 错误", value: "\(rows.filter { $0.mode == .review && $0.first }.count) / \(rows.filter { !$0.correct }.count)")
                DisclosureGroup("全部作答 · \(rows.count)") {
                    ForEach(Array(rows.reversed().enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 3) {
                            let kind = row.first ? "首答" : (row.correction == true ? "订正" : "再次作答")
                            let mark = row.guessed ? "蒙对" : (row.correct ? "答对" : "答错")
                            fonts.mixed("\(kind) · \(mark) " + (row.mistaken ?? ""), size: 17, original: .body, relativeTo: .body)
                            Text(row.when.formatted() + (row.reason.map { " · 可能是" + $0 } ?? ""))
                                .font(fonts.insightCaption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { Text("熟练度档案 · 本机").font(fonts.insightHeader) }
        }
    }
}

struct Derivation: View {
    @Environment(\.studyFonts) private var fonts
    let word: VocabularyWord
    @Environment(\.studyAppearance) private var theme
    var body: some View {
        if let parts = WordSource.roots[word.key], parts.count == 3, parts.joined() == word.key {
            HStack(spacing: 8) {
                ForEach(parts.indices, id: \.self) { i in
                    if !parts[i].isEmpty {
                        let ink: Color = [theme.accent, .teal, .orange][i]
                        VStack(spacing: 4) {
                            Text(parts[i]).font(fonts.english(17, .headline, weight: .semibold, relativeTo: .headline))
                                .minimumScaleFactor(0.7)
                            Text(["前缀", "词基", "后缀"][i]).font(fonts.insightCaption)
                        }
                        .padding(10).background(ink.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }.accessibilityIdentifier("insight.derived")
            NavigationLink("探索同词基与词缀") {
                FamilyNode(term: word.key, playable: false)
            }
            fonts.mixed("MorphyNet · 英语维基词典派生关系。仅标注有记录的构词成分。",
                        size: 12, original: .caption, relativeTo: .caption).foregroundStyle(.secondary)
        }
    }
}

struct ContrastDetails: View {
    @Environment(\.studyFonts) private var fonts
    let pair: Confusion
    let journal: TrainingJournal
    let playable: Bool
    @State private var reverse = false
    var body: some View {
        let current = journal.records.pairs[pair.id] ?? pair
        Section {
            ContrastPanel(pair: current, audio: playable)
            if let reason = pair.reason {
                fonts.mixed("可能的错因 · " + reason, size: 15, original: .subheadline, relativeTo: .subheadline)
            }
            if current.mistakes > 1 {
                Label("这对词已混淆 \(current.mistakes) 次", systemImage: "arrow.triangle.2.circlepath")
                    .font(fonts.chinese(15, .subheadline.weight(.medium), relativeTo: .subheadline))
            } else { Text("累计误选 1 次").font(fonts.chinese(15, .subheadline, relativeTo: .subheadline)) }
            if let date = current.previousMiss { Text("上次误选 " + date.formatted()).font(fonts.insightCaption) }
            Button(current.pinned == true ? "已加入强化 · 取消优先" : "加入专项辨析训练") {
                journal.update { records in records.pairs[pair.id]?.pinned = current.pinned != true }
            }.accessibilityIdentifier("pair.priority")
            NavigationLink("立即双向练习") {
                ConfusionSession(queue: [current, current], journal: journal)
            }
        } header: { Text("易混词辨析 · 本机").font(fonts.insightHeader) }
        Section {
            Button("交换顺序", systemImage: "arrow.up.arrow.down") { reverse.toggle() }
            context(reverse ? pair.wrong : pair.target)
            context(reverse ? pair.target : pair.wrong)
        } header: { Text("对照用法").font(fonts.insightHeader) }
        footer: { Text("保留原题释义。词卡例句优先，WordNet 补充用例与本题可能属于不同义项。") }
    }

    private func context(_ word: String) -> some View {
        let entry = WordInsight.lookup(word)
        let source = WordSource.lookup(word)
        return VStack(alignment: .leading, spacing: 6) {
            Text(word).font(fonts.english(17, .headline, weight: .semibold, relativeTo: .headline))
            let original = VocabularyWord.normalized(pair.target) == VocabularyWord.normalized(word)
            let gloss = original ? pair.meaning : pair.otherGloss
            if let gloss { fonts.mixed(gloss, size: 17, original: .body, relativeTo: .body).foregroundStyle(.secondary) }
            if let phrases = entry.p {
                Text("学习词典 · 常用搭配").font(fonts.insightCaption).foregroundStyle(.secondary)
                fonts.mixed(phrases.prefix(2).joined(separator: "\n"), size: 15, original: .subheadline, relativeTo: .subheadline)
            }
            if original, let sentence = pair.targetExample, !sentence.isEmpty {
                Text("本题词卡例句").font(fonts.insightCaption).foregroundStyle(.secondary)
                ReadAlong(sentence: sentence, playable: playable)
            } else if let gloss, let example = source?.usage(for: gloss) {
                fonts.mixed("WordNet · 其他语境", size: 12, original: .caption, relativeTo: .caption).foregroundStyle(.secondary)
                ReadAlong(sentence: example, playable: playable)
            } else if entry.p == nil {
                Text("暂无可核对的用例").foregroundStyle(.secondary)
            }
        }
    }
}

struct PaperExamples: View {
    @Environment(\.studyFonts) private var fonts
    let word: String
    let playable: Bool
    @State private var hits = [String: String]()
    @State private var searched = 0
    @State private var running = false
    @State private var started = false
    @State private var failed = 0

    var body: some View {
        Section {
            Button(running ? "停止检索" : (started ? "重新检索" : "查找真题语境")) { running.toggle() }
            if started {
                Text("已检索 \(searched) 套 · 未能读取 \(failed) 套").font(fonts.insightCaption).foregroundStyle(.secondary)
                if !running && hits.isEmpty { Text("已读卷中未找到此词形").foregroundStyle(.secondary) }
                ForEach(hits.keys.sorted(), id: \.self) { id in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(id).font(fonts.insightCaption).foregroundStyle(.secondary)
                        ReadAlong(sentence: hits[id] ?? "", playable: playable)
                    }
                }
            }
            Link("材料出处 · exam-quiz", destination: ExamPaper.source)
        } header: { Text("四六级阅读").font(fonts.insightHeader) }
        footer: { Text("按原词形检索第三方整理的试卷。首次需联网下载，仅读取试卷，无需上传查询词。每卷显示一处，最多四处。") }
        .task(id: running) {
            guard running else { return }
            hits = [:]; searched = 0; failed = 0; started = true
            for level in ["cet4","cet6"] {
                for code in ExamPaper.catalog[level] ?? [] {
                    guard !Task.isCancelled, running else { return }
                    let paper = ExamPaper(band: level, code: code)
                    do {
                        let sections = try await paper.load()
                        try Task.checkCancellation()
                        searched += 1
                        let passages = (sections[.reading] ?? []) + (sections[.matching] ?? [])
                        if let example = Self.find(word, in: passages.map(\.passage)) {
                            hits[paper.id] = example
                        }
                        if hits.count >= 4 { running = false; return }
                    } catch { if !Task.isCancelled { failed += 1 } }
                }
            }
            if !Task.isCancelled { running = false }
        }
    }

    static func find(_ word: String, in passages: [String]) -> String? {
        guard !word.isEmpty else { return nil }
        let regex = "(?i)(?<![a-z])" + NSRegularExpression.escapedPattern(for: word) + "(?![a-z])"
        let tokenizer = NLTokenizer(unit: .sentence)
        var seen = Set<String>()
        for text in passages where seen.insert(text).inserted {
            guard let range = text.range(of: regex, options: .regularExpression) else { continue }
            tokenizer.string = text
            tokenizer.setLanguage(.english)
            let sentence = text[tokenizer.tokenRange(at: range.lowerBound)].trimmingCharacters(in: .whitespacesAndNewlines)
            if sentence.count <= 500, sentence.count > word.count { return sentence }
        }
        return nil
    }
}
