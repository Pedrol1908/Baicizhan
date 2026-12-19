import SwiftUI

struct ExamCoach: View {
    let store: StudyStore
    let profile: ReadingProfile
    let words: [VocabularyWord]
    @AppStorage("study.examGoal") private var exam = ""
    @State private var band = 4
    @State private var coverage = [PaperIndex.Coverage]()
    @State private var search = ""
    @State private var dateEditor = false
    @State private var ready = false
    @State private var priority = [VocabularyWord]()
    @State private var selectedDay = 1
    @State private var initialized = false
    @Environment(\.studyAppearance) private var theme

    static func day(for exam: Date, at now: Date, calendar: Calendar = .current) -> Int? {
        let left = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: exam)).day ?? -1
        return (1...30).contains(left) ? 31 - left : nil
    }

    static func tasks(_ day: Int) -> [String] {
        switch day {
        case 1...10: ["查漏补缺 · 回忆薄弱词", "精听 3 句，标记连读", "完成 1 组仔细阅读"]
        case 11...20: ["听写 5 个易忘词", "限时完成 1 组段落匹配", "完成每日翻译并检查搭配"]
        case 21...27: ["35 分钟模拟阅读", "重听 3 个易错句", "回顾错题与写作替换词"]
        default: ["回顾近三天失误", "轻量精听 5 分钟", "复盘常用表达，保证休息"]
        }
    }

    private var daily: [VocabularyWord] {
        guard !priority.isEmpty else { return [] }
        let size = min(10, priority.count)
        let start = ((selectedDay - 1) * size) % priority.count
        return (0..<size).map { priority[(start + $0) % priority.count] }
    }

    private var scope: String { "sprint.\(band).\(exam).\(selectedDay)." }

    var body: some View {
        List {
            Picker("目标", selection: $band) {
                Text("四级").tag(4)
                Text("六级").tag(6)
            }.pickerStyle(.segmented)
            Section {
                Button { dateEditor = true } label: {
                    Label(ExamGoal.read(exam)?.caption(.now) ?? "设置考试日期", systemImage: "calendar")
                }
                Stepper("第 \(selectedDay) 天 · 共 30 天", value: $selectedDay, in: 1...30)
                let tasks = Self.tasks(selectedDay)
                ForEach(tasks.indices, id: \.self) { index in
                    let key = scope + String(index)
                    let done = store.training.records.sprintChecks?.contains(key) == true
                    Button {
                        store.training.update(backgroundSave: true) { log in
                            var checks = log.sprintChecks ?? []
                            if done { checks.remove(key) } else { checks.insert(key) }
                            log.sprintChecks = checks
                        }
                    } label: {
                        Label(tasks[index], systemImage: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? theme.accent : theme.ink)
                    }.buttonStyle(.borderless)
                }
                if !daily.isEmpty {
                    RecallButton(title: "当天冲刺词", words: daily, pronunciation: store.state.allowsReplay, identifier: "sprint.daily")
                }
                NavigationLink("真题阅读与限时模考") { ExamReadingList(journal: store.training, band: band == 4 ? "cet4" : "cet6") }
                NavigationLink("每日翻译") { DailyTranslation(journal: store.training, band: band) }
                NavigationLink("写作替换词") { WritingAlternatives() }
            } header: { Text("考前 30 天") }
            footer: { Text("考试前第 30 天为第 1 天。未进入冲刺期时可自由预习。打勾仅标记本机计划。") }
            Section {
                if !ready { ProgressView() }
                else if priority.isEmpty { Text("当前词库暂无匹配项，可先载入目标词书。") }
                else {
                    let urgent = Array(priority.prefix(20))
                    RecallButton(title: "考前抢救", words: urgent, pronunciation: store.state.allowsReplay, identifier: "sprint.urgent")
                    ForEach(urgent) { word in
                        NavigationLink { SingleWordAnalysis(word: word, journal: store.training) } label: {
                            VStack(alignment: .leading) {
                                Text(word.text).font(.headline)
                                Text(WordInsight.lookup(word.key).sample).foregroundStyle(.secondary).font(.caption)
                            }
                        }
                    }
                }
            } header: { Text("考前抢救 · 最多 20 词") }
            footer: { Text("结合目标级别样本频次、本机回忆概率、跨天遗忘和拼写失误。无记录时按待验证处理。") }
            Section {
                TextField("查历年出现记录", text: $search).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    NavigationLink("查看 \(search) 的卷次") { List { PaperHistory(key: search) }.navigationTitle(search) }
                }
                ForEach(coverage.filter { $0.id.hasPrefix("\(band)-") }) { row in
                    NavigationLink {
                        PaperCoverageDetails(row: row, profile: profile)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            LabeledContent(PaperIndex.name(row.id), value: "\(row.percent)%")
                            ProgressView(value: Double(row.known), total: Double(max(1, row.total)))
                            Text("\(row.known)/\(row.total) 个词形 · 按词次 \(row.tokenPercent)%").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { Text("历年真题词汇覆盖率") }
            footer: { Text("只统计段落匹配和仔细阅读。已核对的已学词匹配不同词形，未核对的词保留在分母中。样本为四级 6 套、六级 20 套。") }
        }
        .navigationTitle("四六级冲刺")
        .toolbar(.hidden, for: .tabBar)
        .sheet(isPresented: $dateEditor) { EditHome() }
        .onChange(of: exam, initial: true) { _, value in
            if let goal = ExamGoal.read(value) {
                band = goal.level == "六级" ? 6 : 4
                selectedDay = Self.day(for: goal.date, at: .now) ?? 1
            }
            initialized = true
        }
        .task(id: "\(band)-\(initialized)-\(words.count)-\(profile.statuses.count)") {
            guard initialized else { return }
            ready = false
            priority = []
            let records = store.training.records, source = words, level = band, reader = profile
            let result = await Task.detached(priority: .userInitiated) {
                (SprintPlan.priorities(words: source, records: records, band: level), PaperIndex.coverage(reader))
            }.value
            if !Task.isCancelled { priority = result.0; coverage = result.1; ready = true }
        }
    }
}

private struct PaperCoverageDetails: View {
    let row: PaperIndex.Coverage
    let profile: ReadingProfile
    @State private var onlyGaps = true
    var body: some View {
        let table = PaperIndex.counts[row.id] ?? [:]
        List {
            LabeledContent("已学词形", value: "\(row.known) / \(row.total)")
            LabeledContent("覆盖词次", value: "\(row.knownTokens) / \(row.tokens)")
            Toggle("只看未学及未核对", isOn: $onlyGaps)
            let keys = table.keys.filter { !onlyGaps || profile.status($0).rawValue < ReadingStatus.learning.rawValue }
            ForEach(keys.sorted(by: { (table[$0] ?? 0) > (table[$1] ?? 0) }), id: \.self) { key in
                NavigationLink {
                    List {
                        if let gloss = WordSource.lookup(key)?.zh { Text(gloss) }
                        PaperHistory(key: key)
                    }.navigationTitle(key)
                } label: { LabeledContent(key, value: "\(profile.status(key).title) · \(table[key] ?? 0) 次") }
            }
        }.navigationTitle(PaperIndex.name(row.id)).navigationBarTitleDisplayMode(.inline)
    }
}
