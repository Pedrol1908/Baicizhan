import Foundation

enum WordFile {
    enum Problem: LocalizedError {
        case readEncoding
        case quotation
        case missingColumns(Int)
        case empty

        var errorDescription: String? {
            switch self {
            case .readEncoding:
                return "请使用 UTF-8 编码的词表。"
            case .quotation:
                return "词表中的引号不完整。"
            case .missingColumns(let row):
                return "词表第 \(row) 条需要填写单词和释义。"
            case .empty:
                return "这个文件里没有可以导入的单词。"
            }
        }
    }

    static func decode(_ data: Data, separator: Character) throws -> [VocabularyWord] {
        guard var text = String(data: data, encoding: .utf8) else { throw Problem.readEncoding }
        if text.hasPrefix("\u{feff}") { text.removeFirst() }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")

        let rows = try readRows(text, separator: separator)
        var words: [VocabularyWord] = []
        var topicColumn: Int?
        for (index, row) in rows.enumerated() {
            let cells = row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if cells.allSatisfy(\.isEmpty) { continue }
            if words.isEmpty, cells.count >= 2,
               ["单词", "word"].contains(cells[0].lowercased()),
               ["释义", "meaning", "definition"].contains(cells[1].lowercased()) {
                let names = ["topic", "topic_id", "topicid", "单词id", "id"]
                if let column = cells.firstIndex(where: { names.contains($0.lowercased()) }) {
                    topicColumn = column
                }
                continue
            }
            guard cells.count >= 2, !cells[0].isEmpty, !cells[1].isEmpty else {
                throw Problem.missingColumns(index + 1)
            }

            let example = cells.count >= 3 && !cells[2].isEmpty ? cells[2] : nil
            let topicIndex = topicColumn ?? (cells.count >= 4 ? 3 : nil)
            let topicID = topicIndex.flatMap { column -> Int32? in
                guard column < cells.count, let value = Int32(cells[column]), value > 0 else { return nil }
                return value
            }
            words.append(VocabularyWord(text: cells[0], meaning: cells[1], example: example, topicID: topicID))
        }
        guard !words.isEmpty else { throw Problem.empty }
        return words
    }

    private enum FieldState {
        case plain
        case quoted
        case closingQuote
    }

    private static func readRows(_ text: String, separator: Character) throws -> [[String]] {
        var state = FieldState.plain
        var field = ""
        var row: [String] = []
        var rows: [[String]] = []

        func finishField() {
            row.append(field)
            field = ""
            state = .plain
        }

        func finishRow() {
            finishField()
            rows.append(row)
            row = []
        }

        for character in text {
            switch state {
            case .plain:
                if character == separator {
                    finishField()
                } else if character == "\n" {
                    finishRow()
                } else if character == "\"", field.isEmpty {
                    state = .quoted
                } else {
                    field.append(character)
                }
            case .quoted:
                if character == "\"" {
                    state = .closingQuote
                } else {
                    field.append(character)
                }
            case .closingQuote:
                if character == "\"" {
                    field.append("\"")
                    state = .quoted
                } else if character == separator {
                    finishField()
                } else if character == "\n" {
                    finishRow()
                } else {
                    throw Problem.quotation
                }
            }
        }

        guard state != .quoted else { throw Problem.quotation }
        if state == .closingQuote || !field.isEmpty || !row.isEmpty { finishRow() }
        return rows
    }
}
