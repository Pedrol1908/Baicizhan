import SwiftUI

enum PocketDisplayMode: Int, CaseIterable {
    case classic, practice, full
    init(pocket: Bool, full: Bool) { self = pocket ? (full ? .full : .practice) : .classic }
    var title: String {
        switch self {
        case .classic: "常规"
        case .practice: "仅答题掌机"
        case .full: "全应用掌机"
        }
    }
}

struct PocketModePicker: View {
    @AppStorage(PocketMode.preference) private var pocket = false
    @AppStorage("pocket.full") private var full = false
    var body: some View {
        Picker("界面模式", selection: Binding(get: {
            PocketDisplayMode(pocket: pocket, full: full)
        }, set: { mode in
            pocket = mode != .classic
            full = mode == .full
        })) {
            ForEach(PocketDisplayMode.allCases, id: \.rawValue) { mode in Text(mode.title).tag(mode) }
        }.accessibilityIdentifier("settings.pocket")
    }
}

struct PocketSettingsMenu: View {
    let store: StudyStore
    let account: AccountSession
    private enum Page: String, Identifiable {
        case appearance, fonts, cover, prefs, reminder, backup, mode
        var id: String { rawValue }
    }
    @State private var page: Page?
    @State private var all = false
    @State private var login = false
    @AppStorage(StudyAppearance.preference) private var theme = StudyAppearance.standard

    private var rows: [PocketRow] {
        var list: [PocketRow] = [
            PocketRow("掌机外观与按键", "gamecontroller.fill", detail: theme.title, id: "pocket.settings.appearance") { page = .appearance },
            PocketRow("界面模式", "square.stack.3d.up", detail: "全应用掌机", id: "pocket.settings.mode") { page = .mode },
            PocketRow("中英文字体", "textformat", detail: "预览", id: "settings.fonts") { page = .fonts },
            PocketRow("首页封面", "photo", id: "settings.cover") { page = .cover },
            PocketRow("练习读音", "speaker.wave.2", detail: store.state.autoPronounce ? "开" : "关",
                      id: "settings.pronunciation") { store.setAutoPronounce(!store.state.autoPronounce) },
            PocketRow("学习配图", "photo.on.rectangle", detail: store.state.showLearningPictures ? "开" : "关",
                      id: "settings.pictures") { store.setShowLearningPictures(!store.state.showLearningPictures) },
            PocketRow("发音与答题体验", "slider.horizontal.3", id: "settings.experience") { page = .prefs },
            PocketRow("学习提醒", "bell", id: "settings.reminder") { page = .reminder },
            PocketRow("导出与备份", "externaldrive", id: "settings.backup") { page = .backup },
            PocketRow("全部设置与账号", "gearshape", id: "pocket.settings.all") { all = true }
        ]
        if !account.signedIn {
            list.append(PocketRow("登录百词斩账号", "person.crop.circle", id: "pocket.settings.login") { login = true })
        }
        return list
    }
    var body: some View {
        PocketMenu(title: "系统设置", subtitle: "WORD POCKET", rows: rows)
            .navigationDestination(item: $page) { target in
                switch target {
                case .appearance: PocketAppearanceSettings(store: store)
                case .mode: PocketModeMenu()
                case .fonts: StudyFontSettings().pocketExpanded()
                case .cover: CoverEditor().pocketExpanded()
                case .prefs: PracticePreferences(store: store).pocketExpanded()
                case .reminder: StudyReminderView().pocketExpanded()
                case .backup: BackupCenter(journal: store.training).pocketExpanded()
                }
            }
            .sheet(isPresented: $all) { SettingsView(store: store, account: account).presentationDetents([.large]) }
            .sheet(isPresented: $login) { AccountLoginView(account: account) }
    }
}

private struct PocketModeMenu: View {
    @AppStorage(PocketMode.preference) private var pocket = false
    @AppStorage("pocket.full") private var full = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let current = PocketDisplayMode(pocket: pocket, full: full)
        let rows = PocketDisplayMode.allCases.map { mode in
            PocketRow(mode.title, mode == current ? "checkmark.circle.fill" : "circle",
                      id: "pocket.mode.\(mode.rawValue)") {
                if mode == current { dismiss() }
                else {
                    full = mode == .full
                    pocket = mode != .classic
                }
            }
        }
        PocketMenu(title: "界面模式", rows: rows, initial: current.rawValue)
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct PocketAppearanceSettings: View {
    let store: StudyStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @AppStorage(StudyAppearance.preference) private var theme = StudyAppearance.standard
    @AppStorage("pocket.case") private var casing = 0
    @AppStorage("pocket.pet") private var pet = true
    @AppStorage("pocket.scene") private var scene = 0
    @AppStorage("pocket.texture") private var texture = 0.30
    @AppStorage("pocket.light") private var light = 0.45
    @AppStorage("pocket.leftHand") private var left = false
    @AppStorage("pocket.keyScale") private var scale = 1.0
    @AppStorage("pocket.keyY") private var offset = 0.0
    @AppStorage("pocket.controller") private var controller = true
    @AppStorage("pocket.intensity") private var intensity = 0.55
    @AppStorage("study.answerTouch") private var haptic = true
    @AppStorage("study.choiceMotion") private var motion = true
    @AppStorage("study.smoothTransitions") private var smooth = true
    @AppStorage(PocketMode.sound) private var move = false
    @AppStorage("pocket.confirmSound") private var confirm = false
    @AppStorage("study.goodSound") private var good = false
    @AppStorage("study.badSound") private var bad = false
    @AppStorage("pocket.finishSound") private var finish = false
    @AppStorage("pocket.bootSound") private var boot = false
    @State private var cursor = 0
    @State private var unlockHint: String?
    @State private var face = false
    @State private var cover = false

    private struct Option {
        let title: String
        let detail: String
        let change: (Int) -> Void

        init(_ title: String, _ detail: String, _ change: @escaping (Int) -> Void) {
            self.title = title
            self.detail = detail
            self.change = change
        }
        init(_ title: String, _ flag: Binding<Bool>, preview: PocketFX? = nil) {
            self.init(title, flag.wrappedValue ? "开" : "关") { _ in
                flag.wrappedValue.toggle()
                if flag.wrappedValue, let preview { Task { @MainActor in PocketFX.play(preview) } }
            }
        }
    }

    private func scaleOption(_ title: String, _ value: Binding<Double>, min low: Double = 0, max high: Double = 1,
                             increment: Double = 0.05) -> Option {
        let display = Int((value.wrappedValue * 100).rounded())
        return Option(title, "\(display)%") { delta in
            let next = value.wrappedValue + Double(delta) * increment
            value.wrappedValue = min(high, max(low, next))
        }
    }
    private var options: [Option] {
        let cases = ["随系统", "雾白", "石墨黑", "复古灰"]
        let themes = StudyAppearance.allCases
        let scenes = PocketRewards.sceneNames
        let awards = PocketRewards(receipts: store.state.receipts)
        return [
            Option("机身颜色", cases[min(3, max(casing, 0))]) { casing = PocketSelection.step(casing, by: $0, count: 4) },
            Option("屏幕配色", theme == .standard ? "默认绿" : theme.title) { delta in
                theme = themes[PocketSelection.step(themes.firstIndex(of: theme) ?? 0, by: delta, count: themes.count)]
            },
            scaleOption("像素纹理", $texture, max: 0.70), scaleOption("屏幕背光", $light),
            Option("像素伙伴", $pet),
            Option("像素场景", scenes[awards.isUnlocked(scene) ? scene : 0]) { delta in
                let allowed = scenes.indices.filter { awards.isUnlocked($0) }
                if allowed.count > 1 {
                    scene = allowed[PocketSelection.step(allowed.firstIndex(of: scene) ?? 0, by: delta, count: allowed.count)]
                } else { scene = 0 }
                if allowed.count < scenes.count {
                    let i = allowed.count
                    unlockHint = "\(scenes[i])将在 \(PocketRewards.sceneThresholds[i]) XP 解锁。当前 \(awards.xp) XP。"
                }
            },
            Option("首页封面", "打开") { _ in cover = true },
            Option("中英文字体", "预览") { _ in face = true },
            Option("左手确认", $left),
            scaleOption("按键大小", $scale, min: 0.88, max: 1.10, increment: 0.02),
            Option("按键位置", "\(Int((offset * 1000).rounded())) ‰") { delta in
                offset = min(0.025, max(-0.025, offset + Double(delta) * 0.005))
            },
            Option("外接手柄", $controller), Option("按键动效", $motion),
            Option("流畅优先", $smooth), Option("触感反馈", $haptic),
            scaleOption("触感强度", $intensity),
            Option("方向键音效", $move, preview: .move), Option("确认音效", $confirm, preview: .confirm),
            Option("答对音效", $good, preview: .right), Option("答错音效", $bad, preview: .wrong),
            Option("结算音效", $finish, preview: .finish), Option("开机音效", $boot, preview: .boot)
        ]
    }

    var body: some View {
        let values = options
        let palette = PocketPalette(dark: scheme == .dark, casing: casing, tint: theme)
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 4) {
                    HStack {
                        RoundedRectangle(cornerRadius: 5).fill(palette.shell).frame(width: 30, height: 25)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.ink.opacity(0.4)))
                        Text("上下选项 · 左右调整").font(.caption)
                        Spacer()
                        Text("LCD").font(.caption.monospaced().bold())
                    }.padding(.vertical, 6)
                    ForEach(values.indices, id: \.self) { i in
                        optionRow(values[i], index: i, palette: palette).id(i)
                        if i == 5, let unlockHint { Text(unlockHint).font(.caption).padding(.bottom, 4) }
                    }
                    Text("先在 iOS 蓝牙设置中配对手柄。十字键选择，A 确认，B 返回，X 朗读，Y 设置。输入和系统面板保留触控操作。")
                        .font(.footnote).padding(.vertical, 10)
                }.padding(10).foregroundStyle(palette.ink)
            }
            .onChange(of: cursor) { _, value in scroll.scrollTo(value) }
        }
        .background(PocketLCD(palette: palette))
        .navigationTitle("掌机外观与按键").navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $face) { StudyFontSettings().pocketExpanded() }
        .navigationDestination(isPresented: $cover) { CoverEditor().pocketExpanded() }
        .pocketInput { key in
            switch key {
            case .up, .down:
                cursor = PocketSelection.step(cursor, by: key == .up ? -1 : 1, count: values.count)
                PocketFX.play(.move)
            case .left, .right, .confirm: values[cursor].change(key == .left ? -1 : 1)
            case .settings, .back: dismiss()
            case .speak: WordSpeech.shared.say(values[cursor].title, language: "zh-CN")
            }
        }
    }

    private func optionRow(_ item: Option, index: Int, palette: PocketPalette) -> some View {
        let selected = index == cursor
        return HStack(spacing: 4) {
            Button {
                cursor = index
                item.change(1)
            } label: {
                Text(item.title).font(.subheadline).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
            }.accessibilityIdentifier("pocket.option.\(index)")
            if item.detail != "打开" && item.detail != "预览" {
                Button { cursor = index; item.change(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(.rect)
                }.accessibilityLabel("上一项，" + item.title)
            }
            Text(item.detail).font(.caption.weight(.semibold)).monospacedDigit()
            Button { cursor = index; item.change(1) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(.rect)
            }.accessibilityLabel("下一项，" + item.title)
        }.buttonStyle(.plain).padding(.leading, 9)
        .foregroundStyle(selected ? palette.lcd : palette.ink)
        .background(selected ? palette.ink : palette.ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 6))
    }
}
