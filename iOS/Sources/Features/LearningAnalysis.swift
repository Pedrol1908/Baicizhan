import SwiftUI

struct LearningAnalysis: View {
    let journal: TrainingJournal
    @State private var rows: [AbilitySummary] = []
    @State private var date = Date.now
    @State private var search = ""
    @State private var ready = false

    var body: some View {
        List {
            Section {
                Text("按当前预计回忆率从低到高排列。点击单词可查看五项能力与未来 7 天的变化。")
                    .font(.subheadline).foregroundStyle(.secondary)
                if !ready { ProgressView() }
                else if rows.isEmpty {
                    ContentUnavailableView("暂无首答记录", systemImage: "book", description: Text("完成新学或复习后再来看看。"))
                }
            } header: { Text("本机学习记录") }
            Section("单词") {
                ForEach(rows.filter { search.isEmpty || $0.key.localizedCaseInsensitiveContains(search) }) { row in
                    NavigationLink {
                        List {
                            AbilityDetails(row: row, date: date)
                            PortraitSection(summary: row, journal: journal, date: date)
                        }
                            .navigationTitle(row.key).navigationBarTitleDisplayMode(.inline)
                    } label: {
                        LabeledContent(row.key, value: row.memory?.probability(at: date).formatted(.percent.precision(.fractionLength(0))) ?? "仅拼写")
                    }.accessibilityIdentifier("analysis.word")
                }
            }
        }
        .navigationTitle("记忆预测").searchable(text: $search, prompt: "查找单词")
        .task {
            let data = journal.records, now = Date.now
            let sorted = await Task.detached(priority: .userInitiated) {
                data.analysis(at: now).values.sorted {
                    let a = $0.memory?.probability(at: now) ?? 2
                    let b = $1.memory?.probability(at: now) ?? 2
                    return a == b ? $0.key < $1.key : a < b
                }
            }.value
            if !Task.isCancelled { date = now; rows = sorted; ready = true }
        }
    }
}

struct SingleWordAnalysis: View {
    let word: VocabularyWord
    let journal: TrainingJournal
    @State private var row: AbilitySummary?
    @State private var date = Date.now
    @State private var loaded = false

    var body: some View {
        List {
            if let row {
                AbilityDetails(row: row, date: date)
                PortraitSection(summary: row, journal: journal, date: date)
            }
            else if loaded { ContentUnavailableView("本机暂无这个词的首答记录", systemImage: "chart.bar") }
            else { ProgressView() }
        }
        .navigationTitle(word.text).navigationBarTitleDisplayMode(.inline)
        .task(id: word.id) {
            let data = journal.records, now = Date.now, id = word.id
            let result = await Task.detached { data.analysis(at: now)[id] }.value
            if !Task.isCancelled {
                date = now
                row = result?.key == word.key ? result : nil
                loaded = true
            }
        }
    }
}

struct AbilityDetails: View {
    let row: AbilitySummary
    let date: Date
    @Environment(\.studyAppearance) private var theme
    var body: some View {
        Section {
            if let memory = row.memory {
                let now = memory.probability(at: date)
                let week = memory.probability(at: date.addingTimeInterval(604800))
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading) {
                        Text("当前回忆率").font(.caption)
                        Text(now, format: .percent.precision(.fractionLength(0)))
                            .font(.largeTitle.bold()).foregroundStyle(theme.accent)
                            .accessibilityIdentifier("analysis.now")
                    }
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text("7 天不复习后").font(.caption)
                        Text(week, format: .percent.precision(.fractionLength(0))).font(.title2.bold())
                    }
                }.monospacedDigit()
                LabeledContent(memory.threshold < date ? "已降至 90% 的估计时间" : "预计降至 90%",
                               value: memory.threshold.formatted(date: .abbreviated, time: .shortened))
                Text("依据 \(memory.count) 组首答" + (memory.count < 3 ? "，样本较少" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            } else { Text("尚无新学或复习首答，暂不预测。") }
        } header: { Text("FSRS-6 · 本机估算") }
        footer: {
            if let fit = row.memory?.parameters {
                Text(fit.summary + "。同组取最低评分。累计至少 60 次间隔满 24 小时的回忆后，尝试拟合初始稳定性、答对增益、遗忘后稳定性和衰减。留出近期记录验证，预测改善才采用。官方安排不变。")
            }
        }
        Section {
            ForEach(WordSkill.allCases, id: \.self) { skill in
                let count = row.scores[skill] ?? SkillCount()
                VStack(alignment: .leading, spacing: 7) {
                    LabeledContent(skill.rawValue, value: count.percent.map { "\($0)% · \(count.correct)/\(count.total)" } ?? "暂无样本")
                    if count.total > 0 {
                        ProgressView(value: Double(count.correct), total: Double(count.total)).tint(theme.accent)
                    }
                }.monospacedDigit().padding(.vertical, 2)
            }
        } header: { Text("五项能力") }
        footer: { Text("独立答对次数 / 该题型首答次数。使用提示或标记蒙对不算独立答对。缺少题型的旧记录不参与统计。") }
    }
}
