import SwiftUI

extension Confusion {
    func extraTip(_ tip: String) -> String {
        let lead = distinction
        if tip.hasPrefix(lead) {
            return String(tip.dropFirst(lead.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return tip.split(separator: "。").filter { !lead.contains($0) }.map { String($0) + "。" }.joined()
    }

    var distinction: String {
        let a = VocabularyWord.normalized(target), b = VocabularyWord.normalized(wrong)
        if let cue = MemoryCue.contrasts.first(where: { ($0.a == a && $0.b == b) || ($0.a == b && $0.b == a) }) {
            var parts = cue.line.components(separatedBy: "。")
            var sentence = parts.removeFirst()
            while !(sentence.contains(a) && sentence.contains(b)), let next = parts.first, !next.isEmpty {
                sentence += "，" + parts.removeFirst()
            }
            if sentence.contains(a), sentence.contains(b) { return sentence + "。" }
        }
        let left = StudyMeaning.tile(StudyMeaning.contrast(meaning, against: otherGloss))
        guard let otherGloss else { return "本题选 \(target)（\(left)），留意它与 \(wrong) 的拼写差异。" }
        let right = StudyMeaning.tile(StudyMeaning.contrast(otherGloss, against: meaning))
        return "本题 \(target) 表示「\(left)」，\(wrong) 表示「\(right)」。"
    }
}

struct PronunciationContrast: View {
    let pair: Confusion
    @AppStorage(PracticeAccent.preference) private var accent = PracticeAccent.us
    @Environment(\.studyAppearance) private var theme

    static func clean(_ value: String) -> String {
        String(value.filter { !"/[] ".contains($0) }.prefix(100))
    }

    static func different(_ left: String, _ right: String) -> Set<Int> {
        var changes = Set<Int>()
        for change in Array(left).difference(from: Array(right)).insertions {
            if case .insert(let index, _, _) = change { changes.insert(index) }
        }
        return changes
    }

    private func phonemes(_ value: String, other: String, tint: Color) -> Text {
        let indices = Self.different(value, other)
        var text = AttributedString("/")
        for (offset, char) in value.enumerated() {
            var glyph = AttributedString(String(char))
            if indices.contains(offset) {
                glyph.foregroundColor = tint
                glyph.inlinePresentationIntent = .stronglyEmphasized
                glyph.underlineStyle = .single
            }
            text.append(glyph)
        }
        text.append(AttributedString("/"))
        return Text(text)
    }

    var body: some View {
        let localA = PaperIndex.pronunciation(pair.target, accent: accent)
        let localB = PaperIndex.pronunciation(pair.wrong, accent: accent)
        let a = Self.clean(localA ?? (accent == .us ? pair.targetIPA : nil) ?? "")
        let b = Self.clean(localB ?? (accent == .us ? pair.wrongIPA : nil) ?? "")
        if !a.isEmpty && !b.isEmpty {
            HStack(alignment: .top, spacing: 20) {
                phonemes(a, other: b, tint: theme.correct).frame(maxWidth: .infinity, alignment: .leading)
                phonemes(b, other: a, tint: theme.incorrect).frame(maxWidth: .infinity, alignment: .leading)
            }.font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("contrast.sounds")
            if a == b { Text("两条音标相同，留意拼写与语境。").font(.caption) }
        }
    }
}
