import SwiftUI

/// The non-question screens use the question deck's exact dimensions. A short
/// window (including the keyboard) keeps a scrollable LCD with touch actions.
struct PocketSessionFrame<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("study.motionLevel") private var motion = 2
    @AppStorage("pocket.case") private var casing = 0
    @AppStorage(StudyAppearance.preference) private var tint = StudyAppearance.standard
    var folded = false
    var enabled = true
    var speechTitle = "单词发音"
    var speak: (() -> Void)? = nil
    let confirmTitle: String
    let choose: (PocketDirection) -> Void
    let confirm: () -> Void
    let settings: () -> Void
    let back: () -> Void
    @ViewBuilder let content: (PocketPalette) -> Content

    var body: some View {
        let palette = PocketPalette(dark: scheme == .dark, casing: casing, tint: tint)
        GeometryReader { proxy in
            let viewport = PocketViewport(proxy.size)
            let collapse = folded || proxy.size.height < 470 || proxy.size.width < 310
            let width = collapse ? max(1, min(proxy.size.width, 680)) : viewport.width
            let height = collapse ? max(1, proxy.size.height - 22) : viewport.screenHeight
            ZStack(alignment: .top) {
                content(palette)
                    .tint(palette.ink)
                    .foregroundStyle(palette.ink)
                    .frame(width: width * 0.91, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: width * 0.031, style: .continuous))
                    .background(PocketBezel(width: width, palette: palette))
                    .padding(.top, collapse ? 11 : viewport.top)
                if !collapse {
                    PocketDeck(width: width, selected: nil, canChoose: enabled,
                               canSpeak: speak != nil && enabled,
                               animated: !reduced && motion > 1 && !ProcessInfo.processInfo.isLowPowerModeEnabled,
                               confirmTitle: confirmTitle, speechTitle: speechTitle, choose: choose,
                               confirm: confirm, speak: { speak?() }, settings: settings)
                        .padding(.top, viewport.deckTop)
                        .disabled(!enabled)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(palette.shell.ignoresSafeArea())
        .pocketInput { key in
            guard enabled else { return }
            switch key {
            case .up: choose(.up)
            case .down: choose(.down)
            case .left: choose(.left)
            case .right: choose(.right)
            case .confirm: confirm()
            case .settings: settings()
            case .speak: speak?()
            case .back: back()
            }
        }
    }
}

struct PocketSessionRow: View {
    @Environment(\.studyFonts) private var fonts
    let palette: PocketPalette
    let active: Bool
    let label: String
    let symbol: String
    var detail = ""
    let identifier: String
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 20)
                Text(label).font(fonts.chinese(15, .system(size: 15, weight: .semibold)))
                Spacer(minLength: 0)
                if !detail.isEmpty {
                    Text(detail).font(fonts.chinese(13, .system(size: 13, weight: .medium)))
                }
                if active { Image(systemName: "arrowtriangle.right.fill").font(.caption2) }
            }
            .lineLimit(2).minimumScaleFactor(0.78)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(active ? palette.lcd : palette.ink)
            .background(palette.ink.opacity(active ? 1 : 0.055), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(Text(label)).accessibilityValue(Text(detail))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

struct PocketSessionSettings: View {
    let store: StudyStore
    let close: () -> Void
    @AppStorage(StudyAppearance.preference) private var appearance = StudyAppearance.standard
    @AppStorage(PocketMode.preference) private var pocket = false
    @AppStorage("pocket.full") private var full = false
    @AppStorage(PocketMode.sound) private var sound = false
    @AppStorage("study.focusMode") private var focused = false
    @State private var selected = Item.fonts
    @State private var route: Item?
    @State private var exitConfirmation = false

    private enum Item: String, CaseIterable, Hashable {
        case fonts = "中英文字体", theme = "主题", pictures = "学习图片", voice = "练习读音"
        case focus = "专注学习", audio = "方向键音效", appearance = "掌机外观"
        case options = "发音与答题体验", leave = "关闭掌机模式"

        var icon: String {
            switch self {
            case .fonts: "textformat"
            case .theme: "paintpalette"
            case .pictures: "photo"
            case .voice: "speaker.wave.2"
            case .focus: "viewfinder"
            case .audio: "music.note"
            case .appearance: "gamecontroller"
            case .options: "slider.horizontal.3"
            case .leave: "rectangle.portrait.and.arrow.right"
            }
        }

        var identifier: String {
            switch self {
            case .fonts: "settings.fonts"
            case .theme: "practice.theme"
            case .pictures: "practice.pictures"
            case .voice: "practice.voice"
            case .focus: "practice.focus"
            case .audio: "practice.pocket.sound"
            case .appearance: "practice.appearance"
            case .options: "practice.preferences"
            case .leave: "practice.pocket"
            }
        }
    }

    var body: some View {
        NavigationStack {
            PocketSessionFrame(enabled: route == nil && !exitConfirmation, speechTitle: "朗读当前设置",
                               speak: store.state.allowsReplay ? readSetting : nil,
                               confirmTitle: selected.rawValue, choose: move,
                               confirm: { activate(selected) }, settings: close, back: close) { palette in
                VStack(spacing: 0) {
                    HStack {
                        Label("学习设置", systemImage: "gearshape.fill").font(.headline)
                        Spacer()
                        Button("完成", action: close)
                            .font(.subheadline.bold()).frame(minWidth: 44, minHeight: 44)
                            .accessibilityIdentifier("practice.settings.done")
                    }.padding(.horizontal, 12)
                    Divider()
                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(spacing: 4) {
                                ForEach(Item.allCases, id: \.self) { item in
                                    PocketSessionRow(palette: palette, active: selected == item,
                                                     label: item.rawValue, symbol: item.icon,
                                                     detail: detail(item), identifier: item.identifier) {
                                        selected = item
                                        activate(item)
                                    }.id(item)
                                }
                            }.padding(9)
                        }.onChange(of: selected) { _, row in scroll.scrollTo(row) }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $route) { page in
                switch page {
                case .fonts: StudyFontSettings().toolbar(.visible, for: .navigationBar)
                case .appearance: PocketAppearanceSettings(store: store).toolbar(.visible, for: .navigationBar)
                default: PracticePreferences(store: store).toolbar(.visible, for: .navigationBar)
                }
            }
            .onDisappear { WordSpeech.shared.stop() }
            .confirmationDialog("关闭掌机模式并返回常规界面？", isPresented: $exitConfirmation) {
                Button("切换到常规界面") {
                    full = false
                    pocket = false
                    close()
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func readSetting() {
        let value = detail(selected)
        WordSpeech.shared.say(selected.rawValue + (value == "›" ? "" : " " + value), language: "zh-CN")
    }

    private func detail(_ item: Item) -> String {
        switch item {
        case .theme: appearance.title
        case .pictures: store.state.showLearningPictures ? "开" : "关"
        case .voice: store.state.autoPronounce ? "开" : "关"
        case .focus: focused ? "开" : "关"
        case .audio: sound ? "开" : "关"
        case .fonts, .options, .appearance: "›"
        case .leave: ""
        }
    }

    private func move(_ direction: PocketDirection) {
        guard route == nil, !exitConfirmation else { return }
        switch direction {
        case .up, .down:
            let rows = Item.allCases
            let index = rows.firstIndex(of: selected) ?? 0
            selected = rows[PocketSelection.step(index, by: direction == .up ? -1 : 1, count: rows.count)]
            PocketFX.play(.move)
        case .left, .right:
            switch selected {
            case .theme, .pictures, .voice, .focus, .audio: activate(selected, by: direction == .right ? 1 : -1)
            default: break
            }
        }
    }

    private func activate(_ item: Item, by amount: Int = 1) {
        guard route == nil, !exitConfirmation else { return }
        PocketFX.play(.confirm)
        switch item {
        case .theme:
            let themes = StudyAppearance.allCases
            let index = themes.firstIndex(of: appearance) ?? 0
            appearance = themes[PocketSelection.step(index, by: amount, count: themes.count)]
        case .pictures: store.setShowLearningPictures(!store.state.showLearningPictures)
        case .voice: store.setAutoPronounce(!store.state.autoPronounce)
        case .focus: focused.toggle()
        case .audio: sound.toggle()
        case .leave: exitConfirmation = true
        case .fonts, .options, .appearance: route = item
        }
    }
}
