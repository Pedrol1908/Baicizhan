import Foundation
import CryptoKit

/// A training-only envelope. StudyState, active quizzes, account tokens, server
/// receipts and pending writes are deliberately outside the Codable graph.
struct StudyArchive: Codable, Sendable {
    static let limit = 32 * 1024 * 1024
    let version: Int
    let profile: String
    let created: Date
    let records: TrainingRecords

    private struct File: Codable {
        let sha256: String
        let json: String
    }

    enum Issue: LocalizedError {
        case damaged, unsupported, mismatch, large, unreadable
        var errorDescription: String? {
            switch self {
            case .damaged: return "备份格式或校验和不正确，原记录未更改。"
            case .unsupported: return "无法读取此版本的学习备份。"
            case .mismatch: return "备份与当前本机学习档案不匹配。"
            case .large: return "文件超过 32 MB，无法使用此备份。"
            case .unreadable: return "当前记录读取异常，已保留原文件。"
            }
        }
    }

    static func fingerprint(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func snapshot(_ source: TrainingRecords) -> TrainingRecords {
        var result = TrainingRecords()
        result.days = source.days
        result.finished = source.finished
        result.favorites = source.favorites
        result.shelves = source.shelves
        result.issues = source.issues
        result.spellingSlips = source.spellingSlips
        result.senseScores = source.senseScores
        result.spellings = source.spellings
        result.contextPractice = source.contextPractice
        result.pairs = source.pairs.mapValues { item in
            var pair = item
            pair.targetAudio = nil
            pair.targetBritishAudio = nil
            pair.wrongAudio = nil
            pair.wrongBritishAudio = nil
            return pair
        }
        if var data = source.insights {
            data.partial = [:]
            data.cards = data.cards.mapValues { card in
                let w = card.word
                let plain = VocabularyWord(id: w.id, text: w.text, meaning: w.meaning, example: w.example,
                                           phoneticUS: w.phoneticUS, phoneticUK: w.phoneticUK,
                                           exampleTranslation: w.exampleTranslation)
                return PersonalCard(word: plain, note: card.note, saved: card.saved)
            }
            result.insights = data
        }
        return result
    }

    static func encode(_ records: TrainingRecords, profile: String) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let archive = Self(version: 1, profile: profile, created: .now, records: snapshot(records))
        try archive.validate()
        let payload = try encoder.encode(archive)
        let bytes = try encoder.encode(File(sha256: fingerprint(payload), json: String(decoding: payload, as: UTF8.self)))
        guard bytes.count <= limit else { throw Issue.large }
        return bytes
    }

    static func decode(_ data: Data, profile: String) throws -> Self {
        guard data.count <= limit else { throw Issue.large }
        let decoder = JSONDecoder()
        guard let file = try? decoder.decode(File.self, from: data) else { throw Issue.damaged }
        let payload = Data(file.json.utf8)
        guard fingerprint(payload) == file.sha256,
              let archive = try? decoder.decode(Self.self, from: payload) else { throw Issue.damaged }
        guard archive.version == 1 else { throw Issue.unsupported }
        guard archive.profile == profile else { throw Issue.mismatch }
        try archive.validate()
        return Self(version: 1, profile: profile, created: archive.created, records: snapshot(archive.records))
    }

    private func validate() throws {
        func safe(_ n: Int) -> Bool { (0...100_000_000).contains(n) }
        func score(_ good: Int, _ total: Int) -> Bool { safe(total) && (0...total).contains(good) }
        func valid(_ date: Date) -> Bool { (0...32_503_680_000).contains(date.timeIntervalSince1970) }
        guard valid(created),
              records.days.allSatisfy({ safe($0.key) && score($0.value.correct, $0.value.attempts) && $0.value.categories.values.allSatisfy(safe) }),
              records.finished.values.allSatisfy(safe),
              (records.spellingSlips ?? [:]).values.allSatisfy(safe),
              (records.contextPractice ?? [:]).values.allSatisfy({ score($0.correct, $0.total) }),
              (records.senseScores ?? [:]).values.allSatisfy({ score($0.correct, $0.attempts) }),
              (records.spellings ?? []).allSatisfy({ valid($0.when) }),
              records.pairs.allSatisfy({ key, pair in
                  key == pair.id && pair.target != pair.wrong && safe(pair.mistakes) && safe(pair.misses) && safe(pair.passes)
              }) else { throw Issue.damaged }
        if let data = records.insights {
            guard data.cards.allSatisfy({ $0.key == $0.value.word.key && $0.value.note.count <= 500 }),
                  (data.pace ?? [:]).values.allSatisfy({ $0.count <= 60 && $0.allSatisfy { (250...30_000).contains($0) } })
            else { throw Issue.damaged }
            for row in data.rounds.values.joined() {
                guard valid(row.when), (0...3_600_000).contains(row.ms ?? 0),
                      (0...3_600_000).contains(row.activeMS ?? 0), (2500...15_000).contains(row.cutoffMS ?? 5000)
                else { throw Issue.damaged }
            }
        }
    }

    static func csv(_ records: TrainingRecords) -> Data {
        func field(_ text: String) -> String {
            let start = text.trimmingCharacters(in: .whitespacesAndNewlines).first
            let prefix = start.map { "=+-@＝＋－＠".contains($0) } == true ? "'" : ""
            return "\"" + prefix + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var csv = "\u{FEFF}时间UTC,单词,模式,题型,首答,正确,独立答对,提示,蒙对,反应毫秒,犹豫阈值毫秒,误选词\r\n"
        let formatter = ISO8601DateFormatter()
        var rows: [(Date, [String])] = []
        func flag(_ value: Bool) -> String { value ? "是" : "否" }
        for item in (records.insights ?? StudyInsights()).rounds.values.joined() {
            let fields: [String] = [formatter.string(from: item.when), item.wordKey, item.mode?.title ?? "",
                item.questionKind?.instruction ?? "", flag(item.first), flag(item.correct), flag(item.independent),
                flag(item.hinted), flag(item.guessed), item.ms.map { String($0) } ?? "",
                item.cutoffMS.map { String($0) } ?? "", item.mistaken ?? ""]
            rows.append((item.when, fields))
        }
        for item in records.spellings ?? [] {
            rows.append((item.when, [formatter.string(from: item.when), item.key, "拼写", "拼写回忆", "是",
                                    "", flag(item.independent), "", "", "", "", ""]))
        }
        for row in rows.sorted(by: { $0.0 < $1.0 }) {
            csv += row.1.map(field).joined(separator: ",") + "\r\n"
        }
        return Data(csv.utf8)
    }
}
