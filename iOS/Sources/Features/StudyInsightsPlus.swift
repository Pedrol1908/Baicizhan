import SwiftUI
import Charts

struct PaperHistory: View {
    let key: String
    var body: some View {
        let rows = PaperIndex.history(key)
        Section {
            if rows.isEmpty { Text("样本中未找到该词形").foregroundStyle(.secondary) }
            ForEach(rows, id: \.0) { row in
                LabeledContent(PaperIndex.name(row.0), value: "\(row.1) 次")
            }
        } header: { Text("历年阅读记录 · \(key)") }
        footer: { Text("按原词形统计 6 套四级与 20 套六级的段落匹配和仔细阅读。来源为 exam-quiz 第三方整理样本，未覆盖所有年份。") }
    }
}

struct PortraitSection: View {
    let summary: AbilitySummary
    let journal: TrainingJournal
    let date: Date
    @State private var portrait: RecallPortrait?

    private func score(_ value: SkillCount) -> String {
        value.percent.map { "\($0)% · \(value.correct)/\(value.total)" } ?? "暂无样本"
    }

    var body: some View {
        Section {
            if let p = portrait {
                LabeledContent("记忆稳定性", value: p.stability)
                LabeledContent("独立答对 / 首答", value: "\(p.independent) / \(p.count)")
                if let mean = p.mean { LabeledContent("平均反应", value: String(format: "%.2f 秒", mean)) }
                LabeledContent("被动识别", value: score(p.passive))
                LabeledContent("主动拼写", value: score(p.active))
                LabeledContent("跨天遗忘", value: "\(p.lapses) 次")
                if let last = p.recentLapse { LabeledContent("最近遗忘", value: last.formatted(date: .abbreviated, time: .omitted)) }
                if let weak = p.weakest { LabeledContent("相对薄弱", value: weak.rawValue) }
                if let common = p.frequentMistake {
                    NavigationLink { ConfusionGraph(journal: journal, first: summary.key) } label: {
                        LabeledContent("常混淆", value: common)
                    }
                }
                if let threshold = summary.memory?.crossing(0.8) {
                    LabeledContent(threshold > date ? "预计降至 80%" : "估算降至 80% 的时间",
                                   value: threshold.formatted(date: .abbreviated, time: .shortened))
                }
            } else { ProgressView() }
        } header: { Text("单词记忆画像") }
        footer: { Text("根据本机记录估算。识别题与拼写题分开计分。上个学习日独立且顺畅答对、之后另一天首答出错计一次跨天遗忘。") }
        .task(id: summary.id) {
            let records = journal.records, row = summary, now = date
            let result = await Task.detached { RecallPortrait(row, records: records, now: now) }.value
            if !Task.isCancelled { portrait = result }
        }
        PaperHistory(key: summary.key)
    }
}

struct ConfusionGraph: View {
    let journal: TrainingJournal
    var first: String?
    @State private var selected = ""
    @State private var query = ""
    @Environment(\.studyAppearance) private var theme

    var body: some View {
        let all = journal.records.pairs.values.sorted { $0.mistakes == $1.mistakes ? $0.id < $1.id : $0.mistakes > $1.mistakes }
        let center = selected.isEmpty ? (first ?? all.first?.target ?? "") : selected
        let terms = Set(all.flatMap { [$0.target,$0.wrong] }).sorted()
        let edges = all.filter { $0.target.lowercased() == center.lowercased() || $0.wrong.lowercased() == center.lowercased() }
        List {
            if all.isEmpty {
                ContentUnavailableView("暂无误选记录", systemImage: "point.3.connected.trianglepath.dotted",
                                       description: Text("新学和复习时实际误选的单词会在这里连接。"))
            } else {
                if !query.isEmpty {
                    Section("选择中心词") {
                        ForEach(terms.filter { $0.localizedCaseInsensitiveContains(query) }.prefix(12), id: \.self) { term in
                            Button(term) { selected = term; query = "" }
                        }
                    }
                }
                Section {
                    ConfusionMap(center: center, edges: Array(edges.prefix(6))) { selected = $0 }
                    ForEach(edges) { pair in
                        let neighbor = pair.target.lowercased() == center.lowercased() ? pair.wrong : pair.target
                        VStack(spacing: 10) {
                            HStack {
                                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                                    .foregroundStyle(theme.accent)
                                Button(neighbor) { selected = neighbor }.font(.headline).buttonStyle(.borderless)
                                Spacer()
                                Text("误选 \(pair.mistakes) 次").font(.caption.monospacedDigit())
                            }
                            ProgressView(value: Double(pair.mistakes), total: Double(max(1, edges.first?.mistakes ?? 1)))
                            Text(pair.distinction).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                            NavigationLink {
                                ConfusionSession(queue: [pair, pair], journal: journal)
                            } label: { Text("双向辨析练习").font(.subheadline).foregroundStyle(theme.accent) }
                        }.padding(.vertical, 5)
                    }
                } header: { Text("误选关系 · \(edges.count) 条") }
                footer: { Text("点相邻单词切换中心词。连线粗细反映真实误选次数，图中最多显示六条，每对词可单独训练。") }
                Section("其他高频误选") {
                    ForEach(all.prefix(12)) { pair in
                        Button("\(pair.target) → \(pair.wrong) · \(pair.mistakes) 次") { selected = pair.target }
                    }
                }
            }
        }.searchable(text: $query, prompt: "搜索误选过的词").navigationTitle("混淆关系图")
    }
}

private struct ConfusionMap: View {
    let center: String
    let edges: [Confusion]
    let choose: (String) -> Void
    @Environment(\.studyAppearance) private var theme

    private func position(_ index: Int, in size: CGSize) -> CGPoint {
        let angle = Double(index) / Double(max(1, edges.count)) * 2 * Double.pi - Double.pi / 2
        return CGPoint(x: size.width * (0.5 + 0.32 * cos(angle)), y: size.height * (0.5 + 0.39 * sin(angle)))
    }

    var body: some View {
        GeometryReader { box in
            let size = box.size
            let origin = CGPoint(x: size.width / 2, y: size.height / 2)
            ZStack {
                ForEach(edges.indices, id: \.self) { index in
                    let pair = edges[index]
                    let point = position(index, in: size)
                    let neighbor = pair.target.lowercased() == center.lowercased() ? pair.wrong : pair.target
                    Path { path in path.move(to: origin); path.addLine(to: point) }
                        .stroke(theme.accent.opacity(0.34), lineWidth: CGFloat(min(7, 1 + pair.mistakes)))
                        .allowsHitTesting(false)
                    Button(neighbor) { choose(neighbor) }
                        .buttonStyle(.bordered).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.6)
                        .frame(width: size.width * 0.35, height: 44).position(point)
                }
                Text(center).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                    .padding(9).foregroundStyle(.white).background(theme.solid, in: Capsule())
                    .frame(maxWidth: size.width * 0.45).position(origin)
            }
        }.frame(height: 224)
    }
}

struct LearningRhythmView: View {
    let store: StudyStore
    let account: AccountSession
    @State private var rhythm: StudyRhythm?
    @Environment(\.studyAppearance) private var theme

    var body: some View {
        List {
            if account.signedIn && !account.planIsCurrent {
                Section("复习压力") { Text("等待读取今日账号计划") }
            } else {
                let load = ReviewLoad.month(account.signedIn ? account.plan?.selection : nil,
                                            local: account.signedIn ? [] : store.state.progress.values.map(\.due), today: .now)
                Section {
                    if let peak = load.max(by: { $0.count < $1.count }), peak.count > 0 {
                        LabeledContent("最高负担", value: "\(peak.id.formatted(.dateTime.month().day())) · \(peak.count) 词")
                        Chart(load) { row in
                            BarMark(x: .value("日期", row.id, unit: .day), y: .value("词数", row.count))
                                .foregroundStyle(theme.accent.gradient)
                        }.frame(height: 155)
                        DisclosureGroup("逐日安排") {
                            ForEach(load) { row in
                                LabeledContent(row.id.formatted(.dateTime.month().day().weekday()), value: "\(row.count) 词")
                            }
                        }
                    } else { Text("当前没有已排期的待复习词") }
                } header: { Text("未来 30 天复习压力") }
                footer: { Text((account.signedIn ? "按当前官方到期日期投射。" : "依据本机到期日期。") + "今天包含逾期，不预设未来新增、再次遗忘或计划变更。") }
            }
            if let rhythm {
                Section {
                    if let best = rhythm.best {
                        Label("表现较好 · \(best.label)", systemImage: "clock.badge.checkmark").foregroundStyle(theme.accent)
                    } else { Text("至少两个时段各有 2 天且 10 条首答后再比较。").font(.subheadline) }
                    ForEach(rhythm.windows) { slot in
                        let rate = slot.observations.percent.map { "\($0)%" } ?? "—"
                        let duration = slot.median.map { String(format: "%.1f 秒", $0) } ?? "—"
                        LabeledContent(slot.label, value: "\(rate) · \(duration) · \(slot.observations.total) 题")
                            .font(.subheadline.monospacedDigit())
                    }
                } header: { Text("学习时段 · 近 30 天") }
                footer: { Text("依次显示独立答对率、反应时间中位数、首答数。先比较正确率，再比较速度。题目难度也会影响结果。") }
                Section("跨天遗忘 · 近 30 天") {
                    if rhythm.losses.isEmpty { Text("暂无跨天回落的词") }
                    ForEach(rhythm.losses, id: \.wordID) { row in
                        if let word = store.state.word(withID: row.wordID), word.key == row.wordKey {
                            NavigationLink(word.text) { SingleWordAnalysis(word: word, journal: store.training) }
                        } else { Text(row.wordKey) }
                    }
                }
            }
            NavigationLink("查看混淆关系图") { ConfusionGraph(journal: store.training) }
        }.navigationTitle("学习节奏").navigationBarTitleDisplayMode(.inline)
        .task {
            let data = store.training.insights
            let result = await Task.detached { StudyRhythm(data) }.value
            if !Task.isCancelled { rhythm = result }
        }
    }
}
