import SwiftUI

struct TodayView: View {
    @Environment(\.studyAppearance) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.practicePresented) private var practicePresented
    @Environment(\.scenePhase) private var phase
    @State private var homeVisible = true
    @State private var preparing: StudyMode?
    @State private var retrying: UUID?
    @AppStorage(HomeModule.key) private var modules = HomeModule.standard
    @AppStorage("study.examGoal") private var exam = ""
    @State private var editor = false
    @State private var coverEditor = false
    @State private var week: WeekActivity?
    @State private var snapshot: LearningQuality?
    @State private var lookup = false
    @State private var quick = false
    @State private var login = false
    @State private var planDetails = false
    let store: StudyStore
    let account: AccountSession
    let openRound: (UUID) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    // Keep the home screen during the cover transition. After it disappears,
                    // avoid re-running plan selection and history summaries on each answer.
                    if homeVisible || !practicePresented {
                        VStack(alignment: .leading, spacing: 14) {
                            heading(context.date)
                            if !account.signedIn || account.plan?.book != nil {
                                planBanner(on: context.date)
                            }
                            pendingActions()
                            if !account.signedIn {
                                Button { login = true } label: {
                                    Label("登录查看今日计划", systemImage: "person.crop.circle")
                                        .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                                }.accessibilityLabel("登录查看今日计划")
                            }

                            PlanSummary(store: store, account: account, date: context.date) { mode in
                                if let plan = account.plan, account.signedIn {
                                    startAccount(mode, plan: plan)
                                } else if !account.signedIn, let id = store.begin(mode) { openRound(id) }
                            }
                            if account.signedIn && account.plan?.book == nil {
                                AccountPlanCard(account: account, now: context.date)
                            }
                            if let week {
                                NavigationLink { StudyDashboard(store: store, account: account) } label: {
                                    HomeWeek(activity: week)
                                }.buttonStyle(.plain).accessibilityIdentifier("home.week")
                            }
                            ForEach(HomeModule.visible(modules)) { module in
                                homeModule(module, date: context.date)
                            }
                            .buttonStyle(.plain)
                            if account.signedIn, let plan = account.plan, plan.book != nil {
                                supplementary(plan, now: context.date)
                            }
                            Button("编辑首页", systemImage: "slider.horizontal.3") { editor = true }
                                .buttonStyle(.glass).frame(maxWidth: .infinity)
                                .accessibilityIdentifier("home.edit")
                        }
                        .frame(maxWidth: 600)
                        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 18)
                        .frame(maxWidth: .infinity)
                        .task(id: "\(practicePresented)-\(phase == .active)-\(Calendar.current.startOfDay(for: context.date))-\(store.state.receipts.last?.id.uuidString ?? "")") {
                            guard !practicePresented, phase == .active else { return }
                            let data = store.training.insights
                            let now = context.date
                            let result = await Task.detached(priority: .utility) {
                                (LearningQuality(data, now: now), WeekActivity(data, on: now))
                            }.value
                            if !Task.isCancelled {
                                snapshot = result.0
                                week = result.1
                            }
                        }
                        .onChange(of: account.plan?.studyDay(at: context.date)) { _, day in
                            if let day, let plan = account.plan, day != plan.studyDay(at: plan.readAt) {
                                refreshWhenActive()
                            }
                        }
                    }
                }
            }
            .onAppear { homeVisible = true }
            .onDisappear { homeVisible = false }
            .background(theme.homeCanvas(in: colorScheme).ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $coverEditor) {
                NavigationStack {
                    CoverEditor().toolbar { Button("完成") { coverEditor = false }.accessibilityIdentifier("cover.done") }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $editor) { EditHome() }
            .sheet(isPresented: $lookup) { LookupSheet(store: store) }
            .sheet(isPresented: $quick) { QuickStudySheet(store: store, account: account) }
            .sheet(isPresented: $login) { AccountLoginView(account: account) }
            .sheet(isPresented: $planDetails) {
                NavigationStack {
                    ScrollView { AccountPlanCard(account: account, now: .now).padding() }
                        .navigationTitle("词书与计划").navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("完成") { planDetails = false } }
                }
                .presentationDetents([.medium, .large])
            }
            .task(id: phase == .active && account.signedIn && !practicePresented) {
                guard phase == .active, account.signedIn, !practicePresented else { return }
                while !Task.isCancelled {
                    if !account.busy { await account.refresh() }
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                }
            }
            .refreshable { await account.refresh() }
        }
    }

    @ViewBuilder private func homeModule(_ item: HomeModule, date: Date) -> some View {
        switch item {
        case .confusion:
            let today = store.training.records.ranked.first { pair in
                pair.lastMiss.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false
            }
            NavigationLink { ConfusionView(journal: store.training) } label: {
                HomeFeatureRow(symbol: "arrow.left.arrow.right", title: "今日易混词",
                               detail: today.map { "\($0.target)    /    \($0.wrong)" } ?? "今天暂无误选，查看易混词本")
            }.accessibilityIdentifier("home.confusion")
        case .calendar:
            if account.signedIn, let plan = account.plan, plan.book != nil {
                ReviewCalendarCard(account: account, plan: plan, now: date) { startAccount(.review, plan: $0) }
            } else if !account.signedIn { guestCalendar(on: date) }
        case .memory:
            if account.signedIn, let plan = account.plan, let book = plan.book {
                MemoryHomeCard(account: account, plan: plan, title: book.title).id(plan.bookId)
            } else if !account.signedIn {
                Button { login = true } label: {
                    HomeFeatureRow(symbol: "brain.head.profile", title: "记忆曲线", detail: "登录后查看官方记忆记录")
                }
            }
        case .weak:
            if let snapshot {
                let count = snapshot.risks.filter(\.today).count
                NavigationLink { WeakWordList(store: store, report: snapshot) } label: {
                    HomeFeatureRow(symbol: "scope", title: "今日薄弱词",
                                   detail: count == 0 ? "查看顽固词和疑似假性掌握" : "\(count) 词 · 查看原因与强化练习")
                }.accessibilityIdentifier("home.weak")
            }
        case .report:
            NavigationLink { QualityReport(store: store) } label: {
                HomeFeatureRow(symbol: "chart.bar.xaxis", title: "学习质量报告",
                               detail: snapshot?.period(7).rate.map { "近 7 天独立答对率 \($0)%" } ?? "查看首答与学习趋势")
            }.accessibilityIdentifier("home.report")
        case .finish:
            if account.signedIn {
                NavigationLink { StudyDashboard(store: store, account: account) } label: {
                    BookEstimateRow(store: store, account: account, now: date)
                }
            }
        case .exam:
            Button { editor = true } label: {
                let goal = ExamGoal.read(exam)
                HomeFeatureRow(symbol: "calendar.badge.clock", title: goal?.caption(date) ?? "四六级倒计时",
                               detail: goal?.date.formatted(date: .abbreviated, time: .omitted) ?? "设置笔试日期")
            }.accessibilityIdentifier("home.exam")
        }
    }

    private func refreshWhenActive() {
        guard phase == .active else { return }
        Task { await account.refresh() }
    }

    private func heading(_ date: Date) -> some View {
        HStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("今天").font(.largeTitle.bold())
                    Text(date, format: .dateTime.month().day().weekday(.wide))
                        .font(.subheadline).foregroundStyle(.secondary)
                }.fixedSize()
                VStack(alignment: .leading, spacing: 3) {
                    Text("今天").font(.largeTitle.bold())
                    Text(date, format: .dateTime.month().day()).font(.caption).foregroundStyle(.secondary)
                }
            }.foregroundStyle(theme.ink)
            Spacer(minLength: 0)
            HStack(spacing: 0) { shortcuts }
                .font(.body.weight(.medium)).buttonStyle(.plain)
            Button { lookup = true } label: {
                Image(systemName: "magnifyingglass").font(.title3.weight(.medium))
                    .frame(width: 44, height: 44).contentShape(.circle)
            }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel("查单词").accessibilityIdentifier("tools.lookup")
        }
        .padding(.horizontal, 3)
    }

    private func planBanner(on date: Date) -> some View {
        let plan = account.signedIn ? account.plan : nil
        let fresh = plan.map { $0.studyDay(at: date) == $0.studyDay(at: $0.readAt) && account.planIsCurrent } ?? true
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "book")
                    Text(plan?.book?.title ?? "本机词库")
                        .lineLimit(2).minimumScaleFactor(0.85)
                    if account.signedIn {
                        Button { planDetails = true } label: {
                            Image(systemName: "chevron.right").font(.caption.bold())
                                .frame(width: 32, height: 44).contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityLabel("词书与计划")
                    }
                }
                .font(.subheadline.weight(.medium)).foregroundStyle(theme.accent)
                .frame(minHeight: 44, alignment: .leading)
                .padding(.trailing, 44)
                if !fresh {
                    Text("上次计划 · 等待更新").font(.caption.weight(.medium)).foregroundStyle(theme.ink)
                }
                planAction(.learning, plan: plan, on: date)
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 21)
            .frame(maxWidth: .infinity, minHeight: 206, alignment: .leading)
            .background { PlanSky() }
            .clipShape(shape)
            .overlay { shape.strokeBorder(theme.accent.opacity(0.08), lineWidth: 1).allowsHitTesting(false) }
            .overlay(alignment: .topTrailing) {
                Button { coverEditor = true } label: {
                    Image(systemName: "photo").font(.body.weight(.medium)).foregroundStyle(theme.ink)
                        .frame(width: 34, height: 34).background(theme.surface.opacity(0.91), in: Circle())
                        .frame(width: 44, height: 44).contentShape(.rect)
                }.buttonStyle(.plain).padding(9)
                 .accessibilityLabel("更换首页封面").accessibilityIdentifier("home.cover")
            }
            planAction(.review, plan: plan, on: date)
        }
    }

    @ViewBuilder
    private func planAction(_ mode: StudyMode, plan: AccountPlan?, on day: Date) -> some View {
        if let plan, let book = plan.book {
            let group = account.nextPracticeGroup(mode, in: store, at: day)
            let active = group?.nativeRound != nil && group.flatMap { store.state.activeRound(for: $0) } != nil
            meter(mode, groups: mode == .learning ? book.learning : book.review,
                  enabled: group != nil && preparing == nil && !account.busy, continuing: active,
                  caption: caption(mode, group: group, plan: plan, on: day)) {
                startAccount(mode, plan: plan)
            }
        } else if !account.signedIn {
            let groups = store.state.groups(mode, on: day)
            let count = store.state.available(mode, now: day).count
            let active = store.state.activeLocalRound(mode) != nil
            meter(mode, groups: PlanGroups(done: groups.done, total: groups.total), enabled: active || count > 0,
                  continuing: active, caption: "\(count) 词") {
                if let id = store.begin(mode) { openRound(id) }
            }
        }
    }

    private func meter(_ mode: StudyMode, groups: PlanGroups?, enabled: Bool, continuing: Bool,
                       caption: String, start: @escaping () -> Void) -> some View {
        let loading = preparing == mode
        let complete = groups.map { $0.total > 0 && $0.done >= $0.total } ?? false
        let title = continuing ? "继续\(mode.title)" : (mode == .learning ? "开始新学" : "去复习")
        let status = loading ? "载入中" : (enabled || continuing ? title : (complete ? "已完成" : "暂无任务"))
        let count = groups.map { "\($0.done) / \($0.total) 组" } ?? "暂无任务"
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                 : AnyLayout(HStackLayout(spacing: 12))
        return Button(action: start) {
            if mode == .learning {
                VStack(alignment: .leading, spacing: 8) {
                    if let groups, groups.total > 0 {
                        Text(complete && !continuing ? "新学已完成" : "新学第 \(min(groups.total, groups.done + 1)) 组")
                            .font(.title2.bold()).monospacedDigit()
                        Text("今日共 \(groups.total) 组 · \(caption)")
                            .font(.subheadline.weight(.medium))
                    } else {
                        Text("今日新学").font(.title2.bold())
                        Text(caption).font(.subheadline.weight(.medium))
                    }
                    HStack(spacing: 14) {
                        Text(status).font(.headline)
                        if loading { ProgressView().tint(.white) }
                        else { Image(systemName: enabled ? "arrow.right" : (complete ? "checkmark" : "minus")).font(.body.weight(.medium)) }
                    }
                    .padding(.horizontal, 19).frame(minHeight: 48)
                    .foregroundStyle(.white)
                    .background(theme.solid, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.top, 13)
                }.multilineTextAlignment(.leading).foregroundStyle(theme.ink)
            } else {
                layout {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("复习").font(.headline)
                            Text("已完成 \(count)").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(caption).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading).monospacedDigit()
                    Text(status).font(.subheadline.bold()).foregroundStyle(theme.accent)
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .foregroundStyle(theme.ink)
                .padding(.horizontal, 17).padding(.vertical, 16)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(title) \(count)，\(caption)"))
        .accessibilityIdentifier("practice.start.\(mode.rawValue)")
        .disabled(!enabled)
    }

    private func guestCalendar(on day: Date) -> some View {
        VStack(spacing: 14) {
            VStack(spacing: 12) {
                HStack {
                    Text("复习日历").font(.headline)
                    Spacer()
                    Text("未来 7 天").font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { offset in
                        let date = Calendar.current.date(byAdding: .day, value: offset, to: day) ?? day
                        HomeWeekday(weekday: offset == 0 ? "今" : String(date.formatted(.dateTime.weekday(.narrow))),
                                    date: Calendar.current.component(.day, from: date), selected: offset == 0)
                    }
                }.dynamicTypeSize(...DynamicTypeSize.xLarge)
            }.padding(17).background(theme.surface, in: RoundedRectangle(cornerRadius: 24))
        }
    }

    @ViewBuilder private var shortcuts: some View {
        Button { quick = true } label: {
            Image(systemName: "bolt.fill").frame(width: 44, height: 44).contentShape(.circle)
        }
            .accessibilityLabel("刷词模式").accessibilityIdentifier("tools.quick")
        Button {
            if let id = store.begin(.spelling) { openRound(id) }
        } label: {
            Image(systemName: "keyboard").frame(width: 44, height: 44).contentShape(.circle)
        }
        .accessibilityLabel("拼写练习").accessibilityIdentifier("practice.start.spelling")
        .disabled(store.state.words.isEmpty)
    }

    private func supplementary(_ plan: AccountPlan, now: Date) -> some View {
        VStack(spacing: 14) {
            let extra = plan.extraRecallTopics(at: now)
            if !extra.isEmpty && account.planIsCurrent {
                NavigationLink {
                    MemoryWordsView(account: account, bookID: plan.bookId, filter: .extra)
                } label: {
                    HStack {
                        Label("加量回看", systemImage: "rectangle.stack")
                        Spacer()
                        Text("\(extra.count) 词").monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                }.accessibilityIdentifier("memory.extra")
            }
            Button { planDetails = true } label: {
                HStack {
                    Label("词书进度与账号", systemImage: "person.crop.circle")
                    Spacer()
                    Text(plan.readAt, format: .dateTime.hour().minute()).font(.footnote)
                    Image(systemName: "chevron.right").font(.caption)
                }
            }
        }
        .font(.subheadline.weight(.medium))
        .padding(18).background(theme.surface, in: RoundedRectangle(cornerRadius: 24))
    }

    @ViewBuilder
    private func pendingActions() -> some View {
        if account.signedIn, let plan = account.plan, plan.book != nil {
            ForEach(store.state.pendingSync.filter { $0.bookID == plan.bookId && $0.nativeRound != nil }) { receipt in
                Button {
                    Task {
                        guard retrying == nil else { return }
                        retrying = receipt.id
                        defer { retrying = nil }
                        if !(await account.sync(receipt, store: store)) {
                            store.alert = account.syncReport ?? account.message ?? "本组学习记录尚未同步。"
                        }
                    }
                } label: {
                    Label("\(receipt.date.formatted(.dateTime.month().day())) \(receipt.mode.title) · \(receipt.wordCount) 词 · \(retrying == receipt.id ? "同步中…" : "重试同步")",
                          systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(account.busy || retrying != nil)
            }
        } else if account.signedIn && !account.busy && account.plan == nil {
            Button("重新读取账号计划") { Task { await account.refresh() } }
        }
    }

    private func caption(_ mode: StudyMode, group: AccountStudyGroup?, plan: AccountPlan, on day: Date) -> String {
        if preparing == mode { return "正在载入词书…" }
        if !account.planIsCurrent || plan.studyDay(at: day) != plan.studyDay(at: plan.readAt) {
            return "等待读取今日计划"
        }
        if mode == .review, group != nil, !plan.selection.due.isEmpty {
            let late = plan.selection.overdueCount
            return "待复习 \(plan.selection.due.count) 词" + (late > 0 ? "，含 \(late) 个逾期词" : "")
        }
        if let group { return "本组 \(group.topics.count) 词" }
        if mode == .review && plan.selection.due.isEmpty && plan.publishedRounds.allSatisfy({ $0.mode != .review }) {
            return plan.selection.reviewedToday > 0 ? "今日到期词已复习完" : "今天没有到期词"
        }
        if plan.nextGroup(mode, at: day) != nil { return "等待账号计划更新" }
        return "今日无待完成的\(mode.title)组"
    }

    private func startAccount(_ mode: StudyMode, plan: AccountPlan) {
        guard preparing == nil, account.nextPracticeGroup(mode, in: store, at: .now) != nil else { return }
        preparing = mode
        Task { @MainActor in
            defer { preparing = nil }
            do {
                if let id = try await account.prepareGroup(mode, expected: plan, store: store) { openRound(id) }
            } catch {
                store.alert = "无法打开本组：\(error.localizedDescription)"
            }
        }
    }

}

struct PlanCardFill: View {
    @Environment(\.studyAppearance) private var theme
    @Environment(\.colorScheme) private var scheme
    let corner: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        shape
            .fill(theme == .standard ? Color(.systemBackground) : theme.homeSurface(in: scheme))
            .overlay {
                shape.fill(LinearGradient(colors: [theme.accent.opacity(0.14), .clear],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            }
    }
}
