import SwiftUI

struct PocketProfile: View {
    let store: StudyStore
    let account: AccountSession
    @Environment(\.pocketInk) private var ink
    @Environment(\.studyFonts) private var fonts
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pocketQuickSettings) private var settings
    @AppStorage("pocket.scene") private var scene = 0
    @State private var rewards: PocketRewards?
    @State private var radar: PocketRadarScores?
    @State private var section = 0
    private let headings = ["等级与战绩", "学习热力图", "五项能力", "成就徽章", "场景收藏"]

    @Environment(\.colorScheme) private var scheme
    @Environment(\.studyAppearance) private var tint
    @State private var dayIndex = 55
    @State private var sceneIndex = 0
    @State private var days: [PocketRewards.Day] = []

    private func page(_ step: Int) {
        section = PocketSelection.step(section, by: step, count: headings.count)
        PocketFX.play(.move)
    }

    private func chooseScene(_ index: Int) {
        guard rewards?.isUnlocked(index) == true else { return }
        sceneIndex = index
        scene = index
        PocketFX.play(.confirm)
    }

    private func handle(_ key: PocketKey) {
        switch key {
        case .left: page(-1)
        case .right: page(1)
        case .up, .down:
            let step = key == .up ? -1 : 1
            if section == 1 {
                dayIndex = PocketSelection.step(dayIndex, by: step, count: days.count)
            } else if section == 4 {
                sceneIndex = PocketSelection.step(sceneIndex, by: step, count: PocketRewards.sceneNames.count)
            } else { page(step) }
        case .confirm:
            if section == 4 { chooseScene(sceneIndex) }
            else { page(1) }
        case .back: dismiss()
        case .speak: WordSpeech.shared.say(spokenSelection, language: "zh-CN")
        case .settings: settings()
        }
    }

    private var spokenSelection: String {
        if section == 1, days.indices.contains(dayIndex) {
            let day = days[dayIndex]
            return "\(day.id.formatted(.dateTime.month().day()))，完成\(day.groups)组，\(day.words)词次，获得\(day.xp)经验"
        }
        if section == 4, let rewards, PocketRewards.sceneNames.indices.contains(sceneIndex) {
            let status = rewards.isUnlocked(sceneIndex) ? "已解锁" : "还需\(PocketRewards.sceneThresholds[sceneIndex] - rewards.xp)经验"
            return "\(PocketRewards.sceneNames[sceneIndex])，\(status)"
        }
        return headings[section]
    }

    private func turnButton(_ step: Int) -> some View {
        Button { page(step) } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(step < 0 ? "上一页" : "下一页")
        .accessibilityIdentifier(step < 0 ? "profile.previous" : "profile.next")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                turnButton(-1)
                Spacer(minLength: 0)
                Text(headings[section]).font(fonts.chinese(16, .headline, relativeTo: .headline))
                    .lineLimit(2).minimumScaleFactor(0.75)
                Text("\(section + 1)/\(headings.count)").font(.caption.monospacedDigit()).fixedSize()
                Spacer(minLength: 0)
                turnButton(1)
            }
            Divider()
            if let rewards, let radar {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch section {
                        case 1: PocketHeatmap(days: days, index: $dayIndex)
                        case 2: PocketSkillRadar(radar: radar)
                        case 3: badges(rewards)
                        case 4: collection(rewards)
                        default: summary(rewards)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }.id(section)
            } else {
                ProgressView("读取本机记录…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(ink)
        .background(PocketLCD(palette: PocketPalette(dark: scheme == .dark, tint: tint)))
        .navigationTitle("玩家档案")
        .navigationBarTitleDisplayMode(.inline)
        .pocketInput(handle)
        .task {
            let records = store.training.records
            let receipts = store.state.receipts
            let now = Date.now
            let output = await Task.detached(priority: .utility) {
                let data = PocketRewards(receipts: receipts, insights: records.insights, now: now)
                return (data, PocketRadarScores(records: records, now: now), data.recentDays)
            }.value
            guard !Task.isCancelled else { return }
            rewards = output.0
            radar = output.1
            days = output.2
            dayIndex = max(0, output.2.count - 1)
            sceneIndex = output.0.isUnlocked(scene) ? scene : 0
        }
    }

    private func summary(_ data: PocketRewards) -> some View {
        let advance = data.xp % PocketRewards.levelStep
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                PocketGlyph(index: 5).fill(ink, style: FillStyle(antialiased: false))
                    .frame(width: 33, height: 33).accessibilityHidden(true)
                Text("Lv.\(data.level)")
                    .font(fonts.english(28, .title.bold(), weight: .bold, relativeTo: .title))
                Spacer(minLength: 6)
                Text("\(data.xp) XP").font(.headline.monospacedDigit())
            }
            .minimumScaleFactor(0.72)
            ProgressView(value: Double(advance), total: Double(PocketRewards.levelStep))
                .tint(ink).accessibilityLabel("本级经验")
            Text("距 Lv.\(data.level + 1) 还差 \(data.nextXP - data.xp) XP")
                .font(.caption.monospacedDigit())
            Divider()
            LabeledContent("已完成", value: "\(data.rounds) 组 · \(data.words) 词次")
            LabeledContent("连续学习", value: "\(data.streak) 天 · 最长 \(data.bestStreak) 天")
            LabeledContent("最高连击", value: "\(data.bestCombo) 题")
            Divider()
            Text(account.signedIn ? "仅统计本机当前账号的练习，经验不计入官方计划。" : "仅统计本机游客的练习。")
                .font(.caption)
            Text("每词次 1 XP，组内未答错再加 1 XP。重答和重复同步不加分。每天完成一组即可连续打卡。")
                .font(.caption).opacity(0.82)
        }
        .font(fonts.chinese(15, .subheadline, relativeTo: .subheadline))
        .padding(14)
        .background(ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pocket.profile.summary")
    }

    private var completed: [OfficialBook] {
        guard account.signedIn, let progress = account.bookProgress, !account.progressUnavailable else { return [] }
        let done = Dictionary(progress.map { ($0.id, $0.learned ?? -1) }, uniquingKeysWith: { _, new in new })
        return account.officialBooks.filter { PocketBookMeter(total: $0.totalWords, learned: done[$0.id]).complete }
    }

    @ViewBuilder
    private func badges(_ data: PocketRewards) -> some View {
        ForEach(completed) { book in
            Label("词书通关 · " + book.name, systemImage: "medal.fill")
                .font(.subheadline.bold()).foregroundStyle(ink)
                .accessibilityIdentifier("pocket.badge.book.\(book.id)")
        }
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
                    chooseScene(index)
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
                    .padding(.horizontal, 6).frame(minHeight: 44)
                    .background(ink.opacity(sceneIndex == index ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(.rect)
                }.buttonStyle(.plain).disabled(!available)
                .accessibilityIdentifier("pocket.profile.scene.\(index)")
            }
            Text("上下选择，确认应用已解锁的场景").font(.caption)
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
    @Binding var index: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if days.indices.contains(index) {
                let current = days[index]
                LabeledContent(current.id.formatted(.dateTime.month().day()),
                               value: "\(current.groups) 组 · \(current.words) 词次 · \(current.xp) XP")
                    .font(.subheadline.monospacedDigit())
                    .padding(9).background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            }
            Text("近 8 周 · 颜色越深，完成组数越多").font(.caption)
            GeometryReader { proxy in
                let step = min(proxy.size.width / 8, proxy.size.height / 7)
                Canvas { context, _ in
                    for (position, day) in days.enumerated() {
                        let rect = CGRect(x: CGFloat(position / 7) * step, y: CGFloat(position % 7) * step,
                                          width: step, height: step)
                        let cell = Path(roundedRect: rect.insetBy(dx: 3, dy: 3), cornerRadius: 3)
                        let opacity = day.groups == 0 ? 0.08 : min(1.0, 0.25 + 0.15 * Double(day.groups))
                        context.fill(cell, with: .color(ink.opacity(opacity)))
                        if position == index {
                            let outline = Path(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: 4)
                            context.stroke(outline, with: .color(ink), lineWidth: 1.5)
                        }
                    }
                }
                .contentShape(.rect)
                .onTapGesture { point in
                    guard step > 0 else { return }
                    let column = Int(point.x / step)
                    let row = Int(point.y / step)
                    let position = column * 7 + row
                    if row < 7, days.indices.contains(position) { index = position }
                }
            }
            .aspectRatio(8.0 / 7.0, contentMode: .fit)
            .frame(maxWidth: 288)
            .frame(maxWidth: .infinity)
            Text("点选日期或按上下键逐日查看").font(.caption)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAdjustableAction { direction in
            index = PocketSelection.step(index, by: direction == .increment ? 1 : -1, count: days.count)
        }
        .accessibilityIdentifier("pocket.profile.heatmap")
    }
}

private struct PocketSkillRadar: View {
    let radar: PocketRadarScores
    @Environment(\.pocketInk) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if radar.scores.isEmpty {
                Text("完成首答后，这里会展示释义、反向、语境、听音和拼写的独立答对率。")
                    .font(.subheadline)
            } else {
                chart.frame(maxWidth: .infinity).frame(height: 205).accessibilityHidden(true)
                ForEach(WordSkill.allCases, id: \.self) { skill in
                    let score = radar.scores[skill] ?? SkillCount()
                    LabeledContent(skill.rawValue, value: score.percent.map {
                        "\($0)% · \(score.correct)/\(score.total)"
                    } ?? "暂无样本")
                    .font(.subheadline.monospacedDigit())
                }
                Text("统计各题型的独立首答。提示、蒙对不计为独立答对，订正和回练不重复计入。")
                    .font(.caption).opacity(0.82)
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("pocket.profile.radar")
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
