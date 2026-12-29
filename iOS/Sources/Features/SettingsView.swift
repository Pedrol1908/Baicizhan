import SwiftUI

struct SettingsView: View {
    @AppStorage(RecallDelay.preference) private var recallDelay = RecallDelay.off
    @AppStorage(RoundActivity.preference) private var showLive = true
    @AppStorage(StudyAppearance.preference) private var appearance: StudyAppearance = .standard
    let store: StudyStore
    let account: AccountSession

    var body: some View {
        NavigationStack {
            Form {
                Section("外观") {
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
                    PocketModePicker()
                    NavigationLink { PocketAppearanceSettings(store: store) } label: {
                        Label("掌机外观与按键", systemImage: "gamecontroller")
                    }.accessibilityIdentifier("settings.hardware")
                    StudyFontLink()
                    NavigationLink { CoverEditor() } label: {
                        Label("首页封面", systemImage: "photo.on.rectangle")
                    }.accessibilityIdentifier("settings.cover")
                }
                Section("学习设置") {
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
                    distractorPicker(.learning)
                    NavigationLink {
                        PracticePreferences(store: store)
                    } label: {
                        Label("发音与答题体验", systemImage: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("settings.experience")
                }
                Section {
                    distractorPicker(.review)
                    Picker("先回忆再选择", selection: $recallDelay) {
                        ForEach(RecallDelay.allCases, id: \.rawValue) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("settings.recallDelay")
                    Toggle("复习时加入完整拼写", isOn: Binding(
                        get: { store.state.reviewSpelling == true },
                        set: { store.setReviewSpelling($0) }
                    ))
                } header: {
                    Text("复习设置")
                } footer: {
                    Text("干扰词设置从下一组生效。先回忆模式会暂时收起复习选项，轻点即可提前显示。订正时直接显示。")
                }
                Section {
                    NavigationLink {
                        StudyReminderView()
                    } label: {
                        Label("每日学习提醒", systemImage: "bell")
                    }
                    .accessibilityIdentifier("settings.reminder")
                    NavigationLink {
                        BackupCenter(journal: store.training)
                    } label: {
                        Label("学习数据导出与备份", systemImage: "externaldrive")
                    }.accessibilityIdentifier("settings.backup")
                }
                Section {
                    Toggle("灵动岛与锁屏实时进度", isOn: $showLive)
                } header: { Text("实时活动") }
                footer: {
                    Text(StudySnapshot.location == nil
                         ? "签名未提供共享容器。锁屏小组件可显示每日单词，剩余组数需要 App Groups。"
                         : "练习时显示当前组进度。在锁屏添加「每日单词与计划」，可查看最近更新的剩余组数。")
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

    private func distractorPicker(_ mode: StudyMode) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("干扰词")
                Spacer()
                Picker(mode == .review ? "复习干扰词" : "新学干扰词", selection: Binding(
                    get: { store.state.distractorStyle(for: mode) },
                    set: { store.setDistractorStyle($0, for: mode) }
                )) {
                    Text("易混词").tag(DistractorStyle.confusable)
                    Text("随机词").tag(DistractorStyle.random)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 195)
                .accessibilityIdentifier("settings.distractors.\(mode.rawValue)")
            }
            if let book = account.plan?.bookId, let coverage = store.state.optionCoverage(for: mode, bookID: book) {
                Text("最近一组中，\(coverage.withSimilar)/\(coverage.total) 个词有官方易混词")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
