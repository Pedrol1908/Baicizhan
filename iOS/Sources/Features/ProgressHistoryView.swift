import SwiftUI

struct ProgressHistoryView: View {
    let store: StudyStore

    var body: some View {
        NavigationStack {
            List {
                Section("学习统计") {
                    LabeledContent("已学词数", value: store.state.progress.count.formatted())
                    LabeledContent("完成组数", value: store.state.receipts.count.formatted())
                }
                Section("学习计划") {
                    Stepper(value: Binding(
                        get: { store.state.dailyGoal },
                        set: { store.setGoal($0) }
                    ), in: 1...100) {
                        LabeledContent("每日新词", value: "\(store.state.dailyGoal) 词")
                    }
                    Toggle("复习时加入完整拼写", isOn: Binding(
                        get: { store.state.reviewSpelling == true },
                        set: { store.setReviewSpelling($0) }
                    ))
                }
                Section("结算记录") {
                    if store.state.receipts.isEmpty {
                        Text("完成一组练习后，结算会显示在这里。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.state.receipts.reversed()) { receipt in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(receipt.mode.title) · \(receipt.wordCount) 词")
                                Text(receipt.date, format: .dateTime.month().day().hour().minute())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(receipt.accuracy, format: .percent.precision(.fractionLength(0)))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Section("同步状态") {
                    LabeledContent("学习进度", value: "本机保存")
                    LabeledContent("官方百词斩", value: "待接入授权")
                }
            }
            .navigationTitle("进度")
        }
    }
}
