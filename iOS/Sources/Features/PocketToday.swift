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
    case login, more, cover, lookup, quick
    var id: Int { rawValue }
}

private enum PocketHomePage: Hashable {
    case profile, weak, account
    case due(Int32)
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
    @State private var deferredRound: UUID?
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
            case .profile:
                PocketProfile(store: store, account: account)
            case .weak:
                if let quality {
                    WeakWordList(store: store, report: quality).pocketExpanded()
                }
            case .account:
                ScrollView { AccountPlanCard(account: account, now: .now).padding(8) }
                    .navigationTitle("词书与计划").navigationBarTitleDisplayMode(.inline).pocketExpanded()
            case .due(let book):
                MemoryWordsView(account: account, bookID: book, filter: .due) { plan in
                    start(.review, expected: plan)
                }.pocketExpanded()
            }
        }
        .sheet(item: $panel, onDismiss: resumeAfterSheet) { destination in
            switch destination {
            case .login:
                AccountLoginView(account: account)
            case .cover:
                NavigationStack {
                    CoverEditor().toolbar { Button("完成") { panel = nil } }
                }
            case .more:
                TodayView(store: store, account: account) { round in
                    deferredRound = round
                    panel = nil
                }
                .presentationDragIndicator(.visible)
            case .quick:
                QuickStudySheet(store: store, account: account)
            case .lookup:
                LookupSheet(store: store)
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
        let sync = !account.signedIn ? "本机" : !store.state.pendingSync.isEmpty ? "待同步" :
            plan.waiting ? "待更新" : account.busy ? "同步中" : "已读取"
        let status = "Lv.\(rewards.level) · 连续 \(rewards.streak) 天 · \(sync)"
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
                                   detail: preparing == mode ? "载入中…" : slot.detail,
                                   id: "practice.start.\(mode.rawValue)") {
                if slot.enabled {
                    start(mode, expected: account.plan)
                } else if account.signedIn {
                    page = .account
                } else {
                    panel = .more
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
            items.append(PocketRow("今日待复习", "calendar", detail: plan.dueText, id: "memory.due") {
                page = .due(book)
            })
        } else if !account.signedIn && plan.due > 0 {
            items.append(PocketRow("今日待复习", "calendar", detail: plan.dueText, id: "pocket.today.due") {
                start(.review, expected: nil)
            })
        }
        let weak = quality.map { "\($0.risks.filter(\.today).count) 词" } ?? "…"
        items.append(PocketRow("今日薄弱词", "scope", detail: weak, id: "home.weak") {
            if quality != nil { page = .weak }
        })
        items.append(PocketRow("玩家档案", "person.crop.square", detail: "\(rewards.xp) XP", id: "pocket.today.profile") {
            page = .profile
        })
        if !account.signedIn {
            items.append(PocketRow("登录百词斩", "person", detail: "获取官方计划", id: "pocket.today.login") {
                panel = .login
            })
        } else {
            let detail = account.busy ? "读取中…" : (account.plan?.readAt.formatted(.dateTime.hour().minute()) ?? "")
            items.append(PocketRow("刷新账号计划", "arrow.clockwise", detail: detail, id: "pocket.today.refresh") {
                refresh()
            })
        }
        items.append(PocketRow("查单词", "magnifyingglass", id: "tools.lookup") { panel = .lookup })
        items.append(PocketRow("刷词模式", "bolt.fill", id: "tools.quick") { panel = .quick })
        items.append(PocketRow("更换首页封面", "photo", id: "pocket.today.cover") { panel = .cover })
        items.append(PocketRow("完整首页", "square.grid.2x2", detail: "日历与更多", id: "pocket.today.more") {
            panel = .more
        })
        return items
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

    private func resumeAfterSheet() {
        guard let id = deferredRound else { return }
        deferredRound = nil
        guard active, !inPractice, store.state.round?.id == id else { return }
        openRound(id)
    }
}
