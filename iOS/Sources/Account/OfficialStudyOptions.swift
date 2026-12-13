import Foundation

extension OfficialLibraryService {
    /// Resolve the references on each card in order. Reuse official book metadata
    /// and fetch only a bounded number of pages, never one request per option.
    func studyOptions(for words: [VocabularyWord], similar: [Int32: [OfficialSimilarWord]],
                      roadmap: [OfficialRoadmapTopic], cached: [VocabularyWord],
                      style: DistractorStyle, allowFetch: Bool) async throws -> StudyOptionPool {
        let route = Dictionary(roadmap.map { ($0.topicID, $0) }, uniquingKeysWith: { first, _ in first })
        var known: [Int32: VocabularyWord] = [:]
        for word in cached + words {
            if let topic = word.topicID { known[topic] = word }
        }

        var requests: [OfficialRoadmapTopic] = []
        var scheduled = Set(known.keys)
        if style == .confusable {
            // Give each target a first candidate before requesting a second or third.
            for index in 0..<3 {
                for word in words {
                    guard let topic = word.topicID, let refs = similar[topic], refs.indices.contains(index) else { continue }
                    let ref = refs[index]
                    guard requests.count < 30, scheduled.insert(ref.topicID).inserted else { continue }
                    let entry = route[ref.topicID]
                    let level = ref.wordLevelID > 0 ? ref.wordLevelID : entry?.wordLevelID ?? 0
                    let tag = entry?.wordLevelID == level ? entry?.tagID ?? 0 : 0
                    requests.append(OfficialRoadmapTopic(topicID: ref.topicID, wordLevelID: level, tagID: tag))
                }
            }
        }

        // Always leave room for one page from this book when the local pool is small.
        // The random mode never adds out-of-book similar references to the draw.
        if known.count < 20 {
            let more = roadmap.filter { !scheduled.contains($0.topicID) }.shuffled()
            requests.append(contentsOf: more.prefix(10))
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
