import SwiftUI

enum HomeModule: String, CaseIterable, Identifiable {
    case calendar = "复习日历", memory = "记忆曲线", weak = "今日薄弱词", report = "学习质量报告"
    case confusion = "今日易混词"
    case finish = "词书完成预测", exam = "考试倒计时"
    var id: String { rawValue }
    static let key = "study.home.modules"
    static let pocketKey = "pocket.home.modules"
    static let pocketStandard = Self.weak.rawValue
    static let standard = ([Self.confusion] + allCases.filter { $0 != .confusion }).map(\.rawValue).joined(separator: "|")
    static func visible(_ order: String) -> [Self] {
        var seen = Set<Self>()
        return order.split(separator: "|").compactMap { Self(rawValue: String($0)) }.filter { seen.insert($0).inserted }
    }
}

struct ExamGoal {
    let level: String
    let date: Date

    static func read(_ text: String, calendar: Calendar = .current) -> Self? {
        let parts = text.split(separator: "/").map(String.init)
        guard parts.count == 4, ["四级", "六级"].contains(parts[0]),
              let y = Int(parts[1]), let m = Int(parts[2]), let d = Int(parts[3]),
              let date = calendar.date(from: DateComponents(year: y, month: m, day: d)),
              calendar.component(.month, from: date) == m, calendar.component(.day, from: date) == d else { return nil }
        return Self(level: parts[0], date: date)
    }

    var saved: String {
        let c = Calendar.current
        return "\(level)/\(c.component(.year, from: date))/\(c.component(.month, from: date))/\(c.component(.day, from: date))"
    }

    func caption(_ now: Date, calendar: Calendar = .current) -> String {
        let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if gap == 0 { return "\(level) · 今天考试" }
        return gap > 0 ? "距\(level)还有 \(gap) 天" : "\(level) · 考试日期已过"
    }
}

struct EditHome: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pocketFull) private var pocket
    @AppStorage(HomeModule.key) private var classicOrder = HomeModule.standard
    @AppStorage(HomeModule.pocketKey) private var pocketOrder = HomeModule.pocketStandard
    private var order: String {
        get { pocket ? pocketOrder : classicOrder }
        nonmutating set {
            if pocket { pocketOrder = newValue } else { classicOrder = newValue }
        }
    }
    @AppStorage("study.examGoal") private var exam = ""
    @State private var level = "四级"
    @State private var date = Date.now

    var body: some View {
        NavigationStack {
            List {
                if pocket {
                    Section {
                        NavigationLink { CoverEditor() } label: {
                            Label("首页封面", systemImage: "photo.on.rectangle")
                        }.accessibilityIdentifier("settings.cover")
                    }
                }
                Section {
                    ForEach(HomeModule.visible(order)) { module in
                        Button {
                            order = HomeModule.visible(order).filter { $0 != module }.map(\.rawValue).joined(separator: "|")
                        } label: {
                            Label(module.rawValue, systemImage: "minus.circle.fill").foregroundStyle(.primary)
                        }.accessibilityLabel("隐藏" + module.rawValue)
                    }.onMove { offsets, destination in
                        var modules = HomeModule.visible(order)
                        modules.move(fromOffsets: offsets, toOffset: destination)
                        order = modules.map(\.rawValue).joined(separator: "|")
                    }
                } header: { Text("显示 · 拖动排序") }
                footer: {
                    Text(pocket ? "仅调整掌机首页。计划、续答和待同步记录始终保留，账号词书预测在登录后显示。" :
                        "今日计划、续答和待同步记录始终保留。")
                }
                let hidden = HomeModule.allCases.filter { !HomeModule.visible(order).contains($0) }
                if !hidden.isEmpty {
                    Section("可添加") {
                        ForEach(hidden) { module in
                            Button(module.rawValue, systemImage: "plus.circle.fill") {
                                order = (HomeModule.visible(order) + [module]).map(\.rawValue).joined(separator: "|")
                            }
                        }
                    }
                }
                Section {
                    Picker("考试", selection: $level) {
                        Text("四级").tag("四级")
                        Text("六级").tag("六级")
                    }.pickerStyle(.segmented)
                    DatePicker("笔试日期", selection: $date, displayedComponents: .date)
                    Button("保存考试日期") {
                        exam = ExamGoal(level: level, date: date).saved
                        if !HomeModule.visible(order).contains(.exam) {
                            order = (HomeModule.visible(order) + [.exam]).map(\.rawValue).joined(separator: "|")
                        }
                    }.accessibilityIdentifier("home.exam.save")
                    if let goal = ExamGoal.read(exam) {
                        LabeledContent(goal.level, value: goal.date.formatted(date: .abbreviated, time: .omitted))
                        Button("清除考试日期", role: .destructive) { exam = "" }
                    }
                } header: { Text("四六级倒计时") }
                footer: { Text("请按准考证或考试公告填写日期。按本地自然日计算。") }
                Button("恢复默认模块") { order = pocket ? HomeModule.pocketStandard : HomeModule.standard }
            }
            .navigationTitle("编辑首页").navigationBarTitleDisplayMode(.inline)
            .environment(\.editMode, .constant(.active))
            .onAppear {
                if let goal = ExamGoal.read(exam) { level = goal.level; date = goal.date }
            }
            .toolbar { Button("完成") { dismiss() }.accessibilityIdentifier("home.edit.done") }
        }
    }
}

struct BookEstimateRow: View {
    let store: StudyStore
    let account: AccountSession
    let now: Date

    var caption: String {
        guard account.signedIn, account.planIsCurrent, let book = account.plan?.bookId,
              let stamp = account.booksReadAt, Calendar.current.isDate(stamp, inSameDayAs: now),
              let learned = account.bookProgress?.first(where: { $0.id == book })?.learned,
              let total = account.officialBooks.first(where: { $0.id == book })?.totalWords,
              total > 0, learned >= 0, learned <= total else { return "需先核对今日官方词书进度" }
        if learned == total { return "已学完 \(total) 词" }
        guard let forecast = CompletionEstimate.make(book: book, learned: learned, total: total,
                                                       samples: store.training.records.bookSamples ?? [], now: now)
        else { return "还剩 \(total - learned) 词 · 需至少跨 2 天的增长记录" }
        let finish = forecast.finish.formatted(date: .abbreviated, time: .omitted)
        return String(format: "预计 %@ · 近 %d 天日均 %.1f 词", finish, forecast.span, forecast.speed)
    }

    var body: some View {
        HomeFeatureRow(symbol: "book.closed", title: "词书完成预测", detail: caption)
    }
}

struct HomeFeatureRow: View {
    let symbol: String
    let title: String
    let detail: String
    @Environment(\.studyAppearance) private var theme
    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: symbol).font(.title3.weight(.medium))
                .foregroundStyle(theme.accent).frame(width: 40, height: 40)
                .background(theme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(theme.ink)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
        }.padding(.horizontal, 4).padding(.vertical, 6).contentShape(.rect)
    }
}
