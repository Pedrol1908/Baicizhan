import SwiftUI

/// Physical directions and screen directions always agree, including for RTL locales.
enum PocketDirection: Int, CaseIterable, Identifiable {
    case up, right, down, left
    var id: Int { rawValue }
    var symbol: String { ["arrow.up", "arrow.right", "arrow.down", "arrow.left"][rawValue] }
    var label: String { ["上", "右", "下", "左"][rawValue] }

    func point(center: CGPoint, x: CGFloat, y: CGFloat) -> CGPoint {
        switch self {
        case .up: return CGPoint(x: center.x, y: center.y - y)
        case .right: return CGPoint(x: center.x + x, y: center.y)
        case .down: return CGPoint(x: center.x, y: center.y + y)
        case .left: return CGPoint(x: center.x - x, y: center.y)
        }
    }

    static func swipe(_ translation: CGSize) -> Self? {
        let dx = translation.width, dy = translation.height
        guard max(abs(dx), abs(dy)) >= 16 else { return nil }
        return abs(dx) > abs(dy) ? (dx > 0 ? .right : .left) : (dy > 0 ? .down : .up)
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .up: return .upArrow
        case .right: return .rightArrow
        case .down: return .downArrow
        case .left: return .leftArrow
        }
    }
}

struct PocketPalette {
    let dark: Bool
    private let casing: Int
    private let tint: StudyAppearance
    init(dark: Bool, casing: Int? = nil, tint: StudyAppearance? = nil) {
        self.dark = dark
        let defaults = UserDefaults.standard
        self.casing = casing ?? defaults.integer(forKey: "pocket.case")
        self.tint = tint ?? StudyAppearance(rawValue: defaults.string(forKey: StudyAppearance.preference) ?? "") ?? .standard
    }

    var shell: Color {
        switch casing {
        case 1: Color(white: 0.958)
        case 2: Color(white: 0.145)
        case 3: Color(red: 0.74, green: 0.73, blue: 0.69)
        default: dark ? Color(white: 0.145) : Color(white: 0.958)
        }
    }
    var ink: Color {
        switch tint {
        case .standard: dark ? Color(red: 0.81, green: 0.94, blue: 0.85) : Color(red: 0.13, green: 0.23, blue: 0.20)
        case .sky: dark ? Color(red: 0.80, green: 0.92, blue: 1) : Color(red: 0.08, green: 0.21, blue: 0.34)
        case .ivory: dark ? Color(red: 0.97, green: 0.91, blue: 0.77) : Color(red: 0.26, green: 0.21, blue: 0.13)
        }
    }
    var lcd: Color {
        switch tint {
        case .standard: dark ? Color(red: 0.10, green: 0.19, blue: 0.17) : Color(red: 0.89, green: 0.93, blue: 0.87)
        case .sky: dark ? Color(red: 0.11, green: 0.16, blue: 0.20) : Color(red: 0.85, green: 0.92, blue: 0.97)
        case .ivory: dark ? Color(red: 0.19, green: 0.17, blue: 0.14) : Color(red: 0.97, green: 0.93, blue: 0.83)
        }
    }
    var green: Color { dark ? Color(red: 0.52, green: 0.98, blue: 0.71) : Color(red: 0.04, green: 0.40, blue: 0.23) }
    var red: Color { dark ? Color(red: 1, green: 0.67, blue: 0.61) : Color(red: 0.69, green: 0.20, blue: 0.15) }
}

/// Tile the passive finishes once, independently of answer and countdown changes.
@MainActor
enum PocketFinish {
    static let lcd = dots(step: 3, radius: 0.36)

    private static func dots(step: CGFloat, radius: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: step, height: step)).image { c in
            c.cgContext.setFillColor(UIColor.gray.cgColor)
            c.cgContext.fillEllipse(in: CGRect(x: step / 2 - radius, y: step / 2 - radius,
                                               width: 2 * radius, height: 2 * radius))
        }
    }

}

/// The case fills the whole window. Keep the controls in the safe area
/// and give all remaining vertical space to the display and its tool rows.
struct PocketViewport {
    let width: CGFloat
    let top: CGFloat
    let screenHeight: CGFloat
    let deckTop: CGFloat

    init(_ available: CGSize) {
        let w = max(1, min(540, min(available.width, available.height / 1.48)))
        let h = min(w * 1.52, available.height - w * 0.558)
        width = w
        screenHeight = max(1, h)
        let space = max(0, available.height - h - w * 0.44)
        top = space * 0.36
        deckTop = available.height - w * 0.44 - space * 0.20
    }
}

struct PocketLCD: View {
    let palette: PocketPalette
    @AppStorage("pocket.texture") private var texture = 0.30
    @AppStorage("pocket.light") private var light = 0.45

    var body: some View {
        ZStack {
            palette.lcd
            if light > 0 {
                LinearGradient(colors: [.white.opacity(light * (palette.dark ? 0.09 : 0.26)), .clear,
                                        .black.opacity(light * 0.06)], startPoint: .top, endPoint: .bottom)
            }
            if texture > 0 {
                Image(uiImage: PocketFinish.lcd).resizable(resizingMode: .tile).opacity(texture)
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct PocketBezel: View {
    let width: CGFloat
    let palette: PocketPalette

    var body: some View {
        let rim = RoundedRectangle(cornerRadius: width * 0.031, style: .continuous)
        let surround = RoundedRectangle(cornerRadius: width * 0.052, style: .continuous)
        ZStack {
            surround.fill(Color(white: palette.dark ? 0.09 : 0.82))
                .overlay(surround.strokeBorder(.black.opacity(0.16), lineWidth: 1))
                .padding(-width * 0.018)
                .shadow(color: .white.opacity(palette.dark ? 0.10 : 0.90), radius: 0.6, y: 1.5)
            PocketLCD(palette: palette).clipShape(rim)
            rim.strokeBorder(.black.opacity(0.23), lineWidth: 4).blur(radius: 4).clipShape(rim)
            rim.strokeBorder(.black.opacity(0.65), lineWidth: 1)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct PocketCross: Shape {
    func path(in rect: CGRect) -> Path {
        let nodes: [CGPoint] = [
            CGPoint(x: 1, y: 0), CGPoint(x: 2, y: 0), CGPoint(x: 2, y: 1), CGPoint(x: 3, y: 1),
            CGPoint(x: 3, y: 2), CGPoint(x: 2, y: 2), CGPoint(x: 2, y: 3), CGPoint(x: 1, y: 3),
            CGPoint(x: 1, y: 2), CGPoint(x: 0, y: 2), CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1)
        ].map { CGPoint(x: rect.minX + $0.x * rect.width / 3, y: rect.minY + $0.y * rect.height / 3) }
        // Begin halfway along the closing edge. Explicit tangent points
        // round both the inner and outer corners, including the upper left.
        let radius = min(rect.width, rect.height) * 0.055
        func towards(_ corner: CGPoint, _ other: CGPoint) -> CGPoint {
            let dx = other.x - corner.x, dy = other.y - corner.y
            let fraction = radius / max(0.001, hypot(dx, dy))
            return CGPoint(x: corner.x + dx * fraction, y: corner.y + dy * fraction)
        }
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width / 3, y: rect.minY + rect.height / 6))
        for i in nodes.indices {
            let vertex = nodes[i]
            let previous = nodes[(i + nodes.count - 1) % nodes.count]
            let next = nodes[(i + 1) % nodes.count]
            path.addLine(to: towards(vertex, previous))
            path.addQuadCurve(to: towards(vertex, next), control: vertex)
        }
        path.closeSubpath()
        return path
    }
}

/// The physical cap can be tiny. Keep all four direction buttons and both
/// utility buttons independently tappable on a 320-point display.
struct PocketDeckLayout {
    let width: CGFloat
    var scale: CGFloat = 1
    var offset: CGFloat = 0
    var pad: CGFloat { max(86, width * 0.274 * scale) }
    var arm: CGFloat { max(31.7, pad * 0.365) }
    var keySpacing: CGFloat { max(22, width * 0.061) }
    var center: CGPoint {
        let leftKey = width / 2 - keySpacing
        let floor = arm + max(23, pad / 6)
        let x = min(width * 0.212, leftKey - arm - max(34, pad / 6 + 13))
        let y = min(width * 0.44 - floor, width * (0.207 + offset), width * 0.32 - 29)
        return CGPoint(x: x, y: max(floor, y))
    }
    var speaker: CGPoint { CGPoint(x: width / 2 - keySpacing, y: width * 0.32) }
    var settings: CGPoint { CGPoint(x: width / 2 + keySpacing, y: width * 0.32) }
    var confirm: CGPoint { CGPoint(x: width * 0.79, y: width * (0.179 + offset)) }
}

private struct PocketPad: View {
    let layout: PocketDeckLayout
    private var side: CGFloat { layout.pad }
    let selected: PocketDirection?
    let enabled: Bool
    let animated: Bool
    let choose: (PocketDirection) -> Void
    @GestureState private var touching = false
    @State private var repeating = false
    @State private var repeatTask: Task<Void, Never>?
    @State private var dragged = false

    private func stop() {
        repeatTask?.cancel()
        repeatTask = nil
    }
    private func beginHold(_ point: CGPoint) {
        guard repeatTask == nil, enabled else { return }
        let x = point.x - side / 2
        let y = point.y - side / 2
        guard max(abs(x), abs(y)) >= side * 0.15 else { return }
        let key: PocketDirection = abs(x) > abs(y) ? (x > 0 ? .right : .left) : (y > 0 ? .down : .up)
        repeatTask = Task {
            try? await Task.sleep(for: .milliseconds(370))
            while !Task.isCancelled {
                repeating = true
                choose(key)
                try? await Task.sleep(for: .milliseconds(145))
            }
        }
    }

    var body: some View {
        let outline = PocketCross()
        let center = CGPoint(x: side / 2, y: side / 2)
        let face: [Color] = [Color(red: 1, green: 0.90, blue: 0.43), Color(red: 1, green: 0.77, blue: 0.10)]
        let honey = Color(red: 0.69, green: 0.42, blue: 0.02)
        ZStack {
            outline.stroke(.white.opacity(0.7), lineWidth: 10)
            outline.stroke(.gray.opacity(0.75), lineWidth: 7)
            outline.fill(honey).offset(y: 4).shadow(color: .black.opacity(0.38), radius: 1.5, y: 1.5)
            ZStack {
                outline.fill(LinearGradient(colors: face, startPoint: .top, endPoint: .bottom))
                    .overlay(outline.stroke(LinearGradient(colors: [.white, .orange], startPoint: .top, endPoint: .bottom),
                                            lineWidth: 1.5))
                Circle().fill(LinearGradient(colors: [.orange.opacity(0.6), .yellow.opacity(0.05), .white.opacity(0.4)],
                                             startPoint: .top, endPoint: .bottom))
                    .frame(width: side * 0.22)
                ForEach(PocketDirection.allCases) { dir in
                    Button { if !repeating && !dragged { choose(dir) } } label: {
                        Image(systemName: "triangle.fill")
                            .resizable().frame(width: side * 0.112, height: side * 0.09)
                            .rotationEffect(.degrees(Double(dir.rawValue) * 90))
                            .foregroundStyle(selected == dir ? Color.brown.opacity(0.98) : honey)
                            .shadow(color: .white.opacity(0.65), radius: 0, y: 1)
                            .frame(width: max(44, side / 3), height: max(44, side / 3))
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain).keyboardShortcut(dir.shortcut, modifiers: [])
                    .accessibilityLabel(dir.label).accessibilityIdentifier("pocket.pad.\(dir.rawValue)")
                    .position(dir.point(center: center, x: layout.arm, y: layout.arm))
                }
            }
            .offset(y: touching && animated ? 2.7 : 0)
            .animation(animated ? .easeOut(duration: 0.07) : nil, value: touching)
        }
        .frame(width: side, height: side)
        .contentShape(.rect)
        .simultaneousGesture(DragGesture(minimumDistance: 0)
            .updating($touching) { _, pressed, _ in pressed = true }
            .onChanged { gesture in
                if PocketDirection.swipe(gesture.translation) != nil {
                    dragged = true
                    stop()
                } else if !dragged { beginHold(gesture.startLocation) }
            }
            .onEnded { gesture in
                stop()
                if !repeating, let direction = PocketDirection.swipe(gesture.translation) { choose(direction) }
            })
        .onChange(of: touching) { _, down in
            if !down {
                stop()
                Task { @MainActor in
                    await Task.yield()
                    repeating = false
                    dragged = false
                }
            }
        }
        .onChange(of: enabled) { _, on in if !on { stop() } }
        .onDisappear { stop() }
        .disabled(!enabled).allowsHitTesting(enabled).accessibilityHidden(!enabled)
    }
}

private struct PocketPress: ButtonStyle {
    let animated: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: animated && configuration.isPressed ? 2.5 : 0)
            .animation(animated ? .easeOut(duration: 0.065) : nil, value: configuration.isPressed)
    }
}

struct PocketDeck: View {
    let width: CGFloat
    let selected: PocketDirection?
    let canChoose: Bool
    let canSpeak: Bool
    let animated: Bool
    let confirmTitle: String
    let speechTitle: String
    let choose: (PocketDirection) -> Void
    let confirm: () -> Void
    let speak: () -> Void
    let settings: () -> Void
    @AppStorage("pocket.leftHand") private var leftHand = false
    @AppStorage("pocket.keyScale") private var scale = 1.0
    @AppStorage("pocket.keyY") private var offset = 0.0

    private func point(_ raw: CGPoint) -> CGPoint {
        CGPoint(x: leftHand ? width - raw.x : raw.x, y: raw.y)
    }

    var body: some View {
        let factor = CGFloat(max(0.88, min(1.10, scale)))
        let span = width * 0.215 * factor
        let small = max(22, width * 0.078)
        let layout = PocketDeckLayout(width: width, scale: factor, offset: CGFloat(min(0.025, max(-0.025, offset))))
        ZStack {
            PocketPad(layout: layout, selected: selected, enabled: canChoose, animated: animated, choose: choose)
                .position(point(layout.center))
            Button(action: confirm) {
                Circle()
                    .fill(LinearGradient(colors: [Color(red: 0.19, green: 0.62, blue: 1),
                                                   Color(red: 0.04, green: 0.38, blue: 0.88)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.15), lineWidth: 4))
                    .overlay(Circle().strokeBorder(Color.blue.opacity(0.7), lineWidth: 1))
                    .overlay(Image(systemName: "checkmark").font(.system(size: span * 0.37, weight: .heavy))
                        .foregroundStyle(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 1))
                    .frame(width: span, height: span).contentShape(.circle)
            }
            .buttonStyle(PocketPress(animated: animated))
            .keyboardShortcut(.return, modifiers: [])
            .background {
                Circle().stroke(.white.opacity(0.7), lineWidth: 12)
                Circle().stroke(.gray.opacity(0.48), lineWidth: 8)
                Circle().fill(Color(red: 0.03, green: 0.24, blue: 0.52)).offset(y: 4)
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 2)
            }
            .accessibilityLabel(confirmTitle).accessibilityIdentifier("pocket.confirm")
            .position(point(layout.confirm))
            smallKey("speaker.wave.2.fill", diameter: small, action: speak)
                .accessibilityLabel(speechTitle).accessibilityIdentifier("pocket.speak")
                .opacity(canSpeak ? 1 : 0.51).disabled(!canSpeak)
                .position(layout.speaker)
            smallKey("gearshape", diameter: small, action: settings)
                .accessibilityLabel("学习设置").accessibilityIdentifier("practice.settings")
                .position(layout.settings)
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(width: width, height: width * 0.44)
    }

    private func smallKey(_ icon: String, diameter: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle().fill(LinearGradient(colors: [.white, Color(white: 0.90)], startPoint: .top, endPoint: .bottom))
                .overlay(Circle().stroke(.gray.opacity(0.45), lineWidth: 1.6))
                .shadow(color: .black.opacity(0.32), radius: 1.3, y: 2.1)
                .overlay(Image(systemName: icon).font(.system(size: diameter * 0.46, weight: .semibold))
                    .foregroundStyle(Color(red: 0.34, green: 0.38, blue: 0.43)))
                .frame(width: diameter, height: diameter)
                .frame(width: 44, height: 44).contentShape(.circle)
        }.buttonStyle(PocketPress(animated: animated))
    }
}
