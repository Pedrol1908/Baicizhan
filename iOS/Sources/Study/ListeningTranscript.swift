import Foundation

struct TimedToken: Codable, Equatable, Sendable {
    let word: String
    let start: Double
    let end: Double

    static func estimated(_ text: String, start: Double, end: Double) -> [Self] {
        let pieces = text.split(whereSeparator: \.isWhitespace)
        let total = Double(pieces.reduce(0) { $0 + $1.count })
        var offset = 0.0
        return pieces.map { piece in
            let first = start + (end - start) * offset / total
            offset += Double(piece.count)
            return Self(word: String(piece), start: first, end: start + (end - start) * offset / total)
        }
    }
}

struct ListeningLine: Identifiable, Equatable, Sendable {
    let tokens: [TimedToken]
    let estimated: Bool
    var id: Double { start }
    var start: Double { tokens.first?.start ?? 0 }
    var end: Double { tokens.last?.end ?? 0 }
    var text: String { tokens.map(\.word).joined(separator: " ") }
    func active(at seconds: Double) -> Int? {
        tokens.firstIndex { $0.start <= seconds && seconds < $0.end }
    }

    /// These are prompts to listen, not claims about a particular recording.
    var hints: [String] {
        let words = tokens.map { $0.word.lowercased().trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
        var hints = [String]()
        let light: Set<String> = ["a","an","the","of","to","for","and","can","are","at","from","have","was","or"]
        if let w = words.first(where: light.contains) { hints.append("弱读  \(w) 在非重读处可能缩短") }
        func sounds(_ term: String) -> String {
            let ipa = PaperIndex.pronunciation(term, accent: .us) ?? term
            return ipa.filter { $0.isLetter }
        }
        let vowels = Set("aeiouɑæɛɜɝəɚɪɔɒʊʌɐɨɘ")
        let stops = Set("ptkbdgɡ")
        var linked = false, held = false
        for (left,right) in zip(words,words.dropFirst()) {
            guard let a = sounds(left).last, let b = sounds(right).first else { continue }
            if !linked && !vowels.contains(a) && vowels.contains(b) {
                hints.append("连读  \(left)‿\(right) 留意辅音接元音")
                linked = true
            }
            if !held && stops.contains(a) && stops.contains(b) {
                hints.append("失爆  \(left) · \(right) 前一个爆破音可能不完全释放")
                held = true
            }
            if held && linked { break }
        }
        return hints
    }
}

enum ListeningTranscript {
    enum Issue: Error, LocalizedError {
        case invalid, size, model, access, recognition, clip
        var errorDescription: String? {
            switch self {
            case .invalid: "请检查字幕格式、时间顺序和音轨长度。支持 SRT、WebVTT 或逐词 JSON。"
            case .size: "字幕请控制在 2 MB 以内。"
            case .model: "此设备未提供离线英语识别，可直接导入字幕。"
            case .access: "未获得语音识别权限，可在系统设置中开启或导入字幕。"
            case .recognition: "这段未识别出可用的英语时间戳，请重选起点或导入字幕。"
            case .clip: "无法读取这段音频，请检查网络、音轨或剩余时长。"
            }
        }
    }

    static func parse(_ data: Data, duration: Double) throws -> [ListeningLine] {
        guard data.count <= 2_097_152 else { throw Issue.size }
        guard duration.isFinite, duration > 0, let source = String(data: data, encoding: .utf8) else { throw Issue.invalid }
        let raw = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("[") {
            guard let tokens = try? JSONDecoder().decode([TimedToken].self, from: data) else { throw Issue.invalid }
            return try lines(tokens, duration: duration)
        }
        let rows = raw.components(separatedBy: "\n")
        let markers = rows.indices.filter { rows[$0].contains("-->") }
        guard !markers.isEmpty, markers.count <= 5000 else { throw Issue.invalid }
        var result = [ListeningLine]()
        for marker in markers {
            let parts = rows[marker].components(separatedBy: "-->")
            guard parts.count == 2, let start = timestamp(parts[0]), let end = timestamp(parts[1]),
                  start >= (result.last?.end ?? 0) - 0.0001, end >= start + 0.1, end <= duration + 0.25 else { throw Issue.invalid }
            let content = rows.dropFirst(marker + 1).prefix { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.contains("-->") }
                .joined(separator: " ").replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            let tokens = TimedToken.estimated(content, start: start, end: end)
            guard !tokens.isEmpty, tokens.count <= 300 else { throw Issue.invalid }
            result.append(ListeningLine(tokens: tokens, estimated: true))
        }
        return result
    }

    static func lines(_ tokens: [TimedToken], duration: Double) throws -> [ListeningLine] {
        var result = [ListeningLine]()
        var sentence = [TimedToken]()
        var previous = 0.0
        guard !tokens.isEmpty, tokens.count <= 30000 else { throw Issue.invalid }
        for token in tokens {
            let word = token.word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty, word.count <= 120, token.start.isFinite, token.end.isFinite,
                  token.start >= 0, token.start >= previous - 0.001, token.end > token.start,
                  token.end <= duration + 0.25 else { throw Issue.invalid }
            if let last = sentence.last, token.start - previous > 0.58 || sentence.count >= 22 ||
                last.word.last.map({ ".!?".contains($0) }) == true {
                result.append(ListeningLine(tokens: sentence, estimated: false))
                sentence.removeAll(keepingCapacity: true)
            }
            sentence.append(token)
            previous = token.end
        }
        if !sentence.isEmpty { result.append(ListeningLine(tokens: sentence, estimated: false)) }
        return result
    }

    private static func timestamp(_ field: String) -> Double? {
        guard let token = field.split(whereSeparator: \.isWhitespace).first else { return nil }
        let fields = token.replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(fields.count), let end = fields.last, let seconds = Double(end),
              (0..<60).contains(seconds), let minutes = Int(fields[fields.count - 2]), (0..<60).contains(minutes) else { return nil }
        let hours = fields.count == 3 ? (Int(fields[0]) ?? -1) : 0
        guard (0..<100).contains(hours) else { return nil }
        return Double(hours * 3600 + minutes * 60) + seconds
    }
}