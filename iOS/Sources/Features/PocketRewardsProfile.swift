import SwiftUI

struct PocketProfile: View {
    let store: StudyStore
    let account: AccountSession
    @Environment(\.pocketInk) private var ink
    @Environment(\.studyFonts) private var fonts
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pocketQuickSettings) private var settings
    @AppStorage("pocket.scene") private var scene = 0
    @State private var rewards: PocketRewards?
    @State private var radar: PocketRadarScores?
    @State private var section = 0
    private let headings = ["玩家档案", "学习热力图", "五项能力", "成就徽章", "场景收藏"]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if let rewards, let radar {
                    VStack(alignment: .leading, spacing: 14) {
                        summary(rewards).id(0)
                        card(1) { PocketHeatmap(days: rewards.recentDays) }
                        card(2) { PocketSkillRadar(radar: radar) }
                        card(3) { badges(rewards) }
                        card(4) { collection(rewards) }
                    }
                    .padding(12)
                } else {
                    ProgressView("读取本机记录…").padding()
                }
            }
            .pocketInput { key in
                switch key {
                case .up, .left, .down, .right, .confirm:
                    let step = (key == .up || key == .left) ? -1 : 1
                    section = PocketSelection.step(section, by: step, count: headings.count)
                    withAnimation(reduced ? nil : .easeOut(duration: 0.12)) {
                        proxy.scrollTo(section, anchor: .top)
                    }
                case .back: dismiss()
                case .speak: WordSpeech.shared.say(headings[section], language: "zh-CN")
                case .settings: settings()
                }
            }
        }
        .foregroundStyle(ink)
        .navigationTitle("玩家档案")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .pocketExpanded()
        .task {
            let records = store.training.records
            let receipts = store.state.receipts
            let now = Date.now
            let output = await Task.detached(priority: .utility) {
                (PocketRewards(receipts: receipts, insights: records.insights, now: now),
                 PocketRadarScores(records: records, now: now))
            }.value
            guard !Task.isCancelled else { return }
            rewards = output.0
            radar = output.1
        }
    }

    private func summary(_ data: PocketRewards) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Lv.\(data.level)")
                    .font(fonts.english(30, .largeTitle.bold(), weight: .bold, relativeTo: .largeTitle))
                Spacer(minLength: 6)
                Text("\(data.xp) XP").font(.headline.monospacedDigit())
            }
            ProgressView(value: Double(data.xp % PocketRewards.levelStep), total: Double(PocketRewards.levelStep))
                .tint(ink).accessibilityLabel("本级经验")
            Text("再获得 \(data.nextXP - data.xp) XP 升到下一级").font(.caption)
            Divider()
            LabeledContent("已完成", value: "\(data.rounds) 组 · \(data.words) 词次")
            LabeledContent("连续完成", value: "\(data.streak) 天 · 最长 \(data.bestStreak) 天")
            LabeledContent("单组最高连击", value: "\(data.bestCombo) 题")
            Text(account.signedIn ? "仅统计本机当前账号的练习，不写入官方计划。" : "仅统计本机游客档案的练习。")
                .font(.caption)
            Text("结算时每词次获得 1 XP，组内没答错的词再加 1 XP。重答和重试同步不会重复加分。连续天数统计截至今天每天至少完成一组的天数。")
                .font(.caption).opacity(0.82)
        }
        .font(fonts.chinese(15, .subheadline, relativeTo: .subheadline))
        .padding(14)
        .background(ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityIdentifier("pocket.profile.summary")
    }

    private func card<Content: View>(_ index: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(headings[index]).font(fonts.chinese(17, .headline, relativeTo: .headline))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(ink.opacity(0.24), lineWidth: 1))
        .id(index)
    }

    private func badges(_ data: PocketRewards) -> some View {
        ForEach(data.badges) { badge in
            HStack(spacing: 10) {
                Image(systemName: badge.symbol).frame(width: 32, height: 32)
                    .background(ink.opacity(badge.earned ? 0.18 : 0.05), in: RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 3) {
                    Text(badge.name).font(fonts.chinese(15, .subheadline.bold(), relativeTo: .subheadline))
                    Text(badge.goal).font(.caption)
                }
                Spacer(minLength: 4)
                Image(systemName: badge.earned ? "checkmark.seal.fill" : "lock")
                    .accessibilityLabel(badge.earned ? "已获得" : "未获得")
            }
            .accessibilityElement(children: .combine)
            .opacity(badge.earned ? 1 : 0.67)
        }
    }

    private func collection(_ data: PocketRewards) -> some View {
        let current = data.isUnlocked(scene) ? scene : 0
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(PocketRewards.sceneNames.indices, id: \.self) { index in
                let available = data.isUnlocked(index)
                let remaining = PocketRewards.sceneThresholds[index] - data.xp
                Button {
                    guard available else { return }
                    scene = index
                    PocketFX.play(.confirm)
                } label: {
                    HStack {
                        Image(systemName: ["tree", "water.waves", "mountain.2", "building.2"][index])
                            .frame(width: 24)
                        Text(PocketRewards.sceneNames[index])
                        Spacer(minLength: 5)
                        if current == index {
                            Image(systemName: "checkmark.circle.fill").accessibilityLabel("已选")
                        } else if !available {
                            Text("还需 \(remaining) XP").font(.caption)
                        }
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }.buttonStyle(.plain).disabled(!available)
                .accessibilityIdentifier("pocket.profile.scene.\(index)")
            }
            if HomeCover.shared.image != nil {
                Text("首页正在使用自选照片。移除自选照片后会显示所选场景。")
                    .font(.caption).opacity(0.82)
            }
        }.task { await HomeCover.shared.load() }
    }
}

private struct PocketHeatmap: View {
    let days: [PocketRewards.Day]
    @Environment(\.pocketInk) private var ink
    @State private var selected: Date?

    private var current: PocketRewards.Day? { days.first { $0.id == selected } ?? days.last }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("近 8 周 · 每列 7 天，颜色越深完成组数越多").font(.caption)
            HStack(spacing: 4) {
                ForEach(0..<8, id: \.self) { week in
                    VStack(spacing: 4) {
                        ForEach(days.dropFirst(week * 7).prefix(7)) { day in
                            cell(day)
                        }
                    }
                }
            }
            if let current {
                LabeledContent(current.id.formatted(.dateTime.month().day()),
                               value: "\(current.groups) 组 · \(current.words) 词次 · \(current.xp) XP")
                    .font(.caption.monospacedDigit())
            }
        }
        .accessibilityIdentifier("pocket.profile.heatmap")
    }

    private func cell(_ day: PocketRewards.Day) -> some View {
        let picked = day.id == current?.id
        let opacity = day.groups == 0 ? 0.08 : min(1.0, 0.25 + 0.15 * Double(day.groups))
        return Button { selected = day.id } label: {
            RoundedRectangle(cornerRadius: 3)
                .fill(ink.opacity(opacity))
                .padding(2).aspectRatio(1, contentMode: .fit)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(ink, lineWidth: picked ? 1.5 : 0))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.id.formatted(.dateTime.month().day()))
        .accessibilityValue("\(day.groups) 组，\(day.xp) XP")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

private struct PocketSkillRadar: View {
    let radar: PocketRadarScores
    @Environment(\.pocketInk) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if radar.scores.isEmpty {
                Text("完成首答后，这里会显示五项能力。").font(.subheadline)
            } else {
                chart.frame(maxWidth: .infinity).frame(height: 205).accessibilityHidden(true)
            }
            ForEach(WordSkill.allCases, id: \.self) { skill in
                let score = radar.scores[skill] ?? SkillCount()
                LabeledContent(skill.rawValue, value: score.percent.map {
                    "\($0)% · \(score.correct)/\(score.total)"
                } ?? "暂无样本")
                .font(.subheadline.monospacedDigit())
            }
            Text("按题型统计独立答对的首答比例。提示、蒙对不算独立答对，订正和回练不重复计入。没有样本的维度留空。")
                .font(.caption).opacity(0.82)
        }.accessibilityIdentifier("pocket.profile.radar")
    }

    private var chart: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = max(1, min(center.x - 34, center.y - 26))
            let skills = WordSkill.allCases
            let labels = ["释义", "反向", "语境", "听音", "拼写"]
            func point(_ index: Int, _ r: CGFloat) -> CGPoint {
                let angle = CGFloat(index) * 2 * .pi / CGFloat(skills.count) - .pi / 2
                return CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
            }
            for level in 1...4 {
                let r = radius * CGFloat(level) / 4
                var polygon = Path()
                polygon.move(to: point(0, r))
                for i in 1..<skills.count { polygon.addLine(to: point(i, r)) }
                polygon.closeSubpath()
                context.stroke(polygon, with: .color(ink.opacity(0.26)), lineWidth: 1)
            }
            var samples = [CGPoint]()
            for (i, skill) in skills.enumerated() {
                var line = Path()
                line.move(to: center)
                line.addLine(to: point(i, radius))
                context.stroke(line, with: .color(ink.opacity(0.26)), lineWidth: 1)
                context.draw(Text(labels[i]).font(.caption).foregroundColor(ink), at: point(i, radius + 18))
                guard let score = radar.scores[skill]?.percent else { continue }
                let p = point(i, radius * CGFloat(score) / 100)
                samples.append(p)
                line = Path()
                line.move(to: center)
                line.addLine(to: p)
                context.stroke(line, with: .color(ink.opacity(0.65)), lineWidth: 2)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(ink))
            }
            if samples.count == skills.count {
                var shape = Path()
                shape.addLines(samples)
                shape.closeSubpath()
                context.fill(shape, with: .color(ink.opacity(0.16)))
                context.stroke(shape, with: .color(ink), lineWidth: 1.5)
            }
        }
    }
}
