import SwiftUI
import Charts

struct QualityReport: View {
    let store: StudyStore
    @State private var days = 7
    @State private var snapshot: LearningQuality?
    @Environment(\.studyAppearance) private var theme

    private func trend(_ series: [LearningQuality.Day]) -> some View {
        let start = series.first?.id ?? .now
        let end = Calendar.current.date(byAdding: .day, value: 1, to: series.last?.id ?? start) ?? .now
        return Chart(series) { day in
            if let rate = day.rate {
                BarMark(x: .value("日期", day.id, unit: .day), y: .value("独立答对率", rate))
                    .foregroundStyle(theme.accent.gradient).cornerRadius(4)
            }
        }
        .chartYScale(domain: 0...100)
        .chartXScale(domain: start...end)
        .frame(height: 154)
    }

    var body: some View {
        List {
            Picker("统计周期", selection: $days) {
                Text("今天").tag(1)
                Text("7 天").tag(7)
                Text("30 天").tag(30)
            }.pickerStyle(.segmented)
            if let report = snapshot {
                let current = report.period(days)
                let previous = report.period(days, previous: true)
                Section {
                    if let rate = current.rate {
                        LabeledContent("独立答对率") {
                            Text("\(rate)%").font(.title.bold()).foregroundStyle(theme.accent)
                        }
                        if let earlier = previous.rate {
                            LabeledContent("比上个周期", value: String(format: "%+d 个百分点", rate - earlier))
                        }
                        LabeledContent("独立答对 / 首答", value: "\(current.independent) / \(current.first)")
                        LabeledContent("用过提示 · 标记蒙对", value: "\(current.helped) · \(current.guessed)")
                        LabeledContent("犹豫 · 首答错误", value: "\(current.hesitant) · \(current.first - current.right)")
                        if let weakest = current.scores.filter({ $0.value.total >= 3 }).min(by: {
                            ($0.value.percent ?? 100) < ($1.value.percent ?? 100)
                        }), let rate = weakest.value.percent, rate < 100 {
                            Text("建议优先练习\(weakest.key.rawValue)，本期独立答对率 \(rate)%（\(weakest.value.total) 题）。")
                                .font(.subheadline).foregroundStyle(theme.accent)
                        }
                    } else { Text("本期暂无首答记录").foregroundStyle(.secondary) }
                    NavigationLink("薄弱词与强化练习") { WeakWordList(store: store, report: report) }
                } header: { Text("本机学习质量") }
                footer: { Text("按题统计首答，排除订正与回练。看提示或标记蒙对不计独立答对，各项可能重叠。") }
                Section {
                    let series = Array(report.days.suffix(days == 1 ? 7 : days))
                    if series.contains(where: { $0.first > 0 }) {
                        trend(series)
                    } else {
                        Label("完成一次新学或复习后，这里会显示每日独立答对率。", systemImage: "chart.bar")
                            .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 10)
                    }
                    ForEach(series.reversed().filter { $0.first > 0 }) { day in
                        LabeledContent(day.id.formatted(.dateTime.month().day()),
                                       value: "\(day.independent) / \(day.first) 题 · \(day.rate ?? 0)%")
                    }
                } header: { Text("独立答对率 · 近 \(days == 1 ? 7 : days) 天") }
                footer: { Text("空白日期没有首答记录。图表和预测不影响账号学习进度。") }
                NavigationLink("记忆预测与个人参数") { LearningAnalysis(journal: store.training) }
            } else { ProgressView() }
        }
        .monospacedDigit()
        .navigationTitle("学习质量报告")
        .task {
            let data = store.training.insights
            let result = await Task.detached(priority: .userInitiated) { LearningQuality(data) }.value
            if !Task.isCancelled { snapshot = result }
        }
    }
}

struct WeakWordList: View {
    let store: StudyStore
    let report: LearningQuality
    @State private var filter = 0

    private var rows: [LearningQuality.Risk] {
        report.risks.filter { filter == 0 ? $0.today : filter == 1 ? $0.stubborn : $0.fragile }
    }

    private func card(_ row: LearningQuality.Risk) -> VocabularyWord? {
        guard let word = store.state.word(withID: row.id, in: row.lastRound), word.key == row.key else { return nil }
        return word
    }

    var body: some View {
        let items = rows
        let words = items.compactMap { card($0) }
        List {
            Section {
                Picker("薄弱类型", selection: $filter) {
                    Text("今日").tag(0)
                    Text("顽固词").tag(1)
                    Text("疑似假性掌握").tag(2)
                }.pickerStyle(.segmented)
                if !words.isEmpty {
                    RecallButton(title: "强化本页词卡", words: words, pronunciation: store.state.allowsReplay, identifier: "risk.recall")
                }
                if words.count < items.count { Text("缺少原词卡的记录只展示分析。").font(.caption) }
            } footer: {
                Text(["今天首答失误、用提示、犹豫或标记蒙对的词。", "最近五组中至少三组首答有错，近两组都稳定后移出。", "连续两组稳定后回落、同组换题型失误或最近一组标记蒙对。仅为本机提示。"][filter])
            }
            if items.isEmpty { ContentUnavailableView("暂无符合条件的词", systemImage: "checkmark.circle") }
            ForEach(items) { item in
                let word = card(item)
                NavigationLink {
                    if let word { SingleWordAnalysis(word: word, journal: store.training) }
                    else { Text(item.reason) }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.key).font(.headline)
                        if let word { Text(word.studyMeaning).font(.subheadline) }
                        Text(item.reason).font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 3)
                }
            }
        }.navigationTitle("薄弱词").navigationBarTitleDisplayMode(.inline)
    }
}
