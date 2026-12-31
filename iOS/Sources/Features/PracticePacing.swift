import SwiftUI

struct TurnCountdown: Equatable {
    let prompt: UUID
    private(set) var remaining: Double
    private(set) var started: TimeInterval?
    var paused: Bool { started == nil }

    init(prompt: UUID, seconds: Double, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.prompt = prompt
        remaining = max(0, min(5, seconds))
        started = now
    }

    func left(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Double {
        guard let started else { return remaining }
        return max(0, remaining - max(0, now - started))
    }

    mutating func pause(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        remaining = left(at: now)
        started = nil
    }

    mutating func resume(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if paused { started = now }
    }

    func ticks(at now: TimeInterval = ProcessInfo.processInfo.systemUptime, date: Date = .now) -> [Date] {
        let interval = left(at: now)
        guard !paused, interval > 0 else { return [date] }
        return (0...Int(ceil(interval * 10))).map { date.addingTimeInterval(min(Double($0) / 10, interval)) }
    }

    static func duration(base: Double, adaptive: Bool, row: StudyMoment?, correction: Bool, context: Bool, streak: Int = 0) -> Double {
        let manual = min(5, max(0, base))
        guard adaptive else { return manual }
        if correction || row?.hinted == true || row?.guessed == true { return max(manual, 2.6) }
        if row?.hesitant == true || context { return max(manual, 1.9) }
        let pace = Double(row?.ms ?? 2400) / Double(max(1, row?.cutoffMS ?? 5000))
        let bonus = row?.independent == true ? min(0.40, Double(max(0, streak - 2)) * 0.08) : 0
        return max(manual, min(1.6, max(0.8, pace * 1.8)) - bonus)
    }
}

struct TurnPauseButton: View {
    @Environment(\.studyFonts) private var fonts
    let clock: TurnCountdown
    var inline = false
    let toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            // Finite schedule. A paused clock and a clock waiting for speech
            // have no repeating timer. The actual turn uses monotonic time.
            TimelineView(.explicit(clock.ticks())) { _ in
                VStack(spacing: 1) {
                    Image(systemName: clock.paused ? "play.fill" : "pause.fill").font(.caption)
                    Text(String(format: "%.1fs", clock.left()))
                        .font(inline ? fonts.english(12, .caption2.monospacedDigit()) : .caption2.monospacedDigit())
                }.frame(width: 48, height: 48).contentShape(.circle)
            }
        }
        .buttonStyle(.plain)
        .background {
            if !inline { Color.clear.glassEffect(.regular.interactive(), in: Circle()).allowsHitTesting(false) }
        }
        .accessibilityLabel(clock.paused ? "继续自动切题" : "暂停自动切题")
        .accessibilityIdentifier("practice.timer")
    }
}

struct StageMeter: View {
    let parts: [StageSlice]
    let activeStage: Int?
    let correcting: Bool
    let reduced: Bool
    @Environment(\.studyAppearance) private var theme

    var body: some View {
        HStack(spacing: 5) {
            ForEach(parts) { stage in
                let active = stage.id == activeStage
                let color = stage.done == stage.total ? theme.correct : theme.accent
                let waiting = stage.waiting
                GeometryReader { box in
                    Capsule().fill(color.opacity(active ? 0.22 : 0.11))
                        .overlay(alignment: .leading) {
                            Capsule().fill(color).frame(width: box.size.width * CGFloat(stage.done) / CGFloat(max(1, stage.total)))
                        }
                        .overlay(alignment: .trailing) {
                            if waiting > 0 {
                                Capsule().fill(active && correcting ? theme.incorrect : Color.orange)
                                    .frame(width: box.size.width * CGFloat(waiting) / CGFloat(max(1, stage.total)))
                            }
                        }
                }.frame(height: 5)
            }
        }.animation(reduced ? nil : .easeOut(duration: 0.16), value: parts)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("分阶段进度")
            .accessibilityHint(correcting ? "正在订正" : "橙色段表示待独立回练")
            .accessibilityValue(parts.enumerated().map { "第\($0.offset + 1)轮 \($0.element.done)/\($0.element.total)" }.joined(separator: "，"))
            .accessibilityIdentifier("practice.segments")
    }
}

enum GuidedHints {
    static func first(_ word: VocabularyWord, kind: QuestionKind) -> String {
        switch kind {
        case .sentence, .sentencePicture:
            return word.exampleTranslation.map { String($0.prefix(max(1, $0.count / 3))) + "…" } ?? "留意目标词前后的搭配"
        case .meaning, .wordPicture, .listening:
            if let tag = word.studyMeaning.split(separator: ".").first,
               !tag.isEmpty, tag.count <= 5, tag.allSatisfy({ $0.isLetter && $0.isASCII }) {
                return "词性  \(tag)."
            }
            if let line = word.example, !line.isEmpty { return line }
            return "释义首字  " + String(word.studyMeaning.prefix(1))
        default: return "\(word.text.count) 个字符"
        }
    }

    static func second(_ word: VocabularyWord, kind: QuestionKind) -> String {
        if kind == .spelling || kind.selectsEnglish {
            return String(word.text.prefix(1)) + String(repeating: " ·", count: min(24, max(0, word.text.count - 1)))
        }
        if let line = word.exampleTranslation, !line.isEmpty { return line }
        let meaning = word.studyMeaning
        let start = meaning.firstIndex(where: { !$0.isASCII && $0.isLetter }) ?? meaning.startIndex
        return "释义开头  " + String(meaning[start...].prefix(2)) + "…"
    }
}
