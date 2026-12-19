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
                            PlanSummary(store: store, account: account, date: context.date) { mode in
                                if let plan = account.plan, account.signedIn {
                                    startAccount(mode, plan: plan)
                                } else if !account.signedIn, let id = store.begin(mode) { openRound(id) }
                            }
                            if account.signedIn && account.plan?.book == nil {
                                AccountPlanCard(account: account, now: context.date)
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
                            let result = await Task.detached(priority: .utility) { LearningQuality(data, now: context.date) }.value
                            if !Task.isCancelled { snapshot = result }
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
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(date, format: .dateTime.month().day().weekday(.wide))
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Text("今天").font(.largeTitle.bold())
            }
            Spacer()
            GlassEffectContainer(spacing: 7) {
                HStack(spacing: 8) {
                    shortcuts
                }
                .font(.body.weight(.medium))
                .buttonStyle(.plain)
            }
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
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 4) {
                Text(fresh ? "今日计划" : "上次计划").font(.title2.bold())
                HStack(spacing: 4) {
                    Text(plan?.book?.title ?? "本机词库").font(.subheadline.weight(.medium))
                        .lineLimit(2).minimumScaleFactor(0.85)
                    if account.signedIn {
                        Button { planDetails = true } label: {
                            Image(systemName: "chevron.right").font(.caption.bold())
                                .frame(width: 24,height: 24).contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityLabel("词书与计划")
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
            .padding(.trailing, typeSize.isAccessibilitySize ? 0 : 114)
            .padding(.horizontal, 10)
            layout {
                planAction(.learning, plan: plan, on: date)
                planAction(.review, plan: plan, on: date)
            }
        }
        .foregroundStyle(.white)
        .padding(12)
        .background { PlanSky() }
        .clipShape(RoundedRectangle(cornerRadius: 29, style: .continuous))
        .shadow(color: theme.solid.opacity(colorScheme == .dark ? 0.06 : 0.19), radius: 12, y: 6)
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
        let title = continuing ? "继续\(mode.title)" : mode.title
        return Button(action: start) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 3)
                    if loading { ProgressView().tint(.white) }
                    else if enabled { Image(systemName: "chevron.right").font(.caption.bold()) }
                    else if let groups, groups.total > 0, groups.done >= groups.total {
                        Image(systemName: "checkmark.circle.fill").font(.subheadline)
                    }
                }
                if let groups {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(groups.done)").font(.system(size: 32, weight: .semibold, design: .rounded))
                        Text("/ \(groups.total) 组").font(.subheadline.weight(.medium))
                    }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.66)
                } else {
                    Text("暂无任务").font(.headline).frame(minHeight: 38)
                }
                ProgressView(value: Double(groups?.done ?? 0), total: Double(max(1, groups?.total ?? 1)))
                    .tint(.white).background(.white.opacity(0.17), in: Capsule())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 15).padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.125), in: RoundedRectangle(cornerRadius: 21))
            .overlay { RoundedRectangle(cornerRadius: 21).strokeBorder(.white.opacity(0.35), lineWidth: 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title + (groups.map { " \($0.done) / \($0.total) 组" } ?? " 暂无任务")))
        .accessibilityHint(Text(caption))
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
                Divider()
                Button { login = true } label: {
                    HStack {
                        Label("登录查看今日计划", systemImage: "calendar")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }.font(.subheadline.weight(.medium)).contentShape(.rect)
                }.accessibilityLabel("登录查看今日计划")
            }.padding(17).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        }
    }

    @ViewBuilder private var shortcuts: some View {
        Button { quick = true } label: {
            Image(systemName: "bolt.fill").frame(width: 44, height: 44).contentShape(.circle)
        }.glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel("刷词模式").accessibilityIdentifier("tools.quick")
        Button {
            if let id = store.begin(.spelling) { openRound(id) }
        } label: {
            Image(systemName: "keyboard").frame(width: 44, height: 44).contentShape(.circle)
        }
        .glassEffect(.regular.interactive(), in: Circle())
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
        .padding(18).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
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
