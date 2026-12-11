import SwiftUI

struct ProgressHistoryView: View {
    @AppStorage(StudyAppearance.preference) private var appearance: StudyAppearance = .standard
    let store: StudyStore
    let account: AccountSession

    var body: some View {
        NavigationStack {
            List {
                Section("学习统计") {
                    LabeledContent("已学词数", value: store.state.progress.count.formatted())
                    LabeledContent("完成组数", value: store.state.receipts.count.formatted())
                }
                Section("学习设置") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("主题")
                        Picker("主题", selection: $appearance) {
                            ForEach(StudyAppearance.allCases, id: \.self) { theme in
                                Text(theme.title).tag(theme)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("settings.theme")
                    }
                    if !account.signedIn {
                        Stepper(value: Binding(
                            get: { store.state.dailyGoal },
                            set: { store.setGoal($0) }
                        ), in: 1...100) {
                            LabeledContent("每日新词", value: "\(store.state.dailyGoal) 词")
                        }
                    }
                    Toggle("练习读音", isOn: Binding(
                        get: { store.state.autoPronounce }, set: { store.setAutoPronounce($0) }
                    )).accessibilityIdentifier("settings.pronunciation")
                    Toggle("显示学习配图", isOn: Binding(
                        get: { store.state.showLearningPictures }, set: { store.setShowLearningPictures($0) }
                    )).accessibilityIdentifier("settings.pictures")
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
