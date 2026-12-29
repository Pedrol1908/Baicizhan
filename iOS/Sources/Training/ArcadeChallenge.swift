import SwiftUI

struct ArcadeChallenge: View {
    let store: StudyStore
    let words: [VocabularyWord]
    let book: Int32?
    let duel: Bool
    @State private var round: ArcadeRound?
    @State private var run = UUID()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pocketInk) private var ink
    @Environment(\.pocketQuickSettings) private var settings
    @Environment(\.studyFonts) private var fonts
    @Environment(\.colorScheme) private var scheme
    @Environment(\.pocketDeckVisible) private var deckVisible

    private var colors: PocketPalette { PocketPalette(dark: scheme == .dark) }

    var body: some View {
        Group {
            if let round {
                if round.cards.isEmpty {
                    ContentUnavailableView("今日暂无可挑战的词卡", systemImage: "checkmark.circle",
                        description: Text("本词书今日首答失误、提示、犹豫或蒙对的词会出现在这里。"))
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 10) {
                                if round.phase == .finished {
                                    summary(round)
                                } else if round.phase == .handoff {
                                    passDevice(round)
                                } else if let card = round.current {
                                    question(card, in: round)
                                }
                            }
                            .frame(maxWidth: 520).padding(10).frame(maxWidth: .infinity)
                            .id("arcade.top")
                        }
                        .onChange(of: round.selected) { _, selection in
                            if let selection { proxy.scrollTo(selection) }
                        }
                        .onChange(of: round.index) { _, _ in proxy.scrollTo("arcade.top", anchor: .top) }
                        .onChange(of: round.phase) { _, phase in
                            if phase == .feedback { proxy.scrollTo("arcade.feedback", anchor: .bottom) }
                        }
                    }
                }
            } else {
                ProgressView("正在准备词卡")
            }
        }
        .foregroundStyle(ink)
        .background(colors.lcd)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !deckVisible, let round, !round.cards.isEmpty { action(round) }
        }
        .navigationTitle(duel ? "双人接力" : "今日薄弱词挑战")
        .navigationBarTitleDisplayMode(.inline)
        .pocketInput(handle)
        .task(id: run) {
            guard round == nil else { return }
            let snapshot = store.state, data = store.training.insights
            let input = words, activeBook = book, multiplayer = duel
            let prepared = await Task.detached(priority: .userInitiated) {
                ArcadeRound(duel: multiplayer, library: input, state: snapshot, insights: data, book: activeBook)
            }.value
            if !Task.isCancelled { round = prepared }
        }
        .onDisappear { WordSpeech.shared.stop() }
    }

    private func passDevice(_ game: ArcadeRound) -> some View {
        VStack(spacing: 16) {
            ArcadeSprite(icon: .blocks).fill(ink, style: FillStyle(antialiased: false))
                .frame(width: 72, height: 45).accessibilityHidden(true)
            Text("请交给玩家 \(game.player + 1)")
                .font(fonts.chinese(23, .title2.bold(), relativeTo: .title2))
                .accessibilityIdentifier("arcade.handoff")
            Text("1P   \(game.scores[0].correct)     ∶     \(game.scores[1].correct)   2P")
                .font(.system(.title2, design: .monospaced, weight: .bold))
            if game.index == 0 {
                Text("每人 \(game.cards.count / 2) 题 · 答对得 1 分")
                    .font(fonts.chinese(16, .body, relativeTo: .body))
                Text(game.includesStarter ? "含内置基础词 · 成绩仅本局可见" : "当前词库 · 成绩仅本局可见")
                    .font(fonts.chinese(13, .footnote, relativeTo: .footnote)).foregroundStyle(.secondary)
            }
            if deckVisible {
                Text("按蓝键开始").font(fonts.chinese(15, .subheadline, relativeTo: .subheadline))
            }
        }.multilineTextAlignment(.center).padding(.vertical, 14)
    }

    @ViewBuilder private func question(_ card: ArcadeRound.Card, in game: ArcadeRound) -> some View {
        let score = game.scores[game.player]
        HStack {
            if duel {
                Text("玩家 \(game.player + 1)")
                Spacer()
            }
            Text("\(game.index + 1) / \(game.cards.count)")
            Spacer()
            Label("\(score.combo) 连击", systemImage: "bolt.fill")
                .contentTransition(.numericText()).accessibilityIdentifier("arcade.combo")
        }.font(fonts.chinese(15, .subheadline.bold(), relativeTo: .subheadline)).monospacedDigit()
        Text(card.word.text)
            .font(fonts.english(34, .largeTitle.bold(), weight: .bold, relativeTo: .largeTitle))
            .multilineTextAlignment(.center).minimumScaleFactor(0.68).padding(.vertical, 10)
        ArcadeChoicePad(labels: card.options.map(\.title), picked: game.selected,
                        answer: game.phase == .feedback ? card.answer : nil,
                        identifier: { "arcade.choice.\($0)" }) { direction in
            select(direction, expected: card.word.id)
        }
        if game.phase == .feedback {
            let good = game.selected == card.answer
            HStack {
                Label(good ? "答对了" : "正确释义 · \(card.word.studyMeaning)",
                      systemImage: good ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(fonts.chinese(15, .subheadline.bold(), relativeTo: .subheadline))
                    .foregroundStyle(good ? colors.green : colors.red)
                    .accessibilityIdentifier("arcade.feedback")
                if deckVisible {
                    Spacer(minLength: 8)
                    Text(game.index + 1 == game.cards.count ? "查看结果" : (duel ? "交换玩家" : "下一题"))
                        .font(fonts.chinese(13, .footnote, relativeTo: .footnote))
                }
            }.id("arcade.feedback")
        }
    }

    @ViewBuilder private func summary(_ game: ArcadeRound) -> some View {
        ArcadeSprite(icon: .trophy).fill(ink, style: FillStyle(antialiased: false))
            .frame(width: 96, height: 60).accessibilityHidden(true)
        if duel {
            let diff = game.scores[0].correct - game.scores[1].correct
            Text(diff == 0 ? "平局" : "玩家 \(diff > 0 ? 1 : 2) 胜出").font(fonts.chinese(26, .title.bold(), relativeTo: .title))
                .accessibilityIdentifier("arcade.result")
        } else {
            Text("挑战完成").font(fonts.chinese(26, .title.bold(), relativeTo: .title)).accessibilityIdentifier("arcade.result")
        }
        ForEach(game.scores.indices, id: \.self) { i in
            let score = game.scores[i]
            VStack(spacing: 6) {
                Text(duel ? "玩家 \(i + 1)" : "今日薄弱词").font(.headline)
                Text("答对 \(score.correct)/\(game.cards.count / game.scores.count) · 最长 \(score.best) 连击")
            }
        }
        if !game.missed.isEmpty {
            Divider()
            Text("再看一眼").font(.headline)
            ForEach(game.missed) { word in
                LabeledContent(word.text, value: word.studyMeaning)
            }
        }
        Text(duel ? "双人成绩仅本局可见" : "已计入本机训练，不影响官方进度")
            .font(fonts.chinese(13, .caption, relativeTo: .caption))
        if deckVisible {
            Text("按蓝键再来一局").font(fonts.chinese(15, .subheadline, relativeTo: .subheadline))
        }
    }

    private func action(_ game: ArcadeRound) -> some View {
        let title: String
        switch game.phase {
        case .handoff: title = "准备好了"
        case .picking: title = "确认答案"
        case .feedback: title = game.index + 1 == game.cards.count ? "查看结果" : (duel ? "交换玩家" : "下一题")
        case .finished: title = "再来一局"
        }
        return HStack {
            if store.state.allowsReplay && (game.phase == .feedback || game.phase == .picking) {
                Button(action: speak) {
                    Image(systemName: "speaker.wave.2.fill").frame(width: 44, height: 44).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityLabel("发音").accessibilityIdentifier("arcade.speak")
            }
            Button { confirm() } label: {
                Label(title, systemImage: "checkmark.circle.fill").frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(.borderedProminent).tint(.blue)
                .disabled(game.phase == .picking && game.selected == nil)
                .accessibilityIdentifier("arcade.confirm")
        }.padding(8).background(colors.lcd)
    }

    private func speak() {
        guard store.state.allowsReplay, let game = round, let card = game.current,
              game.phase == .picking || game.phase == .feedback else { return }
        WordSpeech.shared.sayWord(card.word)
    }

    private func select(_ dir: PocketDirection, expected: UUID) {
        guard round?.phase == .picking, round?.current?.word.id == expected else { return }
        round?.select(dir.rawValue)
        PocketFX.play(.move)
    }

    private func handle(_ key: PocketKey) {
        if let direction = key.direction, let id = round?.current?.word.id {
            select(direction, expected: id)
        } else if key == .back { dismiss() }
        else if key == .settings { settings() }
        else if key == .speak { speak() }
        else if key == .confirm { confirm() }
    }

    private func confirm() {
        guard var game = round else { return }
        if game.phase == .finished {
            round = nil
            run = UUID()
            return
        }
        guard let next = game.confirm() else { return }
        round = game
        WordSpeech.shared.stop()
        switch next {
        case .feedback: PocketFX.play(game.selected == game.current?.answer ? .right : .wrong)
        case .finished:
            PocketFX.play(.finish)
            if !game.duel {
                store.training.log("今日薄弱词挑战", correct: game.scores[0].correct, count: game.cards.count)
            }
        case .handoff, .picking: PocketFX.play(.confirm)
        }
    }
}

/// Lay out the answers in the same physical order as the D-pad. Keep every
/// cell touchable and allow multi-line labels to grow without truncation.
struct ArcadeChoicePad: View {
    let labels: [String]
    let picked: Int?
    let answer: Int?
    let identifier: (Int) -> String
    let select: (PocketDirection) -> Void
    @Environment(\.studyFonts) private var fonts
    @Environment(\.pocketInk) private var ink
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(spacing: 7) {
            if type.isAccessibilitySize {
                ForEach(PocketDirection.allCases) { choice($0) }
            } else {
                choice(.up).frame(maxWidth: 190)
                HStack(spacing: 8) {
                    choice(.left)
                    choice(.right)
                }.environment(\.layoutDirection, .leftToRight)
                choice(.down).frame(maxWidth: 190)
            }
        }.frame(maxWidth: .infinity)
    }

    private func choice(_ direction: PocketDirection) -> some View {
        let index = direction.rawValue
        let chosen = picked == index
        let correct = answer == index
        let wrong = chosen && answer != nil && !correct
        let colors = PocketPalette(dark: scheme == .dark)
        let symbol = correct ? "checkmark" : (wrong ? "xmark" : direction.symbol)
        let fill: Color = correct ? colors.green : (wrong ? colors.red : (chosen ? ink : ink.opacity(0.035)))
        return Button { select(direction) } label: {
            HStack(spacing: 4) {
                if correct || wrong || type.isAccessibilitySize {
                    Image(systemName: symbol).font(.caption.bold()).accessibilityHidden(true)
                }
                Text(labels[index]).font(fonts.chinese(16, .body, relativeTo: .body))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6).frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(correct || chosen ? colors.lcd : ink)
            .background(fill, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(ink.opacity(0.48)))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(answer != nil)
        .accessibilityLabel(labels[index])
        .accessibilityValue(correct ? "正确答案" : (wrong ? "你的选择" : direction.label))
        .accessibilityIdentifier(identifier(index))
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .animation(reduced ? nil : .linear(duration: 0.07), value: chosen)
        .id(index)
    }
}
