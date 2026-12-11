import SwiftUI

enum StudyAppearance: String, CaseIterable {
    case standard, sky, ivory
    static let preference = "study.appearance"

    var title: String {
        switch self {
        case .standard: "默认"
        case .sky: "浅蓝"
        case .ivory: "暖白"
        }
    }

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    var accent: Color {
        switch self {
        case .standard: StudyTheme.accent
        case .sky: Self.adaptive(0x145FB6, 0x91C8FF)
        case .ivory: Self.adaptive(0xA74017, 0xFFB491)
        }
    }

    var emphasis: Color {
        self == .ivory ? Self.adaptive(0xA32124, 0xFFAAA5) : accent
    }

    var canvas: LinearGradient {
        let colors: [Color]
        switch self {
        case .standard:
            colors = [StudyTheme.background, StudyTheme.background]
        case .sky:
            colors = [Self.adaptive(0xACD9FF, 0x153047), Self.adaptive(0xE1F2FF, 0x172738),
                      Self.adaptive(0xF3F7FB, 0x111B25)]
        case .ivory:
            colors = [Self.adaptive(0xF8F4EF, 0x27221F), Self.adaptive(0xFFFCF8, 0x181614)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    func homeCanvas(in scheme: ColorScheme) -> LinearGradient {
        guard self == .sky, scheme == .dark else { return canvas }
        return LinearGradient(colors: [Color(.secondarySystemBackground), Color(.systemBackground)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    func homeSurface(in scheme: ColorScheme) -> Color {
        scheme == .dark && self != .standard ? Color(.secondarySystemGroupedBackground) : surface
    }

    var surface: Color {
        self == .ivory ? Self.adaptive(0xFFFCF9, 0x302B28) : Self.adaptive(0xFCFDFF, 0x212F40)
    }

    var tile: Color { Self.adaptive(0xCBDBEE, 0x405970) }
}

extension EnvironmentValues {
    @Entry var studyAppearance: StudyAppearance = .standard
}

extension View {
    @ViewBuilder
    func studyTile(_ theme: StudyAppearance, corner: CGFloat, fallback: Color,
                   feedback: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        if theme == .standard {
            background(fallback, in: shape)
        } else {
            background((feedback ?? theme.tile).opacity(feedback == nil ? 0.33 : 0.20), in: shape)
                .glassEffect(.regular.tint((feedback ?? theme.tile).opacity(0.29)).interactive(), in: shape)
        }
    }
}

struct PlanMeter: View {
    @Environment(\.studyAppearance) private var theme
    let title: String
    let groups: PlanGroups?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            if let groups {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(groups.done.formatted()).font(.title.bold()).foregroundStyle(theme.emphasis)
                    Text("/ \(groups.total) 组").font(.subheadline.weight(.medium))
                }.monospacedDigit()
                ProgressView(value: Double(groups.done), total: Double(max(1, groups.total))).tint(theme.accent)
            } else {
                Text("暂无任务").font(.headline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
