import SwiftUI

struct ProgressHistoryView: View {
    let store: StudyStore
    let account: AccountSession

    var body: some View {
        NavigationStack {
            List {
                Section("学习统计") {
                    LabeledContent("已学词数", value: store.state.progress.count.formatted())
                    LabeledContent("完成组数", value: store.state.receipts.count.formatted())
                }
                Section("本客户端练习设置") {
                    if !account.signedIn {
                        Stepper(value: Binding(
                            get: { store.state.dailyGoal },
                            set: { store.setGoal($0) }
                        ), in: 1...100) {
                            LabeledContent("每日新词", value: "\(store.state.dailyGoal) 词")
                        }
                    }
                    Picker("新学方式（下一组生效）", selection: Binding(
                        get: { store.state.newWordStyle ?? .context },
                        set: { store.setNewWordStyle($0) }
                    )) {
                        Text("语境").tag(NewWordStyle.context)
                        Text("图片").tag(NewWordStyle.pictures)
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
                    LabeledContent("待同步到账号", value: "\(store.state.pendingSync.count) 组")
                    LabeledContent("百词斩账号计划", value: account.plan != nil ? "已读取" : (account.signedIn ? "待读取" : "待登录"))
                    if account.signedIn {
                        Button("退出此设备的账号登录") { account.signOut() }
                            .disabled(account.busy)
                    }
                }
            }
            .navigationTitle("进度")
        }
    }
}
