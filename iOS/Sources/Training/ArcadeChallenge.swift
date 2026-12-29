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
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced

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
                            VStack(spacing: 14) {
                                if round.phase == .finished {
                                    summary(round)
                                } else if round.phase == .handoff {
                                    passDevice(round)
                                } else if let card = round.current {
                                    question(card, in: round)
                                }
                            }
                            .frame(maxWidth: 520).padding(12).frame(maxWidth: .infinity)
                            .id("arcade.top")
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
            if let round, !round.cards.isEmpty { action(round) }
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
                .frame(width: 96, height: 60).accessibilityHidden(true)
            Text("请交给玩家 \(game.player + 1)").font(.title2.bold()).accessibilityIdentifier("arcade.handoff")
            Text("每人 \(game.cards.count / 2) 题，轮流答题。答对得 1 分。")
            Text("1P   \(game.scores[0].correct)     ∶     \(game.scores[1].correct)   2P")
                .font(.system(.title2, design: .monospaced, weight: .bold))
            Text(game.includesStarter ? "词量不足时用内置基础词补齐。" : "本局从当前词库随机选词。")
                .font(.footnote)
            Text("本局不计入个人记录与官方计划。").font(.caption)
        }.multilineTextAlignment(.center).padding(.vertical, 20)
    }

    @ViewBuilder private func question(_ card: ArcadeRound.Card, in game: ArcadeRound) -> some View {
        let score = game.scores[game.player]
        HStack {
            Text(duel ? "玩家 \(game.player + 1)" : "本机挑战")
            Spacer()
            Text("\(game.index + 1) / \(game.cards.count)")
            Spacer()
            Label("\(score.combo) 连击", systemImage: "bolt.fill")
                .contentTransition(.numericText()).accessibilityIdentifier("arcade.combo")
        }.font(.subheadline.bold()).monospacedDigit()
        Text(card.word.text)
            .font(fonts.english(34, .largeTitle.bold(), weight: .bold, relativeTo: .largeTitle))
            .multilineTextAlignment(.center).minimumScaleFactor(0.68).padding(.vertical, 6)
        if type.isAccessibilitySize {
            ForEach(PocketDirection.allCases) { choice($0, card: card, game: game) }
        } else {
            choice(.up, card: card, game: game).padding(.horizontal, 30)
            HStack(spacing: 8) {
                choice(.left, card: card, game: game)
                choice(.right, card: card, game: game)
            }
            choice(.down, card: card, game: game).padding(.horizontal, 30)
        }
        if game.phase == .feedback {
            let good = game.selected == card.answer
            Label(good ? "答对了 · \(score.combo) 连击" : "正确释义 · \(card.word.studyMeaning)",
                  systemImage: good ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.subheadline.bold()).foregroundStyle(good ? colors.green : colors.red)
                .accessibilityIdentifier("arcade.feedback").id("arcade.feedback")
        } else {
            Text("方向键选择，蓝键确认").font(.caption)
        }
    }

    private func choice(_ dir: PocketDirection, card: ArcadeRound.Card, game: ArcadeRound) -> some View {
        let option = dir.rawValue
        let chosen = game.selected == option
        let revealed = game.phase == .feedback
        let correct = revealed && card.answer == option
        let symbol = correct ? "checkmark" : (chosen && revealed ? "xmark" : dir.symbol)
        let fill: Color = correct ? colors.green : (chosen ? (revealed ? colors.red : ink) : ink.opacity(0.06))
        return Button { select(dir, expected: card.word.id) } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.caption.bold())
                Text(card.options[option].title).font(fonts.chinese(16, .body, relativeTo: .body))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6).frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(correct || chosen ? colors.lcd : ink)
            .background(fill, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(ink.opacity(0.5)))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("arcade.choice.\(option)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .animation(reduced ? nil : .linear(duration: 0.07), value: chosen)
    }

    @ViewBuilder private func summary(_ game: ArcadeRound) -> some View {
        ArcadeSprite(icon: .trophy).fill(ink, style: FillStyle(antialiased: false))
            .frame(width: 96, height: 60).accessibilityHidden(true)
        if duel {
            let diff = game.scores[0].correct - game.scores[1].correct
            Text(diff == 0 ? "平局" : "玩家 \(diff > 0 ? 1 : 2) 胜出").font(.title.bold())
                .accessibilityIdentifier("arcade.result")
        } else {
            Text("挑战完成").font(.title.bold()).accessibilityIdentifier("arcade.result")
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
        Text(duel ? "双人成绩仅本局可见" : "已计入本机训练，不影响官方进度").font(.caption)
        Button("返回训练") { dismiss() }.buttonStyle(.bordered)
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
                Button("发音", systemImage: "speaker.wave.2.fill") { speak() }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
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
