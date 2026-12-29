import SwiftUI

private struct PocketPlan {
    struct Slot {
        let mode: StudyMode
        let groups: PlanGroups?
        let enabled: Bool
        let resume: Bool
        let current: Bool

        var title: String {
            if resume { return "继续" + mode.title }
            if enabled { return mode == .review ? "去复习" : "开始新学" }
            if let groups, groups.total > 0 && groups.done >= groups.total { return mode.title + "已完成" }
            return "今日" + mode.title
        }
        var detail: String {
            guard let groups, groups.total > 0 else { return enabled ? "进入" : "暂无安排" }
            return "\(groups.done) / \(groups.total) 组"
        }
    }

    let title: String
    let slots: [Slot]
    let due: Int
    let overdue: Int
    let book: Int32?
    let waiting: Bool

    @MainActor init(store: StudyStore, account: AccountSession, now: Date) {
        let modes: [StudyMode] = [.review, .learning]
        if account.signedIn {
            let plan = account.plan
            title = plan?.book?.title ?? "账号计划"
            let fresh = account.planIsCurrent && plan?.isCurrent(at: now) == true
            waiting = !fresh
            guard fresh, let plan, let current = plan.book else {
                slots = []
                due = 0
                overdue = 0
                book = nil
                return
            }
            book = plan.bookId
            due = plan.selection.due.count
            overdue = plan.selection.overdueCount
            slots = modes.map { mode in
                let group = account.nextPracticeGroup(mode, in: store, at: now)
                let active = group.flatMap { store.state.activeRound(for: $0) }
                return Slot(mode: mode, groups: mode == .review ? current.review : current.learning,
                            enabled: group != nil, resume: active != nil,
                            current: active != nil && active?.id == store.state.round?.id)
            }
        } else {
            title = "本机词库"
            book = nil
            waiting = false
            let state = store.state
            let pending = state.available(.review, now: now)
            let today = Calendar.current.startOfDay(for: now)
            due = pending.count
            overdue = pending.filter { (state.progress[$0.id]?.due ?? now) < today }.count
            slots = modes.map { mode in
                let active = state.activeLocalRound(mode)
                let groups = state.groups(mode, on: now)
                return Slot(mode: mode, groups: PlanGroups(done: groups.done, total: groups.total),
                            enabled: active != nil || groups.done < groups.total, resume: active != nil,
                            current: active != nil && active?.id == state.round?.id)
            }
        }
    }

    var initial: Int {
        slots.firstIndex(where: \.current) ?? slots.firstIndex(where: \.resume)
            ?? slots.firstIndex(where: \.enabled) ?? 0
    }
    var done: Int { slots.reduce(0) { $0 + ($1.groups?.done ?? 0) } }
    var total: Int { slots.reduce(0) { $0 + ($1.groups?.total ?? 0) } }
    var finished: Bool { total > 0 && done >= total && !slots.contains(where: \.enabled) }
    var dueText: String { "\(due) 词" + (overdue > 0 ? " · 含逾期 \(overdue)" : "") }
}

private enum PocketHomePanel: Int, Identifiable {
    case login, editor
    var id: Int { rawValue }
}

private enum PocketHomePage: Hashable {
    case weak, account, calendar, memory, report, confusion, forecast
    case due(Int32), extra(Int32)
}

struct PocketToday: View {
    let store: StudyStore
    let account: AccountSession
    let openRound: (UUID) -> Void
    @Environment(\.practicePresented) private var inPractice
    @Environment(\.pocketActive) private var active
    @Environment(\.pocketInk) private var ink
    @Environment(\.studyFonts) private var fonts
    @Environment(\.scenePhase) private var phase
    @State private var now = Date.now
    @State private var page: PocketHomePage?
    @State private var panel: PocketHomePanel?
    @AppStorage(HomeModule.pocketKey) private var modules = HomeModule.pocketStandard
    @AppStorage("study.examGoal") private var exam = ""
    @State private var preparing: StudyMode?
    @State private var opening: Task<Void, Never>?
    @State private var retrying: UUID?
    @State private var rewards = PocketRewards(receipts: [])
    @State private var quality: LearningQuality?

    private var running: Bool { active && !inPractice && phase == .active && panel == nil && page == nil }

    var body: some View {
        Group {
            if !inPractice {
                menu(PocketPlan(store: store, account: account, now: now))
            } else {
                // Do not make this hidden menu observe every submitted answer.
                Color.clear
            }
        }
        .navigationDestination(item: $page) { destination in
            switch destination {
            case .calendar:
                if account.signedIn {
                    PocketCalendar(store: store, account: account, openRound: openRound)
                } else {
                    PocketLocalCalendar(store: store, now: now).pocketExpanded()
                }
            case .memory:
                if account.signedIn {
                    if let plan = account.plan, account.planIsCurrent, plan.isCurrent(at: .now) {
                        MemoryWordsView(account: account, bookID: plan.bookId).pocketExpanded()
                    } else {
                        PocketAccountDetails(account: account).pocketExpanded()
                    }
                } else {
                    LearningAnalysis(journal: store.training).pocketExpanded()
                }
            case .confusion: ConfusionView(journal: store.training).pocketExpanded()
            case .report: QualityReport(store: store).pocketExpanded()
            case .forecast: StudyDashboard(store: store, account: account).pocketExpanded()
            case .extra(let book):
                MemoryWordsView(account: account, bookID: book, filter: .extra).pocketExpanded()
            case .weak:
                if let quality {
                    WeakWordList(store: store, report: quality).pocketExpanded()
                }
            case .account:
                PocketAccountDetails(account: account).pocketExpanded()
            case .due(let book):
                MemoryWordsView(account: account, bookID: book, filter: .due) { plan in
                    start(.review, expected: plan)
                }.pocketExpanded()
            }
        }
        .sheet(item: $panel) { destination in
            switch destination {
            case .login: AccountLoginView(account: account)
            case .editor: EditHome()
            }
        }
        .onChange(of: active) { _, visible in
            if !visible { opening?.cancel() }
        }
        .onChange(of: page) { _, _ in opening?.cancel() }
        .onChange(of: panel) { _, _ in opening?.cancel() }
        .task(id: running) {
            guard running else { return }
            while !Task.isCancelled {
                now = .now
                if account.signedIn && !account.busy { await account.refresh() }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        .task(id: running ? Calendar.current.startOfDay(for: now) : nil) {
            guard running else { return }
            let date = Date.now
            let receipts = store.state.receipts
            let insights = store.training.insights
            let snapshot = await Task.detached(priority: .utility) {
                (PocketRewards(receipts: receipts, insights: insights, now: date),
                 LearningQuality(insights, now: date))
            }.value
            guard !Task.isCancelled else { return }
            rewards = snapshot.0
            quality = snapshot.1
        }
    }

    private func menu(_ plan: PocketPlan) -> some View {
        let sync = !store.state.pendingSync.isEmpty ? "待同步" :
            plan.waiting ? "待更新" : account.busy ? "同步中" : "已读取"
        let status = "连续 \(rewards.streak) 天" + (account.signedIn ? " · \(sync)" : " · Lv.\(rewards.level)")
        return PocketMenu(title: plan.title, subtitle: status, rows: rows(plan), initial: plan.initial) {
            VStack(spacing: 8) {
                PocketTodayScene(date: now, started: plan.done > 0 || plan.slots.contains(where: \.resume),
                                 finished: plan.finished, unlocked: rewards.unlockedScenes)
                HStack(alignment: .firstTextBaseline) {
                    Text(plan.waiting ? "等待更新" : "今日计划")
                        .font(fonts.chinese(20, .title3.bold(), relativeTo: .title3))
                    Spacer(minLength: 4)
                    if plan.total > 0 {
                        Text("\(plan.done) / \(plan.total) 组")
                            .font(fonts.chinese(14, .subheadline.bold(), relativeTo: .subheadline))
                            .monospacedDigit()
                    } else if plan.waiting && account.busy {
                        ProgressView().tint(ink)
                    }
                }.padding(.horizontal, 5)
                if plan.total > 0 {
                    ProgressView(value: Double(min(plan.done, plan.total)), total: Double(plan.total))
                        .tint(ink).padding(.horizontal, 5).accessibilityLabel("今日完成进度")
                }
            }.padding(.bottom, 5)
        }
        .id(plan.book)
    }

    private func rows(_ plan: PocketPlan) -> [PocketRow] {
        var items = [PocketRow]()
        for slot in plan.slots {
            let mode = slot.mode
            items.append(PocketRow(slot.title, mode == .review ? "arrow.counterclockwise" : "book",
                                   detail: taskDetail(slot, plan: plan),
                                   id: "practice.start.\(mode.rawValue)", enabled: slot.enabled || account.signedIn) {
                if slot.enabled {
                    start(mode, expected: account.plan)
                } else if account.signedIn {
                    page = .account
                }
            })
        }
        if plan.slots.isEmpty {
            items.append(PocketRow(plan.waiting ? "读取今日计划" : "查看词书与计划", "arrow.clockwise",
                                   detail: account.busy ? "读取中…" : "查看账号",
                                   id: "pocket.today.reload") {
                if plan.waiting && !account.busy { refresh() }
                page = .account
            })
        }
        if let book = plan.book {
            for receipt in store.state.pendingSync where receipt.bookID == book && receipt.nativeRound != nil {
                items.append(PocketRow("重试同步 · \(receipt.mode.title)", "arrow.triangle.2.circlepath",
                                       detail: retrying == receipt.id ? "同步中…" : "\(receipt.wordCount) 词",
                                       id: "pocket.sync.\(receipt.id)") { retry(receipt) })
            }
            items.append(PocketRow("到期词明细", "calendar", detail: plan.dueText, id: "memory.due") {
                page = .due(book)
            })
            if let current = account.plan, account.planIsCurrent {
                let extra = current.extraRecallTopics(at: now).count
                if extra > 0 {
                    items.append(PocketRow("加量回看", "rectangle.stack", detail: "\(extra) 词", id: "memory.extra") {
                        page = .extra(book)
                    })
                }
            }
        }
        for module in HomeModule.visible(modules) {
            if let shortcut = shortcut(module) { items.append(shortcut) }
        }
        if !account.signedIn {
            items.append(PocketRow("登录百词斩", "person", detail: "同步账号计划", id: "pocket.today.login") {
                panel = .login
            })
        } else if !plan.slots.isEmpty {
            let detail = account.busy ? "读取中…" : (account.plan?.readAt.formatted(.dateTime.hour().minute()) ?? "")
            items.append(PocketRow("刷新计划", "arrow.clockwise", detail: detail, id: "pocket.today.refresh") {
                refresh()
            })
        }
        return items
    }

    private func taskDetail(_ slot: PocketPlan.Slot, plan: PocketPlan) -> String {
        if preparing == slot.mode { return "载入中…" }
        guard slot.mode == .review, !account.signedIn, plan.due > 0 else { return slot.detail }
        let count = plan.overdue > 0 ? "逾期 \(plan.overdue) 词" : "到期 \(plan.due) 词"
        return count + " · " + slot.detail
    }

    // Only shortcuts deliberately pinned to this home appear next to the daily tasks.
    private func shortcut(_ module: HomeModule) -> PocketRow? {
        switch module {
        case .weak:
            let weak = quality.map { "\($0.risks.filter(\.today).count) 词" } ?? "…"
            return PocketRow("今日薄弱词", "scope", detail: weak, id: "home.weak", enabled: quality != nil) {
                page = .weak
            }
        case .calendar:
            return PocketRow("复习日历", "calendar", detail: "未来 7 天", id: "home.calendar") { page = .calendar }
        case .memory:
            return PocketRow(account.signedIn ? "记忆曲线" : "本机记忆预测", "waveform.path.ecg",
                             id: "home.memory") { page = .memory }
        case .report:
            let score = quality?.period(7).rate.map { "近 7 天 \($0)%" } ?? ""
            return PocketRow("学习质量报告", "chart.bar", detail: score, id: "home.report") { page = .report }
        case .confusion:
            let pair = store.training.records.ranked.first { entry in
                entry.lastMiss.map { Calendar.current.isDate($0, inSameDayAs: now) } ?? false
            }
            return PocketRow("今日易混词", "arrow.left.arrow.right", detail: pair.map { "\($0.target) / \($0.wrong)" } ?? "",
                             id: "home.confusion") { page = .confusion }
        case .finish:
            guard account.signedIn else { return nil }
            let forecast = BookEstimateRow(store: store, account: account, now: now)
            return PocketRow("词书完成预测", "book.closed", detail: forecast.caption, id: "home.finish") { page = .forecast }
        case .exam:
            let caption = ExamGoal.read(exam)?.caption(now) ?? "设置考试日期"
            return PocketRow(caption, "calendar.badge.clock", id: "home.exam") { panel = .editor }
        }
    }

    private func refresh() {
        guard account.signedIn, !account.busy else { return }
        Task { await account.refresh() }
    }

    private func start(_ mode: StudyMode, expected: AccountPlan?) {
        guard preparing == nil, active, !inPractice else { return }
        if !account.signedIn {
            guard expected == nil, let id = store.begin(mode) else { return }
            openRound(id)
            return
        }
        guard let expected, account.nextPracticeGroup(mode, in: store, at: .now) != nil else {
            refresh()
            return
        }
        preparing = mode
        opening = Task { @MainActor in
            defer { preparing = nil; opening = nil }
            do {
                // Join a scheduled refresh if it is underway. Never open an old
                // book or let a delayed response push past another destination.
                if account.busy { await account.refresh() }
                try Task.checkCancellation()
                guard active, !inPractice, panel == nil, account.profileStore === store else { return }
                if let id = try await account.prepareGroup(mode, expected: expected, store: store),
                   !Task.isCancelled, active, !inPractice, account.profileStore === store {
                    openRound(id)
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { store.alert = "无法打开本组，\(error.localizedDescription)" }
            }
        }
    }

    private func retry(_ receipt: StudyReceipt) {
        guard retrying == nil, !account.busy else { return }
        retrying = receipt.id
        Task { @MainActor in
            defer { retrying = nil }
            if !(await account.sync(receipt, store: store)) {
                store.alert = account.syncReport ?? account.message ?? "本组记录尚未同步。"
            }
        }
    }
}

private struct PocketLocalCalendar: View {
    let store: StudyStore
    let now: Date

    var body: some View {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        let dates = (0...7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let data = store.state.progress.values.reduce(into: [Date: Int]()) { counts, item in
            let due = max(start, calendar.startOfDay(for: item.due))
            counts[due, default: 0] += 1
        }
        List {
            Section {
                ForEach(dates, id: \.self) { day in
                    LabeledContent(day == start ? "今天（含逾期）" : day.formatted(.dateTime.month().day().weekday()),
                                   value: "\(data[day, default: 0]) 词")
                }
            } footer: { Text("按本机词库的到期日统计，未来 7 天会随复习更新。") }
        }
        .navigationTitle("本机复习日历")
    }
}
