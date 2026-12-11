import Foundation

struct OfficialBook: Identifiable, Equatable, Sendable {
    let id: Int32
    let name: String
    let totalWords: Int?
    let groupCount: Int
    let bookFlag: Int
    let image: String?
    let desc: String?
}

/// One entry of UserPlansBundle.library, keyed by SelectBookPlanInfo.book_id.
struct AccountBookProgress: Identifiable, Equatable, Sendable {
    let id: Int32
    let learned: Int?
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

/// The fields the official word card uses. All values come from
/// ResourceService.get_topic_resource_v2; missing optional fields remain nil.
struct OfficialWordResource: Equatable, Sendable {
    let topicID: Int32
    let word: String
    let meaning: String
    let phoneticUS: String?
    let phoneticUK: String?
    let audioUS: String?
    let audioUK: String?
    let imageURL: String?
    let sentence: String?
    let sentenceTranslation: String?
    let sentenceAudioURL: String?
}

extension PlanValue {
    var fieldsValue: [Int: PlanValue]? {
        if case .fields(let fields) = self { return fields }
        return nil
    }

    func optionalField(_ key: Int) -> PlanValue? { fieldsValue?[key] }

    /// The success value of a Thrift result is field 0. The helper accepts
    /// either the result wrapper or the already-unwrapped value.
    var firstValue: PlanValue? { fieldsValue?[0] }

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

    private func responseObject(_ reply: PlanValue) -> PlanValue {
        reply.firstValue ?? reply
    }

    private func responseList(_ reply: PlanValue) -> [PlanValue] {
        reply.listValue ?? reply.firstValue?.listValue ?? reply.optionalField(1)?.listValue ?? []
    }

    func books() async throws -> [OfficialBook] {
        let reply = try await read(.booksInfo)
        let rows = try responseObject(reply).field(1).items
        return rows.compactMap { row in
            guard let id = row.optionalField(1)?.int32Value,
                  let name = row.optionalField(2)?.textValue,
                  !name.isEmpty else { return nil }
            let totalWords = row.optionalField(3)?.int32Value.flatMap { $0 >= 0 ? Int($0) : nil }
            let groupCount = row.optionalField(5)?.integerValue ?? 0
            let bookFlag = row.optionalField(6)?.integerValue ?? 0
            return OfficialBook(id: id, name: name, totalWords: totalWords, groupCount: groupCount,
                                bookFlag: bookFlag, image: row.optionalField(7)?.textValue,
                                desc: row.optionalField(8)?.textValue)
        }.sorted { $0.id < $1.id }
    }

    func bookProgress() async throws -> [AccountBookProgress] {
        let bundle = try await read(.plans)
        let library = try bundle.field(3).items
        var seen = Set<Int32>()
        return try library.map { row in
            guard let id = row.optionalField(1)?.int32Value, id > 0, seen.insert(id).inserted else {
                throw PlanError.invalidData
            }
            let learned = row.optionalField(2)?.int32Value.flatMap { $0 >= 0 ? Int($0) : nil }
            return AccountBookProgress(id: id, learned: learned)
        }
    }

    func roadmap(bookID: Int32) async throws -> [OfficialRoadmapTopic] {
        let reply = try await read(.roadmapElements(bookID))
        return responseList(reply).compactMap { row in
            // Some app builds serialize the roadmap as [i32]; newer builds use
            // UserRoadMapElementV2 objects. Accept both.
            if let topic = row.int32Value {
                return OfficialRoadmapTopic(topicID: topic, wordLevelID: 0, tagID: 0)
            }
            guard let topic = row.optionalField(1)?.int32Value else { return nil }
            return OfficialRoadmapTopic(topicID: topic,
                                        wordLevelID: row.optionalField(2)?.int32Value ?? 0,
                                        tagID: row.optionalField(3)?.int32Value ?? 0)
        }
    }

    func wordMeta(_ keys: [OfficialRoadmapTopic]) async throws -> [OfficialWordMeta] {
        guard !keys.isEmpty else { return [] }
        let reply = try await read(.wordMeta(keys.map {
            PlanTopicKey(topicID: $0.topicID, wordLevelID: $0.wordLevelID, tagID: $0.tagID)
        }))
        return responseList(reply).compactMap { row in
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

    /// Reads one complete official word card. The result is best-effort: a
    /// word-list page still works when media or a sentence is absent.
    func resource(for key: OfficialRoadmapTopic) async throws -> OfficialWordResource? {
        let reply = try await read(.topicResource(PlanTopicKey(topicID: key.topicID, wordLevelID: key.wordLevelID, tagID: key.tagID)))
        let root = responseObject(reply)
        let dict = root.optionalField(2)
        let basic = dict?.optionalField(1)
        let word = basic?.optionalField(2)?.textValue ?? ""
        guard !word.isEmpty else { return nil }

        let meanings = dict?.optionalField(2)?.listValue ?? []
        let meaning = meanings.compactMap { row -> String? in
            let type = (row.optionalField(3)?.textValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let text = (row.optionalField(4)?.textValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            if type.isEmpty { return text }
            return type.hasSuffix(".") ? type + text : type + "." + text
        }.joined(separator: "；")

        let sentence = dict?.optionalField(4)?.listValue?.first
        let media = root.optionalField(4)
        let image = firstNonEmpty(sentence?.optionalField(7)?.textValue,
                                  media?.optionalField(5)?.textValue,
                                  basic?.optionalField(7)?.textValue)
        let sentenceText = sentence?.optionalField(4)?.textValue
        let sentenceTranslation = sentence?.optionalField(5)?.textValue
        let sentenceAudio = sentence?.optionalField(8)?.textValue
        let audioUS = firstNonEmpty(basic?.optionalField(5)?.textValue,
                                    media?.optionalField(2)?.textValue)
        return OfficialWordResource(
            topicID: key.topicID, word: word,
            meaning: meaning.isEmpty ? (basic?.optionalField(8)?.textValue ?? "") : meaning,
            phoneticUS: basic?.optionalField(3)?.textValue,
            phoneticUK: basic?.optionalField(4)?.textValue,
            audioUS: mediaURL(audioUS), audioUK: mediaURL(basic?.optionalField(6)?.textValue),
            imageURL: mediaURL(image), sentence: sentenceText,
            sentenceTranslation: sentenceTranslation, sentenceAudioURL: mediaURL(sentenceAudio)
        )
    }

    func words(for book: OfficialBook) async throws -> [VocabularyWord] {
        let topics = try await roadmap(bookID: book.id)
        guard !topics.isEmpty else { return [] }
        var meta: [OfficialWordMeta] = []
        for start in stride(from: 0, to: topics.count, by: 10) {
            let end = min(start + 10, topics.count)
            meta.append(contentsOf: try await wordMeta(Array(topics[start..<end])))
        }
        let byTopic = Dictionary(uniqueKeysWithValues: meta.map { ($0.key.topicID, $0) })
        return topics.compactMap { topic in
            guard let item = byTopic[topic.topicID] else { return nil }
            return VocabularyWord(text: item.word, meaning: item.meaning,
                                  example: nil, topicID: item.key.topicID,
                                  audioUS: mediaURL(item.accentUSAAudio))
        }
    }

    private func firstNonEmpty(_ values: String?...) -> String? {
        for value in values {
            if let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return value }
        }
        return nil
    }

    private func mediaURL(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        if value.hasPrefix("http://") || value.hasPrefix("https://") { return value }
        return "https://7n.bczcdn.com" + (value.hasPrefix("/") ? value : "/" + value)
    }
}
