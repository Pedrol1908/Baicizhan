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
        case .sky: Self.adaptive(0x0561DA, 0x8BB9E6)
        case .ivory: Self.adaptive(0xA74017, 0xE8AA8F)
        }
    }

    var ink: Color {
        switch self {
        case .standard: .primary
        case .sky: Self.adaptive(0x122844, 0xF2F5FA)
        case .ivory: Self.adaptive(0x322B25, 0xFAF8F4)
        }
    }

    var feedbackSurface: Color {
        switch self {
        case .standard: Color(.systemBackground)
        case .sky: Self.adaptive(0xF9FCFF, 0x212327)
        case .ivory: Self.adaptive(0xFFFDF9, 0x272521)
        }
    }

    var correct: Color { Self.adaptive(0x007C63, 0x71CDB2) }
    var incorrect: Color { Self.adaptive(0xBD4420, 0xE99D82) }

    var solid: Color {
        switch self {
        case .standard: return StudyTheme.accent
        case .sky: return Color(red: 0.03, green: 0.39, blue: 0.91)
        case .ivory: return Color(red: 0.66, green: 0.36, blue: 0.12)
        }
    }

    var emphasis: Color {
        self == .ivory ? Self.adaptive(0xA32124, 0xFFAAA5) : accent
    }

    // Keep lesson surfaces quiet, independent of the Today page.
    var practiceCanvas: LinearGradient {
        switch self {
        case .standard: return canvas
        case .sky:
            return LinearGradient(colors: [Self.adaptive(0xDCEEFF, 0x161719), Self.adaptive(0xEBF5FE, 0x131416)],
                                  startPoint: .top, endPoint: .bottom)
        case .ivory:
            return LinearGradient(colors: [Self.adaptive(0xFBF4E9, 0x181716), Self.adaptive(0xFFFAF3, 0x161513)],
                                  startPoint: .top, endPoint: .bottom)
        }
    }

    var canvas: LinearGradient {
        let colors: [Color]
        switch self {
        case .standard:
            colors = [StudyTheme.background, StudyTheme.background]
        case .sky:
            colors = [Self.adaptive(0xACD9FF, 0x18191B), Self.adaptive(0xE1F2FF, 0x161719),
                      Self.adaptive(0xF3F7FB, 0x121315)]
        case .ivory:
            colors = [Self.adaptive(0xF8F4EF, 0x1B1A19), Self.adaptive(0xFFFCF8, 0x181614)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    func homeCanvas(in scheme: ColorScheme) -> LinearGradient {
        if self == .sky && scheme == .light {
            return LinearGradient(colors: [Self.adaptive(0xC9E6FF, 0x171819), Self.adaptive(0xEAF5FF, 0x191B1F)],
                                  startPoint: .topLeading, endPoint: .center)
        }
        guard self == .sky, scheme == .dark else { return canvas }
        return LinearGradient(colors: [Color(.secondarySystemBackground), Color(.systemBackground)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    func homeSurface(in scheme: ColorScheme) -> Color {
        scheme == .dark && self != .standard ? Color(.secondarySystemGroupedBackground) : surface
    }

    var surface: Color {
        self == .ivory ? Self.adaptive(0xFFFCF9, 0x242322) : Self.adaptive(0xFCFDFF, 0x212326)
    }

    var tile: Color {
        self == .ivory ? Self.adaptive(0xEFC277, 0x534E47) : Self.adaptive(0x73BDF9, 0x3B4045)
    }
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
                .glassEffect(.regular.tint((feedback ?? theme.accent).opacity(0.035)), in: shape)
        } else {
            background((feedback ?? theme.tile).opacity(feedback == nil ? 0.21 : 0.08), in: shape)
                .glassEffect(.clear.tint((feedback ?? theme.tile).opacity(feedback == nil ? 0.11 : 0.04)), in: shape)
                .overlay { shape.strokeBorder(theme.ink.opacity(0.065), lineWidth: 0.75).allowsHitTesting(false) }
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
