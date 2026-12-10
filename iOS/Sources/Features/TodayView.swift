import SwiftUI

struct TodayView: View {
    @Environment(\.scenePhase) private var phase
    @State private var preparing: StudyMode?
    let store: StudyStore
    let account: AccountSession
    let openRound: (UUID) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    VStack(alignment: .leading, spacing: 20) {
                        AccountPlanCard(account: account, now: context.date)
                        if account.plan?.book == nil {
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
            .task { await syncPending() }
        }
    }

    private func refreshWhenActive() {
        guard phase == .active else { return }
        Task {
            await account.refresh()
            await syncPending()
        }
    }

    private func syncPending() async {
        guard account.signedIn else { return }
        for receipt in store.state.pendingSync {
            while account.busy { try? await Task.sleep(for: .milliseconds(200)) }
            if await account.submit(receipt) {
                store.markSynced(receipt.id, synced: true)
            }
        }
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
        if let plan = account.plan, plan.book != nil {
            accountActions(plan: plan, on: day)
        } else {
            localActions(on: day)
        }
    }

    private func accountActions(plan: AccountPlan, on day: Date) -> some View {
        let learning = plan.nextGroup(.learning, at: day)
        let review = plan.nextGroup(.review, at: day)
        let learningActive = store.state.activeRound(.learning)?.topics != nil
        let reviewActive = store.state.activeRound(.review)?.topics != nil
        return VStack(spacing: 10) {
            action(.learning, symbol: "book.closed",
                   caption: preparing == .learning ? "正在载入官方词书…" :
                    (learningActive ? "继续当前组" : (learning.map { "\($0.topics.count) 个新词" } ?? "今日新学已完成")),
                   enabled: learningActive || learning != nil,
                   loading: preparing == .learning) {
                startAccount(.learning, plan: plan, on: day)
            }
            action(.review, symbol: "arrow.clockwise",
                   caption: preparing == .review ? "正在载入官方词书…" :
                    (reviewActive ? "继续当前组" : (review.map { "\($0.topics.count) 词到复习时间" } ?? "今日复习已完成")),
                   enabled: reviewActive || review != nil,
                   loading: preparing == .review) {
                startAccount(.review, plan: plan, on: day)
            }
            action(.spelling, symbol: "character.cursor.ibeam", caption: "根据释义拼出单词", enabled: !store.state.words.isEmpty) {
                if let id = store.begin(.spelling) { openRound(id) }
            }
        }
    }

    private func startAccount(_ mode: StudyMode, plan: AccountPlan, on day: Date) {
        if let active = store.state.activeRound(mode), active.topics != nil {
            openRound(active.id)
            return
        }
        guard preparing == nil, let group = plan.nextGroup(mode, at: day) else { return }
        preparing = mode
        Task { @MainActor in
            defer { preparing = nil }
            do {
                let words = try await account.loadGroupWords(for: group)
                if let id = store.begin(group, words: words) { openRound(id) }
            } catch {
                store.alert = "载入官方词书失败：\(error.localizedDescription)"
            }
        }
    }

    private func localActions(on day: Date) -> some View {
        let newWords = store.state.available(.learning, now: day).count
        let review = store.state.available(.review, now: day).count
        return VStack(spacing: 10) {
            action(.learning, symbol: "book.closed", caption: "\(newWords) 个新词", enabled: newWords > 0) {
                if let id = store.begin(.learning) { openRound(id) }
            }
            action(.review, symbol: "arrow.clockwise", caption: "\(review) 词已到复习时间", enabled: review > 0) {
                if let id = store.begin(.review) { openRound(id) }
            }
            action(.spelling, symbol: "character.cursor.ibeam", caption: "根据释义拼出单词", enabled: !store.state.words.isEmpty) {
                if let id = store.begin(.spelling) { openRound(id) }
            }
        }
    }

    private func action(_ mode: StudyMode, symbol: String, caption: String, enabled: Bool,
                        loading: Bool = false, start: @escaping () -> Void) -> some View {
        Button(action: start) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(StudyTheme.accent)
                    .frame(width: 42, height: 42)
                    .background(StudyTheme.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.state.activeRound(mode) == nil ? mode.title : "继续\(mode.title)")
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
            .opacity(enabled || store.state.activeRound(mode) != nil ? 1 : 0.7)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("practice.start.\(mode.rawValue)")
        .disabled((!enabled && store.state.activeRound(mode) == nil) || loading)
    }
}
