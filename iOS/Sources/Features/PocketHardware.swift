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
    var ink: Color { dark ? Color(red: 0.81, green: 0.94, blue: 0.85) : Color(red: 0.13, green: 0.23, blue: 0.20) }
    var lcd: Color { dark ? Color(red: 0.10, green: 0.19, blue: 0.17) : Color(red: 0.89, green: 0.93, blue: 0.87) }
    var green: Color { dark ? Color(red: 0.52, green: 0.98, blue: 0.71) : Color(red: 0.04, green: 0.40, blue: 0.23) }
    var red: Color { dark ? Color(red: 1, green: 0.67, blue: 0.61) : Color(red: 0.69, green: 0.20, blue: 0.15) }
}

/// Tile the passive finishes once, independently of answer and countdown changes.
@MainActor
enum PocketFinish {
    static let lcd = dots(step: 3, radius: 0.36)
    static let sheet = dots(step: 15, radius: 0.75)

    private static func dots(step: CGFloat, radius: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: step, height: step)).image { c in
            c.cgContext.setFillColor(UIColor.gray.cgColor)
            c.cgContext.fillEllipse(in: CGRect(x: step / 2 - radius, y: step / 2 - radius,
                                               width: 2 * radius, height: 2 * radius))
        }
    }

    static let flecks: UIImage = {
        let colors: [UIColor] = [.systemBlue, .systemOrange, .darkGray, .white]
        var seed: UInt32 = 1171
        func next() -> CGFloat {
            seed = 1664525 &* seed &+ 1013904223
            return CGFloat(seed >> 8) / 16777216
        }
        return UIGraphicsImageRenderer(size: CGSize(width: 163, height: 163)).image { c in
            for i in 0..<135 {
                let d = next() * 1.1 + 0.4
                c.cgContext.setFillColor(colors[i % colors.count].cgColor)
                c.cgContext.fillEllipse(in: CGRect(x: next() * 163, y: next() * 163, width: d, height: d))
            }
        }
    }()
}

struct PocketShell: View {
    let width: CGFloat
    let palette: PocketPalette
    var body: some View {
        let dark = palette.dark
        let edge = RoundedRectangle(cornerRadius: width * 0.114, style: .continuous)
        let caseColors: [Color] = dark
            ? [Color(white: 0.28), Color(white: 0.18), Color(white: 0.13)]
            : [.white, Color(red: 0.968, green: 0.963, blue: 0.946), Color(white: 0.89)]
        ZStack {
            edge.fill(LinearGradient(colors: [.white, .gray, .white, .gray],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(edge.strokeBorder(Color.gray.opacity(0.6), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.22), radius: 2, y: 3)
                .shadow(color: .black.opacity(0.12), radius: 9, y: 10)
            edge.inset(by: 2).fill(.white.opacity(dark ? 0.22 : 0.56))
            edge.inset(by: 6).fill(LinearGradient(colors: caseColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Image(uiImage: PocketFinish.flecks).resizable(resizingMode: .tile)
                    .opacity(dark ? 0.14 : 0.32).clipShape(edge.inset(by: 6)))
                .overlay(edge.inset(by: 6).strokeBorder(.gray.opacity(0.48), lineWidth: 1))
                .shadow(color: .black.opacity(0.21), radius: 2, y: 1)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct PocketBezel: View {
    let width: CGFloat
    let palette: PocketPalette

    var body: some View {
        let rim = RoundedRectangle(cornerRadius: width * 0.031, style: .continuous)
        let surround = RoundedRectangle(cornerRadius: width * 0.052, style: .continuous)
        let metal = LinearGradient(colors: [Color(white: 0.55), Color(white: 0.87), Color(white: 0.61)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
        ZStack {
            surround.fill(metal).brightness(palette.dark ? -0.35 : 0)
                .overlay(surround.strokeBorder(.white.opacity(0.55), lineWidth: 1))
                .padding(-width * 0.023).shadow(color: .white.opacity(0.38), radius: 0.5, y: 2)
            rim.fill(palette.lcd)
            Image(uiImage: PocketFinish.lcd).resizable(resizingMode: .tile)
                .opacity(palette.dark ? 0.28 : 0.30).clipShape(rim)
            rim.strokeBorder(.black.opacity(0.23), lineWidth: 4).blur(radius: 4).clipShape(rim)
            rim.strokeBorder(.black.opacity(0.65), lineWidth: 1)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct PocketCross: Shape {
    func path(in rect: CGRect) -> Path {
        let nodes: [CGPoint] = [
            CGPoint(x: 1, y: 0), CGPoint(x: 2, y: 0), CGPoint(x: 2, y: 1), CGPoint(x: 3, y: 1),
            CGPoint(x: 3, y: 2), CGPoint(x: 2, y: 2), CGPoint(x: 2, y: 3), CGPoint(x: 1, y: 3),
            CGPoint(x: 1, y: 2), CGPoint(x: 0, y: 2), CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1)
        ].map { CGPoint(x: rect.minX + $0.x * rect.width / 3, y: rect.minY + $0.y * rect.height / 3) }
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        for i in nodes.indices {
            path.addArc(tangent1End: nodes[i], tangent2End: nodes[(i + 1) % nodes.count], radius: rect.width * 0.055)
        }
        path.closeSubpath()
        return path
    }
}

/// The physical cap can be tiny. Keep all four direction buttons and both
/// utility buttons independently tappable on a 320-point display.
struct PocketDeckLayout {
    let width: CGFloat
    var pad: CGFloat { width * 0.274 }
    var arm: CGFloat { max(31.7, pad * 0.365) }
    var keySpacing: CGFloat { max(22, width * 0.061) }
    var center: CGPoint {
        let leftKey = width / 2 - keySpacing
        return CGPoint(x: min(width * 0.212, leftKey - arm - 34), y: width * 0.207)
    }
    var speaker: CGPoint { CGPoint(x: width / 2 - keySpacing, y: width * 0.32) }
    var settings: CGPoint { CGPoint(x: width / 2 + keySpacing, y: width * 0.32) }
    var confirm: CGPoint { CGPoint(x: width * 0.79, y: width * 0.179) }
}

private struct PocketPad: View {
    let layout: PocketDeckLayout
    private var side: CGFloat { layout.pad }
    let selected: PocketDirection?
    let enabled: Bool
    let animated: Bool
    let choose: (PocketDirection) -> Void
    @GestureState private var touching = false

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
                    Button { choose(dir) } label: {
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
            .onEnded { gesture in
                if let direction = PocketDirection.swipe(gesture.translation) { choose(direction) }
            })
        .allowsHitTesting(enabled).accessibilityHidden(!enabled)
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

    var body: some View {
        let span = width * 0.215
        let small = max(22, width * 0.078)
        let layout = PocketDeckLayout(width: width)
        ZStack {
            PocketPad(layout: layout, selected: selected, enabled: canChoose, animated: animated, choose: choose)
                .position(layout.center)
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
            .position(layout.confirm)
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
