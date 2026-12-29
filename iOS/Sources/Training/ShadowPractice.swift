@preconcurrency import AVFoundation
@preconcurrency import Speech
import SwiftUI
import Combine

struct VoiceSegment: Sendable {
    let word: String
    let start, length, confidence: Double
}

struct VoiceScore {
    let match: TranscriptCheck
    let pronunciation: Int
    let fluency: Int?
    let stress: Int?
    let highlights: [String]

    init(reference: String, actual: String, parts: [VoiceSegment], energy: [VoiceLevel]) {
        let check = TranscriptCheck(reference, actual)
        match = check
        let confidence = parts.map(\.confidence).filter { $0 > 0 }
        let average = confidence.reduce(0, +) / Double(max(1, confidence.count))
        pronunciation = confidence.isEmpty ? check.accuracy :
            min(100, Int(Double(check.accuracy) * (0.7 + 0.3 * average)))
        let spans = parts.filter { $0.length > 0 && $0.length.isFinite && $0.start.isFinite }
        if let first = spans.first, let last = spans.last, spans.count > 1 {
            let seconds = max(0.1, last.start + last.length - first.start)
            let rate = Double(spans.count) * 60 / seconds
            let gaps = zip(spans, spans.dropFirst()).reduce(0.0) { total, pair in
                total + max(0, pair.1.start - pair.0.start - pair.0.length - 0.35)
            }
            let pace = min(1, rate / 95, 195 / rate)
            fluency = Int(100 * max(0, 1 - gaps / seconds) * pace)
        } else { fluency = nil }
        let light: Set<String> = ["a","the","an","to","of","for","and","as","or","in","at","by","is","are","was",
                                  "were","that","on","their","his","her","it","its","this","they","from","with"]
        var weak = [Double](), strong = [Double]()
        var focus = [(String, Double)]()
        for span in spans {
            let levels = energy.filter { $0.time >= span.start && $0.time < span.start + span.length }
            guard let peak = levels.map(\.rms).max(), peak > 0.0001 else { continue }
            if light.contains(span.word.lowercased()) { weak.append(peak) }
            else {
                strong.append(peak)
                focus.append((span.word, peak))
            }
        }
        highlights = focus.sorted { $0.1 > $1.1 }.prefix(3).map { $0.0 }
        if !weak.isEmpty && !strong.isEmpty {
            let ratio = (strong.reduce(0, +) / Double(strong.count)) / (weak.reduce(0, +) / Double(weak.count))
            stress = Int(min(100, ratio * 70))
        } else { stress = nil }
    }
}

struct VoiceLevel: Sendable {
    let time: Double
    let rms: Double
}

// The input tap runs on a Core Audio thread. Keep UI state off that thread.
// Store only the amplitude envelope in memory, never the recorded audio.
private final class VoiceInput: @unchecked Sendable {
    let request = SFSpeechAudioBufferRecognitionRequest()
    private let lock = NSLock()
    private var levels = [VoiceLevel]()
    private var length = 0.0

    func attach(_ node: AVAudioInputNode, format: AVAudioFormat) {
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            request.append(buffer)
            let frames = Int(buffer.frameLength)
            guard let samples = buffer.floatChannelData?[0], frames > 0 else { return }
            var sum = 0.0
            for i in 0..<frames { sum += Double(samples[i]) * Double(samples[i]) }
            let rms = sqrt(sum / Double(frames))
            lock.lock()
            levels.append(VoiceLevel(time: length, rms: rms))
            length += Double(frames) / buffer.format.sampleRate
            lock.unlock()
        }
    }

    func currentLevel() -> VoiceLevel? {
        lock.lock()
        defer { lock.unlock() }
        return levels.last
    }

    func envelope() -> [VoiceLevel] {
        lock.lock()
        defer { lock.unlock() }
        return levels
    }

    func recognize(_ recognizer: SFSpeechRecognizer,
                   receive: @escaping @MainActor @Sendable (String, [VoiceSegment], Bool, Bool) -> Void) -> SFSpeechRecognitionTask {
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.taskHint = .dictation
        return recognizer.recognitionTask(with: request) { result, error in
            let transcript = result?.bestTranscription
            let text = transcript?.formattedString ?? ""
            let words = transcript?.segments.map {
                VoiceSegment(word: $0.substring, start: $0.timestamp, length: $0.duration, confidence: Double($0.confidence))
            } ?? []
            let final = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor in receive(text, words, final, failed) }
        }
    }
}

@MainActor @Observable
private final class VoiceCoach {
    var text = ""
    var score: VoiceScore?
    var message: String?
    var active = false
    var recording = false
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var engine: AVAudioEngine?
    private var input: VoiceInput?
    private var task: SFSpeechRecognitionTask?
    private var timer: Task<Void, Never>?
    private var current: UUID?
    private var parts: [VoiceSegment] = []
    private var reference = ""
    private var completed: (() -> Void)?
    private var ownsSession = false

    var latestLevel: VoiceLevel? { input?.currentLevel() }

    func start(_ reference: String, completed: @escaping () -> Void) async {
        guard !active else { return }
        clear()
        WordSpeech.shared.stop()
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            message = "此设备暂不支持本机美式英语识别。请检查英语听写与语言资源，仍可播放示范。"
            return
        }
        let id = UUID()
        current = id
        active = true
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning: status == .authorized) }
        }
        guard current == id else { return }
        guard speech else { fail("请在系统设置中允许语音识别。"); return }
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard current == id else { return }
        guard !Task.isCancelled else { cancel(); return }
        guard allowed else { fail("请在系统设置中允许麦克风。"); return }
        guard recognizer.isAvailable else { fail("英语识别暂不可用，请稍后重试。"); return }
        self.reference = reference
        self.completed = completed
        WordSpeech.shared.yieldSession()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .mixWithOthers])
            try session.setActive(true)
            ownsSession = true
            let engine = AVAudioEngine()
            let input = VoiceInput()
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { fail("未检测到可用的麦克风。"); return }
            self.input = input
            task = input.recognize(recognizer) { [weak self] transcript, words, final, failed in
                guard let self, self.current == id else { return }
                if !transcript.isEmpty { self.text = transcript; self.parts = words }
                if final { self.evaluate() }
                else if failed { self.fail("本机识别中断，请确认已下载英语听写资源并重试。") }
            }
            input.attach(node, format: format)
            self.engine = engine
            engine.prepare()
            try engine.start()
            recording = true
            timer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(45)) } catch { return }
                if self?.current == id { self?.finish() }
            }
        } catch { fail("无法启动录音，请检查麦克风和音频设备。") }
    }

    func finish() {
        guard recording, let id = current else { return }
        stopCapture()
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            if self?.current == id { self?.evaluate() }
        }
    }
    private func stopCapture() {
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            input?.request.endAudio()
            self.engine = nil
        }
        recording = false
        if ownsSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            ownsSession = false
        }
    }
    private func evaluate() {
        guard current != nil, !text.isEmpty else { fail("没听清英文，请靠近麦克风再试一次。"); return }
        let result = VoiceScore(reference: reference, actual: text, parts: parts, energy: input?.envelope() ?? [])
        let callback = completed
        cancel()
        score = result
        callback?()
    }
    private func fail(_ note: String) { cancel(); message = note }
    func cancel() {
        current = nil
        timer?.cancel()
        timer = nil
        stopCapture()
        task?.cancel()
        task = nil
        input = nil
        completed = nil
        active = false
    }
    func clear() { cancel(); text = ""; score = nil; message = nil; parts = [] }
}

struct ShadowPractice: View {
    let lines: [StudyReading.Line]
    let journal: TrainingJournal
    @State private var coach = VoiceCoach()
    @State private var index = 0
    @Environment(\.scenePhase) private var phase
    @Environment(\.pocketFull) private var handheld
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pocketQuickSettings) private var settings
    @Environment(\.pocketInk) private var ink
    @State private var startRequest: UUID?

    var body: some View {
        List {
            if lines.indices.contains(index) {
                let current = lines[index]
                Section {
                    if handheld {
                        PocketDrillArt(icon: .microphone, title: coach.recording ? "正在录音" : "跟读录音机",
                                       hint: coach.recording ? "蓝键停止并评分" : "左右换句 · 发音键示范 · 蓝键跟读")
                        if coach.recording {
                            TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                                meter(coach.latestLevel)
                            }
                        }
                    }
                    Text(current.en).font(.system(.title3, design: .serif)).lineSpacing(5)
                    Text(current.zh).foregroundStyle(.secondary)
                    Button("播放示范", systemImage: "speaker.wave.2") {
                        WordSpeech.shared.say(current.en)
                    }.disabled(coach.active)
                    if coach.recording {
                        Button("结束并评分", systemImage: "stop.circle.fill") { coach.finish() }.tint(.red)
                    } else if coach.active {
                        ProgressView("正在准备或识别…")
                        Button("取消") { coach.cancel() }
                    } else {
                        Button("开始跟读", systemImage: "mic.fill") {
                            begin()
                        }
                    }
                    if let message = coach.message { Text(message).foregroundStyle(.secondary) }
                } header: { Text("跟读第 \(index + 1) / \(lines.count) 句") }
                footer: { Text("仅使用设备上的英语识别，最多录制 45 秒，不保存录音。") }
                if !coach.text.isEmpty {
                    Section("识别结果") { Text(coach.text) }
                }
                if let score = coach.score {
                    Section {
                        LabeledContent("发音清晰度", value: "\(score.pronunciation) / 100")
                        LabeledContent("流畅度", value: score.fluency.map { "\($0) / 100" } ?? "时长信息不足")
                        LabeledContent("句子重音", value: score.stress.map { "\($0) / 100" } ?? "音量样本不足")
                        if !score.highlights.isEmpty { Text("较突出的实词  " + score.highlights.joined(separator: " · ")) }
                        TranscriptFeedback(result: score.match)
                    } header: { Text("跟读估分") }
                    footer: { Text("依据识别吻合度、置信度、语速停顿和实词与虚词间的音量差估算。无法判断每个音素是否准确。") }
                }
                Button(index + 1 < lines.count ? "下一句" : "从头开始") {
                    change(1)
                }.disabled(coach.active)
            }
        }
        .navigationTitle("跟读评分")
        .arcadeControls(handle)
        .onChange(of: phase) { _, next in
            if next == .background || (next != .active && coach.recording) { stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            if coach.recording { coach.cancel() }
        }
        .onDisappear { stop() }
    }

    private func meter(_ level: VoiceLevel?) -> some View {
        let value = level?.rms ?? 0
        let filled = value.isFinite ? Int(min(16, sqrt(max(0, value)) * 40)) : 0
        return HStack(spacing: 3) {
            ForEach(0..<16, id: \.self) { i in
                Rectangle().fill(ink.opacity(i < filled ? 1 : 0.14))
                    .frame(height: 12)
            }
            Text(ListeningLoop.timeLabel(level?.time ?? 0) + " / 0:45")
                .font(.caption.monospacedDigit()).fixedSize()
        }.accessibilityElement(children: .combine)
            .accessibilityLabel("录音中，音量 \(filled) 格")
    }

    // Neither mounting, changing lines nor playing the example can request permission.
    private func begin() {
        guard startRequest == nil, !coach.active, lines.indices.contains(index), phase == .active else { return }
        let id = UUID(), reference = lines[index].en
        startRequest = id
        Task { @MainActor in
            guard startRequest == id else { return }
            defer { if startRequest == id { startRequest = nil } }
            guard phase == .active else { return }
            await coach.start(reference) { journal.log("跟读") }
        }
    }

    private func stop() {
        startRequest = nil
        coach.cancel()
        WordSpeech.shared.stop()
    }

    private func change(_ delta: Int) {
        guard !lines.isEmpty, !coach.active, startRequest == nil else { return }
        WordSpeech.shared.stop()
        coach.clear()
        index = PocketSelection.step(index, by: delta, count: lines.count)
    }

    private func handle(_ key: PocketKey) {
        if key == .back { stop(); dismiss(); return }
        if key == .settings { stop(); settings(); return }
        guard lines.indices.contains(index) else { return }
        switch key {
        case .confirm:
            if coach.recording { coach.finish() } else { begin() }
        case .left, .up: change(-1)
        case .right, .down: change(1)
        case .speak:
            if !coach.active && startRequest == nil { WordSpeech.shared.say(lines[index].en) }
        default: break
        }
    }
}
