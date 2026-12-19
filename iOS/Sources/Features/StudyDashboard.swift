import SwiftUI
import Charts

struct PlanSummary: View {
    let store: StudyStore
    let account: AccountSession
    let date: Date
    let resume: (StudyMode) -> Void
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("study.choiceMotion") private var motion = true
    @Environment(\.studyAppearance) private var theme

    private var current: AccountPlan? {
        guard account.signedIn, account.planIsCurrent, let plan = account.plan,
              plan.isCurrent(at: date) else { return nil }
        return plan
    }

    private var remaining: (learn: Int, review: Int)? {
        if !account.signedIn {
            return (store.state.available(.learning, now: date).count, store.state.available(.review, now: date).count)
        }
        guard let plan = current, let book = plan.book else { return nil }
        let count = plan.selection.remainingNew(dailyNew: book.dailyNew, completed: book.learning?.done ?? 0, size: book.groupSize)
        let newGroup = plan.nextGroup(.learning, at: date)?.topics.count ?? 0
        let reviewGroup = plan.nextGroup(.review, at: date)?.topics.count ?? 0
        let allowed = book.learning.map { max(0, $0.total - $0.done) * max(0, book.groupSize) } ?? 0
        return (max(newGroup, min(allowed, count)), max(reviewGroup, plan.selection.due.count))
    }

    private var changedRound: String? {
        guard account.signedIn, let saved = store.state.round, let opened = saved.nativeRound else { return nil }
        guard let plan = current else { return "本机已保留进度，联网核对计划后继续。" }
        guard plan.bookId == saved.bookID else { return "上次练习属于另一本词书，已保留本机记录。" }
        guard let remote = plan.publishedRounds.first(where: { $0.mode == saved.mode }) else {
            return "账号未返回上次轮次。已保留本机记录，请核对其他设备的进度。"
        }
        return remote.id == opened.id && remote.topics == opened.topics ? nil :
            "账号轮次已变化，无法直接续答。请先核对其他设备的进度。"
    }

    private var resumable: StudyRound? {
        guard let saved = store.state.round else { return nil }
        if saved.topics == nil { return account.signedIn ? nil : saved }
        guard let group = account.nextPracticeGroup(saved.mode, in: store, at: date),
              store.state.activeRound(for: group)?.id == saved.id else { return nil }
        return saved
    }

    var body: some View {
        let counts = remaining
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(reduced || !motion ? nil : .snappy(duration: 0.23)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chart.bar.xaxis")
                    Text(counts.map { "待完成  \($0.learn + $0.review) 词" } ?? "计划待核对")
                        .fontWeight(.semibold)
                    Spacer()
                    if let saved = resumable {
                        Text("继续" + saved.mode.title).font(.subheadline)
                    } else {
                        Text(expanded ? "收起" : "详情").font(.subheadline)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold())
                }.frame(minHeight: 36).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityIdentifier("today.summary")
            if expanded, let saved = resumable {
                Button {
                    resume(saved.mode)
                } label: {
                    Label("继续\(saved.mode.title) · 第 \(saved.position + 1) 题", systemImage: "play.fill")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity)
                }.buttonStyle(.glass).disabled(account.busy).accessibilityIdentifier("today.resume")
            }
            if let changed = changedRound {
                Label(changed, systemImage: "arrow.triangle.2.circlepath.icloud")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if expanded {
                let stats = StudyTimeline(store.training.insights, now: date)
                if let counts {
                    LabeledContent("待完成", value: "新学 \(counts.learn) · 复习 \(counts.review)")
                    if let minutes = stats.estimate(new: counts.learn, review: counts.review * (store.state.reviewSpelling == true ? 2 : 1), stages: 3) {
                        LabeledContent("预计答题时间", value: "约 \(minutes) 分钟")
                    } else if counts.learn + counts.review > 0 {
                        Text("至少 3 条首答计时后估算用时").foregroundStyle(.secondary)
                    }
                }
                if let plan = current, let count = account.bookProgress?.first(where: { $0.id == plan.bookId }),
                   let total = account.officialBooks.first(where: { $0.id == plan.bookId })?.totalWords,
                   count.remaining(total: total) != nil, let learned = count.learned, total > 0 {
                    LabeledContent("官方词书", value: "\(learned) / \(total) · \(learned * 100 / total)%")
                }
                Divider()
                LabeledContent("本机首答正确率", value: stats.today.accuracy.map { "\($0)%" } ?? "—")
                LabeledContent("本机订正答对", value: "\(stats.today.fixes) 题")
                LabeledContent("本机连续学习", value: "\(stats.streak) 天")
                if account.signedIn {
                    let pending = store.state.pendingSync.filter { $0.nativeRound != nil }.count
                    LabeledContent("待同步", value: "\(pending) 组")
                    if let sync = store.training.records.lastSync {
                        LabeledContent("上次同步成功", value: sync.formatted(date: .numeric, time: .shortened))
                    }
                    if let time = current?.readAt {
                        LabeledContent("计划核对", value: time.formatted(date: .omitted, time: .standard))
                    }
                    Button("重新核对账号进度", systemImage: "arrow.triangle.2.circlepath") {
                        Task { await account.refresh(); await account.refreshBooks() }
                    }.disabled(account.busy)
                }
                NavigationLink {
                    StudyDashboard(store: store, account: account)
                } label: { Label("查看热力图与周报", systemImage: "calendar") }
                Text("待完成按组结算。预计时间按近期首答速度、新学三轮和当前复习轮数估算，不含听音或阅读解析。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.font(.subheadline).monospacedDigit()
         .padding(.horizontal, 16).padding(.vertical, 8)
         .background { PlanCardFill(corner: 20) }
    }
}

struct StudyDashboard: View {
    let store: StudyStore
    let account: AccountSession
    @Environment(\.studyAppearance) private var theme
    @State private var month = Date.now
    @State private var selected: Date?
    @State private var trendBook: Int32?
    private var calendar: Calendar { Calendar.current }

    var body: some View {
        let history = StudyTimeline(store.training.insights)
        let records = store.training.records
        let rows = history.days.filter { calendar.isDate($0.id, equalTo: month, toGranularity: .month) }
        List {
            Section {
                NavigationLink {
                    LearningAnalysis(journal: store.training)
                } label: {
                    Label("记忆预测与五项能力", systemImage: "brain.head.profile")
                }.accessibilityIdentifier("analysis.open")
                NavigationLink { QualityReport(store: store) } label: {
                    Label("学习质量与趋势", systemImage: "chart.bar.xaxis")
                }.accessibilityIdentifier("quality.open")
                NavigationLink { LearningRhythmView(store: store, account: account) } label: {
                    Label("学习时段与 30 天复习压力", systemImage: "calendar.badge.clock")
                }.accessibilityIdentifier("study.rhythm")
                if account.signedIn { BookEstimateRow(store: store, account: account, now: .now) }
            }
            Section("最近 7 天 · 本机") {
                HStack(alignment: .top, spacing: 12) {
                    metric("不同单词", "\(history.week.words)")
                    metric("首答正确率", history.week.accuracy.map { "\($0)%" } ?? "—")
                    metric("答题秒数", history.week.time.map { "\($0 / 1000)" } ?? "—")
                }
                LabeledContent("订正答对", value: "\(history.week.fixes) 题")
            }
            Section {
                HeatMap(rows: rows, month: $month, selected: $selected)
                if let selected, let result = rows.first(where: { $0.id == selected }) {
                    Text("\(selected.formatted(.dateTime.month().day()))  ·  \(result.words) 词  ·  订正答对 \(result.fixes) 题")
                        .font(.subheadline)
                }
            } header: { Text("学习热力图 · 每日不同单词数") }
            if !rows.isEmpty {
                dailyCharts(rows)
            }
            if account.signedIn, account.planIsCurrent, let plan = account.plan {
                distribution(plan)
            }
            if let samples = records.bookSamples, !samples.isEmpty { trend(samples) }
            let pairs = records.pairs.values.sorted { $0.mistakes > $1.mistakes }
            if !pairs.isEmpty {
                Section("易混词排行 · 本机") {
                    ForEach(pairs.prefix(10)) { pair in
                        NavigationLink {
                            List { ContrastDetails(pair: pair, journal: store.training, playable: store.state.allowsReplay) }
                                .navigationTitle("辨析")
                        } label: {
                            LabeledContent(pair.target + " / " + pair.wrong, value: "\(pair.mistakes) 次")
                        }
                    }
                }
            }
            Section {
                NavigationLink("异常题目") { FlaggedQuestions(journal: store.training) }
                Text("首答按每词每阶段首次作答统计。计时只累加本机有记录的答题时段，排除后台和朗读。历史缺项留空，旧版本无法区分的订正不计。专项训练单独统计。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("学习数据中心").tint(theme.accent)
        .refreshable { if account.signedIn { await account.refresh(); await account.refreshBooks() } }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.bold()).foregroundStyle(theme.accent).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func dailyCharts(_ rows: [DailyResult]) -> some View {
        Section("每日首答正确率 · %") {
            Chart(rows) { row in
                if let accuracy = row.accuracy {
                    LineMark(x: .value("日期", row.id), y: .value("正确率", accuracy)).symbol(.circle)
                }
            }.chartYScale(domain: 0...100).frame(height: 138)
        }
        Section("每日答题时间 · 秒") {
            Chart(rows) { row in
                if let value = row.time {
                    BarMark(x: .value("日期", row.id, unit: .day), y: .value("秒", Double(value) / 1000))
                        .cornerRadius(4)
                }
            }.frame(height: 138)
        }
    }

    private func distribution(_ plan: AccountPlan) -> some View {
        let selection = plan.selection
        let grouped = Dictionary(grouping: selection.records.values) {
            WordMastery.official($0, today: selection.today)?.level ?? "未分级"
        }
        return Section("当前词书 · 账号记录分布") {
            ForEach(grouped.keys.sorted(), id: \.self) { key in
                let count = grouped[key]?.count ?? 0
                VStack(alignment: .leading) {
                    LabeledContent(key, value: "\(count) 词")
                    ProgressView(value: Double(count), total: Double(max(1, selection.roadmap.count)))
                }
            }
            Text("按实际学习记录与间隔分组，进度条分母为当前词书路线词数。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func trend(_ samples: [BookSample]) -> some View {
        let ids = Set(samples.map(\.book)).sorted()
        let chosen = trendBook ?? ids.first(where: { $0 == account.plan?.bookId }) ?? ids[0]
        let points = samples.filter { $0.book == chosen }.sorted { $0.date < $1.date }
        let titles = Dictionary(account.officialBooks.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let selection = Binding<Int32>(get: { chosen }, set: { trendBook = $0 })
        return Section("官方已学词数 · 本机采样") {
            Picker("词书", selection: selection) {
                ForEach(ids, id: \.self) { id in
                    Text(titles[id] ?? "词书 \(id)").tag(id)
                }
            }
            Chart(points) { row in
                LineMark(x: .value("日期", row.date), y: .value("已学", row.learned)).symbol(.circle)
            }.frame(height: 140)
            Text("每个圆点来自当日最后一次成功读取的词书快照。未读取的日期没有数据。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct HeatMap: View {
    let rows: [DailyResult]
    @Binding var month: Date
    @Binding var selected: Date?
    @Environment(\.studyAppearance) private var theme
    private let calendar = Calendar.current

    var body: some View {
        let start = calendar.dateInterval(of: .month, for: month)?.start ?? month
        let offset = (calendar.component(.weekday, from: start) + 5) % 7
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 0
        let peak = max(1, rows.map(\.words).max() ?? 0)
        VStack(spacing: 12) {
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .accessibilityLabel("上个月")
                Spacer()
                Text(month, format: .dateTime.year().month(.wide)).font(.headline)
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .disabled(calendar.isDate(month, equalTo: .now, toGranularity: .month)).accessibilityLabel("下个月")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(["一","二","三","四","五","六","日"], id: \.self) { Text($0).foregroundStyle(.secondary) }
                ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(height: 32) }
                ForEach(0..<count, id: \.self) { n in
                    if let date = calendar.date(byAdding: .day, value: n, to: start) {
                        let total = rows.first(where: { $0.id == date })?.words ?? 0
                        Button { selected = date } label: {
                            Text("\(n + 1)").foregroundStyle(.primary).frame(maxWidth: .infinity, minHeight: 32)
                                .background(theme.accent.opacity(total == 0 ? 0.05 : 0.13 + 0.48 * Double(total) / Double(peak)),
                                            in: RoundedRectangle(cornerRadius: 8))
                                .overlay { if selected == date { RoundedRectangle(cornerRadius: 8).stroke(theme.accent) } }
                        }.accessibilityLabel("\(n + 1) 日，\(total) 词")
                    }
                }
            }.font(.caption.monospacedDigit())
        }.buttonStyle(.borderless)
    }
    private func shift(_ step: Int) {
        month = calendar.date(byAdding: .month, value: step, to: month) ?? month
        selected = nil
    }
}
