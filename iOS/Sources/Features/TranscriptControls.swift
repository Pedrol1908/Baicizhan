import AVFoundation
import Speech
import SwiftUI
import UniformTypeIdentifiers

/// Exports only the selected span and requires the on-device English model.
/// A failed local request never falls back to remote speech recognition.
@MainActor
private enum LocalTranscription {
    static func run(_ url: URL, start: Double, end: Double, duration: Double) async throws -> [ListeningLine] {
        typealias Issue = ListeningTranscript.Issue
        guard url.isFileURL || (url.scheme?.lowercased() == "https" && url.user == nil && url.password == nil),
              duration.isFinite, start.isFinite, end.isFinite, start >= 0, end <= duration,
              end - start >= 0.5, end - start <= 45.01 else { throw Issue.clip }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.supportsOnDeviceRecognition else { throw Issue.model }
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard permission == .authorized else { throw Issue.access }
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: file) }
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw Issue.clip }
        exporter.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                         end: CMTime(seconds: end, preferredTimescale: 600))
        do { try await exporter.export(to: file, as: .m4a) }
        catch { throw Issue.clip }
        try Task.checkCancellation()
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        let (results, continuation) = AsyncThrowingStream<[TimedToken], Error>.makeStream()
        let task = recognizer.recognitionTask(with: request) { result, error in
            if let result, result.isFinal {
                var tokens = [TimedToken]()
                for segment in result.bestTranscription.segments where segment.duration > 0 {
                    let lower = max(tokens.last?.end ?? start, start + segment.timestamp)
                    let upper = min(end, start + segment.timestamp + segment.duration)
                    if upper > lower { tokens.append(TimedToken(word: segment.substring, start: lower, end: upper)) }
                }
                continuation.yield(tokens)
                continuation.finish()
            } else if error != nil { continuation.finish(throwing: Issue.recognition) }
        }
        let timer = Task {
            do { try await Task.sleep(for: .seconds(75)) } catch { return }
            continuation.finish(throwing: Issue.recognition)
        }
        defer { timer.cancel(); task.cancel() }
        for try await tokens in results {
            try Task.checkCancellation()
            return try ListeningTranscript.lines(tokens, duration: duration)
        }
        throw Issue.recognition
    }
}

struct TranscriptControls: View {
    let playback: ListeningPlayback
    let url: URL
    @State private var importing = false
    @State private var lines = [ListeningLine]()
    @State private var source = ""
    @State private var error: String?
    @State private var showText = true
    @State private var request: UUID?
    @State private var operation: Task<Void,Never>?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Section {
            if request == nil {
                Button("从当前处识别最多 45 秒", systemImage: "waveform.badge.magnifyingglass") { recognize() }
                    .disabled(!playback.ready)
                Button("导入字幕或逐词时间", systemImage: "text.bubble") {
                    playback.stop()
                    importing = true
                }.disabled(!playback.ready)
            } else {
                HStack {
                    ProgressView("本机识别中…")
                    Spacer()
                    Button("取消") { cancel() }
                }
            }
            if let error { Text(error).foregroundStyle(.secondary) }
            if !lines.isEmpty {
                Toggle("显示原文与发音提示", isOn: $showText)
                Text(source).font(.footnote).foregroundStyle(.secondary)
                if showText { CurrentLine(playback: playback, lines: lines) }
            }
        } header: { Text("逐句精听") }
        footer: {
            Text("选择一句即可用上方 A–B 控件循环。识别限本机英语模型，选定 A–B 时从 A 开始。可导入 UTF-8 的 SRT、WebVTT 或逐词 JSON 数组，字段为 word、start、end，时间以秒计。发音提示是听辨线索。")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            do {
                let file = try result.get()
                let scoped = file.startAccessingSecurityScopedResource()
                defer { if scoped { file.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: 2_097_153) ?? Data()
                let items = try ListeningTranscript.parse(data, duration: playback.duration)
                lines = items
                source = items.first?.estimated == true ? "导入句级字幕 · 逐词位置估算" : "导入逐词时间戳"
                error = nil
            } catch { self.error = error.localizedDescription }
        }
        .onDisappear { cancel() }
        .onChange(of: phase) { _, value in if value == .background { cancel() } }
        if !lines.isEmpty {
            Section("点选句子循环播放") {
                ForEach(lines) { line in
                    Button {
                        error = playback.playLine(line) ? nil : "句子过短或超出音轨范围"
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(ListeningLoop.timeLabel(line.start, tenths: true) + " – " + ListeningLoop.timeLabel(line.end, tenths: true))
                                .font(.caption.monospacedDigit())
                            if showText {
                                Text(line.text).foregroundStyle(.primary)
                                ForEach(line.hints, id: \.self) { hint in
                                    Text(hint).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func cancel() {
        request = nil
        operation?.cancel()
        operation = nil
    }

    private func recognize() {
        cancel()
        playback.stop()
        let id = UUID()
        request = id
        error = nil
        let start = playback.loop.a ?? playback.elapsed
        let end = min(playback.loop.b ?? playback.duration, start + 45)
        operation = Task {
            defer { if request == id { request = nil; operation = nil } }
            do {
                let clip = try await LocalTranscription.run(url, start: start, end: end, duration: playback.duration)
                guard !Task.isCancelled, request == id else { return }
                lines = clip
                source = "本机识别 · 使用识别时间戳，内容可能有误"
            } catch {
                if !Task.isCancelled && request == id { self.error = error.localizedDescription }
            }
        }
    }
}

private struct CurrentLine: View {
    let playback: ListeningPlayback
    let lines: [ListeningLine]
    @Environment(\.studyAppearance) private var theme

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.08, paused: !playback.playing)) { _ in
            let seconds = playback.elapsed
            if let line = lines.first(where: { $0.end > seconds && $0.start <= seconds }) {
                Text(mark(line, at: seconds)).font(.title3).lineSpacing(5)
            } else { Text("播放到字幕时间后逐词高亮").foregroundStyle(.secondary) }
        }
    }

    private func mark(_ line: ListeningLine, at seconds: Double) -> AttributedString {
        var value = AttributedString()
        let active = line.active(at: seconds)
        for (index, token) in line.tokens.enumerated() {
            var part = AttributedString(token.word)
            if active == index {
                part.foregroundColor = theme.emphasis
                part.backgroundColor = theme.accent.opacity(0.14)
            }
            value.append(part)
            value.append(AttributedString(" "))
        }
        return value
    }
}

struct LocalListening: View {
    @State private var picking = false
    @State private var audio: URL?
    @State private var scoped = false
    @State private var error: String?

    var body: some View {
        Group {
            if let audio {
                ListeningPlayer(url: audio, title: audio.lastPathComponent, autoplay: false)
            } else {
                List {
                    Button("打开本机音频", systemImage: "folder") { picking = true }
                    Text("选择自己有权使用的听力文件，可导入配套字幕或在本机分段识别。退出精听后释放文件。")
                    if let error { Text(error).foregroundStyle(.secondary) }
                }.navigationTitle("本机逐句精听")
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { result in
            do {
                let url = try result.get()
                scoped = url.startAccessingSecurityScopedResource()
                audio = url
            } catch { self.error = error.localizedDescription }
        }
        .onDisappear {
            if scoped { audio?.stopAccessingSecurityScopedResource(); scoped = false }
        }
    }
}