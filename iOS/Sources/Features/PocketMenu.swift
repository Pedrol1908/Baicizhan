import SwiftUI

struct PocketRow {
    let title: String
    let symbol: String
    let detail: String
    let id: String
    let enabled: Bool
    let action: () -> Void

    init(_ title: String, _ symbol: String, detail: String = "", id: String = "", enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.detail = detail
        self.id = id
        self.enabled = enabled
        self.action = action
    }
}

enum PocketSelection {
    static func step(_ current: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((current % count + delta % count) % count + count) % count
    }

    static func selectable(_ proposed: Int, step: Int = 1, enabled: [Bool]) -> Int {
        guard enabled.contains(true) else { return 0 }
        var index = min(max(proposed, 0), enabled.count - 1)
        for _ in enabled.indices {
            if enabled[index] { return index }
            index = Self.step(index, by: step < 0 ? -1 : 1, count: enabled.count)
        }
        return 0
    }

    static func restored(_ index: Int, old: [String], new: [String]) -> Int {
        guard !new.isEmpty else { return 0 }
        if old.indices.contains(index), !old[index].isEmpty,
           let next = new.firstIndex(of: old[index]) { return next }
        return min(max(0, index), new.count - 1)
    }
}

/// Draw the five LCD tabs from single-colour sprites, independent of font coverage.
struct PocketGlyph: Shape {
    let index: Int
    private static let sprites: [[UInt16]] = [
        [0x020,0x070,0x0F8,0x1DC,0x38E,0x707,0x104,0x174,0x154,0x154,0x1DC],
        [0x000,0x71C,0x5F5,0x421,0x421,0x739,0x421,0x421,0x73D,0x1DC,0x070],
        [0x000,0x000,0x1DC,0x3FE,0x777,0x623,0x775,0x3FE,0x38E,0x306,0x000],
        [0x000,0x006,0x006,0x006,0x036,0x036,0x1B6,0x1B6,0x1B6,0x000,0x3FF],
        [0x070,0x272,0x3FE,0x1DC,0x78F,0x707,0x78F,0x1DC,0x3FE,0x272,0x070],
        [0x202,0x306,0x3FE,0x401,0x489,0x421,0x451,0x7ff,0x1fc,0x18c,0x18c],
        [0x020,0x060,0x0e0,0x1fc,0x0f8,0x070,0x0e0,0x0c0,0x180,0x100,0x000],
        [0x000,0x38e,0x28a,0x38e,0x020,0x7ff,0x020,0x38e,0x28a,0x38e,0x000],
        [0x000,0x7ff,0x401,0x5dd,0x555,0x5dd,0x401,0x5fd,0x505,0x7ff,0x000],
        [0x0f8,0x020,0x0f8,0x126,0x222,0x222,0x23a,0x202,0x104,0x0f8,0x000],
        [0x000,0x0f8,0x088,0x7ff,0x401,0x7ff,0x421,0x421,0x421,0x7ff,0x000],
        [0x000,0x278,0x2a4,0x222,0x421,0x4f9,0x421,0x621,0x36e,0x124,0x000]
    ]
    static func training(_ id: String) -> Int? {
        switch id {
        case "training.weeklyWeak": 6
        case "training.duel": 7
        case "training.reader": 1
        case "training.audioShelf": 8
        case "training.examShelf": 9
        case "training.practiceShelf": 10
        case "training.history": 3
        default: nil
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let unit = min(rect.width, rect.height) / 11
        for (y, row) in Self.sprites[index].enumerated() {
            for x in 0..<11 where row & (1 << (10 - x)) != 0 {
                path.addRect(CGRect(x: CGFloat(x) * unit, y: CGFloat(y) * unit,
                                    width: unit, height: unit))
            }
        }
        return path
    }
}

struct PocketMenu<Header: View>: View {
    let title: String
    let subtitle: String
    let rows: [PocketRow]
    @ViewBuilder let header: () -> Header
    @State private var cursor: Int
    @Environment(\.pocketInk) private var ink
    @Environment(\.colorScheme) private var scheme
    @Environment(\.studyAppearance) private var tint
    @Environment(\.studyFonts) private var fonts
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pocketAtRoot) private var atRoot
    @Environment(\.pocketQuickSettings) private var settings

    init(title: String, subtitle: String = "", rows: [PocketRow], initial: Int = 0,
         @ViewBuilder header: @escaping () -> Header) {
        self.title = title
        self.subtitle = subtitle
        self.rows = rows
        _cursor = State(initialValue: PocketSelection.selectable(initial, enabled: rows.map(\.enabled)))
        self.header = header
    }
    init(title: String, subtitle: String = "", rows: [PocketRow], initial: Int = 0) where Header == EmptyView {
        self.init(title: title, subtitle: subtitle, rows: rows, initial: initial) { EmptyView() }
    }

    private var lcd: Color { PocketPalette(dark: scheme == .dark, tint: tint).lcd }
    private func pick(_ index: Int) {
        guard rows.indices.contains(index), rows[index].enabled else { return }
        cursor = index
        PocketFX.play(.confirm)
        rows[index].action()
    }
    private func handle(_ key: PocketKey) {
        switch key {
        case .up, .down, .left, .right:
            guard !rows.isEmpty else { return }
            let step = (key == .up || key == .left) ? -1 : 1
            let proposed = PocketSelection.step(cursor, by: step, count: rows.count)
            cursor = PocketSelection.selectable(proposed, step: step, enabled: rows.map(\.enabled))
            PocketFX.play(.move)
        case .confirm: pick(cursor)
        case .back: if !atRoot { dismiss() }
        case .settings: settings()
        case .speak:
            if rows.indices.contains(cursor) {
                WordSpeech.shared.say(rows[cursor].title, language: "zh-CN")
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !title.isEmpty || !subtitle.isEmpty {
                HStack(spacing: 8) {
                    Text(title).font(fonts.chinese(15, .headline, relativeTo: .headline)).lineLimit(1).minimumScaleFactor(0.68)
                    Spacer(minLength: 3)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(fonts.chinese(12, .caption.weight(.semibold), relativeTo: .caption))
                            .monospacedDigit().lineLimit(2).multilineTextAlignment(.trailing)
                    }
                }
                .padding(.horizontal, 13).padding(.vertical, 8).frame(minHeight: 42)
                Divider().overlay(ink.opacity(0.22))
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 4) {
                        header().frame(maxWidth: .infinity).id(-1)
                        ForEach(rows.indices, id: \.self) { index in
                            row(rows[index], at: index).id(index)
                        }
                    }
                    .padding(.horizontal, 9).padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
                .onChange(of: rows.map(\.id)) { old, new in
                    let next = PocketSelection.restored(cursor, old: old, new: new)
                    cursor = PocketSelection.selectable(next, enabled: rows.map(\.enabled))
                }
                .onChange(of: rows.map(\.enabled)) { _, enabled in
                    cursor = PocketSelection.selectable(cursor, enabled: enabled)
                }
                .onChange(of: cursor) { _, value in
                    withAnimation(reduce ? nil : .easeOut(duration: 0.10)) {
                        proxy.scrollTo(value == 0 ? -1 : value, anchor: value == 0 ? .top : nil)
                    }
                }
            }
        }
        .foregroundStyle(ink)
        .pocketInput(handle)
    }

    private func row(_ item: PocketRow, at index: Int) -> some View {
        let selected = item.enabled && index == cursor
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                                              : AnyLayout(HStackLayout(spacing: 4))
        return Button { pick(index) } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrowtriangle.right.fill").font(.system(size: 10))
                    .opacity(selected ? 1 : 0).frame(width: 10)
                Group {
                    if let icon = PocketGlyph.training(item.id) {
                        PocketGlyph(index: icon).fill(style: FillStyle(antialiased: false)).frame(width: 18, height: 18)
                    } else {
                        Image(systemName: item.symbol).symbolRenderingMode(.monochrome)
                            .font(.system(size: 16, weight: .semibold))
                    }
                }.frame(width: 21).accessibilityHidden(true)
                layout {
                    Text(item.title).font(fonts.chinese(16, .subheadline.weight(.semibold), relativeTo: .subheadline))
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    if !item.detail.isEmpty {
                        Text(item.detail).font(fonts.chinese(12, .caption, relativeTo: .caption))
                            .monospacedDigit().multilineTextAlignment(.trailing)
                            .lineLimit(type.isAccessibilitySize ? nil : 2)
                            .opacity(selected ? 1 : 0.84)
                    }
                }.minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 9).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(selected ? lcd : ink)
            .background(selected ? ink : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!item.enabled)
        .opacity(item.enabled ? 1 : 0.7)
        .accessibilityIdentifier(item.id.isEmpty ? "pocket.row.\(index)" : item.id)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(reduce ? nil : .linear(duration: 0.07), value: selected)
    }
}
