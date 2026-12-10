import Foundation

struct OfficialBook: Identifiable, Equatable, Sendable {
    let id: Int32
    let name: String
    let totalWords: Int
    let groupCount: Int
    let bookFlag: Int
    let image: String?
    let desc: String?
}

struct OfficialRoadmapTopic: Equatable, Sendable {
    let topicID: Int32
    let wordLevelID: Int32
    let tagID: Int32
}

struct OfficialWordMeta: Equatable, Sendable {
    let key: OfficialRoadmapTopic
    let word: String
    let meaning: String
    let accentUSAAudio: String?
}

extension PlanValue {
    var fieldsValue: [Int: PlanValue]? {
        if case .fields(let fields) = self { return fields }
        return nil
    }

    func optionalField(_ key: Int) -> PlanValue? { fieldsValue?[key] }

    var listValue: [PlanValue]? {
        if case .list(let values) = self { return values }
        return nil
    }

    var textValue: String? {
        guard case .binary(let data) = self else { return nil }
        return String(data: data, encoding: .utf8)
    }

    var integerValue: Int? {
        guard case .number(let value) = self else { return nil }
        return Int(exactly: value)
    }

    var flagValue: Bool? {
        guard case .boolean(let value) = self else { return nil }
        return value
    }

    var int32Value: Int32? {
        guard let value = integerValue, let result = Int32(exactly: value) else { return nil }
        return result
    }
}

struct OfficialLibraryService {
    let read: (PlanQuery) async throws -> PlanValue

    func books() async throws -> [OfficialBook] {
        let reply = try await read(.booksInfo)
        guard let rows = reply.optionalField(1)?.listValue else { return [] }
        return rows.compactMap { row in
            guard let id = row.optionalField(1)?.int32Value,
                  let name = row.optionalField(2)?.textValue,
                  !name.isEmpty else { return nil }
            let totalWords = row.optionalField(3)?.integerValue ?? 0
            let groupCount = row.optionalField(5)?.integerValue ?? 0
            let bookFlag = row.optionalField(6)?.integerValue ?? 0
            return OfficialBook(id: id, name: name, totalWords: totalWords, groupCount: groupCount,
                                bookFlag: bookFlag, image: row.optionalField(7)?.textValue,
                                desc: row.optionalField(8)?.textValue)
        }.sorted { $0.id < $1.id }
    }

    func roadmap(bookID: Int32) async throws -> [OfficialRoadmapTopic] {
        let reply = try await read(.roadmapElements(bookID))
        guard let rows = reply.listValue else { return [] }
        return rows.compactMap { row in
            guard let topic = row.optionalField(1)?.int32Value else { return nil }
            return OfficialRoadmapTopic(topicID: topic,
                                        wordLevelID: row.optionalField(2)?.int32Value ?? 0,
                                        tagID: row.optionalField(3)?.int32Value ?? 0)
        }
    }

    func wordMeta(_ keys: [OfficialRoadmapTopic]) async throws -> [OfficialWordMeta] {
        let reply = try await read(.wordMeta(keys.map {
            PlanTopicKey(topicID: $0.topicID, wordLevelID: $0.wordLevelID, tagID: $0.tagID)
        }))
        guard let rows = reply.listValue else { return [] }
        return rows.compactMap { row in
            guard let keyValue = row.optionalField(1),
                  let topic = keyValue.optionalField(1)?.int32Value,
                  let word = row.optionalField(2)?.textValue,
                  let meaning = row.optionalField(3)?.textValue,
                  !word.isEmpty, !meaning.isEmpty else { return nil }
            return OfficialWordMeta(
                key: OfficialRoadmapTopic(topicID: topic,
                                          wordLevelID: keyValue.optionalField(2)?.int32Value ?? 0,
                                          tagID: keyValue.optionalField(3)?.int32Value ?? 0),
                word: word, meaning: meaning,
                accentUSAAudio: row.optionalField(4)?.textValue
            )
        }
    }

    func words(for book: OfficialBook) async throws -> [VocabularyWord] {
        let topics = try await roadmap(bookID: book.id)
        guard !topics.isEmpty else { return [] }
        let meta = try await wordMeta(topics)
        let byTopic = Dictionary(uniqueKeysWithValues: meta.map { ($0.key.topicID, $0) })
        return topics.compactMap { topic in
            guard let item = byTopic[topic.topicID] else { return nil }
            return VocabularyWord(text: item.word, meaning: item.meaning, example: nil,
                                  topicID: item.key.topicID)
        }
    }
}
