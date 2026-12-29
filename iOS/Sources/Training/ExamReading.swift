import SwiftUI
import UniformTypeIdentifiers

enum ExamClock {
    static func left(deadline: Date, now: Date) -> Int {
        Int(ceil(min(2100, max(0, deadline.timeIntervalSince(now)))))
    }
}

struct ExamPaper: Identifiable, Sendable {
    let band: String
    let code: String
    var id: String { band + "-" + code }
    var title: String {
        let parts = code.split(separator: "-")
        return "\(parts[0]) 年 \(parts[1]) 月 · 第 \(parts[2]) 套"
    }
    static let revision = "3e3887de4ebc797c0ed812f304b4f8fb04b191ac"
    static let source = URL(string: "https://github.com/anonymous99-Rise/exam-quiz/tree/" + revision)!
    static let catalog = [
        "cet4": ["2018-06-2", "2018-06-1", "2017-12-3", "2017-12-2", "2016-06-3", "2016-06-1"],
        "cet6": ["2024-12-3", "2024-06-2", "2023-12-3", "2023-12-2", "2023-06-2", "2023-06-1", "2023-03-1"]
    ]
    var address: URL {
        URL(string: "https://raw.githubusercontent.com/anonymous99-Rise/exam-quiz/\(Self.revision)/content/\(band)/papers/\(code).json")!
    }
    private var cache: URL {
        URL.cachesDirectory.appending(path: "Reading-" + String(Self.revision.prefix(8)) + "-" + id + ".json")
    }
    enum Section: String, CaseIterable {
        case cloze, matching, reading
        var name: String {
            switch self {
            case .cloze: "选词填空"
            case .matching: "段落匹配"
            case .reading: "仔细阅读"
            }
        }
        var first: Int {
            switch self {
            case .cloze: 26
            case .matching: 36
            case .reading: 46
            }
        }
    }
    struct Option: Identifiable, Sendable {
        let id, text: String
    }
    struct Item: Identifiable, Sendable {
        let id: Int
        let passage, prompt, answer, note: String
        let choices: [Option]
    }
    typealias Parts = [Section: [Item]]

    func parse(_ data: Data) throws -> Parts {
        typealias Object = [String: Any]
        let invalid = URLError(.cannotParseResponse)
        guard data.count <= 8_000_000,
              let root = try JSONSerialization.jsonObject(with: data) as? Object,
              root["id"] as? String == code, root["examId"] as? String == band,
              let articles = root["passages"] as? [String: Object],
              let all = root["questions"] as? [Object] else { throw invalid }
        var result: Parts = [:]
        for q in all {
            guard let name = q["sectionId"] as? String, let section = Section(rawValue: name) else { continue }
            guard let n = q["no"] as? Int, let ref = q["passageId"] as? String,
                  let raw = articles[ref]?["raw"] as? String, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let stem = q["stem"] as? String, !stem.isEmpty, let key = q["answer"] as? String else { throw invalid }
            let options: [Option]
            if section == .matching {
                options = (q["paraOptions"] as? [String] ?? []).map { Option(id: $0, text: "第 \($0) 段") }
            } else {
                options = try (q["options"] as? [Object] ?? []).map { obj in
                    guard let label = obj["label"] as? String, let text = obj["text"] as? String,
                          !text.isEmpty else { throw invalid }
                    return Option(id: label, text: text)
                }
            }
            let labels = Set(options.map(\.id))
            guard labels.count == options.count, (2...26).contains(options.count), labels.contains(key) else { throw invalid }
            let analysis = (q["analysis"] as? [Object] ?? []).compactMap { $0["text"] as? String }
            result[section, default: []].append(Item(id: n, passage: raw, prompt: stem, answer: key,
                                                     note: analysis.joined(separator: "\n\n"), choices: options))
        }
        for section in Section.allCases {
            let questions = (result[section] ?? []).sorted { $0.id < $1.id }
            guard questions.map(\.id) == Array(section.first..<(section.first + 10)) else { throw invalid }
            result[section] = questions
        }
        return result
    }

    func load(importing file: URL? = nil) async throws -> Parts {
        let bytes: Data
        if let file {
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            let length = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
            guard length <= 8_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
            bytes = try Data(contentsOf: file)
        } else {
            if let saved = try? Data(contentsOf: cache), let result = try? parse(saved) { return result }
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            let (remote, response) = try await session.data(for: URLRequest(url: address, timeoutInterval: 18))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            bytes = remote
        }
        try Task.checkCancellation()
        let result = try parse(bytes)
        try? bytes.write(to: cache, options: .atomic)
        return result
    }
}

struct ExamReadingList: View {
    let journal: TrainingJournal
    @State private var band: String
    @Environment(\.pocketFull) private var handheld
    @State private var chosenPaper: String?
    init(journal: TrainingJournal, band: String = "cet4") {
        self.journal = journal
        _band = State(initialValue: band)
    }
    var body: some View {
        if handheld {
            let papers = (ExamPaper.catalog[band] ?? []).map { code in
                PocketRow(ExamPaper(band: band, code: code).title, "doc.text", id: "exam.paper." + code) {
                    chosenPaper = code
                }
            }
            let change = PocketRow("切换级别", "arrow.left.arrow.right",
                                   detail: band == "cet4" ? "四级" : "六级", id: "exam.band") {
                band = band == "cet4" ? "cet6" : "cet4"
            }
            PocketMenu(title: "", rows: [change] + papers) {
                Link("第三方整理 · 可能有校对误差 · 查看来源", destination: ExamPaper.source)
                    .font(.footnote).padding(.vertical, 4)
            }
            .navigationTitle("真题阅读")
            .navigationDestination(item: $chosenPaper) { code in
                PaperSections(paper: ExamPaper(band: band, code: code), journal: journal)
            }
        } else {
            standardList
        }
    }

    private var standardList: some View {
        List {
            Picker("级别", selection: $band) {
                Text("英语四级").tag("cet4")
                Text("英语六级").tag("cet6")
            }.pickerStyle(.segmented)
            Section {
                ForEach(ExamPaper.catalog[band] ?? [], id: \.self) { code in
                    let paper = ExamPaper(band: band, code: code)
                    NavigationLink(paper.title) { PaperSections(paper: paper, journal: journal) }
                }
            } header: { Text("每套 30 题 · 选词填空、段落匹配、仔细阅读") }
            footer: { Text("试题和参考答案来自第三方整理，可能有扫描或校对误差。首次打开从 GitHub 下载，缓存后可离线用。") }
            Link("查看来源 · exam-quiz", destination: ExamPaper.source)
        }.navigationTitle("真题阅读")
    }
}

private struct PaperSections: View {
    let paper: ExamPaper
    let journal: TrainingJournal
    @State private var loaded: ExamPaper.Parts = [:]
    @State private var failure: String?
    @State private var importing = false
    @State private var attempt = UUID()
    @State private var file: URL?
    @Environment(\.pocketFull) private var handheld
    @State private var exercise: String?

    private var modes: [PocketRow] {
        let timed = PocketRow("限时模拟", "timer", detail: "35 分钟 · 30 题", id: "exam.timed") { exercise = "timed" }
        return [timed] + ExamPaper.Section.allCases.map { section in
            PocketRow(section.name, "doc.text.magnifyingglass", detail: "10 题", id: "exam." + section.rawValue) {
                exercise = section.rawValue
            }
        }
    }
    var body: some View {
        Group {
            if handheld && !loaded.isEmpty {
                PocketMenu(title: "", rows: modes)
                    .navigationDestination(item: $exercise) { item in
                        if let section = ExamPaper.Section(rawValue: item), let questions = loaded[section] {
                            ExamExercise(section: section, questions: questions, journal: journal)
                        } else {
                            ExamExercise(section: .cloze, questions: ExamPaper.Section.allCases.flatMap { loaded[$0] ?? [] },
                                         journal: journal, timed: true)
                        }
                    }
            } else {
                standardSections
            }
        }
        .navigationTitle(paper.title).navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            if let url = try? result.get() { file = url; attempt = UUID() }
        }
        .task(id: attempt) {
            guard loaded.isEmpty else { return }
            failure = nil
            do { loaded = try await paper.load(importing: file) }
            catch {
                if !Task.isCancelled {
                    failure = file == nil ? "试卷暂时不可用。可重试或导入原站的同一份 JSON 文件。" : "文件不匹配，或阅读题、答案不完整。"
                }
            }
        }
    }

    private var standardSections: some View {
        List {
            if let failure {
                Text(failure)
                Button("重新下载") { file = nil; attempt = UUID() }
                Button("导入该卷 JSON") { importing = true }
                Link("在浏览器打开对应文件", destination: paper.address)
            } else if loaded.isEmpty {
                ProgressView("正在读取试卷")
            } else {
                NavigationLink {
                    ExamExercise(section: .cloze, questions: ExamPaper.Section.allCases.flatMap { loaded[$0] ?? [] },
                                 journal: journal, timed: true)
                } label: {
                    Label("35 分钟限时模拟 · 30 题", systemImage: "timer")
                }.accessibilityIdentifier("exam.timed")
                ForEach(ExamPaper.Section.allCases, id: \.rawValue) { group in
                    if let questions = loaded[group] {
                        NavigationLink("\(group.name) · \(questions.count) 题") {
                            ExamExercise(section: group, questions: questions, journal: journal)
                        }
                    }
                }
            }
        }
    }
}

private struct ExamExercise: View {
    let section: ExamPaper.Section
    let questions: [ExamPaper.Item]
    let journal: TrainingJournal
    var timed = false
    @State private var deadline: Date?
    @State private var timeLeft = 2100
    @State private var offset = 0
    @State private var answers: [Int: String] = [:]
    @State private var submitted = false
    @State private var showText = false
    @State private var focus = 0
    @Environment(\.pocketFull) private var handheld
    @Environment(\.pocketInk) private var ink
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pocketQuickSettings) private var settings
    private var correct: Int { questions.filter { answers[$0.id] == $0.answer }.count }

    private func submit() {
        guard !submitted else { return }
        submitted = true
        if handheld { PocketFX.play(.finish) }
        showText = false
        journal.log(timed ? "真题阅读限时模考" : "真题 · " + section.name, correct: correct, count: questions.count)
        offset = questions.firstIndex { answers[$0.id] != $0.answer } ?? 0
    }
    private func tick() {
        guard timed, !submitted, let deadline else { return }
        timeLeft = ExamClock.left(deadline: deadline, now: .now)
        if timeLeft == 0 { submit() }
    }

    private func choose(_ choice: ExamPaper.Option, question: Int) {
        tick()
        guard !submitted, questions[offset].id == question else { return }
        answers[question] = choice.id
        if handheld { PocketFX.play(.confirm) }
    }

    private func handle(_ key: PocketKey) {
        guard !showText else { return }
        let q = questions[offset]
        switch key {
        case .up, .down:
            focus = PocketSelection.step(focus, by: key == .up ? -1 : 1, count: q.choices.count)
            PocketFX.play(.move)
        case .left, .right:
            offset = min(questions.count - 1, max(0, offset + (key == .left ? -1 : 1)))
        case .confirm:
            guard q.choices.indices.contains(focus), !submitted else { return }
            choose(q.choices[focus], question: q.id)
        case .speak: showText = true
        case .settings: settings()
        case .back: dismiss()
        }
    }

    private func answerSheet(_ q: ExamPaper.Item) -> some View {
        List {
            Section {
                if submitted {
                    Text("答对 \(correct) / \(questions.count) 题").font(.headline)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5)) {
                    ForEach(questions.indices, id: \.self) { i in
                        let item = questions[i]
                        let value = answers[item.id]
                        let color: Color = submitted ? (value == item.answer ? .green : .red) : .accentColor
                        Button { offset = i } label: {
                            Text("\(item.id) \(value ?? "·")").font(.subheadline.monospacedDigit())
                                .foregroundStyle(i == offset ? Color.white : color)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(color.opacity(i == offset ? 1 : 0.09), in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain)
                    }
                }
                Button("阅读原文", systemImage: "doc.text") { showText = true }
            }
            Section {
                if handheld {
                    Text("上下选项 · 蓝键确认 · 左右换题").font(.caption).foregroundStyle(ink)
                }
                Text("\(q.id). \(q.prompt)").font(.headline).textSelection(.enabled).id("exam.stem")
                if submitted {
                    Text("你的答案 \(answers[q.id] ?? "–")    参考答案 \(q.answer)").bold()
                    if !q.note.isEmpty { Text(q.note).font(.callout).foregroundStyle(.secondary) }
                }
                ForEach(q.choices.indices, id: \.self) { i in
                    let choice = q.choices[i]
                    let chosen = answers[q.id] == choice.id
                    Button {
                        focus = i
                        choose(choice, question: q.id)
                    } label: {
                        HStack {
                            if handheld {
                                Image(systemName: "arrowtriangle.right.fill").font(.caption)
                                    .opacity(focus == i ? 1 : 0)
                            }
                            Image(systemName: chosen ? "largecircle.fill.circle" : "circle")
                            Text((timed ? (36...45).contains(q.id) : section == .matching) ? choice.text : "\(choice.id)   \(choice.text)")
                        }.foregroundStyle(submitted && q.answer == choice.id ? Color.green : Color.primary)
                    }.disabled(submitted).id("exam.answer.\(i)")
                }
            }
        }
    }

    var body: some View {
        let q = questions[offset]
        ScrollViewReader { proxy in
            answerSheet(q)
                .onChange(of: offset) { _, _ in
                    guard handheld else { return }
                    focus = q.choices.firstIndex { $0.id == answers[q.id] } ?? 0
                    proxy.scrollTo("exam.stem", anchor: .top)
                }
                .onChange(of: focus) { _, new in
                    if handheld { proxy.scrollTo("exam.answer.\(new)") }
                }
        }
        .arcadeControls(expanded: true, handle)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("上一题") { offset -= 1 }.disabled(offset == 0)
                Spacer()
                if submitted {
                    Button("重练") {
                        answers = [:]; submitted = false; offset = 0
                        deadline = Date.now.addingTimeInterval(2100); timeLeft = 2100
                    }
                } else {
                    Button("交卷 \(answers.count)/\(questions.count)") {
                        submit()
                    }.disabled(!timed && answers.count != questions.count)
                }
                Spacer()
                Button("下一题") { offset += 1 }.disabled(offset + 1 == questions.count)
            }.buttonStyle(.glass).padding()
        }
        .navigationTitle(timed ? (submitted ? "阅读模考结果" : "剩余 " + ListeningLoop.timeLabel(Double(timeLeft))) : section.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: submitted) {
            guard timed, !submitted else { return }
            if deadline == nil { deadline = Date.now.addingTimeInterval(2100) }
            while !Task.isCancelled && !submitted {
                tick()
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
        }
        .sheet(isPresented: $showText) {
            NavigationStack {
                ScrollView {
                    Text(q.passage).font(.system(.body, design: .serif)).lineSpacing(5).padding().textSelection(.enabled)
                }.navigationTitle("第 \(q.id) 题原文").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("继续答题") { showText = false } }
            }.presentationDetents([.medium, .large])
        }
    }
}
