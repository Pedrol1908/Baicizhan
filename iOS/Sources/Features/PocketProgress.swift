import SwiftUI

struct PocketProgress: View {
    let store: StudyStore
    let account: AccountSession
    let openRound: (UUID) -> Void
    private enum Page: Hashable { case profile, history, calendar, quality, memory, analysis }
    @State private var page: Page?
    @State private var all = false
    @State private var now = Date.now
    @State private var player = PocketRewards(receipts: [])
    @Environment(\.pocketActive) private var active
    @Environment(\.pocketInk) private var ink
    @Environment(\.practicePresented) private var inPractice
    @Environment(\.scenePhase) private var phase

    private var running: Bool { active && !inPractice && phase == .active && !all && page == nil }
    private var current: AccountPlan? {
        guard account.signedIn, account.planIsCurrent, let plan = account.plan, plan.isCurrent(at: now) else { return nil }
        return plan
    }

    private var rows: [PocketRow] {
        var list = [
            PocketRow("玩家档案与成就", "medal.fill", detail: "Lv.\(player.level)", id: "pocket.profile") { page = .profile },
            PocketRow("学习数据中心", "chart.xyaxis.line", id: "progress.dashboard") { page = .history },
            PocketRow("质量与趋势", "chart.bar.xaxis", id: "progress.trend") { page = .quality }
        ]
        if let plan = current {
            list.append(PocketRow("记忆曲线", "waveform.path.ecg", detail: "账号", id: "progress.memory") { page = .memory })
            list.append(PocketRow("复习日历", "calendar", detail: "今日 \(plan.selection.due.count) 词",
                                  id: "progress.calendar") { page = .calendar })
        } else if account.signedIn {
            list.append(PocketRow("刷新账号计划", "arrow.clockwise", id: "pocket.progress.refresh") {
                Task { await account.refresh(); now = .now }
            })
        }
        list.append(PocketRow("本机记忆预测", "brain.head.profile", id: "pocket.progress.local") { page = .analysis })
        list.append(PocketRow("词书与结算记录", "books.vertical", detail: "待同步 \(store.state.pendingSync.count)",
                              id: "pocket.progress.all") { all = true })
        return list
    }

    var body: some View {
        Group {
            if !inPractice {
                PocketMenu(title: "学习进度", subtitle: "连续 \(player.streak) 天", rows: rows) {
                    HStack(spacing: 12) {
                        PocketGlyph(index: 5).fill(ink, style: FillStyle(antialiased: false)).frame(width: 33, height: 33).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Lv.\(player.level)").font(.headline)
                                Spacer()
                                Text("\(player.xp) / \(player.nextXP) XP").font(.caption.monospacedDigit())
                            }
                            ProgressView(value: Double(player.xp % 100), total: 100).tint(ink)
                            Text("本机 · \(player.words) 词次  /  最长连击 \(player.bestCombo)")
                                .font(.caption).monospacedDigit()
                        }
                    }
                    .foregroundStyle(ink).padding(10)
                    .background(ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                }
            }
        }
        .navigationDestination(item: $page) { target in
            switch target {
            case .profile: PocketProfile(store: store, account: account)
            case .history: StudyDashboard(store: store, account: account).pocketExpanded()
            case .quality: QualityReport(store: store).pocketExpanded()
            case .analysis: LearningAnalysis(journal: store.training).pocketExpanded()
            case .calendar: PocketCalendar(store: store, account: account, openRound: openRound)
            case .memory:
                if let plan = current {
                    MemoryWordsView(account: account, bookID: plan.bookId).pocketExpanded()
                } else { ContentUnavailableView("请先刷新账号计划", systemImage: "arrow.clockwise") }
            }
        }
        .sheet(isPresented: $all) { ProgressHistoryView(store: store, account: account).presentationDragIndicator(.visible) }
        .task(id: running) {
            guard running else { return }
            while !Task.isCancelled {
                if account.signedIn && !account.busy { await account.refresh() }
                if Task.isCancelled { return }
                now = .now
                let receipts = store.state.receipts
                let insights = store.training.insights
                let value = await Task.detached(priority: .utility) {
                    PocketRewards(receipts: receipts, insights: insights)
                }.value
                if Task.isCancelled { return }
                player = value
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }
}

private struct PocketCalendar: View {
    let store: StudyStore
    let account: AccountSession
    let openRound: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.pocketInk) private var ink
    @Environment(\.pocketQuickSettings) private var settings
    @State private var index = 0
    @State private var day: Int?
    @State private var preparing = false
    @State private var task: Task<Void, Never>?
    @Environment(\.scenePhase) private var phase
    @Environment(\.practicePresented) private var inPractice

    var body: some View {
        Group {
            if let plan = account.plan, account.planIsCurrent, plan.isCurrent(at: .now) {
                grid(ReviewCalendar(plan: plan, at: .now))
                    .navigationDestination(item: $day) { id in
                        MemoryWordsView(account: account, bookID: plan.bookId,
                                        filter: id == plan.selection.today ? .due : .day(id),
                                        startReview: id == plan.selection.today ? begin : nil)
                            .pocketExpanded()
                    }
            } else {
                Button("刷新今日计划") { Task { await account.refresh() } }
            }
        }.navigationTitle("复习日历").navigationBarTitleDisplayMode(.inline)
        .onChange(of: day) { _, value in if value == nil { task?.cancel() } }
        .task(id: phase == .active && !inPractice && day == nil) {
            guard phase == .active, !inPractice, day == nil else { return }
            while !Task.isCancelled {
                if !account.busy { await account.refresh() }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }

    private func begin(_ plan: AccountPlan) {
        guard !preparing, !account.busy, account.nextPracticeGroup(.review, in: store, at: .now) != nil else { return }
        preparing = true
        task = Task {
            defer { preparing = false }
            do {
                if let id = try await account.prepareGroup(.review, expected: plan, store: store), !Task.isCancelled, day != nil { openRound(id) }
            } catch { if !Task.isCancelled { store.alert = error.localizedDescription } }
        }
    }

    private func grid(_ calendar: ReviewCalendar) -> some View {
        let days = [calendar.today] + calendar.upcoming
        let palette = PocketPalette(dark: scheme == .dark)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 5) {
                    Text("今日含逾期 \(calendar.overdueCount) 词 · 未来 7 天为预计安排")
                        .font(.caption).padding(.vertical, 5)
                    ForEach(days.indices, id: \.self) { i in
                        let item = days[i]
                        Button {
                            index = i
                            day = item.id
                        } label: {
                            HStack {
                                Text(i == 0 ? "今天" : item.label)
                                Spacer()
                                Text("\(item.topics.count) 词").monospacedDigit()
                                Image(systemName: "chevron.right").font(.caption)
                            }
                            .font(.subheadline.weight(.medium)).padding(.horizontal, 10).frame(minHeight: 45)
                            .foregroundStyle(index == i ? palette.lcd : ink)
                            .background(index == i ? ink : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(.rect)
                        }.buttonStyle(.plain).id(i).accessibilityIdentifier("memory.day.\(item.id)")
                    }
                }.padding(9).foregroundStyle(ink)
            }
            .onChange(of: index) { _, value in proxy.scrollTo(value) }
        }
        .background(PocketLCD(palette: palette))
        .pocketInput { key in
            switch key {
            case .left, .up, .down, .right:
                index = PocketSelection.step(index, by: key == .up || key == .left ? -1 : 1, count: days.count)
                PocketFX.play(.move)
            case .confirm: if days.indices.contains(index) { day = days[index].id }
            case .back: dismiss()
            case .speak:
                if days.indices.contains(index) {
                    WordSpeech.shared.say("\(days[index].label)，\(days[index].topics.count)个单词", language: "zh-CN")
                }
            case .settings: settings()
            }
        }
    }
}
