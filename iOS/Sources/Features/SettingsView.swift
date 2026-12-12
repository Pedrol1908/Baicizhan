import SwiftUI

struct SettingsView: View {
    @AppStorage(StudyAppearance.preference) private var appearance: StudyAppearance = .standard
    let store: StudyStore
    let account: AccountSession

    var body: some View {
        NavigationStack {
            Form {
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
                Section {
                    NavigationLink {
                        StudyReminderView()
                    } label: {
                        Label("每日学习提醒", systemImage: "bell")
                    }
                    .accessibilityIdentifier("settings.reminder")
                }
                if account.signedIn {
                    Section("账号") {
                        Button("退出此设备的账号登录") { account.signOut() }
                            .disabled(account.busy)
                    }
                }
            }
            .navigationTitle("设置")
        }
    }
}
