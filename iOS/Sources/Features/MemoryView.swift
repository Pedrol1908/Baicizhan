import Charts
import SwiftUI

struct MemoryHomeCard: View {
    let account: AccountSession
    let plan: AccountPlan
    let title: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.studyAppearance) private var theme
    @State private var points: [MemoryPoint]?
    @State private var error: String?

    var body: some View {
        NavigationLink {
            MemoryWordsView(account: account, bookID: plan.bookId)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("艾宾浩斯记忆曲线", systemImage: "chart.xyaxis.line").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                Text("\(title) · 各记忆阶段词数").font(.subheadline).foregroundStyle(.secondary)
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
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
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
            .padding(18)
            .background(theme.homeSurface(in: colorScheme), in: RoundedRectangle(cornerRadius: 20))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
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
    case all, due, day(Int)

    var title: String {
        switch self {
        case .all: "单词记忆记录"
        case .due: "今日到期词"
        case .day(let id): "\(id / 100 % 100)月\(id % 100)日复习"
        }
    }
}

struct ReviewCalendarCard: View {
    let account: AccountSession
    let plan: AccountPlan
    let now: Date
    let startReview: (AccountPlan) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let schedule = ReviewCalendar(plan: plan, at: now)
        if !schedule.isCurrent {
            Button("刷新今日复习安排", systemImage: "arrow.clockwise") { Task { await account.refresh() } }
                .disabled(account.busy)
        } else {
            calendarCard(schedule)
        }
    }

    private func calendarCard(_ schedule: ReviewCalendar) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink {
                MemoryWordsView(account: account, bookID: plan.bookId, filter: .due, startReview: startReview)
            } label: {
                HStack {
                    Label("今日到期词", systemImage: "calendar.badge.clock").font(.headline)
                    Spacer()
                    Text("\(schedule.today.topics.count) 词").monospacedDigit()
                    Image(systemName: "chevron.right").font(.caption)
                }
            }
            if schedule.overdueCount > 0 {
                Text("含 \(schedule.overdueCount) 个逾期词").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            Text("未来 7 天复习日历").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: typeSize.isAccessibilitySize ? 2 : 4)) {
                ForEach(schedule.upcoming) { day in
                    NavigationLink {
                        MemoryWordsView(account: account, bookID: plan.bookId, filter: .day(day.id))
                    } label: {
                        VStack(spacing: 4) {
                            Text(day.label).font(.caption)
                            Text("\(day.topics.count) 词").font(.subheadline.weight(.medium))
                        }
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .accessibilityLabel("\(day.label)，预计 \(day.topics.count) 个词")
                }
            }
            Text("账号记录读取于 \(plan.readAt.formatted(date: .omitted, time: .standard))")
                .font(.caption).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .padding(18)
        .background { PlanCardFill(corner: 20) }
    }
}

struct MemoryWordsView: View {
    let account: AccountSession
    let bookID: Int32
    var filter: MemoryWordFilter = .all
    var startReview: ((AccountPlan) -> Void)?
    @State private var page = 0
    @State private var names: [Int32: OfficialWordMeta] = [:]
    @State private var error: String?
    @State private var retry = 0
    @Environment(\.practicePresented) private var practicePresented
    @Environment(\.scenePhase) private var phase
    private let pageSize = 10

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
        case .all:
            topics = plan.topics.filter { records[$0] != nil } + plan.topics.filter { records[$0] == nil }
        case .due:
            topics = ReviewCalendar(plan: plan, at: .now).today.topics
        case .day(let date):
            let schedule = ReviewCalendar(plan: plan, at: .now)
            topics = date == schedule.today.id ? schedule.today.topics.filter { records[$0]?.nextReviewDay == date }
                : schedule.upcoming.first { $0.id == date }?.topics ?? []
        }
        let pageCount = max(1, (topics.count + pageSize - 1) / pageSize)
        let current = min(page, pageCount - 1)
        let slice = Array(topics.dropFirst(current * pageSize).prefix(pageSize))
        return List {
            Section {
                Text(plan.book?.title ?? "当前词书").font(.headline)
                Text("账号记录读取于 \(plan.readAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if case .due = filter, let startReview, !topics.isEmpty, let store = account.profileStore {
                Button("进入官方复习组") { startReview(plan) }
                    .disabled(account.busy || account.nextPracticeGroup(.review, in: store, at: .now) == nil)
            }
            Section("逐词记录") {
                if topics.isEmpty {
                    if case .all = filter { Text("官方词书暂无单词") }
                    else { Text("这一天暂无待复习的词").foregroundStyle(.secondary) }
                }
                if let error {
                    Button(error + " · 重试") { retry += 1 }
                }
                ForEach(slice, id: \.self) { (topic: Int32) in
                    wordLink(topic: topic, record: records[topic], today: plan.studyDayNumber(at: .now))
                }
            }
            if pageCount > 1 {
                HStack {
                    Button("上一页") { page = current - 1 }.disabled(current == 0)
                    Spacer()
                    Text("\(current + 1) / \(pageCount)").monospacedDigit()
                    Spacer()
                    Button("下一页") { page = current + 1 }.disabled(current + 1 >= pageCount)
                }.buttonStyle(.borderless)
            }
        }
        .task(id: WordPageKey(topics: slice, retry: retry)) {
            error = nil
            do {
                guard !slice.isEmpty else { names = [:]; return }
                let metadata = try await account.memoryWords(book: bookID, topics: slice)
                try Task.checkCancellation()
                names = Dictionary(metadata.map { ($0.key.topicID, $0) }, uniquingKeysWith: { first, _ in first })
                if !slice.allSatisfy({ names[$0] != nil }) { error = "部分词条名称暂缺" }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = "官方词条名称读取失败"
            }
        }
        .refreshable { await account.refresh(); retry += 1 }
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
                if case .due = filter, let date = record?.nextReviewDay {
                    Text(date < today ? "逾期 · 原定 \(date / 10000)年\(date / 100 % 100)月\(date % 100)日" : "今天到期")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private struct WordPageKey: Equatable { let topics: [Int32]; let retry: Int }
}

private struct WordMemoryDetail: View {
    let account: AccountSession
    let bookID: Int32
    let meta: OfficialWordMeta?
    let topic: Int32
    private var record: AccountTopicRecord? {
        guard let plan = account.plan, plan.bookId == bookID else { return nil }
        return plan.selection.records[topic]
    }

    var body: some View {
        List {
            if let meta {
                Section { Text(meta.word).font(.title.bold()); Text(meta.meaning) }
            }
            Section("百词斩账号记录") {
                if let record {
                    LabeledContent("学习日期", value: day(record.lastStudyDay))
                    LabeledContent("下次复习", value: day(record.nextReviewDay))
                    LabeledContent("记忆半衰期", value: "\(record.interval) 天")
                    if let attempts = record.attempts { LabeledContent("作答次数", value: String(attempts)) }
                    if let correct = record.correct { LabeledContent("答对次数", value: String(correct)) }
                    if let reviews = record.reviews { LabeledContent("复习次数", value: String(reviews)) }
                    LabeledContent("已斩", value: record.removed ? "是" : "否")
                } else {
                    Text("此词暂无官方学习记录").foregroundStyle(.secondary)
                }
            }
        }
        .refreshable { await account.refresh() }
        .navigationTitle(meta?.word ?? "词条 \(String(topic))")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func day(_ value: Int) -> String {
        let digits = String(value)
        guard DayTopics.validDay(value) else { return "暂无日期" }
        return "\(digits.prefix(4))-\(digits.dropFirst(4).prefix(2))-\(digits.suffix(2))"
    }
}
