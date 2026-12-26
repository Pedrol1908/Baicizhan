import Foundation
import os

/// A single ordered writer for immutable snapshots. State and training writes,
/// synchronous saves (including receipts) and profile reloads share this lane.
enum PracticeWrites {
    private static let lane = DispatchQueue(label: "vocabulary.practice.writes", qos: .utility)

    // Replace only snapshots which have not started writing. Every queued
    // block retains its place relative to flush, synchronous receipts and reloads.
    private static let pending = OSAllocatedUnfairLock(initialState: [URL: UUID]())
    static func flush() { lane.sync {} }

    static func save<Value: Encodable & Sendable>(
        _ snapshot: Value, to url: URL, background: Bool,
        onFailure: @escaping @MainActor @Sendable () -> Void
    ) throws {
        try saveData(to: url, background: background, encode: {
            try JSONEncoder().encode(snapshot)
        }, onFailure: onFailure)
    }

    static func saveData(
        to url: URL, background: Bool,
        encode: @escaping @Sendable () throws -> Data,
        onFailure: @escaping @MainActor @Sendable () -> Void
    ) throws {
        let write: @Sendable () throws -> Void = {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try encode().write(to: url, options: .atomic)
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

/// Scoped to a single store and a sequence of round-only edits. All writes
/// stay complete, atomic JSON files. No journal replay or extra sidecar files.
/// The one cached value is immutable, and NSCache is thread-safe and purgeable.
final class RoundArchive: @unchecked Sendable {
    private let base: StudyState
    let id: UUID
    private let encoded = NSCache<NSString, NSData>()
    private static let limit = 8 * 1024 * 1024

    init?(_ state: StudyState) {
        guard let id = state.round?.id else { return nil }
        self.id = id
        base = state.excludingCurrentRound()
        encoded.countLimit = 1
        encoded.totalCostLimit = Self.limit
    }

    func encode(_ round: StudyRound) throws -> Data {
        guard id == round.id else { throw CocoaError(.coderInvalidValue) }
        let data: Data
        if let saved = encoded.object(forKey: "base") {
            data = saved as Data
        } else {
            data = try JSONEncoder().encode(base)
            if data.count <= Self.limit {
                encoded.setObject(data as NSData, forKey: "base", cost: data.count)
            }
        }
        // Join only the outer JSON delimiters. Strings, escaping, dates and
        // nested objects all go through exactly the same Foundation encoder.
        guard data.first == 123, data.last == 125, data.count > 2 else { throw CocoaError(.coderInvalidValue) }
        let active = try JSONEncoder().encode(round)
        var result = Data(capacity: data.count + active.count + 10)
        result.append(contentsOf: data.dropLast())
        result.append(contentsOf: ",\"round\":".utf8)
        result.append(active)
        result.append(125)
        return result
    }
}
