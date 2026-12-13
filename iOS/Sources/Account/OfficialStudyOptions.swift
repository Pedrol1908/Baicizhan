import Foundation

extension OfficialLibraryService {
    /// Resolve references on each card. Reuse official book metadata
    /// and fetch only a bounded number of pages, never one request per option.
    func studyOptions(for words: [VocabularyWord], similar: [Int32: [OfficialSimilarWord]],
                      roadmap: [OfficialRoadmapTopic], cached: [VocabularyWord],
                      style: DistractorStyle, allowFetch: Bool,
                      recentTopics: Set<Int32> = []) async throws -> StudyOptionPool {
        let route = Dictionary(roadmap.map { ($0.topicID, $0) }, uniquingKeysWith: { first, _ in first })
        var known: [Int32: VocabularyWord] = [:]
        for word in cached + words {
            if let topic = word.topicID { known[topic] = word }
        }

        var requests: [OfficialRoadmapTopic] = []
        var scheduled = Set(known.keys)
        let budget = min(40, max(20, 3 * words.count + 10))
        if style == .confusable {
            // Rotate longer lists. Resolving only the first three entries made
            // the same translations reappear every time the word was reviewed.
            let queues = words.compactMap { word -> [OfficialSimilarWord]? in
                guard let topic = word.topicID, let refs = similar[topic] else { return nil }
                let shuffled = refs.shuffled()
                return shuffled.filter { !recentTopics.contains($0.topicID) } +
                    shuffled.filter { recentTopics.contains($0.topicID) }
            }
            let longest = queues.map(\.count).max() ?? 0
            for index in 0..<longest {
                if requests.count >= budget - 10 { break }
                for refs in queues where refs.indices.contains(index) {
                    let ref = refs[index]
                    guard requests.count < budget - 10, scheduled.insert(ref.topicID).inserted else { continue }
                    let entry = route[ref.topicID]
                    let level = ref.wordLevelID > 0 ? ref.wordLevelID : entry?.wordLevelID ?? 0
                    let tag = entry?.wordLevelID == level ? entry?.tagID ?? 0 : 0
                    requests.append(OfficialRoadmapTopic(topicID: ref.topicID, wordLevelID: level, tagID: tag))
                }
            }
        }

        // Keep sampling the current roadmap even after the local cache reaches
        // twenty words. Spend at most four ten-word pages in total per group.
        let more = roadmap.filter { !scheduled.contains($0.topicID) }.shuffled()
        let fresh = more.filter { !recentTopics.contains($0.topicID) }
        requests.append(contentsOf: fresh.prefix(budget - requests.count))
        if requests.count < budget {
            requests.append(contentsOf: more.filter { recentTopics.contains($0.topicID) }.prefix(budget - requests.count))
        }
        var pool = StudyOptionPool()
        if allowFetch {
            for start in stride(from: 0, to: requests.count, by: 10) {
                try Task.checkCancellation()
                let page = Array(requests[start..<min(start + 10, requests.count)])
                do {
                    for item in try await wordMeta(page) {
                        let card = item.wordCard()
                        known[item.key.topicID] = card
                        if route[item.key.topicID] != nil { pool.supplement.append(card) }
                    }
                } catch let problem as PlanError where [.expired, .changed, .denied].contains(problem) {
                    throw problem
                } catch is CancellationError {
                    throw CancellationError()
                } catch let failure as URLError where failure.code == .cancelled {
                    throw CancellationError()
                } catch {
                    // Optional definitions cannot block the already-open group.
                    try Task.checkCancellation()
                    break
                }
            }
        }
        try Task.checkCancellation()
        for (topic, refs) in similar {
            pool.similar[topic] = refs.map { ref in
                if let match = known[ref.topicID], match.key == VocabularyWord.normalized(ref.word) {
                    return match
                }
                // Still useful on English buttons. A blank definition is never offered in Chinese.
                return VocabularyWord(text: ref.word, meaning: "", topicID: ref.topicID)
            }
        }
        return pool
    }
}
