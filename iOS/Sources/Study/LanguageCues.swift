import Foundation
import NaturalLanguage

enum IPAStress {
    // Respect printed syllable boundaries. In undotted IPA split after the
    // nucleus and coda, reserving a legal onset for the next vowel.
    private static let vowels = Set("aeiouyɑɐɒæəɚɛɜɝɞɪɨɔʊʌœøɶɯɤɵɘɩɷ")
    private static let pairs: Set<String> = ["aɪ","ɑɪ","ai","aʊ","ɑʊ","au","ɔɪ","ɔi","eɪ","ei","əʊ","oʊ","ou","ɪə","eə","ɛə","ʊə"]
    private static let clusters: Set<String> = [
        "pl","pr","bl","br","tr","dr","tw","dw","kl","kr","kw","gl","gr","gw","fl","fr","θr","θw","ʃr",
        "sp","st","sk","sf","sl","sm","sn","sw","spl","spr","str","skr","skw","skj","spj","stj",
        "pj","bj","tj","dj","kj","gj","fj","vj","mj","nj","hj","lj","θj","sj","zj","tʃ","dʒ"
    ]
    private static func vowel(_ c: Character) -> Bool {
        if c.unicodeScalars.contains(where: { $0.value == 0x329 }) { return true }
        return vowels.contains(c)
    }
    static func levels(_ text: String) -> [Int] {
        let chars = Array(text)
        var levels = Array(repeating: 0, count: chars.count)
        for start in chars.indices where "ˈˌ'".contains(chars[start]) {
            var limit = start + 1
            while limit < chars.count && !chars[limit].isWhitespace && !".·ˈˌ'/-[](),;".contains(chars[limit]) {
                limit += 1
            }
            var end = limit
            if let nucleus = ((start + 1)..<limit).first(where: { vowel(chars[$0]) }) {
                var i = nucleus + 1
                if i < limit && pairs.contains(String(chars[nucleus...i])) { i += 1 }
                while i < limit && "ːˑ:".contains(chars[i]) { i += 1 }
                // Some dictionaries omit the schwa before syllabic /l/ or
                // /n/ (e.g. /ˈfeɪtl/ and /səbˈstænʃl/).
                let syllabic = limit - i >= 2 && "ln".contains(chars[limit - 1]) &&
                    "tdszʃʒvfkgɡbp".contains(chars[limit - 2]) ? limit - 1 : nil
                if let next = (i..<limit).first(where: { vowel(chars[$0]) }) ?? syllabic {
                    end = next
                    if next > i && chars[next - 1] != "ŋ" {
                        end -= 1
                        for length in [3, 2] where next - i >= length {
                            let onset = String(chars[(next - length)..<next])
                                .replacingOccurrences(of: "ɡ", with: "g").replacingOccurrences(of: "ɹ", with: "r")
                            if clusters.contains(onset) { end = next - length; break }
                        }
                    }
                }
            }
            for i in start..<end { levels[i] = chars[start] == "ˌ" ? 1 : 2 }
        }
        return levels
    }
}

enum SentenceMatch {
    // Store UTF-16 offsets, never indexes pointing into a different String.
    private final class Matches {
        let ranges: [NSRange]
        init(_ ranges: [NSRange]) { self.ranges = ranges }
    }
    private static let cache: NSCache<NSString, Matches> = {
        let result = NSCache<NSString, Matches>()
        result.countLimit = 64
        result.totalCostLimit = 256 * 1024
        return result
    }()
    static func clear() { cache.removeAllObjects() }

    private static func cached(_ text: String, term: String, language: String,
                               find: () -> [Range<String.Index>]) -> [Range<String.Index>] {
        let key = "\(language)|\(term.utf8.count)|\(term)\(text)" as NSString
        if let hit = cache.object(forKey: key) { return hit.ranges.compactMap { Range($0, in: text) } }
        let ranges = find()
        cache.setObject(Matches(ranges.map { NSRange($0, in: text) }), forKey: key,
                        cost: 2 * key.length + ranges.count * MemoryLayout<NSRange>.stride)
        return ranges
    }

    static func english(_ text: String, word: String) -> [Range<String.Index>] {
        cached(text, term: word, language: "en") { englishRanges(text, word: word) }
    }

    private static func englishRanges(_ text: String, word: String) -> [Range<String.Index>] {
        let key = VocabularyWord.normalized(word)
        guard !text.isEmpty, !key.isEmpty else { return [] }
        // Prefer the forward inflection table as iOS' lemma model can be
        // unavailable offline. A past participle need not have its own entry.
        let forms = WordInsight.lookup(key).f ?? [:]
        var variants = Set([key])
        for field in ["p","d","s","3","i","r","t"] {
            if let form = forms[field], !form.isEmpty { variants.insert(form) }
        }
        let alternatives = variants.sorted().map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = #"(?<!\p{L})(?:"# + alternatives + #")(?!\p{L})"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
            let hits = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
            if !hits.isEmpty { return hits }
        }
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = text
        tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
        var hits: [Range<String.Index>] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lemma,
                             options: [.omitWhitespace, .omitPunctuation]) { lemma, range in
            let token = String(text[range])
            if lemma?.rawValue.lowercased() == key || WordInsight.lookup(token).f?["0"] == key {
                hits.append(range)
            }
            return true
        }
        return hits
    }

    // Only mark a phrase actually present in the supplied translation.
    static func chinese(_ text: String, gloss: String) -> Range<String.Index>? {
        cached(text, term: gloss, language: "zh") {
            if let range = chineseRange(text, gloss: gloss) { return [range] }
            return []
        }.first
    }

    private static func chineseRange(_ text: String, gloss: String) -> Range<String.Index>? {
        let terms = StudyMeaning.literalSenses(gloss).sorted { a, b in
            a.count == b.count ? a < b : a.count > b.count
        }
        for term in terms where term.count >= 2 && term.range(of: #"\p{Han}"#, options: .regularExpression) != nil {
            if let match = text.range(of: term) { return match }
            if term.hasSuffix("的"), term.count >= 3, let match = text.range(of: String(term.dropLast())) { return match }
        }
        return nil
    }
}
