import SwiftUI

/// One low-resolution illustration. No display link or per-frame drawing during a round.
struct PocketTodayScene: View {
    let date: Date
    let started: Bool
    let finished: Bool
    let unlocked: Set<Int>
    @AppStorage("pocket.pet") private var pet = true
    @AppStorage("pocket.scene") private var selection = 0
    @AppStorage("study.cover.position") private var position = 0.5
    @Environment(\.pocketInk) private var ink
    @Environment(\.colorScheme) private var scheme
    @Environment(\.studyAppearance) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var taps = 0
    @State private var lastTap = 0.0
    private var scene: Int { unlocked.contains(selection) ? selection : 0 }
    private var hour: Int { Calendar.current.component(.hour, from: date) }
    private var night: Bool { hour < 6 || hour >= 19 }
    private var surprise: Bool { taps >= 3 }

    var body: some View {
        let image = HomeCover.shared.image
        let paper = PocketPalette(dark: scheme == .dark, tint: theme).lcd
        ZStack {
            if let image {
                GeometryReader { box in
                    let scale = max(box.size.width / CGFloat(image.width), box.size.height / CGFloat(image.height))
                    let w = CGFloat(image.width) * scale
                    let h = CGFloat(image.height) * scale
                    Image(decorative: image, scale: 1)
                        .resizable().frame(width: w, height: h)
                        .offset(x: (box.size.width - w) * position, y: (box.size.height - h) * position)
                        .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
                        .clipped()
                }
            }
            Canvas { ctx, size in
                let step = min(size.width / 128, size.height / 44)
                ctx.translateBy(x: (size.width - 128 * step) * 0.5, y: (size.height - 44 * step) * 0.5)
                ctx.scaleBy(x: step, y: step)
                let art = PocketLandscape(ctx: ctx, ink: ink, paper: paper)
                if image == nil { art.draw(scene: scene, hour: hour, night: night) }
                if pet {
                    art.reader(studying: started && !finished, resting: night && !started,
                               celebrating: finished, reaction: taps, reduced: reduced)
                }
            }
            .accessibilityHidden(true)
        }
        .aspectRatio(128.0 / 44.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay {
            if pet {
                Button {
                    let now = ProcessInfo.processInfo.systemUptime
                    taps = now - lastTap > 1.4 || taps >= 3 ? 1 : taps + 1
                    lastTap = now
                    PocketFX.play(surprise ? .right : .move)
                    if surprise { UIAccessibility.post(notification: .announcement, argument: "小猫送你一颗心") }
                } label: {
                    Color.clear.frame(width: 90).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pocket.today.cat")
                .accessibilityLabel(surprise ? "小猫送你一颗心" : "摸摸小猫")
                .accessibilityHint("连点三次试试")
            }
        }
        .task { await HomeCover.shared.load() }
        .task(id: lastTap) {
            guard taps > 0 else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            taps = 0
        }
    }
}

private struct PocketLandscape {
    let ctx: GraphicsContext
    let ink: Color
    let paper: Color

    private func block(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ shade: Double = 1) {
        let color = shade < 0 ? paper : ink.opacity(shade)
        ctx.fill(Path(CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(w), height: CGFloat(h))), with: .color(color),
                 style: FillStyle(antialiased: false))
    }

    private func spark(_ x: Int, _ y: Int, _ shade: Double = 1) {
        block(x - 1, y, 3, 1, shade)
        block(x, y - 1, 1, 3, shade)
    }

    private func cloud(_ x: Int, _ y: Int) {
        block(x, y, 14, 1, 0.64)
        block(x + 2, y - 1, 2, 1, 0.64)
        block(x + 4, y - 2, 2, 1, 0.64)
        block(x + 6, y - 3, 4, 1, 0.64)
        block(x + 10, y - 2, 1, 2, 0.64)
        block(x + 11, y - 1, 2, 1, 0.64)
    }

    private func pine(_ x: Int, _ y: Int, step: Int, shade: Double) {
        for i in 0..<4 {
            block(x - i * step, y + i * step * 2, (1 + 2 * i) * step, step * 2, shade)
        }
        block(x, y + 8 * step, step, step * 2, shade)
    }

    func draw(scene: Int, hour: Int, night: Bool) {
        let sun = night ? 92 : 26 + (hour - 6) * 6
        let rise = night ? 4 : 2 + abs(12 - hour)
        for i in 0..<9 {
            let inset = [3, 1, 1, 0, 0, 0, 1, 1, 3][i]
            block(sun + inset, rise + i, 9 - 2 * inset, 1, 0.62)
        }
        if night {
            block(sun + 4, rise - 1, 6, 7, -1)
            spark(17, 6, 0.7)
            spark(42, 11, 0.6)
            spark(79, 4, 0.8)
            spark(107, 16, 0.5)
        } else {
            cloud(7, 10)
            cloud(107, 9)
            for x in [35, 43] {
                let y = x == 35 ? 14 : 11
                block(x, y, 2, 1, 0.84)
                block(x + 2, y + 1, 2, 1, 0.84)
                block(x + 4, y, 2, 1, 0.84)
            }
        }
        switch scene {
        case 1:
            // Shore, lighthouse and a boat.
            block(0, 29, 128, 1, 0.54)
            for i in 0..<19 { block((i * 29) % 118, 30 + (i * 3) % 8, 3 + i % 6, 1, 0.38) }
            block(14, 26, 21, 1)
            block(16, 27, 17, 1)
            block(24, 13, 1, 13)
            for i in 0..<5 { block(22 - i * 2, 15 + i * 2, 2 + 2 * i, 2, 0.66) }
            block(104, 14, 9, 2)
            block(106, 12, 5, 2)
            block(105, 16, 1, 4)
            block(111, 16, 1, 4)
            block(104, 20, 9, 2)
            block(105, 22, 7, 10)
            block(107, 24, 3, 2, -1)
            block(102, 31, 13, 2)
            block(96, 33, 25, 2, 0.8)
        case 2:
            // The pale zigzag under the summit is a snow line.
            for x in stride(from: 0, to: 128, by: 2) {
                let ridge = min(9 + abs(x - 28) * 3 / 4, 11 + abs(x - 96) * 2 / 3)
                let y = min(36, ridge)
                block(x, y, 2, 38 - y, 0.2)
                let rock = min(36, max(20, y + (x / 4) % 4))
                block(x, rock, 2, 38 - rock, 0.44)
            }
            for x in [5, 18, 39, 92, 114, 121] { pine(x, 28, step: 1, shade: 0.8) }
        case 3:
            for i in 0..<16 {
                let y = 16 + (i * 9 + 2) % 14
                let x = i * 8
                block(x, y, 7, 38 - y, i % 2 == 0 ? 0.56 : 0.77)
                if i % 3 == 0 { block(x + 3, y - 5, 1, 5, 0.64) }
                for floor in stride(from: y + 2, to: 36, by: 4) {
                    block(x + 1, floor, 2, 2, -1)
                    if (i + floor) % 3 != 0 { block(x + 4, floor, 2, 2, -1) }
                }
            }
        default:
            for x in stride(from: 0, to: 128, by: 2) {
                let ridge = min(19 + abs(x - 33) / 2, 15 + abs(x - 83) / 2)
                let y = min(35, ridge)
                block(x, y, 2, 38 - y, 0.17)
                let near = 23 + abs(7 - (x / 2) % 15)
                block(x, near, 2, 38 - near, 0.26)
            }
            for x in [6, 23, 33, 87, 96, 119] { pine(x, 28, step: 1, shade: 0.76) }
            for x in [13, 107] { pine(x, 18, step: 2, shade: 1) }
        }
        block(0, 38, 128, 1)
        for x in [2, 31, 69, 99] { block(x, 41, 7, 1, 0.57) }
        block(42, 40, 5, 1, 0.5)
        block(85, 42, 3, 1, 0.6)
    }

    func reader(studying: Bool, resting: Bool, celebrating: Bool, reaction: Int, reduced: Bool) {
        let bounce = reaction > 0 && !reduced ? 2 : 0
        let y = 18 - bounce
        block(52, 38, 25, 1, 0.8)
        // Tail, body and ear silhouettes.
        block(74, y + 15, 6, 3)
        block(78, y + 11, 3, 6)
        block(55, y + 10, 18, 10)
        block(57, y + 12, 14, 6, -1)
        block(62, y + 18, 4, 2, -1)
        for x in [53, 69] {
            block(x, y, 6, 7)
            block(x + 2, y + 2, 2, 3, -1)
        }
        block(53, y + 4, 22, 10)
        block(51, y + 7, 26, 6)
        block(55, y + 5, 18, 7, -1)
        block(53, y + 8, 22, 4, -1)
        block(56, y + 12, 16, 1, -1)
        if resting || reaction > 0 || celebrating {
            for x in [56, 68] {
                block(x, y + 8, 4, 1)
                if !resting { block(x + 1, y + 7, 2, 1) }
            }
        } else {
            block(57, y + 7, 2, 3)
            block(69, y + 7, 2, 3)
        }
        block(63, y + 9, 2, 1)
        block(61, y + 10, 2, 1)
        block(65, y + 10, 2, 1)
        if studying {
            block(52, y + 13, 24, 5)
            block(54, y + 13, 9, 4, -1)
            block(65, y + 13, 9, 4, -1)
            block(55, y + 14, 6, 1, 0.64)
            block(67, y + 14, 5, 1, 0.64)
        }
        if celebrating || reaction > 0 {
            spark(46, y + 5)
            spark(84, y + 11)
        }
        if reaction >= 3 {
            for (i, width) in [8, 10, 10, 8, 6, 4, 2].enumerated() {
                block(64 - width / 2, y - 9 + i, width, 1)
            }
            block(63, y - 9, 2, 1, -1)
        } else if resting {
            block(79, y, 5, 1)
            block(82, y + 1, 1, 1)
            block(81, y + 2, 1, 1)
            block(80, y + 3, 1, 1)
            block(79, y + 4, 5, 1)
        }
    }
}
