import Charts
import SwiftUI

struct MemoryHomeCard: View {
    let account: AccountSession
    let plan: AccountPlan
    let title: String
    @Environment(\.studyAppearance) private var theme
    var body: some View {
        NavigationLink {
            MemoryWordsView(account: account, bookID: plan.bookId)
        } label: {
            HStack(spacing: 12) {
                HomeCurveIcon()
                Text("记忆曲线").font(.headline)
                Spacer()
                Image(systemName: "chevron.right").font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18).frame(minHeight: 62)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 24))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(title + "的艾宾浩斯记忆曲线与逐词记录"))
        .accessibilityIdentifier("memory.history")
    }
}

private struct MemoryHistoryChart: View {
    let account: AccountSession
    let plan: AccountPlan
    @State private var points: [MemoryPoint]?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error {
                Text(error).font(.caption).foregroundStyle(.secondary)
            } else if let points, !points.isEmpty {
                Chart(Array(points.suffix(14))) { point in
                    ForEach(point.bands) { band in
                        LineMark(x: .value("日期", point.date), y: .value("词数", band.words),
                                 series: .value("阶段", band.id))
                            .foregroundStyle(by: .value("阶段", band.id))
                            .symbol(by: .value("阶段", band.id))
                    }
                }
                .chartXScale(range: .plotDimension(startPadding: 16, endPadding: 16))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(date, format: .dateTime.month(.twoDigits).day(.twoDigits))
                                    .fixedSize()
                            }
                        }
                    }
                }
                .frame(height: 130)
                if let last = points.last {
                    Text("\(last.date.formatted(.dateTime.month().day())) · 已熟识 \(last.range100) 词")
                        .font(.caption.monospacedDigit())
                }
            } else if points != nil {
                Text("官方暂无历史曲线 · 查看逐词记录").font(.caption)
            } else {
                ProgressView("读取官方曲线…").font(.caption)
            }
        }
        .task(id: account.booksReadAt ?? plan.readAt) {
            do {
                let history = try await account.memoryHistory(book: plan.bookId)
                try Task.checkCancellation()
                points = history
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                points = nil
                self.error = "暂时无法读取官方曲线 · 查看逐词记录"
            }
        }
    }
}

enum MemoryWordFilter {
    case all, due, extra, day(Int)

    var title: String {
        switch self {
        case .all: "单词记忆记录"
        case .due: "今日到期词"
        case .extra: "加量回看"
        case .day(let id): "\(id / 100 % 100)月\(id % 100)日复习"
        }
    }
}

struct ReviewCalendarCard: View {
    let account: AccountSession
    let plan: AccountPlan
    let now: Date
    let startReview: (AccountPlan) -> Void

    var body: some View {
        let schedule = ReviewCalendar(plan: plan, at: now)
        if !schedule.isCurrent {
            Button("刷新今日复习安排", systemImage: "arrow.clockwise") { Task { await account.refresh() } }
                .disabled(account.busy)
        } else {
            calendarCard(schedule)
        }
    }

    @Environment(\.studyAppearance) private var theme

    private func weekday(_ id: Int) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let parts = DateComponents(year: id / 10000, month: id / 100 % 100, day: id % 100)
        guard let date = calendar.date(from: parts) else { return "—" }
        return ["日", "一", "二", "三", "四", "五", "六"][calendar.component(.weekday, from: date) - 1]
    }

    private func calendarCard(_ schedule: ReviewCalendar) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("复习日历").font(.headline)
                Spacer()
                NavigationLink {
                    List(schedule.upcoming) { day in
                        NavigationLink {
                            MemoryWordsView(account: account, bookID: plan.bookId, filter: .day(day.id))
                        } label: {
                            LabeledContent("\(day.label) 周\(weekday(day.id))", value: "预计 \(day.topics.count) 词")
                        }.accessibilityIdentifier("memory.day.\(day.id)")
                    }
                    .navigationTitle("未来 7 天")
                } label: {
                    HStack(spacing: 6) {
                        Text("未来 7 天")
                        Image(systemName: "chevron.right")
                    }.font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 30)
                }.accessibilityIdentifier("memory.week")
            }
            HStack(spacing: 3) {
                NavigationLink {
                    MemoryWordsView(account: account, bookID: plan.bookId, filter: .due, startReview: startReview)
                } label: {
                    HomeWeekday(weekday: "今", date: schedule.today.id % 100, selected: true)
                }.accessibilityLabel("今天，待复习 \(schedule.today.topics.count) 词")
                ForEach(schedule.upcoming.prefix(6)) { day in
                    NavigationLink {
                        MemoryWordsView(account: account, bookID: plan.bookId, filter: .day(day.id))
                    } label: {
                        HomeWeekday(weekday: weekday(day.id), date: day.id % 100, selected: false)
                    }
                    .accessibilityLabel("\(day.label)，预计 \(day.topics.count) 个词")
                    .accessibilityIdentifier("memory.day.\(day.id)")
                }
            }.dynamicTypeSize(...DynamicTypeSize.xLarge)
            Divider()
            NavigationLink {
                MemoryWordsView(account: account, bookID: plan.bookId, filter: .due, startReview: startReview)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "calendar").foregroundStyle(theme.accent)
                    Text("今日待复习 \(schedule.today.topics.count) 词").font(.subheadline.weight(.medium))
                    Spacer(minLength: 2)
                    if schedule.overdueCount > 0 {
                        Text("含逾期 \(schedule.overdueCount) 词").font(.caption).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 38)
                .contentShape(.rect)
            }
            .accessibilityIdentifier("memory.due")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 7)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 24))
    }
}

struct MemoryWordsView: View {
    let account: AccountSession
    let bookID: Int32
    var filter: MemoryWordFilter = .all
    var startReview: ((AccountPlan) -> Void)?
    @State private var scope: MemoryScope = .all
    @State private var page = 0
    @State private var loading = false
    @State private var names: [Int32: OfficialWordMeta] = [:]
    @State private var error: String?
    @State private var retry = 0
    @Environment(\.practicePresented) private var practicePresented
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let plan = account.plan, plan.bookId == bookID {
                if plan.isCurrent(at: .now) {
                    wordList(plan)
                } else {
                    Button("刷新今日学习记录", systemImage: "arrow.clockwise") { Task { await account.refresh() } }
                        .disabled(account.busy)
                }
            } else {
                ContentUnavailableView("当前词书已变更", systemImage: "books.vertical")
            }
        }
        .navigationTitle(filter.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: phase == .active && !practicePresented) {
            guard phase == .active, !practicePresented else { return }
            while !Task.isCancelled {
                await account.refresh()
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }

    private func wordList(_ plan: AccountPlan) -> some View {
        let records = plan.selection.records
        let topics: [Int32]
        switch filter {
        case .all: topics = scope.topics(in: plan.selection)
        case .due: topics = plan.selection.due
        case .extra: topics = plan.extraRecallTopics(at: .now)
        case .day(let date):
            topics = date == plan.selection.today
                ? plan.selection.due.filter { records[$0]?.nextReviewDay == date }
                : plan.selection.scheduled[date] ?? []
        }
        let current = MemoryPage(topics: topics, page: page)
        let cards = current.topics.compactMap { names[$0]?.wordCard() }
        return List {
            Section {
                HStack {
                    Text(plan.book?.title ?? "当前词书").font(.headline)
                    Spacer()
                    Text("\(topics.count) 词").monospacedDigit()
                        .accessibilityIdentifier("memory.count")
                }
                if case .all = filter {
                    DisclosureGroup("艾宾浩斯记忆曲线") {
                        MemoryHistoryChart(account: account, plan: plan)
                    }.accessibilityIdentifier("memory.chart")
                    Picker("筛选", selection: $scope) {
                        ForEach(MemoryScope.allCases) { option in Text(option.rawValue).tag(option) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("memory.scope")
                    .onChange(of: scope) { _, _ in page = 0 }
                    Text(scope.description).font(.footnote).foregroundStyle(.secondary)
                }
                if case .extra = filter {
                    Text("按账号记录优先回看即将到期的词，再补充长间隔词。不会增加复习组数或更改日期。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !account.planIsCurrent {
                    Button("暂时无法更新，点此重试") { Task { await account.refresh() } }
                        .disabled(account.busy)
                }
            } footer: {
                Text("账号记录读取于 \(plan.readAt.formatted(date: .abbreviated, time: .shortened))")
            }
            if case .due = filter, let startReview, !topics.isEmpty, let store = account.profileStore {
                Section {
                    Button("进入官方复习组") { startReview(plan) }
                        .accessibilityIdentifier("memory.startReview")
                        .disabled(account.busy || account.nextPracticeGroup(.review, in: store, at: .now) == nil)
                }
            }
            if !cards.isEmpty, cards.count == current.topics.count, !loading {
                Section {
                    RecallButton(title: current.count > 1 ? "回看本页" : "翻卡回看", words: cards,
                                 pronunciation: account.profileStore?.state.allowsReplay == true)
                }
            }
            Section("逐词记录") {
                if topics.isEmpty {
                    if case .all = filter {
                        Text(scope == .all ? "官方词书暂无单词" : "暂无符合条件的单词").foregroundStyle(.secondary)
                    } else if case .extra = filter {
                        Text("今日暂无可加量回看的单词。").foregroundStyle(.secondary)
                    } else { Text("这一天暂无待复习的词").foregroundStyle(.secondary) }
                }
                if loading { ProgressView("正在读取词条…") }
                if let error { Button(error + " · 重试") { retry += 1 } }
                ForEach(current.topics, id: \.self) { topic in
                    wordLink(topic: topic, record: records[topic], today: plan.selection.today)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if current.count > 1 { pageControls(current) }
        }
        .task(id: WordPageKey(topics: current.topics, retry: retry)) {
            if page >= current.count { page = current.index }
            error = nil
            guard !current.topics.isEmpty else { names = [:]; loading = false; return }
            loading = true
            do {
                let metadata = try await account.memoryWords(book: bookID, topics: current.topics)
                try Task.checkCancellation()
                names = Dictionary(metadata.map { ($0.key.topicID, $0) }, uniquingKeysWith: { first, _ in first })
                if !current.topics.allSatisfy({ names[$0] != nil }) { error = "部分词条名称暂缺" }
            } catch {
                guard !Task.isCancelled else { return }
                names = [:]
                self.error = "官方词条名称读取失败"
            }
            loading = false
        }
        .refreshable { await account.refresh(); retry += 1 }
    }

    private func pageControls(_ current: MemoryPage) -> some View {
        HStack(spacing: 12) {
            Button("上一页", systemImage: "chevron.left") { page = current.index - 1 }
                .disabled(current.index == 0).accessibilityIdentifier("memory.previous")
            Spacer()
            Menu {
                ForEach(0..<((current.count + 19) / 20), id: \.self) { section in
                    let lower = section * 20
                    let upper = min(lower + 20, current.count)
                    Menu("第 \(lower + 1)–\(upper) 页") {
                        ForEach(lower..<upper, id: \.self) { index in
                            Button("第 \(index + 1) 页") { page = index }
                        }
                    }
                }
            } label: {
                Text("\(current.index + 1) / \(current.count)").monospacedDigit()
            }
            .accessibilityLabel("跳至指定页，当前第 \(current.index + 1) 页，共 \(current.count) 页")
            Spacer()
            Button("下一页", systemImage: "chevron.right") { page = current.index + 1 }
                .disabled(current.index + 1 >= current.count).accessibilityIdentifier("memory.next")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.glass)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var isDueList: Bool {
        if case .due = filter { return true }
        return false
    }

    private func wordLink(topic: Int32, record: AccountTopicRecord?, today: Int) -> some View {
        let meta: OfficialWordMeta? = names[topic]
        let title: String = meta?.word ?? "词条 " + String(topic)
        let subtitle: String = meta?.meaning ?? (record != nil ? "查看学习记录" : "暂无官方学习记录")
        return NavigationLink {
            WordMemoryDetail(account: account, bookID: bookID, meta: meta, topic: topic)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                if case .all = filter, scope == .reinforce, let correct = record?.correct, let attempts = record?.attempts {
                    Text("答对 \(correct) / \(attempts) 次")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if (isDueList || scope == .overdue), let date = record?.nextReviewDay {
                    Text(verbatim: date < today ? "逾期 · 原定 \(date / 10000)年\(date / 100 % 100)月\(date % 100)日" : "今天到期")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("memory.word.\(topic)")
    }

    private struct WordPageKey: Equatable { let topics: [Int32]; let retry: Int }
}

struct WordMemoryDetail: View {
    let account: AccountSession
    let bookID: Int32
    let meta: OfficialWordMeta?
    let topic: Int32
    @State private var card: VocabularyWord?
    @State private var failed = false
    @State private var retry = 0
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let plan = account.plan, plan.bookId == bookID, plan.topics.contains(topic) {
                List {
                    Section {
                        if let word = card ?? meta?.wordCard() {
                            cardContent(word)
                        }
                        if failed {
                            Button("重新读取完整词卡") { retry += 1 }
                        } else if card == nil {
                            ProgressView("读取完整词卡…")
                        }
                    }
                    Section("百词斩账号记录") {
                        if let record = plan.selection.records[topic] {
                            recordContent(record)
                            if let state = WordMastery.official(record, today: plan.selection.today) {
                                LabeledContent("记忆阶段", value: state.level)
                            }
                            if plan.selection.due.contains(topic),
                               let late = StudyTimeline.overdue(record, through: plan.selection.today) {
                                LabeledContent("已逾期", value: "\(late) 天")
                            }
                        } else {
                            Text("此词暂无官方学习记录").foregroundStyle(.secondary)
                        }
                    }
                    if let owner = account.profileStore,
                       let local = owner.state.words.first(where: { $0.bookID == bookID && $0.topicID == topic }) {
                        HistoryRows(word: local, journal: owner.training)
                    }
                }
                .task(id: retry) {
                    failed = false
                    do {
                        let result = try await account.memoryCard(book: bookID, topic: topic, known: meta)
                        try Task.checkCancellation()
                        card = result
                    } catch {
                        guard !Task.isCancelled else { return }
                        failed = true
                    }
                }
                .refreshable { await account.refresh(); retry += 1 }
            } else {
                ContentUnavailableView("当前词书已变更", systemImage: "books.vertical")
            }
        }
        .navigationTitle("单词详情")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { WordSpeech.shared.stop() }
        .onChange(of: phase) { _, next in if next != .active { WordSpeech.shared.stop() } }
    }

    @ViewBuilder
    private func cardContent(_ word: VocabularyWord) -> some View {
        let pronounce = account.profileStore?.state.allowsReplay == true
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(word.text).font(.title.bold()).accessibilityIdentifier("memory.headword")
                Spacer()
                if pronounce {
                    Button("播放单词", systemImage: "speaker.wave.2.fill") {
                        WordSpeech.shared.sayWord(word)
                    }
                    .labelStyle(.iconOnly).buttonStyle(.glass)
                }
            }
            if let phonetic = word.phoneticUS ?? word.phoneticUK, !phonetic.isEmpty {
                Text(phonetic).foregroundStyle(.secondary)
            }
            Text(word.meaning)
            MemoryTipView(word)
            if let store = account.profileStore {
                HStack {
                    WordInsightLink(word: word, store: store, mastery: WordMastery.read(word, store: store, account: account))
                    StarWord(word: word, journal: store.training)
                }
            }
        }
        .padding(.vertical, 6)
        if let sentence = word.example, !sentence.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(sentence).accessibilityIdentifier("memory.sentence")
                if let translation = word.exampleTranslation, !translation.isEmpty {
                    Text(translation).font(.subheadline).foregroundStyle(.secondary)
                }
                if pronounce {
                    SentenceSpeechButton(sentence: sentence, audio: word.sentenceAudioURL)
                        .buttonStyle(.borderless)
                }
            }
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func recordContent(_ record: AccountTopicRecord) -> some View {
        LabeledContent("学习日期", value: day(record.lastStudyDay))
        LabeledContent("下次复习", value: day(record.nextReviewDay))
        if record.interval >= 0 { LabeledContent("记忆半衰期", value: "\(record.interval) 天") }
        if let attempts = record.attempts { LabeledContent("作答次数", value: String(attempts)) }
        if let correct = record.correct { LabeledContent("答对次数", value: String(correct)) }
        if let reviews = record.reviews { LabeledContent("复习次数", value: String(reviews)) }
        LabeledContent("已斩", value: record.removed ? "是" : "否")
    }

    private func day(_ value: Int) -> String {
        let digits = String(value)
        guard DayTopics.validDay(value) else { return "暂无日期" }
        return "\(digits.prefix(4))-\(digits.dropFirst(4).prefix(2))-\(digits.suffix(2))"
    }
}
