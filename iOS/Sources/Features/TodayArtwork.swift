import SwiftUI

/// Only the home banner reads the photo. Scrolling and training never decode it.
struct PlanSky: View {
    @Environment(\.studyAppearance) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("study.cover.position") private var position = 0.5

    var body: some View {
        let dark = scheme == .dark
        let warm = theme == .ivory
        let base = dark ? (warm ? Color(red: 0.15, green: 0.14, blue: 0.12) : Color(red: 0.11, green: 0.14, blue: 0.18))
                        : (warm ? Color(red: 1, green: 0.97, blue: 0.91) : Color(red: 0.92, green: 0.96, blue: 1))
        let opaque = contrast == .increased || typeSize.isAccessibilitySize
        GeometryReader { proxy in
            ZStack {
                base
                if let image = HomeCover.shared.image {
                    let w = proxy.size.width, h = proxy.size.height
                    let fit = max(w / CGFloat(image.width), h / CGFloat(image.height))
                    let width = CGFloat(image.width) * fit, height = CGFloat(image.height) * fit
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .frame(width: width, height: height)
                        .offset(x: (w - width) * position, y: (h - height) * position)
                        .frame(width: w, height: h, alignment: .topLeading)
                        .clipped()
                } else {
                    landscape(warm: warm, dark: dark)
                }
                LinearGradient(stops: [
                    .init(color: base.opacity(0.99), location: 0),
                    .init(color: base.opacity(0.93), location: 0.38),
                    .init(color: base.opacity(opaque ? 0.86 : 0.06), location: 0.82),
                    .init(color: base.opacity(opaque ? 0.81 : 0), location: 1)
                ], startPoint: .leading, endPoint: .trailing)
            }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }
        .task { await HomeCover.shared.load() }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func landscape(warm: Bool, dark: Bool) -> some View {
        Canvas { ctx, size in
            let ink = warm ? Color(red: 0.61, green: 0.35, blue: 0.12) : Color(red: 0.04, green: 0.32, blue: 0.65)
            let light = dark ? Color(red: 0.43, green: 0.63, blue: 0.80) : Color.white
            ctx.scaleBy(x: size.width / 350, y: size.height / 210)
            ctx.fill(Path(CGRect(x: 0, y: 0, width: 350, height: 210)),
                     with: .linearGradient(Gradient(colors: [ink.opacity(dark ? 0.18 : 0.09), light.opacity(0.36)]),
                                           startPoint: .zero, endPoint: CGPoint(x: 0, y: 160)))
            ctx.fill(Path(ellipseIn: CGRect(x: 248, y: 30, width: 56, height: 56)), with: .color(light.opacity(0.76)))
            func paint(_ points: [(CGFloat, CGFloat)], _ color: Color) {
                var path = Path()
                for (index, p) in points.enumerated() {
                    let point = CGPoint(x: p.0, y: p.1)
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
                ctx.fill(path, with: .color(color))
            }
            paint([(80,124),(140,96),(175,110),(222,75),(242,85),(254,81),(294,101),(350,72),(350,210),(80,210)], ink.opacity(0.16))
            paint([(115,135),(175,104),(213,125),(245,106),(260,109),(303,82),(316,88),(350,76),(350,210),(115,210)], ink.opacity(0.22))
            paint([(120,120),(176,130),(204,145),(258,155),(292,137),(350,116),(350,179),(120,179)], ink.opacity(0.33))
            paint([(85,142),(182,156),(214,170),(265,180),(330,180),(350,210),(80,210)], ink.opacity(0.46))
            paint([(190,177),(335,177),(300,188),(227,189),(290,193),(256,200),(243,193),(187,189),(253,184)], light.opacity(0.75))
            paint([(216,210),(280,184),(292,173),(350,135),(350,210)], ink.opacity(0.81))
            for i in 0..<23 {
                let x = CGFloat(279 + i * 4)
                let y = 183 - (x - 279) * 0.60
                let h = CGFloat(7 + (i * 13) % 17) * (x - 220) / 110
                paint([(x-4,y+2),(x-2,y-h*0.44),(x-3,y-h*0.4),(x,y-h),(x+3,y-h*0.4),(x+2,y-h*0.44),(x+4,y+2)], ink.opacity(0.90))
            }
        }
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
                .foregroundStyle(selected ? theme.accent : Color.secondary)
            Text("\(date)").font(.body.weight(.semibold)).monospacedDigit()
                .foregroundStyle(selected ? Color.white : theme.ink)
                .frame(width: 33, height: 33)
                .background(selected ? theme.solid : theme.accent.opacity(0.06), in: Circle())
        }
        .frame(maxWidth: .infinity, minHeight: 58)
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

struct WeekActivity: Sendable {
    struct Day: Identifiable, Sendable {
        let id: Date
        let weekday: String
        let number: Int
        let today: Bool
        let studied: Bool
    }
    let days: [Day]
    let streak: Int

    init(_ insights: StudyInsights, on date: Date, calendar: Calendar = .current) {
        let timeline = StudyTimeline(insights, now: date, calendar: calendar)
        streak = timeline.streak
        let active = Set(timeline.days.map(\.id))
        let today = calendar.startOfDay(for: date)
        let offset = (calendar.component(.weekday, from: today) + 5) % 7
        days = ["一", "二", "三", "四", "五", "六", "日"].enumerated().compactMap { index, label in
            guard let day = calendar.date(byAdding: .day, value: index - offset, to: today) else { return nil }
            return Day(id: day, weekday: label, number: calendar.component(.day, from: day),
                       today: index == offset, studied: active.contains(day))
        }
    }
}

struct HomeWeek: View {
    let activity: WeekActivity
    @Environment(\.studyAppearance) private var theme

    var body: some View {
        VStack(spacing: 15) {
            HStack {
                Text("本周学习").font(.headline).foregroundStyle(theme.ink)
                Spacer(minLength: 3)
                Text("本机连续学习 \(activity.streak) 天").font(.caption).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.secondary)
            }
            HStack(spacing: 2) {
                ForEach(activity.days) { day in
                    VStack(spacing: 7) {
                        Text(day.today ? "今天" : day.weekday)
                            .font(.caption.weight(.medium)).foregroundStyle(day.today ? theme.accent : Color.secondary)
                        ZStack {
                            Circle().fill(day.today ? theme.solid : theme.accent.opacity(day.studied ? 0.11 : 0.05))
                            if day.studied && !day.today {
                                Image(systemName: "checkmark").foregroundStyle(theme.accent)
                            } else {
                                Text("\(day.number)").foregroundStyle(day.today ? Color.white : theme.ink)
                            }
                        }.font(.subheadline.bold()).monospacedDigit().frame(width: 32, height: 32)
                    }.frame(maxWidth: .infinity)
                     .accessibilityElement(children: .ignore)
                     .accessibilityLabel("周\(day.weekday)，\(day.number) 日\(day.studied ? "，已学习" : "")")
                }
            }.dynamicTypeSize(...DynamicTypeSize.xLarge)
            Divider()
        }.padding(.horizontal, 2).padding(.top, 10).contentShape(.rect)
    }
}
