import Foundation
import os

/// A single ordered writer for immutable snapshots. State and training writes,
/// synchronous saves (including receipts) and profile reloads share this lane.
enum PracticeWrites {
    private static let lane = DispatchQueue(label: "vocabulary.practice.writes", qos: .userInitiated)

    // Replace only snapshots which have not started writing. Every queued
    // block retains its place relative to flush, synchronous receipts and reloads.
    private static let pending = OSAllocatedUnfairLock(initialState: [URL: UUID]())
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
            let ticket = UUID()
            pending.withLock { $0[url] = ticket }
            lane.async {
                let current = pending.withLock { requests -> Bool in
                    guard requests[url] == ticket else { return false }
                    requests[url] = nil
                    return true
                }
                guard current else { return }
                do { try write() }
                catch { Task { @MainActor in onFailure() } }
            }
        } else {
            try lane.sync(execute: write)
        }
    }
}
