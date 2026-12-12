import Foundation

struct ListeningLoop: Equatable {
    enum Marker: String { case start = "A", end = "B" }
    enum Limit: Int, CaseIterable, Identifiable {
        case continuous = 0, three = 3, five = 5, ten = 10
        var id: Self { self }
        var label: String { self == .continuous ? "连续" : "\(rawValue) 次" }
    }

    private(set) var a: Double?
    private(set) var b: Double?
    private(set) var completed = 0
    private(set) var limit = Limit.continuous

    var finished: Bool { limit != .continuous && completed >= limit.rawValue }

    var segment: ClosedRange<Double>? {
        guard let a, let b, b > a else { return nil }
        return a...b
    }

    mutating func setLimit(_ value: Limit) {
        if value == limit { return }
        limit = value
        completed = 0
    }

    mutating func markStart(at seconds: Double, duration: Double) {
        guard seconds.isFinite, duration.isFinite, seconds >= 0, seconds < duration else { return }
        a = seconds
        b = nil
        completed = 0
    }

    func canEnd(at seconds: Double, duration: Double) -> Bool {
        guard let a else { return false }
        // Markers are displayed in tenths. Never turn a tap at A into a zero-length loop.
        return seconds.isFinite && duration.isFinite && seconds >= a + 0.1 && seconds <= duration
    }

    mutating func markEnd(at seconds: Double, duration: Double) {
        guard canEnd(at: seconds, duration: duration) else { return }
        b = seconds
        completed = 0
    }

    func adjusting(_ marker: Marker, by offset: Double, duration: Double) -> Self? {
        guard let a, let b, duration.isFinite, offset.isFinite else { return nil }
        let start = marker == .start ? max(0, a + offset) : a
        let end = marker == .end ? min(duration, b + offset) : b
        guard start >= 0, end <= duration, end >= start + 0.1, start != a || end != b else { return nil }
        var copy = self
        copy.a = start
        copy.b = end
        copy.completed = 0
        return copy
    }

    mutating func resetCount() { completed = 0 }

    /// Only an actual playback end counts. Setting B, pausing and seeking do not count.
    mutating func reachedEnd() {
        guard segment != nil, !finished, completed < Int.max else { return }
        completed += 1
    }

    func position(for seconds: Double) -> Double {
        guard let a, let b else { return seconds }
        return seconds < a || seconds >= b ? a : seconds
    }

    static func timeLabel(_ seconds: Double, tenths: Bool = false) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int32.max) else { return "–:––" }
        let ticks = tenths ? Int((seconds * 10).rounded()) : Int(seconds) * 10
        let minutes = ticks / 600
        let secondsPart = String(format: "%02d", ticks / 10 % 60)
        return "\(minutes):" + secondsPart + (tenths ? ".\(ticks % 10)" : "")
    }
}
