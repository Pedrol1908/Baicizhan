import Foundation

/// A single ordered writer for immutable snapshots. State and training writes,
/// synchronous saves (including receipts) and profile reloads share this lane.
enum PracticeWrites {
    private static let lane = DispatchQueue(label: "vocabulary.practice.writes", qos: .userInitiated)

    static func flush() { lane.sync {} }

    static func save<Value: Encodable & Sendable>(
        _ snapshot: Value, to url: URL, background: Bool,
        onFailure: @escaping @MainActor @Sendable () -> Void
    ) throws {
        let write: @Sendable () throws -> Void = {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
        }
        if background {
            lane.async {
                do { try write() }
                catch { Task { @MainActor in onFailure() } }
            }
        } else {
            try lane.sync(execute: write)
        }
    }
}
