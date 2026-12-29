import SwiftUI
import Combine

enum PocketLayer { case root, keys, expanded }

extension EnvironmentValues {
    @Entry var pocketLayerChange: (UUID, PocketLayer?) -> Void = { _, _ in }
}

private struct PocketMount: ViewModifier {
    let kind: PocketLayer
    @State private var id = UUID()
    @State private var shown = false
    @Environment(\.pocketLayerChange) private var register
    @Environment(\.pocketActive) private var active
    func body(content: Content) -> some View {
        content.onAppear { shown = true; if active { register(id, kind) } }
            .onChange(of: active) { _, on in register(id, on && shown ? kind : nil) }
            .onDisappear { shown = false; register(id, nil) }
    }
}

extension View {
    func pocketLayer(_ kind: PocketLayer) -> some View { modifier(PocketMount(kind: kind)) }
    func pocketExpanded() -> some View { pocketLayer(.expanded).modifier(PocketNavigationFinish(form: true)) }
}

/// Extend the active display colour under the native back button and toolbar.
/// Keep the same hierarchy while a navigation transition changes the available space.
struct PocketNavigationFinish: ViewModifier {
    var form = false
    @Environment(\.pocketLCD) private var lcd
    @Environment(\.pocketInk) private var ink
    @Environment(\.pocketFull) private var full

    func body(content: Content) -> some View {
        if full {
            Group {
                if form { content.scrollContentBackground(.hidden).background(lcd) }
                else { content }
            }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(lcd, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .tint(ink)
        } else { content }
    }
}

private struct PocketHost<Content: View>: View {
    var selection: Binding<Int>?
    let content: Content
    @State private var layers = [UUID: PocketLayer]()
    @State private var keyboard = false
    @State private var overrideDeck: Bool?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.studyFonts) private var fonts
    @Environment(\.practicePresented) private var inPractice
    @AppStorage("pocket.case") private var casing = 0
    @AppStorage(StudyAppearance.preference) private var tint = StudyAppearance.standard
    @AppStorage("study.choiceMotion") private var motion = true
    private let tabs = ["今天", "词库", "训练", "进度", "设置"]

    private var atRoot: Bool { selection != nil && layers.values.contains(.root) }
    private var hasKeys: Bool { layers.values.contains(.keys) }
    private var expanded: Bool { layers.values.contains(.expanded) }
    private var current: Int { selection?.wrappedValue ?? 0 }
    private var palette: PocketPalette { PocketPalette(dark: scheme == .dark, casing: casing, tint: tint) }

    init(selection: Binding<Int>? = nil, @ViewBuilder content: () -> Content) {
        self.selection = selection
        self.content = content()
    }

    private func switchTab(_ index: Int) {
        guard let selection, index != current, tabs.indices.contains(index), !inPractice else { return }
        PocketHub.shared.stopRepeat()
        PocketFX.play(.move)
        overrideDeck = nil
        selection.wrappedValue = index
    }

    var body: some View {
        GeometryReader { proxy in
            let width = min(580, max(1, proxy.size.width))
            let compact = keyboard || size.isAccessibilitySize || proxy.size.height < 460 || width < 290
            let deck = !compact && hasKeys && (overrideDeck ?? !expanded)
            let toggle = !compact && hasKeys && (!atRoot || expanded)
            let gap = max(10, width * 0.034)
            let lcdWidth = max(1, width - 2 * gap)
            let footer: CGFloat = toggle && !deck ? 44.0 : 0.0
            let controls = deck ? width * 0.44 + gap : 0
            let height = max(1, proxy.size.height - gap * 2 - controls - footer)
            VStack(spacing: 0) {
                screen(width: width, showTabs: atRoot && !keyboard)
                    .environment(\.pocketDeckVisible, deck)
                    .frame(width: lcdWidth, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: width * 0.031, style: .continuous))
                    .background(PocketBezel(width: width, palette: palette))
                    .padding(.top, gap)
                if deck {
                    PocketDeck(width: width, selected: nil, canChoose: true, canSpeak: true,
                               animated: motion && !reduced, confirmTitle: "确认", speechTitle: "朗读",
                               choose: { PocketHub.shared.send(PocketKey($0)) },
                               confirm: { PocketHub.shared.send(.confirm) },
                               speak: { PocketHub.shared.send(.speak) },
                               settings: { PocketHub.shared.send(.settings) })
                        .overlay(alignment: .top) {
                            if toggle { deckToggle(true) }
                        }
                        .padding(.top, gap)
                        .disabled(inPractice && selection != nil)
                } else if toggle {
                    deckToggle(false)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(palette.shell.ignoresSafeArea())
        .environment(\.pocketInk, palette.ink)
        .environment(\.pocketLCD, palette.lcd)
        .environment(\.pocketAtRoot, atRoot)
        .environment(\.pocketTabStep, { step in
            switchTab(PocketSelection.step(current, by: step, count: tabs.count))
        })
        .environment(\.pocketLayerChange, { id, kind in
            if layers[id] != kind { layers[id] = kind }
        })
        .onChange(of: atRoot) { _, _ in overrideDeck = nil }
        .onChange(of: expanded) { _, _ in overrideDeck = nil }
        .onChange(of: hasKeys) { _, _ in overrideDeck = nil }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
    }

    private func screen(width: CGFloat, showTabs: Bool) -> some View {
        VStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if showTabs {
                Divider().overlay(palette.ink.opacity(0.22))
                HStack(spacing: 2) {
                    ForEach(tabs.indices, id: \.self) { index in
                        let chosen = current == index
                        Button { switchTab(index) } label: {
                            VStack(spacing: 3) {
                                PocketGlyph(index: index)
                                    .fill(style: FillStyle(antialiased: false)).frame(width: 18, height: 18)
                                Text(tabs[index]).font(fonts.chinese(11, .caption2.bold()))
                            }
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(chosen ? palette.lcd : palette.ink)
                            .background(chosen ? palette.ink : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("pocket.tab.\(index)")
                        .accessibilityLabel(index == 2 ? "英语训练" : tabs[index])
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }.padding(.horizontal, 6).padding(.vertical, 4)
            }
        }
    }

    private func deckToggle(_ showing: Bool) -> some View {
        Button { overrideDeck = !showing } label: {
            Image(systemName: showing ? "chevron.down" : "gamecontroller.fill")
                .font(.system(size: 15, weight: .bold)).frame(width: 52, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(casing == 2 || (casing == 0 && scheme == .dark) ? Color.white : Color.black)
        .accessibilityLabel(showing ? "收起按键" : "展开按键")
        .accessibilityIdentifier("pocket.deck.toggle")
    }
}

struct PocketPanel<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        PocketHost {
            NavigationStack {
                content().navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) {
                        Button("返回", systemImage: "chevron.left") { dismiss() }
                    } }
            }
        }
        .environment(\.pocketActive, true)
        .presentationDetents([.large])
    }
}

struct PocketShell: View {
    let store: StudyStore
    let account: AccountSession
    let openRound: (UUID) -> Void
    @State private var tab = 0
    @State private var visited: Set<Int> = [0]
    @State private var previousTab = 0
    @State private var didBoot = false
    @Environment(\.practicePresented) private var inPractice
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @AppStorage(StudyAppearance.preference) private var tint = StudyAppearance.standard

    var body: some View {
        PocketHost(selection: Binding(get: { tab }, set: selectTab)) {
            ZStack {
                ForEach(0..<5, id: \.self) { index in
                    if visited.contains(index) {
                        page(index)
                            .opacity(index == tab ? 1 : 0)
                            .allowsHitTesting(index == tab && !inPractice)
                            .accessibilityHidden(index != tab || inPractice)
                            .environment(\.pocketActive, index == tab && !inPractice)
                            .zIndex(index == tab ? 1 : 0)
                    }
                }
            }.animation(reduced ? nil : .easeOut(duration: 0.14), value: tab)
        }
        .environment(\.pocketQuickSettings, {
            guard !inPractice else { return }
            PocketHub.shared.stopRepeat()
            selectTab(tab == 4 ? previousTab : 4)
        })
        .onAppear {
            if !didBoot { didBoot = true; PocketFX.play(.boot) }
        }
    }

    // Gear and tab share one navigation stack. Gear again restores the original route.
    private func selectTab(_ value: Int) {
        guard (0..<5).contains(value), value != tab else { return }
        if value == 4 { previousTab = tab }
        visited.insert(value)
        tab = value
    }

    private func page(_ index: Int) -> some View {
        NavigationStack {
            pageContent(index)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PocketLCD(palette: PocketPalette(dark: scheme == .dark, tint: tint)))
                .toolbar(.hidden, for: .navigationBar)
                .pocketLayer(.root)
        }
    }

    @ViewBuilder private func pageContent(_ index: Int) -> some View {
        switch index {
        case 0: PocketToday(store: store, account: account, openRound: openRound)
        case 1: PocketShelf(store: store, account: account, openRound: openRound)
        case 2: if !inPractice { PocketArcade(store: store, account: account) }
        case 3: PocketProgress(store: store, account: account, openRound: openRound)
        default: if !inPractice { PocketSettingsMenu(store: store, account: account) }
        }
    }
}
