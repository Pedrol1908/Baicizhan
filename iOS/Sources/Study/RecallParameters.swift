import Foundation

/// Bounded, chronological calibration. Only the local forecast consumes this model.
struct RecallParameters: Sendable {
    let weights: [Double]
    let factor: Double
    let observations: Int
    let validated: Bool

    static let baseline = RecallParameters(Retention.defaults)

    private init(_ w: [Double], observations: Int = 0, validated: Bool = false) {
        weights = w
        factor = pow(0.9, -1 / w[20]) - 1
        self.observations = observations
        self.validated = validated
    }

    var summary: String {
        if validated { return "个人参数 · \(observations) 次跨日回忆，已通过近期样本验证" }
        return observations < 60 ? "默认参数 · 跨日回忆 \(observations)/60 次" : "默认参数 · 个人参数尚未获得足够验证"
    }

    private struct Trial {
        let date: Date
        let word: Int
        let grade: Int
        let evaluate: Bool
    }

    static func fit(_ histories: [UUID: [(Date, Int)]]) -> Self {
        var trials = [Trial]()
        for (i, id) in histories.keys.sorted(by: { $0.uuidString < $1.uuidString }).enumerated() {
            guard let rows = histories[id], rows.count > 1 else { continue }
            var last: Date?
            for (date, grade) in rows {
                let eligible = last.map { date.timeIntervalSince($0) >= 86400 } ?? false
                trials.append(Trial(date: date, word: i, grade: grade, evaluate: eligible))
                last = date
            }
        }
        // Cap CPU work. Keep whole word histories so the first state is known.
        if trials.count > 16000 {
            let active = Set(trials.sorted { $0.date > $1.date }.prefix(3000).map(\.word))
            trials.removeAll { !active.contains($0.word) }
        }
        trials.sort { $0.date == $1.date ? $0.word < $1.word : $0.date < $1.date }
        let observed = trials.filter(\.evaluate)
        let n = observed.count
        let fallback = Self(Retention.defaults, observations: n)
        guard n >= 60 else { return fallback }
        let split = observed[4 * n / 5].date
        let training = observed.prefix { $0.date < split }
        let failures = training.filter { $0.grade == 1 }.count
        guard training.count >= 40, failures >= 6, training.count - failures >= 6 else { return fallback }

        // Prequential log loss. Observe each answer only after scoring its prediction.
        func loss(_ parameters: Self) -> (train: Double, check: Double) {
            var state = [Int: Retention]()
            var train = 0.0, check = 0.0
            for t in trials {
                if var model = state[t.word] {
                    if t.evaluate {
                        let p = min(0.99999, max(0.00001, model.probability(at: t.date)))
                        let score = -log(t.grade == 1 ? 1 - p : p)
                        if t.date < split { train += score } else { check += score }
                    }
                    model.observe(grade: t.grade, at: t.date)
                    state[t.word] = model
                } else {
                    state[t.word] = Retention(grade: t.grade, at: t.date, parameters: parameters)
                }
            }
            return (train, check)
        }

        // Common initial-stability scale preserves grade ordering. Fit success gain,
        // lapse stability and decay separately with a prior towards FSRS-6 defaults.
        let original = loss(fallback)
        var best = fallback
        var bestLoss = original.train
        var prior = 0.0
        for indices in [[0,1,2,3], [8], [11], [20]] {
            var next = best
            var nextPrior = prior
            for scale in [0.5, 0.75, 1.25, 1.7] {
                if Task.isCancelled { return fallback }
                var w = best.weights
                for i in indices { w[i] = i == 8 ? w[i] + log(scale) : w[i] * scale }
                let model = Self(w, observations: n, validated: true)
                let penalty = prior + 1.5 * pow(log(scale), 2)
                let score = loss(model).train + penalty
                if score < bestLoss {
                    bestLoss = score
                    next = model
                    nextPrior = penalty
                }
            }
            best = next
            prior = nextPrior
        }
        guard best.validated, loss(best).check < original.check * 0.995 else { return fallback }
        return best
    }
}
