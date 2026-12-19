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

    /// Compare whole senses, not the joined label. A part of speech, subject
    /// tag or qualifier must not turn a repeated translation into a new choice.
    static func literalSenses(_ text: String) -> Set<String> {
        var keys = Set<String>()
        let source = text.replacingOccurrences(of: "．", with: ".")
            .replacingOccurrences(of: #"【[^】]*】|\[[^\]]*\]|\([^()]*\)|（[^（）]*）"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)(?<![a-z])(?:adj|adv|prep|conj|pron|art|num|aux|det|int|vt|vi|[nvar])\.\s*"#,
                                  with: ";", options: .regularExpression)
        for part in source.components(separatedBy: CharacterSet(charactersIn: "；;，,、。/\n\r|")) {
            let key = VocabularyWord.normalized(part).filter { !$0.isWhitespace && !$0.isPunctuation }
            if !key.isEmpty { keys.insert(key) }
        }
        return keys
    }

    static func senseKeys(_ text: String) -> Set<String> {
        var keys = Set<String>()
        for gloss in literalSenses(text) {
            // Keep polarity, direction and degree. No fuzzy substring matches.
            let key = gloss.hasSuffix("的") && gloss.count >= 3 ? String(gloss.dropLast()) : gloss
            // Only collapse high-confidence equivalents for option selection.
            switch key {
            case "描绘", "描写", "描述", "刻画", "描摹": keys.insert("描写")
            case "提高", "提升": keys.insert("提升")
            case "允许", "准许", "许可": keys.insert("允许")
            case "购买", "买", "购入": keys.insert("购买")
            case "开始", "开端": keys.insert("开始")
            case "结束", "终止": keys.insert("结束")
            case "增加", "增多", "增添": keys.insert("增加")
            case "减少", "减小", "减低", "降低": keys.insert("减少")
            case "显著", "显着", "明显": keys.insert("明显")
            case "重要", "要紧", "至关重要": keys.insert("重要")
            case "巨额", "巨大", "庞大": keys.insert("巨大")
            case "提供", "供给", "供应": keys.insert("提供")
            case "维持", "保持": keys.insert("维持")
            case "援助", "帮助", "协助", "帮忙": keys.insert("帮助")
            case "需求", "需要": keys.insert("需要")
            case "防止", "预防": keys.insert("预防")
            case "阻止", "阻拦", "制止": keys.insert("阻止")
            case "影响", "对产生影响", "对有影响": keys.insert("影响")
            case "迅速", "快速", "飞快": keys.insert("快速")
            case "准确", "精确": keys.insert("准确")
            case "适应", "适应于": keys.insert("适应")
            case "挑选", "选择", "选取": keys.insert("选择")
            case "获得", "取得", "得到", "获取": keys.insert("获得")
            case "完成", "达成": keys.insert("完成")
            case "改进", "改善", "改良": keys.insert("改善")
            case "拒绝", "回绝", "谢绝": keys.insert("拒绝")
            case "保护", "防护": keys.insert("保护")
            case "考虑", "思考", "思索": keys.insert("思考")
            case "建立", "创立", "创建": keys.insert("建立")
            case "发现", "发觉", "察觉": keys.insert("发现")
            case "购买者", "买方", "买主": keys.insert("买方")
            default: keys.insert(key)
            }
        }
        return keys
    }

    /// Keep the original card intact. For an old confusion pair prefer a
    /// distinguishing sense on each side instead of truncating both to one.
    static func contrast(_ meaning: String, against other: String?) -> String {
        guard let other else { return meaning }
        let key = "contrast|\(meaning.utf8.count)|\(meaning)\(other)" as NSString
        if let hit = tileCache.object(forKey: key) { return hit as String }
        let shared = senseKeys(other)
        let pieces = meaning.components(separatedBy: "；")
        let value = pieces.first(where: {
            let keys = senseKeys($0)
            return !keys.isEmpty && keys.isDisjoint(with: shared)
        }) ?? meaning
        tileCache.setObject(value as NSString, forKey: key, cost: 2 * (key.length + value.utf16.count))
        return value
    }

    /// The full gloss stays available in the word sheet and in the saved answer.
    private static let tileCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 256
        cache.totalCostLimit = 256 * 1024
        return cache
    }()

    static func tile(_ label: String, limit: Int = 2) -> String {
        let key = "\(limit)|\(label)" as NSString
        if let hit = tileCache.object(forKey: key) { return hit as String }
        let value = uncachedTile(label, limit: limit)
        tileCache.setObject(value as NSString, forKey: key, cost: 2 * (key.length + value.utf16.count))
        return value
    }

    static func card(_ word: VocabularyWord) -> String {
        // A pinned older card can share its id with a revised definition.
        let key = "card|\(word.text.utf8.count)|\(word.text)\(word.meaning)" as NSString
        if let hit = tileCache.object(forKey: key) { return hit as String }
        let value = compact(word.meaning, word: word.text)
        tileCache.setObject(value as NSString, forKey: key, cost: 2 * (key.length + value.utf16.count))
        return value
    }

    static func resetTiles() { tileCache.removeAllObjects() }

    static func uncachedTile(_ label: String, limit: Int = 2) -> String {
        let cleaned = label.replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "．", with: ".")
        let concise = cleaned.contains("尤指") ? cleaned.replacingOccurrences(
            of: #"[（(]尤指[^（）()]+[）)]\s*(?=\p{Han})"#, with: "", options: .regularExpression
        ) : cleaned
        if !concise.contains("；") && !concise.contains(";") && !concise.contains("\n")
            && !concise.contains("、") && !concise.contains("，") { return concise }
        let result = compact(concise, limit: limit)
        return result.isEmpty ? label : result
    }

    static func compact(_ raw: String, word: String = "", limit: Int = 4, context: String? = nil) -> String {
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
            let contextual = key.count >= 2 && context?.contains(key) == true
            senses.append((pos.lowercased(), gloss, (scores[key] ?? 0) + (contextual ? 1_000_000 : 0), senses.count))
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
    var studyMeaning: String { StudyMeaning.card(self) }
}
