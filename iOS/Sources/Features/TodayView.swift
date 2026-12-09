import SwiftUI

struct TodayView: View {
    @Environment(\.scenePhase) private var phase
    let store: StudyStore
    let account: AccountSession
    let openRound: (UUID) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    VStack(alignment: .leading, spacing: 20) {
                        AccountPlanCard(account: account, now: context.date)
                        todayCard(on: context.date)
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

    private func actions(on day: Date) -> some View {
        let newWords = store.state.available(.learning, now: day).count
        let review = store.state.available(.review, now: day).count
        return VStack(spacing: 10) {
            action(.learning, symbol: "book.closed", caption: "\(newWords) 个新词", enabled: newWords > 0)
            action(.review, symbol: "arrow.clockwise", caption: "\(review) 词已到复习时间", enabled: review > 0)
            action(.spelling, symbol: "character.cursor.ibeam", caption: "根据释义拼出单词", enabled: !store.state.words.isEmpty)
        }
    }

    private func action(_ mode: StudyMode, symbol: String, caption: String, enabled: Bool) -> some View {
        Button {
            if let id = store.begin(mode) { openRound(id) }
        } label: {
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
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .background(.background, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(RoundedRectangle(cornerRadius: 18))
            .opacity(enabled || store.state.activeRound(mode) != nil ? 1 : 0.7)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .disabled(!enabled && store.state.activeRound(mode) == nil)
    }
}
