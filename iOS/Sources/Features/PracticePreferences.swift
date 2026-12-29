import SwiftUI

struct PracticePreferences: View {
    let store: StudyStore
    @Environment(\.pocketFull) private var pocket
    @AppStorage(PracticeAccent.preference) private var accent = PracticeAccent.us
    @AppStorage("study.answerTouch") private var haptics = true
    @AppStorage("study.choiceMotion") private var motion = true
    @AppStorage("study.preload") private var preload = true
    @AppStorage("study.smoothTransitions") private var smoothTransitions = true
    @State private var cleared = false

    var body: some View {
        Form {
            Section {
                Picker("单词口音", selection: $accent) {
                    ForEach(PracticeAccent.allCases, id: \.self) { item in
                        Text(item.label).tag(item)
                    }
                }
                .pickerStyle(.segmented).accessibilityIdentifier("practice.accent")
                Toggle("自动发音", isOn: Binding(get: { store.state.automaticVoice ?? true },
                                                  set: { store.setAutomaticVoice($0) }))
                    .accessibilityIdentifier("practice.autoVoice")
                Toggle("手动播放", isOn: Binding(get: { store.state.manualVoice ?? true },
                                                  set: { store.setManualVoice($0) }))
                    .accessibilityIdentifier("practice.manualVoice")
            } header: {
                Text("新学与复习")
            } footer: {
                Text(store.state.autoPronounce
                     ? "优先播放所选口音的单词录音，缺失时使用同口音系统朗读。例句保留原声。两项都关闭时，听音题改为文字提示。"
                     : "「练习读音」总开关已关闭。开启后将沿用这里的设置。")
            }
            Section {
                Toggle("动态干扰词难度", isOn: Binding(get: { store.state.adaptiveOptions ?? true },
                                                set: { store.setAdaptiveOptions($0) }))
                    .accessibilityIdentifier("practice.adaptive")
            } footer: {
                Text("下组易混词练习开始生效。参考本机首答、犹豫和误选记录，逐步增加同词性、音形相近和近义词。随机词模式保持原样。")
            }
            if !pocket {
                Section {
                    Toggle("答题触感", isOn: $haptics).accessibilityIdentifier("practice.haptics")
                    Toggle("选项按压与高亮动效", isOn: $motion).accessibilityIdentifier("practice.motion")
                    Toggle("流畅优先", isOn: $smoothTransitions).accessibilityIdentifier("practice.smoothTransitions")
                } header: {
                    Text("答题反馈")
                } footer: {
                    Text("开启时仅题干轻滑进入。关闭后题干和选项一同过渡，保留答对时的光效。答错和重答时选项保持原位。")
                }
            }
            Section {
                Toggle("预加载后两题", isOn: $preload).accessibilityIdentifier("practice.preload")
                Button(cleared ? "已清理" : "清理图片与读音缓存") {
                    Task {
                        ContrastOffsets.clear()
                        await PracticeMedia.shared.reset()
                        cleared = true
                        try? await Task.sleep(for: .seconds(2))
                        cleared = false
                    }
                }.disabled(cleared)
            } footer: {
                Text("按图片与读音开关提前加载。低电量模式暂停预加载。图片和音频只缓存在内存中，目标上限为 32 MB。")
            }
            ExtraPreferences()
            DiagnosticsSection(journal: store.training, cleared: cleared)
        }
        .navigationTitle("发音与答题体验")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AnswerTileStyle: ButtonStyle {
    let animate: Bool
    var fixedSize = false
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if fixedSize {
            configuration.label.opacity(animate && configuration.isPressed ? 0.78 : 1)
        } else {
            configuration.label
                .scaleEffect(animate && configuration.isPressed ? 0.965 : 1)
                .animation(animate ? .snappy(duration: 0.10, extraBounce: 0.05) : nil,
                           value: configuration.isPressed)
        }
    }
}
