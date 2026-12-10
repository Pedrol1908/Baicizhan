import SwiftUI

struct TodayView: View {
    @Environment(\.scenePhase) private var phase
    @State private var preparing: StudyMode?
    @State private var retrying: UUID?
    let store: StudyStore
    let account: AccountSession
    let openRound: (UUID) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    VStack(alignment: .leading, spacing: 20) {
                        AccountPlanCard(account: account, now: context.date)
                        if !account.signedIn {
                            todayCard(on: context.date)
                        }
                        actions(on: context.date)
                    }
                    .frame(maxWidth: 600)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                    .onChange(of: account.plan?.studyDay(at: context.date)) { _, day in
                        if let day, let plan = account.plan, day != plan.studyDay(at: plan.readAt) {
                            refreshWhenActive()
                        }
                    }
                }
            }
            .background(StudyTheme.background)
            .navigationTitle("今天")
            .onAppear { refreshWhenActive() }
            .onChange(of: phase) { _, _ in refreshWhenActive() }
        }
    }

    private func refreshWhenActive() {
        guard phase == .active else { return }
        Task { await account.refresh() }
    }

    private func todayCard(on day: Date) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("今日计划 · 本机")
                .font(.headline)
            groupProgress(.learning, on: day)
            groupProgress(.review, on: day)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 26)
                .fill(.background)
                .overlay {
                    RoundedRectangle(cornerRadius: 26)
                        .fill(LinearGradient(
                            colors: [StudyTheme.accent.opacity(0.14), .clear],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                }
        }
    }

    private func groupProgress(_ mode: StudyMode, on day: Date) -> some View {
        let groups = store.state.groups(mode, on: day)
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent(mode.title, value: "\(groups.done) / \(groups.total) 组")
                .monospacedDigit()
            ProgressView(value: Double(groups.done), total: Double(max(1, groups.total)))
                .tint(StudyTheme.accent)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func actions(on day: Date) -> some View {
        if !account.signedIn {
            localActions(on: day)
        } else if let plan = account.plan, plan.book != nil {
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
            accountActions(plan: plan, on: day)
        } else if !account.busy && account.plan == nil {
            Button("重新读取账号计划") { Task { await account.refresh() } }
        }
    }

    private func accountActions(plan: AccountPlan, on day: Date) -> some View {
        VStack(spacing: 10) {
            ForEach([StudyMode.learning, .review], id: \.rawValue) { mode in
                let group = account.nextPracticeGroup(mode, in: store, at: day)
                let canResume = group.flatMap { candidate in
                    candidate.nativeRound.flatMap { _ in store.state.activeRound(for: candidate) }
                } != nil
                action(mode, symbol: mode == .learning ? "book.closed" : "arrow.clockwise",
                       caption: caption(mode, group: group, plan: plan, on: day),
                       enabled: group != nil && preparing == nil && !account.busy,
                       continuing: canResume, loading: preparing == mode) {
                    if group != nil { startAccount(mode, plan: plan) }
                }
            }
        }
    }

    private func caption(_ mode: StudyMode, group: AccountStudyGroup?, plan: AccountPlan, on day: Date) -> String {
        if preparing == mode { return "正在载入词书…" }
        if !account.planIsCurrent || plan.studyDay(at: day) != plan.studyDay(at: plan.readAt) {
            return "等待读取今日计划"
        }
        if let group { return "本组 \(group.topics.count) 词" }
        if plan.nextGroup(mode, at: day) != nil { return "等待账号计划更新" }
        return "今日无待完成的\(mode.title)组"
    }

    private func startAccount(_ mode: StudyMode, plan: AccountPlan) {
        guard preparing == nil, account.nextPracticeGroup(mode, in: store, at: .now) != nil else { return }
        preparing = mode
        Task { @MainActor in
            defer { preparing = nil }
            do {
                let group = try await account.openGroup(mode, expected: plan, store: store)
                guard account.canPresentPracticeGroup(group, in: store) else { throw PlanError.changed }
                if let id = store.resume(group: group) {
                    openRound(id)
                    return
                }
                let words = try await account.loadGroupWords(for: group)
                guard !Task.isCancelled, account.canPresentPracticeGroup(group, in: store) else { return }
                if let id = store.begin(group, words: words) { openRound(id) }
            } catch {
                store.alert = "无法打开本组：\(error.localizedDescription)"
            }
        }
    }

    private func localActions(on day: Date) -> some View {
        let newWords = store.state.available(.learning, now: day).count
        let review = store.state.available(.review, now: day).count
        let learningActive = store.state.activeLocalRound(.learning) != nil
        let reviewActive = store.state.activeLocalRound(.review) != nil
        return VStack(spacing: 10) {
            action(.learning, symbol: "book.closed", caption: "\(newWords) 个新词",
                   enabled: newWords > 0 || learningActive, continuing: learningActive) {
                if let id = store.begin(.learning) { openRound(id) }
            }
            action(.review, symbol: "arrow.clockwise", caption: "\(review) 词已到复习时间",
                   enabled: review > 0 || reviewActive, continuing: reviewActive) {
                if let id = store.begin(.review) { openRound(id) }
            }
            action(.spelling, symbol: "character.cursor.ibeam", caption: "根据释义拼出单词", enabled: !store.state.words.isEmpty) {
                if let id = store.begin(.spelling) { openRound(id) }
            }
        }
    }

    private func action(_ mode: StudyMode, symbol: String, caption: String, enabled: Bool,
                        continuing: Bool = false, loading: Bool = false, start: @escaping () -> Void) -> some View {
        Button(action: start) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(StudyTheme.accent)
                    .frame(width: 42, height: 42)
                    .background(StudyTheme.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(continuing ? "继续\(mode.title)" : mode.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(caption)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 5)
                if loading {
                    ProgressView()
                } else {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .padding(14)
            .background(.background, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(RoundedRectangle(cornerRadius: 18))
            .opacity(enabled || loading ? 1 : 0.7)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("practice.start.\(mode.rawValue)")
        .disabled(!enabled || loading)
    }
}

extension AccountSession {
    func nextPracticeGroup(_ mode: StudyMode, in store: StudyStore, at date: Date) -> AccountStudyGroup? {
        guard signedIn, store === profileStore, planIsCurrent, let plan,
              plan.studyDay(at: date) == plan.studyDay(at: plan.readAt),
              let group = plan.nextGroup(mode, at: date) else { return nil }
        let finished = store.state.receipts.contains { receipt in
            guard receipt.mode == mode, receipt.bookID == group.bookID,
                  receipt.studyDay == group.studyDay, let native = receipt.nativeRound else { return false }
            return receipt.synced != true || native.id == group.nativeRound?.id
        }
        return finished ? nil : group
    }

    func canPresentPracticeGroup(_ group: AccountStudyGroup, in store: StudyStore) -> Bool {
        guard signedIn, store === profileStore, planIsCurrent, let plan,
              let opened = group.nativeRound, plan.bookId == group.bookID,
              plan.studyDay(at: .now) == plan.studyDay(at: plan.readAt),
              plan.studyDayNumber(at: .now) == Int(group.studyDay) || plan.publishedRounds.contains(opened)
        else { return false }
        return !store.state.receipts.contains {
            $0.mode == group.mode && $0.bookID == group.bookID && $0.studyDay == group.studyDay &&
                $0.nativeRound?.id == opened.id
        }
    }
}
