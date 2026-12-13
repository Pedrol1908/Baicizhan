import Foundation

struct OfficialBook: Identifiable, Equatable, Sendable {
    let id: Int32
    let name: String
    let totalWords: Int?
    let groupCount: Int
    let bookFlag: Int
    let image: String?
    let desc: String?

    /// Allow the English and Chinese names of the two exams to find the same books.
    private static func searchKey(_ text: String) -> String {
        let normalized = text.folding(options: [.caseInsensitive, .widthInsensitive],
                                      locale: Locale(identifier: "en_US_POSIX"))
        let compact = normalized.filter { !$0.isWhitespace && !"-–_".contains($0) }
        return compact.replacingOccurrences(of: "cet4", with: "四级")
            .replacingOccurrences(of: "cet6", with: "六级")
            .replacingOccurrences(of: "英语4级", with: "英语四级")
            .replacingOccurrences(of: "英语6级", with: "英语六级")
    }

    static func search(_ books: [Self], query: String, current: Int32?, shelf: [AccountBookProgress]?) -> [Self] {
        let keyword = searchKey(query)
        let ids = Set((shelf ?? []).map(\.id))
        var active: [Self] = []
        var saved: [Self] = []
        var others: [Self] = []
        for book in books {
            if !keyword.isEmpty && !searchKey(book.name).contains(keyword) { continue }
            if book.id == current { active.append(book) }
            else if ids.contains(book.id) { saved.append(book) }
            else { others.append(book) }
        }
        return active + saved + others
    }
}

/// One entry of UserPlansBundle.library, keyed by SelectBookPlanInfo.book_id.
struct AccountBookProgress: Identifiable, Equatable, Sendable {
    let id: Int32
    let learned: Int?

    func remaining(total: Int?) -> Int? {
        guard let total, let learned, learned >= 0, total >= learned else { return nil }
        return total - learned
    }
}

struct OfficialRoadmapTopic: Equatable, Sendable {
    let topicID: Int32
    let wordLevelID: Int32
    let tagID: Int32
}

/// The V2 card contains references, not complete definitions or a choose flag.
struct OfficialSimilarWord: Equatable, Sendable {
    let topicID: Int32
    let wordLevelID: Int32
    let word: String
}

struct OfficialWordMeta: Equatable, Sendable {
    let key: OfficialRoadmapTopic
    let word: String
    let meaning: String
    let accentUSAAudio: String?

    func wordCard(resource: OfficialWordResource? = nil) -> VocabularyWord {
        let card = resource?.topicID == key.topicID ? resource : nil
        let definition = card?.meaning.isEmpty == false ? card?.meaning : nil
        return VocabularyWord(
            text: card?.word ?? word, meaning: definition ?? meaning, example: card?.sentence,
            topicID: key.topicID, phoneticUS: card?.phoneticUS, phoneticUK: card?.phoneticUK,
            audioUS: card?.audioUS ?? OfficialLibraryService.mediaURL(accentUSAAudio),
            audioUK: card?.audioUK, exampleTranslation: card?.sentenceTranslation,
            imageURL: card?.imageURL, sentenceAudioURL: card?.sentenceAudioURL
        )
    }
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
    var similarWords: [OfficialSimilarWord] = []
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

    private func responseList(_ reply: PlanValue) throws -> [PlanValue] {
        let root = responseObject(reply)
        guard let rows = root.listValue ?? root.optionalField(1)?.listValue else {
            throw PlanError.invalidData
        }
        return rows
    }

    func books() async throws -> [OfficialBook] {
        let reply = try await read(.booksInfo)
        let rows = try responseObject(reply).field(1).items
        var seen = Set<Int32>()
        return rows.compactMap { row -> OfficialBook? in
            guard let id = row.optionalField(1)?.int32Value, id > 0,
                  let name = row.optionalField(2)?.textValue,
                  !name.isEmpty, seen.insert(id).inserted else { return nil }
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
        var seen = Set<Int32>()
        return try responseList(reply).compactMap { row -> OfficialRoadmapTopic? in
            // Some app builds serialize the roadmap as [i32]; newer builds use
            // UserRoadMapElementV2 objects. Accept both.
            if let topic = row.int32Value {
                guard topic > 0, seen.insert(topic).inserted else { return nil }
                return OfficialRoadmapTopic(topicID: topic, wordLevelID: 0, tagID: 0)
            }
            guard let topic = row.optionalField(1)?.int32Value, topic > 0,
                  seen.insert(topic).inserted else { return nil }
            return OfficialRoadmapTopic(topicID: topic,
                                        wordLevelID: row.optionalField(2)?.int32Value ?? 0,
                                        tagID: row.optionalField(3)?.int32Value ?? 0)
        }
    }

    func wordMeta(_ keys: [OfficialRoadmapTopic]) async throws -> [OfficialWordMeta] {
        var seen = Set<Int32>()
        let unique = keys.filter { $0.topicID > 0 && seen.insert($0.topicID).inserted }
        var output: [OfficialWordMeta] = []
        for start in stride(from: 0, to: unique.count, by: 10) {
            try Task.checkCancellation()
            let page = unique[start..<min(start + 10, unique.count)]
            let reply = try await read(.wordMeta(page.map {
                PlanTopicKey(topicID: $0.topicID, wordLevelID: $0.wordLevelID, tagID: $0.tagID)
            }))
            let requested = Set(page.map(\.topicID))
            var byTopic: [Int32: OfficialWordMeta] = [:]
            for row in try responseList(reply) {
                guard let key = row.optionalField(1), let topic = key.optionalField(1)?.int32Value,
                      requested.contains(topic), byTopic[topic] == nil,
                      let word = row.optionalField(2)?.textValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let meaning = row.optionalField(3)?.textValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !word.isEmpty, !meaning.isEmpty else { continue }
                byTopic[topic] = OfficialWordMeta(
                    key: OfficialRoadmapTopic(topicID: topic,
                                              wordLevelID: key.optionalField(2)?.int32Value ?? 0,
                                              tagID: key.optionalField(3)?.int32Value ?? 0),
                    word: word, meaning: meaning, accentUSAAudio: row.optionalField(4)?.textValue
                )
            }
            output.append(contentsOf: page.compactMap { byTopic[$0.topicID] })
        }
        return output
    }

    /// Reads one complete official word card. The result is best-effort: a
    /// word-list page still works when media or a sentence is absent.
    func resource(for key: OfficialRoadmapTopic, fallbackWord: String? = nil) async throws -> OfficialWordResource? {
        let reply = try await read(.topicResource(PlanTopicKey(topicID: key.topicID, wordLevelID: key.wordLevelID, tagID: key.tagID)))
        let root = responseObject(reply)
        let dict = root.optionalField(2)
        let basic = dict?.optionalField(1)
        if let topic = basic?.optionalField(1)?.int32Value, topic > 0, topic != key.topicID { return nil }
        let rawWord = basic?.optionalField(2)?.textValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let word = rawWord.isEmpty ? (fallbackWord ?? "") : rawWord
        guard !word.isEmpty else { return nil }

        // TopicResourceV2.similar_words is a sibling of dict and media.
        var seenIDs: Set<Int32> = [key.topicID]
        var seenWords = Set([VocabularyWord.normalized(word)])
        let similarWords = (root.optionalField(5)?.listValue ?? []).compactMap { row -> OfficialSimilarWord? in
            guard let topic = row.optionalField(1)?.int32Value, topic > 0, !seenIDs.contains(topic),
                  let name = row.optionalField(3)?.textValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, seenWords.insert(VocabularyWord.normalized(name)).inserted else { return nil }
            seenIDs.insert(topic)
            return OfficialSimilarWord(topicID: topic, wordLevelID: row.optionalField(2)?.int32Value ?? 0, word: name)
        }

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
            meaning: meaning,
            phoneticUS: basic?.optionalField(3)?.textValue,
            phoneticUK: basic?.optionalField(4)?.textValue,
            audioUS: Self.mediaURL(audioUS), audioUK: Self.mediaURL(basic?.optionalField(6)?.textValue),
            imageURL: Self.mediaURL(image), sentence: sentenceText,
            sentenceTranslation: sentenceTranslation, sentenceAudioURL: Self.mediaURL(sentenceAudio),
            similarWords: similarWords
        )
    }

    func words(for book: OfficialBook) async throws -> [VocabularyWord] {
        let topics = try await roadmap(bookID: book.id)
        let metadata = try await wordMeta(topics)
        guard metadata.count == topics.count else { throw PlanError.invalidData }
        return metadata.map { $0.wordCard() }
    }

    private func firstNonEmpty(_ values: String?...) -> String? {
        for value in values {
            if let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return value }
        }
        return nil
    }

    static func mediaURL(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if value.hasPrefix("//") || URLComponents(string: value)?.scheme != nil {
            return ExamAudioService.mediaURL(value)?.absoluteString
        }
        let path = value.hasPrefix("/") ? value : "/" + value
        return ExamAudioService.mediaURL("https://7n.bczcdn.com" + path)?.absoluteString
    }
}
