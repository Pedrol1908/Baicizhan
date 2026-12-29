import SwiftUI

struct PocketProgress: View {
    let store: StudyStore
    let account: AccountSession
    let openRound: (UUID) -> Void
    private enum Page: Hashable { case profile, report, calendar, memory }
    @State private var page: Page?
    @State private var all = false
    @State private var now = Date.now
    @State private var player: PocketRewards?
    @State private var week: [PocketRewards.Day] = []
    @Environment(\.pocketActive) private var active
    @Environment(\.practicePresented) private var inPractice
    @Environment(\.scenePhase) private var phase

    private var running: Bool { active && !inPractice && phase == .active && !all && page == nil }
    private var current: AccountPlan? {
        guard account.signedIn, account.planIsCurrent, let plan = account.plan, plan.isCurrent(at: now) else { return nil }
        return plan
    }

    private var rows: [PocketRow] {
        var list = [
            PocketRow("玩家档案", "medal.fill", detail: player.map { "Lv.\($0.level) · \($0.xp) XP" } ?? "",
                      id: "pocket.profile") { page = .profile }
        ]
        if let plan = current {
            list.append(PocketRow("复习日历", "calendar", detail: "今日待复习 \(plan.selection.due.count) 词",
                                  id: "progress.calendar") { page = .calendar })
            list.append(PocketRow("记忆曲线", "waveform.path.ecg", detail: "账号记录", id: "progress.memory") { page = .memory })
        } else if account.signedIn {
            list.append(PocketRow("刷新账号计划", "arrow.clockwise", id: "pocket.progress.refresh") {
                Task { await account.refresh(); now = .now }
            })
        }
        // The dashboard already links to QualityReport and per-word LearningAnalysis.
        list.append(PocketRow("学习报告", "chart.xyaxis.line", detail: "趋势与记忆预测",
                              id: "progress.dashboard") { page = .report })
        let pending = store.state.pendingSync.count
        let detail = pending > 0 ? "待同步 \(pending) 组" : (player.map { "本机 \($0.rounds) 组" } ?? "")
        list.append(PocketRow(account.signedIn ? "词书与结算" : "结算记录", "books.vertical", detail: detail,
                              id: "pocket.progress.all") { all = true })
        return list
    }

    var body: some View {
        Group {
            if !inPractice {
                PocketMenu(title: "学习进度", subtitle: player.map { "连续学习 \($0.streak) 天" } ?? "", rows: rows) {
                    PocketWeekChart(days: week)
                }
            }
        }
        .navigationDestination(item: $page) { target in
            switch target {
            case .profile: PocketProfile(store: store, account: account)
            case .report: StudyDashboard(store: store, account: account).pocketExpanded()
            case .calendar: PocketCalendar(store: store, account: account, openRound: openRound)
            case .memory:
                if let plan = current {
                    MemoryWordsView(account: account, bookID: plan.bookId).pocketExpanded()
                } else { ContentUnavailableView("请先刷新账号计划", systemImage: "arrow.clockwise") }
            }
        }
        .sheet(isPresented: $all) {
            ProgressHistoryView(store: store, account: account, showsOverview: false)
                .presentationDragIndicator(.visible)
        }
        .task(id: running) {
            guard running else { return }
            while !Task.isCancelled {
                now = .now
                let receipts = store.state.receipts
                let insights = store.training.insights
                let snapshot = await Task.detached(priority: .utility) {
                    let value = PocketRewards(receipts: receipts, insights: insights)
                    return (value, Array(value.recentDays.suffix(7)))
                }.value
                if Task.isCancelled { return }
                player = snapshot.0
                week = snapshot.1
                if account.signedIn && !account.busy {
                    await account.refresh()
                    if Task.isCancelled { return }
                    now = .now
                }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }
}

private struct PocketWeekChart: View {
    let days: [PocketRewards.Day]
    @Environment(\.pocketInk) private var ink
    @Environment(\.studyFonts) private var fonts

    private func column(_ index: Int, peak: Int) -> some View {
        let day = days.indices.contains(index) ? days[index] : nil
        let groups = day?.groups ?? 0
        let today = index == 6
        let label = today ? "今天" : (day.map { String(Calendar.current.component(.day, from: $0.id)) } ?? "")
        let height: CGFloat = groups == 0 ? 2 : max(4, 38 * CGFloat(groups) / CGFloat(peak))
        return VStack(spacing: 4) {
            Rectangle()
                .fill(ink.opacity(groups == 0 ? 0.14 : (today ? 1 : 0.62)))
                .frame(maxWidth: 24)
                .frame(height: height)
                .frame(height: 38, alignment: .bottom)
            Text(label).font(fonts.chinese(11, .caption2, relativeTo: .caption2))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day?.id.formatted(.dateTime.month().day()) ?? "")
        .accessibilityValue("\(groups) 组")
        .accessibilityHidden(day == nil)
    }

    var body: some View {
        let peak = max(1, days.map(\.groups).max() ?? 0)
        let total = days.reduce(0) { $0 + $1.groups }
        VStack(spacing: 6) {
            HStack {
                Text("近 7 天 · 本机")
                Spacer(minLength: 6)
                Text(days.isEmpty ? "—" : "完成 \(total) 组").monospacedDigit()
            }
            .font(fonts.chinese(13, .caption.bold(), relativeTo: .caption))
            HStack(spacing: 6) {
                ForEach(0..<7, id: \.self) { index in column(index, peak: peak) }
            }
        }
        .padding(10)
        .background(ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct PocketCalendar: View {
    let store: StudyStore
    let account: AccountSession
    let openRound: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.studyAppearance) private var tint
    @Environment(\.studyFonts) private var fonts
    @Environment(\.dynamicTypeSize) private var type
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
            if account.signedIn, let plan = account.plan, account.planIsCurrent, plan.isCurrent(at: .now) {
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

    private func dayButton(_ item: ReviewCalendar.Day, at position: Int,
                           overdue: Int, peak: Int, lcd: Color) -> some View {
        let selected = index == position
        let today = position == 0
        let color = selected ? lcd : ink
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                                              : AnyLayout(HStackLayout(spacing: 7))
        return Button {
            index = position
            day = item.id
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.system(size: 10)).opacity(selected ? 1 : 0).accessibilityHidden(true)
                layout {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(today ? "今天" : item.label)
                            .font(fonts.chinese(15, .subheadline.weight(.semibold), relativeTo: .subheadline))
                        if today && overdue > 0 {
                            Text("含逾期 \(overdue) 词").font(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !today && !type.isAccessibilitySize {
                        ProgressView(value: Double(item.topics.count), total: Double(peak))
                            .frame(maxWidth: 86).tint(color).accessibilityHidden(true)
                    }
                    Text("\(item.topics.count) 词")
                        .font(today ? .headline : .subheadline).monospacedDigit()
                }
                Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
            }
            .padding(.horizontal, 9).padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: today ? 54 : 44)
            .foregroundStyle(color)
            .background(selected ? ink : ink.opacity(today ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).id(position)
        .accessibilityIdentifier("memory.day.\(item.id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func grid(_ calendar: ReviewCalendar) -> some View {
        let days = [calendar.today] + calendar.upcoming
        let palette = PocketPalette(dark: scheme == .dark, tint: tint)
        let peak = max(1, calendar.upcoming.map { $0.topics.count }.max() ?? 0)
        let total = calendar.upcoming.reduce(0) { $0 + $1.topics.count }
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 3) {
                    dayButton(calendar.today, at: 0, overdue: calendar.overdueCount, peak: peak, lcd: palette.lcd)
                    LabeledContent("未来 7 天", value: "预计 \(total) 词")
                        .font(fonts.chinese(13, .caption.bold(), relativeTo: .caption))
                        .monospacedDigit().padding(.horizontal, 8).padding(.top, 9)
                    Divider().overlay(ink.opacity(0.22))
                    ForEach(1..<days.count, id: \.self) { i in
                        dayButton(days[i], at: i, overdue: 0, peak: peak, lcd: palette.lcd)
                    }
                }.padding(9).foregroundStyle(ink)
            }
            .scrollIndicators(.hidden)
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
                    let count = days[index].topics.count
                    let title = index == 0 ? "今天待复习\(count)个单词，含逾期\(calendar.overdueCount)个" :
                        "\(days[index].label)，预计\(count)个单词"
                    WordSpeech.shared.say(title, language: "zh-CN")
                }
            case .settings: settings()
            }
        }
    }
}
