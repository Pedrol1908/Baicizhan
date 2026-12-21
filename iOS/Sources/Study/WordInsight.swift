import Foundation
import NaturalLanguage
import os

struct WordInsight: Decodable {
    var f: [String: String]?
    var s, a, d, m, p, g: [String]?
    var c: [Int]?
    var i: String?

    static let entries: [String: WordInsight] = {
        guard let url = Bundle.main.url(forResource: "StudyLexicon", withExtension: "json"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let entries = try? JSONDecoder().decode([String: WordInsight].self, from: data) else { return [:] }
        return entries
    }()

    // Do not decode the entire lexicon on the first answer's render pass.
    static func prepare() { _ = entries.count }

    static func lookup(_ text: String) -> Self {
        let key = VocabularyWord.normalized(text)
        var entry = entries[key] ?? Self()
        // Forms and usage can come from the lemma. Counts and IPA belong only to the displayed spelling.
        if let lemma = entry.f?["0"], let root = entries[lemma] {
            entry.p = entry.p ?? root.p
            entry.d = entry.d ?? root.d
            entry.s = entry.s ?? root.s
            entry.a = entry.a ?? root.a
        }
        return entry
    }

    var forms: [String] {
        let keys = [("0","原形"), ("p","过去式"), ("d","过去分词"), ("i","现在分词"),
                    ("3","第三人称单数"), ("s","复数"), ("r","比较级"), ("t","最高级")]
        return keys.compactMap { key, name in f?[key].map { name + "  " + $0 } }
    }

    var sample: String {
        let n = c ?? []
        guard n.count == 2 else { return "阅读样本中未找到该词形" }
        return "四级 \(n[0]) 次    六级 \(n[1]) 次"
    }

    /// Return offsets outside a longest common subsequence. An insertion affects just one side.
    static func changedLetters(_ left: String, _ right: String) -> Set<Int> {
        let a = left.lowercased(), b = right.lowercased()
        return ContrastOffsets.lookup(.letters, a, b) {
            letterOffsets(a, b)
        }
    }

    private static func letterOffsets(_ left: String, _ right: String) -> Set<Int> {
        let a = Array(left), b = Array(right)
        guard !a.isEmpty, !b.isEmpty, max(a.count,b.count) <= 60 else { return [] }
        var match = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for x in 1...a.count {
            for y in 1...b.count {
                let best = max(match[x-1][y], match[x][y-1])
                match[x][y] = a[x-1] == b[y-1] ? match[x-1][y-1] + 1 : best
            }
        }
        guard match[a.count][b.count] >= 2 else { return [] }
        var i = a.count, j = b.count
        var changed = Set(a.indices)
        while i > 0 && j > 0 {
            if a[i-1] == b[j-1] {
                changed.remove(i-1)
                i -= 1
                j -= 1
            } else if match[i-1][j] >= match[i][j-1] { i -= 1 }
            else { j -= 1 }
        }
        return changed
    }
}

/// Cache offsets, never styled text. The direction is significant for repeated
/// letters and insertions. A different pronunciation produces a different key.
enum ContrastOffsets {
    enum Kind: Hashable, Sendable { case letters, sounds }
    private struct Key: Hashable, Sendable {
        let kind: Kind
        let left: String
        let right: String
    }
    private static let storage = OSAllocatedUnfairLock(initialState: [Key: Set<Int>]())

    static func lookup(_ kind: Kind, _ left: String, _ right: String,
                       compute: () -> Set<Int>) -> Set<Int> {
        guard left.utf8.count <= 512, right.utf8.count <= 512 else { return compute() }
        let key = Key(kind: kind, left: left, right: right)
        if let saved = storage.withLock({ $0[key] }) { return saved }
        // Never block an answer on a background diff.
        let result = compute()
        storage.withLock { cache in
            if cache.count >= 256 { cache.removeAll(keepingCapacity: true) }
            cache[key] = result
        }
        return result
    }

    static func clear() { storage.withLock { $0.removeAll() } }

    static func sounds(_ left: String, _ right: String) -> Set<Int> {
        lookup(.sounds, left, right) {
            var changes = Set<Int>()
            for change in Array(left).difference(from: Array(right)).insertions {
                if case .insert(let index, _, _) = change { changes.insert(index) }
            }
            return changes
        }
    }

    static func pronunciation(_ term: String, fallback: String?, accent: PracticeAccent) -> String {
        let value = PaperIndex.pronunciation(term, accent: accent) ?? (accent == .us ? fallback : nil) ?? ""
        return clean(value)
    }

    static func clean(_ value: String) -> String {
        String(value.filter { !"/[] ".contains($0) }.prefix(100))
    }

    static func prepare(_ prompt: StudyPrompt, word: VocabularyWord, accent: PracticeAccent) {
        let choices = prompt.distractors
        guard !choices.isEmpty, !Task.isCancelled else { return }
        let primary = pronunciation(word.text, fallback: word.phoneticUS ?? word.phoneticUK, accent: accent)
        for choice in choices {
            guard !Task.isCancelled else { return }
            _ = WordInsight.changedLetters(word.text, choice.word)
            _ = WordInsight.changedLetters(choice.word, word.text)
            guard !primary.isEmpty else { continue }
            let other = pronunciation(choice.word, fallback: choice.phonetic, accent: accent)
            guard !other.isEmpty else { continue }
            _ = sounds(primary, other)
            _ = sounds(other, primary)
        }
    }
}

struct SentenceAnatomy {
    var subject: String?
    var predicate: String?
    var object: String?
    var prepositional: String?
    var note: String?
    var clause: String?

    init(_ sentence: String) {
        let text = String(sentence.prefix(1000))
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
        // English word boundaries must remain available even when iOS has no lexical tags yet.
        let parts = text.split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }
        let tags = parts.map { tagger.tag(at: $0.startIndex, unit: .word, scheme: .lexicalClass).0 }
        self.init(words: parts.map { String($0) }, tags: tags)
    }

    init(words: [String], tags: [NLTag?]) {
        guard words.count >= 2, tags.count == words.count else { return }
        let keys = words.map { $0.lowercased() }
        let governed = [
            "adapt":"to", "adapts":"to", "adapted":"to", "adapting":"to",
            "belong":"to", "belongs":"to", "belonged":"to", "belonging":"to",
            "depend":"on", "depends":"on", "depended":"on", "depending":"on",
            "rely":"on", "relies":"on", "relied":"on", "relying":"on",
            "listen":"to", "listens":"to", "listened":"to", "listening":"to"
        ]
        func takesPreposition(_ i: Int) -> Bool {
            i + 2 < keys.count && governed[keys[i]] == keys[i + 1]
        }
        let be: Set<String> = ["am","is","are","was","were","be","been","being"]
        let helpers = be.union(["would","can","could","should","may","might","must","will","shall","have","has","had","do","did","does"])
        let clauses = ["although":"让步","because":"原因","if":"条件","when":"时间或疑问","while":"时间或对比",
                       "unless":"条件","which":"关系词或疑问","that":"从句引导词或指示词","who":"关系词或疑问","where":"地点或疑问"]
        if let marker = keys.first(where: { clauses[$0] != nil }), let kind = clauses[marker] {
            clause = "\(marker) 可能表示\(kind)。留意它后面的主语和谓语。"
        }
        // A noun like "people" can also be tagged as a verb. Prefer a following verb phrase.
        let phrase: Int? = !helpers.contains(keys[0]) && takesPreposition(1) ? 1 : nil
        guard let v = phrase ?? keys.indices.first(where: { helpers.contains(keys[$0]) || takesPreposition($0) || tags[$0] == .verb ||
            ["began","gathered","noticed","drift","affects","adapted","affect","wrote","went"].contains(keys[$0]) }) else { return }
        if v > 0 { subject = words[..<v].joined(separator: " ") }
        var end = v
        while helpers.contains(keys[end]), end+1 < words.count,
              tags[end+1] == .verb || takesPreposition(end+1) || helpers.contains(keys[end+1]) || keys[end+1] == "not" ||
              keys[end+1].hasSuffix("ing") || keys[end+1].hasSuffix("ed") {
            end += 1
        }
        predicate = words[v...end].joined(separator: " ")
        if end + 1 < words.count {
            let rest = (end + 1)..<words.count
            let fixed = takesPreposition(end)
            let stop = rest.first { (fixed && $0 == rest.lowerBound) || tags[$0] == .preposition || tags[$0] == .adverb ||
                tags[$0] == .conjunction || clauses[keys[$0]] != nil } ?? words.count
            if stop > rest.lowerBound { object = words[rest.lowerBound..<stop].joined(separator: " ") }
            if stop < words.count && (fixed || tags[stop] == .preposition) {
                let until = ((stop+1)..<words.count).first { clauses[keys[$0]] != nil || tags[$0] == .conjunction } ?? words.count
                if until > stop + 1 { prepositional = words[stop..<until].joined(separator: " ") }
            }
            if fixed && keys[end].hasPrefix("adapt") { note = "adapt to 表示适应。这里 to 是介词，后接名词或动名词。" }
        }
        if be.contains(keys[v]) && (keys[end].hasSuffix("ed") || ["made","seen","taken","written","given","known"].contains(keys[end])) {
            note = "be 加过去分词，留意被动语态或状态描述。"
        } else if be.contains(keys[v]) && keys[end].hasSuffix("ing") {
            note = "be 加现在分词，常表示动作正在进行。"
        } else if ["have","has","had"].contains(keys[v]) && end > v {
            note = "助动词 have 加过去分词，注意完成时的时间参照。"
        } else if be.contains(keys[v]) {
            note = "留意系动词 be 后面说明身份或状态的表语。"
        } else if ["can","could","would","may","might","will","should","must"].contains(keys[v]) {
            note = "情态动词后接动词原形，注意能力、可能性或意愿。"
        } else if keys[v].hasSuffix("ed") || ["began","went","wrote","saw","took","felt"].contains(keys[v]) {
            note = "谓语有过去式特征，结合时间线索判断动作发生的时间。"
        }
    }
}
