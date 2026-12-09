import SwiftUI

struct TodayView: View {
    let store: StudyStore
    let openRound: (UUID) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    VStack(alignment: .leading, spacing: 20) {
                        todayCard(on: context.date)
                        if let round = store.state.round {
                            Button {
                                openRound(round.id)
                            } label: {
                                Label("继续\(round.mode.title)", systemImage: "arrow.right.circle.fill")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.glassProminent)
                        } else {
                            actions(on: context.date)
                        }
                    }
                    .frame(maxWidth: 600)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(StudyTheme.background)
            .navigationTitle("今天")
        }
    }

    private func todayCard(on day: Date) -> some View {
        let learned = store.state.count(.learning, on: day)
        let reviewed = store.state.count(.review, on: day)
        let goal = store.state.dailyGoal

        return VStack(alignment: .leading, spacing: 18) {
            Text("今日目标")
                .font(.headline)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(learned.formatted())
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                Text("/ \(goal) 个新词")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            ProgressView(value: Double(min(learned, goal)), total: Double(max(goal, 1)))
                .tint(StudyTheme.accent)
                .accessibilityLabel("今日新词进度")
            Label("已复习 \(reviewed) 词", systemImage: "checkmark.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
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
                    Text(mode.title)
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
            .opacity(enabled ? 1 : 0.7)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}
