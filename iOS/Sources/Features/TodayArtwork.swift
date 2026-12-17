import SwiftUI

/// The artwork belongs to the home banner only. Question backgrounds stay plain.
struct PlanSky: View {
    @Environment(\.studyAppearance) private var theme
    @Environment(\.colorScheme) private var appearance

    var body: some View {
        LinearGradient(colors: [Color(red: 0.05, green: 0.32, blue: 0.84),
                                Color(red: 0.17, green: 0.5, blue: 0.99),
                                Color(red: 0.55, green: 0.82, blue: 1)],
                       startPoint: .topLeading, endPoint: .trailing)
            .overlay {
                Canvas { context, size in
                    let f = size.width / 330
                    context.scaleBy(x: f, y: f)
                    let height = size.height / f
                    func wave(_ y: CGFloat, _ a: CGFloat, _ b: CGFloat, _ c: CGFloat) -> Path {
                        var p = Path()
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addCurve(to: CGPoint(x: 330, y: c),
                                   control1: CGPoint(x: 115, y: a), control2: CGPoint(x: 165, y: b))
                        p.addLine(to: CGPoint(x: 330, y: height))
                        p.addLine(to: CGPoint(x: 0, y: height))
                        p.closeSubpath()
                        return p
                    }
                    context.fill(wave(98, 67, 145, 64), with: .color(.white.opacity(0.30)))
                    context.fill(wave(90, 56, 160, 78), with: .color(.blue.opacity(0.5)))
                    context.fill(wave(112, 72, 136, 88), with: .color(Color(red: 0.05, green: 0.32, blue: 0.88).opacity(0.67)))
                    var trail = Path()
                    trail.move(to: CGPoint(x: 149,y: 89))
                    trail.addCurve(to: CGPoint(x: 199,y: 80), control1: CGPoint(x: 175,y: 68), control2: CGPoint(x: 209,y: 70))
                    trail.addCurve(to: CGPoint(x: 220,y: 52), control1: CGPoint(x: 183,y: 97), control2: CGPoint(x: 172,y: 66))
                    context.stroke(trail, with: .color(.white.opacity(0.84)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [3,5]))
                    func triangle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Path {
                        var p = Path()
                        p.move(to: a)
                        p.addLine(to: b)
                        p.addLine(to: c)
                        p.closeSubpath()
                        return p
                    }
                    let apex = CGPoint(x: 304,y: 17)
                    let corner = CGPoint(x: 238,y: 51)
                    let fold = CGPoint(x: 247,y: 59)
                    let tail = CGPoint(x: 242,y: 76)
                    context.fill(triangle(CGPoint(x: 210,y: 37), apex, corner), with: .color(.white))
                    context.fill(triangle(corner, apex, tail), with: .color(Color(red: 0.57, green: 0.75, blue: 1)))
                    context.fill(triangle(tail, fold, CGPoint(x: 268,y: 61)), with: .color(Color(red: 0.29, green: 0.52, blue: 0.9)))
                    context.fill(triangle(fold, apex, CGPoint(x: 279, y: 73)), with: .color(Color(red: 0.92, green: 0.97, blue: 1)))
                    for at in [CGPoint(x: 190, y: 24), CGPoint(x: 305, y: 59)] {
                        let glint = Image(systemName: "sparkle").resizable()
                        context.draw(glint, in: CGRect(x: at.x-5,y: at.y-6,width:10,height:12))
                    }
                }
                .foregroundStyle(.white)
            }
            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.13)], startPoint: .center, endPoint: .bottom))
            .hueRotation(.degrees(theme == .sky ? 0 : (theme == .ivory ? 175 : -45)))
            .saturation(theme == .ivory ? 0.64 : 1)
            .brightness(appearance == .dark ? -0.22 : (theme == .sky ? 0 : -0.09))
            .accessibilityHidden(true)
    }
}

struct HomeWeekday: View {
    let weekday: String
    let date: Int
    let selected: Bool
    @Environment(\.studyAppearance) private var theme
    var body: some View {
        VStack(spacing: 5) {
            Text(weekday).font(.caption.weight(.medium))
                .foregroundStyle(selected ? Color.white : Color.secondary)
            Text("\(date)").font(.body.weight(.semibold)).monospacedDigit()
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(selected ? theme.solid : Color.clear, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .contentShape(.rect)
    }
}

struct HomeCurveIcon: View {
    @Environment(\.studyAppearance) private var theme
    var body: some View {
        Canvas { ctx, _ in
            var path = Path()
            path.move(to: CGPoint(x: 2, y: 5))
            path.addQuadCurve(to: CGPoint(x: 15, y: 21), control: CGPoint(x: 9, y: 18))
            path.addLine(to: CGPoint(x: 18, y: 6))
            path.addQuadCurve(to: CGPoint(x: 30, y: 17), control: CGPoint(x: 23,y: 14))
            path.addLine(to: CGPoint(x: 33, y: 5))
            path.addQuadCurve(to: CGPoint(x: 44, y: 12), control: CGPoint(x: 38, y: 11))
            ctx.stroke(path, with: .color(theme.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            path.addLine(to: CGPoint(x: 44, y: 26))
            path.addLine(to: CGPoint(x: 2, y: 26))
            ctx.fill(path, with: .color(theme.accent.opacity(0.1)))
        }.frame(width: 46, height: 28).accessibilityHidden(true)
    }
}
