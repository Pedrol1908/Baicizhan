import Foundation

enum StudyMeaning {
    private static let counts: [String: [String: Int]] = {
        guard let url = Bundle.main.url(forResource: "ExamSenseCounts", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode([String: [String: Int]].self, from: data) else { return [:] }
        return table
    }()

    static let referenceWords: [VocabularyWord] = counts.keys.sorted().compactMap { headword in
        guard let scores = counts[headword], !scores.isEmpty else { return nil }
        let glosses = scores.keys.sorted { a, b in
            let left = scores[a] ?? 0, right = scores[b] ?? 0
            return left == right ? a < b : left > right
        }
        return VocabularyWord(text: headword, meaning: glosses.prefix(4).joined(separator: "；"))
    }

    static func compact(_ raw: String, word: String = "", limit: Int = 4) -> String {
        let scores = counts[VocabularyWord.normalized(word)] ?? [:]
        let separators = CharacterSet(charactersIn: ";；,，、\n\r。")
        let stops = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".。"))
        let prepared = raw.replacingOccurrences(
            of: #"(?<=[\p{Han}）)])\s*(?=(?:n|v|vi|vt|adj|adv|prep|conj|pron)\.)"#,
            with: ";", options: .regularExpression)
        var chunks: [String] = []
        var value = ""
        var depth = 0
        for char in prepared {
            if "（(【[".contains(char) { depth += 1 }
            if depth == 0 && char.unicodeScalars.allSatisfy(separators.contains) {
                if !value.isEmpty { chunks.append(value); value = "" }
            } else {
                value.append(char)
            }
            if "）)】]".contains(char) { depth = max(0, depth - 1) }
        }
        chunks.append(value)
        var pos = ""
        var seen = Set<String>()
        var senses: [(pos: String, text: String, score: Int, order: Int)] = []
        for chunk in chunks {
            var gloss = chunk.trimmingCharacters(in: stops)
            if let range = gloss.range(of: #"^(?:(?:adj|adv|prep|conj|pron|art|num|aux|det|int|vt|vi|[nvar])\.\s*)+"#,
                                       options: [.regularExpression, .caseInsensitive]) {
                pos = String(gloss[range]).trimmingCharacters(in: .whitespaces)
                gloss = String(gloss[range.upperBound...]).trimmingCharacters(in: stops)
            }
            let key = gloss.replacingOccurrences(of: #"（[^（）]*）|\([^()]*\)"#, with: "",
                                                 options: .regularExpression).trimmingCharacters(in: stops)
            guard !gloss.isEmpty, seen.insert(gloss).inserted else { continue }
            senses.append((pos.lowercased(), gloss, scores[key] ?? 0, senses.count))
        }
        // Rank individual senses before grouping. Never infer a part of speech that
        // the source did not supply, or silently add a different dictionary sense.
        // Keep domain-specific senses, but don't spend a slot twice when
        // the same part of speech and exact wording also appear untagged.
        let tags: [Character: Character] = ["【": "】", "[": "]"]
        let distinct = senses.filter { item in
            guard let start = item.text.first, let end = tags[start],
                  let stop = item.text.firstIndex(of: end) else { return true }
            let plain = item.text[item.text.index(after: stop)...].trimmingCharacters(in: stops)
            return !senses.contains { $0.pos == item.pos && $0.text == plain }
        }
        let selected = distinct.sorted {
            $0.score == $1.score ? $0.order < $1.order : $0.score > $1.score
        }.prefix(min(4, max(1, limit)))
        var groups: [(tag: String, text: String)] = []
        for item in selected {
            if !item.pos.isEmpty, let i = groups.firstIndex(where: { $0.tag == item.pos }) {
                groups[i].text += "、" + item.text
            } else {
                let prefix = item.pos.isEmpty ? "" : item.pos + " "
                groups.append((item.pos, prefix + item.text))
            }
        }
        return groups.map(\.text).joined(separator: "；")
    }
}

extension VocabularyWord {
    var studyMeaning: String { StudyMeaning.compact(meaning, word: text) }
}
