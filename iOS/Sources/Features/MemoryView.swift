import Charts
import SwiftUI

struct MemoryHomeCard: View {
    let account: AccountSession
    let plan: AccountPlan
    let title: String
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
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 20))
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

private struct MemoryWordsView: View {
    let account: AccountSession
    let bookID: Int32
    @State private var page = 0
    @State private var names: [Int32: OfficialWordMeta] = [:]
    @State private var error: String?
    @State private var retry = 0
    @Environment(\.scenePhase) private var phase
    private let pageSize = 10

    var body: some View {
        Group {
            if let plan = account.plan, plan.bookId == bookID {
                let records = Dictionary(plan.records.map { ($0.topic, $0) }, uniquingKeysWith: { _, last in last })
                let topics = plan.topics.filter { records[Int($0)] != nil } + plan.topics.filter { records[Int($0)] == nil }
                let pageCount = max(1, (topics.count + pageSize - 1) / pageSize)
                let current = min(page, pageCount - 1)
                let slice = Array(topics.dropFirst(current * pageSize).prefix(pageSize))
                List {
                    Section {
                        Text(plan.book?.title ?? "当前词书").font(.headline)
                        Text("账号记录读取于 \(plan.readAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("逐词记录") {
                        if topics.isEmpty { Text("官方词书暂无单词") }
                        if let error {
                            Button(error + " · 重试") { retry += 1 }
                        }
                        ForEach(slice, id: \.self) { topic in
                            let meta = names[topic]
                            let record = records[Int(topic)]
                            NavigationLink {
                                WordMemoryDetail(account: account, bookID: bookID, meta: meta, topic: topic)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(meta?.word ?? "词条 \(String(topic))").font(.headline)
                                    Text(meta?.meaning ?? (record == nil ? "暂无官方学习记录" : "查看学习记录"))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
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
                        let metadata = try await account.memoryWords(book: bookID, topics: slice)
                        try Task.checkCancellation()
                        names = Dictionary(metadata.map { ($0.key.topicID, $0) }, uniquingKeysWith: { first, _ in first })
                        if !slice.allSatisfy({ names[$0] != nil }) { error = "部分词条名称暂缺" }
                    } catch {
                        guard !Task.isCancelled else { return }
                        error = "官方词条名称读取失败"
                    }
                }
                .refreshable { await account.refresh(); retry += 1 }
            } else {
                ContentUnavailableView("当前词书已变更", systemImage: "books.vertical")
            }
        }
        .navigationTitle("单词记忆记录")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await account.refresh()
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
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
        return plan.records.last { $0.topic == Int(topic) }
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
        guard digits.count == 8, value > 0 else { return "暂无日期" }
        return "\(digits.prefix(4))-\(digits.dropFirst(4).prefix(2))-\(digits.suffix(2))"
    }
}
