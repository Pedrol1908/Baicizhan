import SwiftUI

enum PocketMode {
    static let preference = "study.pocket"
    static let sound = "study.pocket.sound"
    static func supported(_ prompt: StudyPrompt, size: DynamicTypeSize) -> Bool {
        let count = prompt.pictures?.count ?? prompt.choices.count
        return prompt.kind != .spelling && (1...4).contains(count) && !size.isAccessibilitySize
    }
}

struct PocketOption: Identifiable {
    let direction: PocketDirection
    let value: String
    let title: String
    let image: URL?
    let fullText: String
    var id: PocketDirection { direction }

    /// Binding is by raw value, never by a shortened label, URL or screen offset.
    static func make(_ prompt: StudyPrompt, word: VocabularyWord, pictures: Bool) -> [Self] {
        if let items = prompt.pictures {
            return zip(PocketDirection.allCases, items).map { direction, picture in
                Self(direction: direction, value: String(picture.id),
                     title: StudyMeaning.tile(StudyMeaning.compact(picture.meaning)),
                     image: pictures ? picture.url : nil, fullText: picture.meaning)
            }
        }
        let values = PreparedChoices.make(prompt, word: word)
        return zip(PocketDirection.allCases, values.choices).map { direction, value in
            Self(direction: direction, value: value, title: values.labels[value] ?? value,
                 image: nil, fullText: value)
        }
    }
}

/// A press belongs to the exact question and attempt, even after the same ID
/// reappears for an immediate correction. Settings may recreate the controls.
struct PocketTurn: Hashable {
    let round: UUID
    let prompt: UUID
    let attempts: Int
    let feedback: Bool?
    init?(_ source: StudyRound?) {
        guard let source, let question = source.current else { return nil }
        round = source.id
        prompt = question.id
        attempts = source.attempts
        feedback = source.feedback?.correct
    }
}

struct PocketPick {
    let turn: PocketTurn
    let direction: PocketDirection
    let value: String

    func option(in current: PocketTurn, options: [PocketOption]) -> PocketOption? {
        guard current == turn, current.feedback == nil else { return nil }
        return options.first { $0.direction == direction && $0.value == value }
    }
}

enum PocketEvent {
    case select, navigate, reveal, settings, next, swipe
    case submit(String), speak(String?), peek(String)
}

struct PocketPractice<Tools: View>: View {
    @Environment(\.studyFonts) private var fonts
    let round: StudyRound
    let prompt: StudyPrompt
    let word: VocabularyWord
    let turn: PocketTurn
    let progress: RoundProgress
    let book: String?
    let options: [PocketOption]
    let pair: Confusion?
    let page: PracticePresentation
    let presentation: UUID
    let hidden: Bool
    let timedReveal: UUID?
    let masked: String?
    let accent: PracticeAccent
    let pictures: Bool
    let voice: Bool
    let replay: Bool
    let animated: Bool
    let animateChoices: Bool
    let focused: Bool
    let sizeScale: Double
    let back: () -> Void
    let pause: () -> Void
    let event: (PocketEvent) -> Void
    @ViewBuilder let tools: () -> Tools
    @Environment(\.colorScheme) private var scheme
    @AppStorage("pocket.case") private var casing = 0
    @AppStorage(StudyAppearance.preference) private var tint = StudyAppearance.standard
    @State private var pick: PocketPick?
    @State private var notice: PocketTurn?
    @State private var reviewMove: PocketReviewMove?

    private var palette: PocketPalette { PocketPalette(dark: scheme == .dark, casing: casing, tint: tint) }
    private var selected: PocketOption? { hidden ? nil : pick?.option(in: turn, options: options) }
    private var canChoose: Bool { round.feedback == nil && !hidden }
    private var audition: Bool {
        round.feedback == nil && (prompt.kind == .pictureWord || prompt.kind == .sentenceWord ||
                                  (prompt.kind == .audioWord && !voice))
    }
    private var confirmTitle: String {
        if let feedback = round.feedback {
            if !feedback.correct { return "重新作答" }
            return round.position + 1 == round.prompts.count ? "结算本组" : "下一题"
        }
        return hidden ? "显示选项" : "确认"
    }

    private func choose(_ direction: PocketDirection) {
        if let feedback = round.feedback {
            guard !feedback.correct || direction == .up || direction == .down else { return }
            reviewMove = PocketReviewMove(direction: direction)
            event(.navigate)
            return
        }
        guard canChoose, let option = options.first(where: { $0.direction == direction }) else { return }
        notice = nil
        if selected?.direction != direction {
            pick = PocketPick(turn: turn, direction: direction, value: option.value)
            event(.select)
        }
    }

    private func confirm() {
        if round.feedback != nil {
            event(.next)
        } else if hidden {
            event(.reveal)
        } else if let selected {
            event(.submit(selected.value))
        } else {
            notice = turn
            UIAccessibility.post(notification: .announcement, argument: "请先选择一个方向")
        }
    }

    private func speak() {
        guard replay else { return }
        if audition && selected == nil { notice = turn; return }
        event(.speak(audition ? selected?.value : nil))
    }

    var body: some View {
        GeometryReader { proxy in
            let viewport = PocketViewport(proxy.size)
            let w = viewport.width
            ZStack(alignment: .top) {
                display(w, height: viewport.screenHeight)
                    .frame(width: w * 0.91, height: viewport.screenHeight)
                    .background(PocketBezel(width: w, palette: palette))
                    .padding(.top, viewport.top)
                PocketDeck(width: w, selected: selected?.direction, canChoose: canChoose || round.feedback != nil, canSpeak: replay,
                           animated: animated, confirmTitle: confirmTitle,
                           speechTitle: audition ? "试听所选单词" : "单词发音",
                           choose: choose, confirm: confirm, speak: speak, settings: { event(.settings) })
                    .id(presentation)
                    .padding(.top, viewport.deckTop)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(palette.shell.ignoresSafeArea())
        .pocketInput { key in
            switch key {
            case .up: choose(.up)
            case .right: choose(.right)
            case .down: choose(.down)
            case .left: choose(.left)
            case .confirm: confirm()
            case .speak: speak()
            case .settings: event(.settings)
            case .back: back()
            }
        }
    }

    private func display(_ width: CGFloat, height: CGFloat) -> some View {
        let answers = max(1, min(width * 0.55, (height - 100) * 0.51))
        return VStack(spacing: 0) {
            HStack(spacing: 1) {
                Button(action: back) {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(.rect)
                }.accessibilityLabel("返回今天").accessibilityIdentifier("pocket.back")
                status(width)
                Button(action: pause) {
                    Image(systemName: "pause.fill").frame(width: 44, height: 44).contentShape(.rect)
                }.accessibilityLabel("暂停与回顾").accessibilityIdentifier("session.pause")
            }
            .font(.system(size: 18, weight: .bold)).buttonStyle(.plain)
            .frame(height: 49)
            Rectangle().fill(palette.ink.opacity(0.4)).frame(height: 0.7)
            Group {
                if let feedback = round.feedback {
                    PocketVerdict(word: word, prompt: prompt, feedback: feedback, title: round.correctFeedbackTitle,
                                  correction: round.needsCorrection == true, choice: round.mistakenChoice,
                                  pair: pair, palette: palette, accent: accent, replay: replay, move: reviewMove,
                                  animate: animated && (page.accepted != nil || page.mistakeEntranceID != nil))
                        .id(turn)
                        .simultaneousGesture(DragGesture(minimumDistance: 35).onEnded { g in
                            if feedback.correct, round.position + 1 < round.prompts.count,
                               g.translation.width < -56, abs(g.translation.height) < abs(g.translation.width) * 0.6 {
                                event(.swipe)
                            }
                        })
                } else {
                    question(width, answers: answers)
                }
            }
            .padding(.horizontal, width * 0.034)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped().transition(.identity)
            Rectangle().fill(palette.ink.opacity(0.4)).frame(height: 0.7)
            footer(width).frame(height: 51)
        }
        .foregroundStyle(palette.ink)
        .environment(\.layoutDirection, .leftToRight)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func status(_ width: CGFloat) -> some View {
        let label = [book, round.mode.title, progress.title].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 5) {
            if let success = page.pocketSuccess, let start = page.turnStarted, round.feedback == nil {
                PocketInstantResult(text: success, start: start, palette: palette).id(prompt.id)
            } else if round.independentRun >= 2 {
                HStack(spacing: 2) {
                    Image(systemName: "flame.fill")
                    Text("×\(round.independentRun)").monospacedDigit()
                }
                .foregroundStyle(palette.green)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("连续独立答对 \(round.independentRun) 题")
                .accessibilityIdentifier("pocket.combo")
            } else {
                Image(systemName: "book").accessibilityHidden(true)
            }
            Text(label)
                .font(fonts.chinese(max(11.5, width * 0.031), .system(size: max(11.5, width * 0.031), weight: .bold, design: .rounded)))
                .truncationMode(.head).accessibilityIdentifier("pocket.stage")
            Spacer(minLength: 2)
            HStack(spacing: 2) {
                ForEach(progress.stages) { part in
                    Capsule().fill(palette.ink.opacity(0.16))
                        .overlay(alignment: .leading) {
                            Capsule().fill(palette.ink)
                                .frame(width: 15 * CGFloat(part.done) / CGFloat(max(part.total, 1)))
                        }
                        .frame(width: 15, height: 5)
                }
            }.accessibilityHidden(true)
            Text(String(format: "%02d / %02d", progress.completed, progress.total))
                .monospacedDigit().layoutPriority(1).accessibilityIdentifier("pocket.progress")
                .accessibilityLabel("已完成 \(progress.completed) / \(progress.total)")
        }
        .font(.system(size: max(11.5, width * 0.031), weight: .bold, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.78)
    }

    private var instruction: String {
        if let feedback = round.feedback {
            if !feedback.correct { return "对比后重答" }
            if round.needsCorrection == true || feedback.usedHint == true { return "稍后独立回练" }
            return "已答对"
        }
        if hidden { return "先回忆，再选择" }
        if notice == turn && selected == nil { return "请先选择方向" }
        if round.needsCorrection == true { return "重新选择" }
        if prompt.pictures != nil { return pictures && !page.useTextChoices ? "选择图片" : "选择释义" }
        if prompt.kind == .meaning { return "选择释义" }
        return prompt.instruction(for: word, picturesOn: pictures, voiceOn: voice)
    }

    private func footer(_ width: CGFloat) -> some View {
        let margin: CGFloat = width < 350 ? 6 : 12
        // The first live tool is always the 44-point hint. Anchor its
        // centre to the LCD midpoint, regardless of text or replay controls.
        let titleWidth = width * 0.91 / 2 - margin - 22
        return HStack(spacing: 0) {
            if round.feedback == nil {
                HStack(spacing: 4) {
                    Image(systemName: "plus").accessibilityHidden(true)
                    Text(instruction).accessibilityIdentifier("pocket.instruction")
                }
                .lineLimit(2).minimumScaleFactor(0.76)
                .frame(width: max(0, titleWidth), alignment: .leading)
            }
            tools()
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(palette.ink).tint(palette.ink)
            Spacer(minLength: 0)
            HStack(spacing: 3) {
                Image(systemName: "circle.inset.filled").accessibilityHidden(true)
                Text(confirmTitle)
            }.lineLimit(1).minimumScaleFactor(0.72)
        }
        .padding(.horizontal, margin)
        .font(fonts.chinese(max(11.5, width * 0.033), .system(size: max(11.5, width * 0.033), weight: .bold)))
    }

    private func question(_ width: CGFloat, answers: CGFloat) -> some View {
        VStack(spacing: 0) {
            PocketCue(prompt: prompt, word: word, palette: palette, accent: accent, masked: masked,
                      pictures: pictures, voice: voice, replay: replay, hint: page.hintLevel,
                      scene: !focused, speak: { event(.speak(nil)) })
                .modifier(QuestionArrival(prompt: prompt.id, turn: animated ? page.arrival : nil,
                                          started: page.turnStarted))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            if hidden {
                Button { event(.reveal) } label: {
                    Label("显示选项", systemImage: "eye")
                        .font(fonts.chinese(17, .headline, relativeTo: .headline)).padding(12)
                        .background(palette.ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain).accessibilityIdentifier("review.reveal")
                .frame(height: answers)
                .task(id: timedReveal) {
                    guard timedReveal == prompt.id else { return }
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    guard !Task.isCancelled else { return }
                    event(.reveal)
                }
            } else {
                PocketDiamond(options: options, selected: selected?.direction, palette: palette,
                              scale: sizeScale, animated: animateChoices, choose: choose, peek: { event(.peek($0)) })
                    .id(presentation)
                    .frame(height: answers)
                    .padding(.bottom, width * 0.03)
            }
        }
        .contentShape(.rect)
        .simultaneousGesture(DragGesture(minimumDistance: 18).onEnded { g in
            if let dir = PocketDirection.swipe(g.translation) { choose(dir) }
        })
    }
}

// Zero-delay turns never mount an intermediate explanation or lock input.
private struct PocketInstantResult: View {
    let text: String
    let start: TimeInterval
    let palette: PocketPalette
    @State private var finished = false
    var body: some View {
        Group {
            if finished {
                Image(systemName: "book").accessibilityHidden(true)
            } else {
                Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(palette.green)
            }
        }
        .task {
            let remaining = 0.46 - (ProcessInfo.processInfo.systemUptime - start)
            if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
            finished = true
        }
    }
}

private struct PocketDiamond: View {
    @Environment(\.studyFonts) private var fonts
    let options: [PocketOption]
    let selected: PocketDirection?
    let palette: PocketPalette
    let scale: Double
    let animated: Bool
    let choose: (PocketDirection) -> Void
    let peek: (String) -> Void

    var body: some View {
        GeometryReader { box in
            let w = box.size.width, h = box.size.height
            let center = CGPoint(x: w / 2, y: h / 2)
            ZStack {
                Image(systemName: "plus").font(.system(size: w * 0.105, weight: .black))
                    .foregroundStyle(palette.ink.opacity(0.17))
                    .overlay {
                        if let selected {
                            Image(systemName: selected.symbol)
                                .font(.system(size: w * 0.046, weight: .heavy))
                                .foregroundStyle(palette.ink)
                        }
                    }
                    .accessibilityHidden(true)
                ForEach(options) { option in
                    tile(option, width: w * 0.406, height: h * 0.30)
                        .position(option.direction.point(center: center, x: w * 0.297, y: h * 0.35))
                }
            }
        }
    }

    private func tile(_ option: PocketOption, width: CGFloat, height: CGFloat) -> some View {
        let active = selected == option.direction
        let shape = RoundedRectangle(cornerRadius: height * 0.21, style: .continuous)
        let label = Text(verbatim: option.title)
            .font(fonts.choice(option.title, size: min(21, width * 0.141 * scale)))
            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.57)
        return Button { choose(option.direction) } label: {
            HStack(spacing: 4) {
                Image(systemName: option.direction.symbol)
                    .font(.system(size: width * 0.105, weight: .heavy)).opacity(active ? 1 : 0.72)
                if let url = option.image {
                    LearningImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFit() }
                        else { label }
                    }.id(url)
                } else { label }
            }
            .padding(.horizontal, 4).padding(.vertical, 1)
            .frame(width: width, height: height)
            .foregroundStyle(active ? palette.lcd : palette.ink)
            .background(shape.fill(active ? palette.ink : palette.lcd.opacity(0.8)))
            .overlay(shape.strokeBorder(palette.ink.opacity(active ? 1 : 0.48), lineWidth: 1))
            .background(shape.fill(palette.ink.opacity(0.24)).offset(y: 1.5))
            .contentShape(.rect)
            .animation(animated ? .easeOut(duration: 0.07) : nil, value: active)
        }
        .buttonStyle(.plain)
        .modifier(HoldAction(title: "展开选项", active: true) { peek(option.fullText) })
        .accessibilityLabel(option.title)
        .accessibilityValue(active ? "已选中" : option.direction.label)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("pocket.choice")
    }
}
