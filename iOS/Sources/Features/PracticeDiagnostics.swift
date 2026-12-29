import SwiftUI
import Darwin
import QuartzCore

struct ExtraPreferences: View {
    @Environment(\.pocketFull) private var pocket
    @AppStorage("study.autoNext") private var autoNext = false
    @AppStorage("study.holdSeconds") private var holdSeconds = 0.0
    @AppStorage("study.waitSpeech") private var waitSpeech = false
    @AppStorage("study.thumbReach") private var thumbReach = false
    @AppStorage("study.adaptiveTurns") private var adaptiveTurns = false
    @AppStorage("study.focusMode") private var focus = false
    @AppStorage("study.speed") private var speed = 1.0
    @AppStorage("study.repeatCount") private var repeats = 1
    @AppStorage("study.sentenceVoice") private var sentences = false
    @AppStorage("study.missVoice") private var mistake = false
    @AppStorage("study.pairVoice") private var contrast = false
    @AppStorage("study.goodSound") private var good = false
    @AppStorage("study.badSound") private var bad = false
    @AppStorage("study.leftHand") private var left = false
    @AppStorage("study.typeScale") private var scale = 1.0
    @AppStorage("study.dense") private var dense = false
    @AppStorage("study.motionLevel") private var motion = 2

    var body: some View {
        Section {
            Toggle("答对自动进入下一题", isOn: $autoNext).accessibilityIdentifier("practice.autoNext")
            if autoNext {
                Toggle("朗读结束后再切题", isOn: $waitSpeech).accessibilityIdentifier("practice.waitSpeech")
                Toggle("自适应停留", isOn: $adaptiveTurns).accessibilityIdentifier("practice.adaptiveTurns")
                Stepper(holdSeconds == 0 && !adaptiveTurns ? "立即切题" : String(format: adaptiveTurns ? "至少停留 %.1f 秒" : "停留 %.1f 秒", holdSeconds),
                        value: $holdSeconds, in: 0...5, step: 0.1)
            }
            Picker("答题字号", selection: $scale) {
                Text("小").tag(0.9)
                Text("标准").tag(1.0)
                Text("大").tag(1.15)
                Text("特大").tag(1.3)
            }
            Toggle("专注学习", isOn: $focus)
            Toggle("紧凑选项", isOn: $dense)
            Toggle("单手布局", isOn: $thumbReach)
            Toggle("左手操作", isOn: $left)
            Picker("答题动效", selection: $motion) {
                Text("关闭").tag(0)
                Text("轻柔").tag(1)
                Text("标准").tag(2)
            }
        } header: { Text("阅读与切题") }
        footer: { Text("自适应按个人反应速度、提示和订正调整停留时间。倒计时可暂停，打开设置后需手动继续。开启等待朗读后，倒计时与语音都结束才切题，最后一题手动结算。专注模式隐藏状态栏、附图和次要说明。") }
        Section {
            Stepper("单词自动朗读 \(repeats) 次", value: $repeats, in: 1...3)
            Stepper(String(format: "答题语速  %.2f×", speed), value: $speed, in: 0.6...1.4, step: 0.05)
            Toggle("揭晓后朗读例句", isOn: $sentences)
            Toggle("答错朗读正确词", isOn: $mistake)
            Toggle("答错对比朗读两个词", isOn: $contrast)
            if !pocket {
                Toggle("正确音效", isOn: $good)
                Toggle("错误音效", isOn: $bad)
            }
        } header: { Text("声音细节") }
        footer: { Text("自动朗读遵循发音总开关。有误选词时优先对比朗读。音效独立于练习读音。") }
    }
}

@MainActor @Observable
final class PracticeMetrics {
    static let shared = PracticeMetrics()
    private(set) var samples: [Int] = []
    private(set) var frames: [FrameWindow] = []
    @ObservationIgnored private let probe = FrameProbe()
    private(set) var turns: [TurnPhases] = []

    func commit(_ phases: TurnPhases) {
        turns.append(phases)
        if turns.count > 150 { turns.removeFirst(turns.count - 150) }
    }

    func reset() {
        stopSampling()
        samples.removeAll()
        frames.removeAll()
        turns.removeAll()
    }

    func sampleFrames(_ action: PracticeAction, since start: TimeInterval) {
        probe.start(action, since: start) { [weak self] window in
            guard let self else { return }
            frames.append(window)
            if frames.count > 150 { frames.removeFirst(frames.count - 150) }
        }
    }

    func stopSampling() { probe.stop() }
    func finish(since start: TimeInterval) {
        let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        guard ms >= 0 else { return }
        if turns.last?.start == start {
            guard turns.last?.arrival == nil else { return }
            turns[turns.count - 1].arrival = ms
        }
        samples.append(ms)
        if samples.count > 100 { samples.removeFirst() }
        #if DEBUG
        print("PRACTICE_TURN_MS \(ms)")
        #endif
    }

    static func resident() -> Int? {
        var info = mach_task_basic_info()
        var size = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let capacity = Int(size)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &size)
            }
        }
        return result == KERN_SUCCESS ? Int(info.resident_size) : nil
    }
}

struct DiagnosticsSection: View {
    let journal: TrainingJournal
    let cleared: Bool
    @State private var usage = PracticeUsage()
    @State private var memory: Int?
    @State private var refresh = 0

    private func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    var body: some View {
        let results = PracticeMetrics.shared.samples.sorted()
        Section {
            LabeledContent("图片缓存", value: size(usage.images))
            LabeledContent("音频缓存", value: size(usage.sounds))
            LabeledContent("内置词典 · 只读", value: size(usage.dictionary))
            if let memory { LabeledContent("当前驻留内存", value: size(memory)) }
            if let last = results.last {
                LabeledContent("切题中位数 / 最慢", value: "\(results[results.count / 2]) / \(last) ms")
                LabeledContent("超过 350 ms", value: "\(results.filter { $0 > 350 }.count) / \(results.count)")
            } else { Text("本次打开后暂无切题记录").foregroundStyle(.secondary) }
            if let window = PracticeMetrics.shared.frames.last {
                let recent = PracticeMetrics.shared.frames
                LabeledContent("最近反馈最慢帧间隔", value: "\(window.peakMS) ms")
                LabeledContent("较长帧间隔 / 采样数", value: "\(recent.reduce(0) { $0 + $1.long }) / \(recent.reduce(0) { $0 + $1.total })")
            }
            if usage.failed > 0 { LabeledContent("资源读取失败", value: "\(usage.failed) 次") }
            Button("刷新统计") { refresh += 1 }
            if !PracticeMetrics.shared.frames.isEmpty || !results.isEmpty {
                Button("清空本次性能采样") { PracticeMetrics.shared.reset() }
                    .accessibilityIdentifier("practice.diagnostics.clear")
            }
            NavigationLink("异常题目 · \(journal.records.issues?.count ?? 0)") { FlaggedQuestions(journal: journal) }
        } header: { Text("本机诊断") }
        footer: { Text("统计最近 100 次从开始切题到新题视图出现的耗时，不等待动画结束。每次作答和切题后短时采集显示回调，超过预期间隔 1.5 倍记为较长。受系统调频影响，只用于排查卡顿。资源失败含断网和格式错误。") }
        .task(id: "\(refresh)-\(cleared)") {
            usage = await PracticeMedia.shared.usage()
            memory = PracticeMetrics.resident()
        }
        if !PracticeMetrics.shared.frames.isEmpty {
            Section {
                ForEach(PracticeAction.allCases, id: \.self) { action in
                    if let stats = PracticeFrameStats(PracticeMetrics.shared.frames, for: action) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(action.title) · \(stats.count) 次").font(.subheadline.weight(.medium))
                            Text("首次回调 中位 \(stats.median) ms · P95 \(stats.p95) ms")
                            Text("最长间隔 \(stats.peak) ms · 较长间隔 \(stats.long)/\(stats.total)")
                            if let motion = TransitionStats(PracticeMetrics.shared.frames, for: action) {
                                Text("首次回调后最高间隔 · 中位 \(motion.median) ms · P95 \(motion.p95) ms")
                                Text("最长 \(motion.peak) ms · 较长间隔 \(motion.long)/\(motion.total) · \(motion.count) 次动作")
                            }
                            let turns = PracticeMetrics.shared.turns.filter { $0.action == action }
                            if !turns.isEmpty {
                                Text(TurnPhases.report(turns)).foregroundStyle(.secondary)
                                    .accessibilityIdentifier("practice.diagnostics." + action.rawValue)
                            }
                        }.font(.footnote).monospacedDigit()
                    }
                }
            } header: { Text("按动作查看流畅度") }
            footer: { Text("仅保留最近 150 次动作的计时，不含单词或账号。首次回调从点击或左滑松手起算。P95 表示 95% 的样本不超过该值。每次采样 0.45 秒，若首次回调较晚则延长，保证其后有 0.30 秒观察期。遇到下一次动作提前结束。按每次动作在观察期内的最大间隔统计，未收到第二次回调的动作不计入此项。分项给出中位数和 P95。停音统计主线程交接耗时，提交统计进度更新和界面状态重置。到题从切题开始计算。计时偏差不含等待读音的时间。显示回调不能代表实际呈现帧率。") }
        }
    }
}

enum PracticeAction: String, CaseIterable {
    case swipe, mistake, retry, next, automatic, correct
    var title: String {
        switch self {
        case .swipe: return "左滑切题"
        case .mistake: return "错题解析"
        case .retry: return "重新作答"
        case .next: return "点击切题"
        case .automatic: return "自动切题"
        case .correct: return "答对反馈"
        }
    }
}

struct TurnPhases {
    let action: PracticeAction
    let start: TimeInterval
    let stopMS: Int
    let commitMS: Int
    let timerLateMS: Int?
    var arrival: Int?

    init(action: PracticeAction, start: TimeInterval, stopping: TimeInterval,
         stopped: TimeInterval, committed: TimeInterval, timerLateMS: Int? = nil) {
        self.action = action
        self.start = start
        stopMS = max(0, Int(((stopped - stopping) * 1000).rounded()))
        commitMS = max(0, Int(((committed - stopped) * 1000).rounded()))
        self.timerLateMS = timerLateMS
    }

    static func summary(_ values: [Int]) -> String? {
        let sorted = values.sorted()
        let n = sorted.count
        guard n > 0 else { return nil }
        let median = (sorted[(n - 1) / 2] + sorted[n / 2]) / 2
        return "\(median) / \(sorted[(n * 95 - 1) / 100]) ms"
    }

    static func report(_ turns: [TurnPhases]) -> String {
        var rows: [String] = []
        if let value = summary(turns.map(\.stopMS)) { rows.append("停音 \(value)") }
        if let value = summary(turns.map(\.commitMS)) { rows.append("提交 \(value)") }
        if let value = summary(turns.compactMap(\.arrival)) { rows.append("到题 \(value)") }
        if let value = summary(turns.compactMap(\.timerLateMS)) { rows.append("计时偏差 \(value)") }
        return rows.joined(separator: " · ")
    }
}

struct PracticeFrameStats {
    let count: Int
    let median: Int
    let p95: Int
    let peak: Int
    let long: Int
    let total: Int

    init?(_ frames: [FrameWindow], for action: PracticeAction) {
        let relevant = frames.filter { $0.action == action && $0.total > 0 }
        let first = relevant.map(\.firstMS).sorted()
        guard !first.isEmpty else { return nil }
        count = first.count
        median = (first[(first.count - 1) / 2] + first[first.count / 2]) / 2
        p95 = first[(first.count * 95 - 1) / 100]
        peak = relevant.map(\.peakMS).max() ?? 0
        long = relevant.reduce(0) { $0 + $1.long }
        total = relevant.reduce(0) { $0 + $1.total }
    }
}

/// The time from a tap to the first callback and a stall during motion
/// are different signals. Weight each action equally, irrespective of Hz.
struct TransitionStats {
    let count, median, p95, peak, long, total: Int

    init?(_ frames: [FrameWindow], for action: PracticeAction) {
        let relevant = frames.filter { $0.action == action && $0.motionTotal > 0 }
        let peaks = relevant.map(\.motionPeakMS).sorted()
        guard let highest = peaks.last else { return nil }
        let n = peaks.count
        count = n
        median = (peaks[(n - 1) / 2] + peaks[n / 2]) / 2
        p95 = peaks[(n * 95 - 1) / 100]
        peak = highest
        long = relevant.reduce(0) { $0 + $1.motionLong }
        total = relevant.reduce(0) { $0 + $1.motionTotal }
    }
}

struct FrameWindow {
    static let motionDuration: TimeInterval = 0.30
    static let initialDuration: TimeInterval = 0.45
    static func deadline(start: TimeInterval, first: TimeInterval) -> TimeInterval {
        max(start + initialDuration, first + motionDuration)
    }

    var motionElapsed: TimeInterval = 0
    var motionPeakMS = 0, motionLong = 0, motionTotal = 0
    var action: PracticeAction = .correct
    var firstMS = 0
    var total = 0, long = 0, peakMS = 0
    mutating func record(_ delta: TimeInterval, expected: TimeInterval) {
        guard delta > 0, expected > 0, expected.isFinite, delta.isFinite, delta < 5 else { return }
        let ms = Int((delta * 1000).rounded())
        if total == 0 {
            firstMS = ms
        } else if motionElapsed < Self.motionDuration {
            // A gap can itself run past the deadline. Count its entire duration.
            motionElapsed += delta
            motionPeakMS = max(motionPeakMS, ms)
            motionTotal += 1
            if delta > expected * 1.5 { motionLong += 1 }
        }
        total += 1
        peakMS = max(peakMS, ms)
        if delta > expected * 1.5 { long += 1 }
    }
}

@MainActor private final class FrameProbe: NSObject {
    private var link: CADisplayLink?
    private var finish: ((FrameWindow) -> Void)?
    private var window = FrameWindow()
    private var last = CACurrentMediaTime()
    private var deadline = CACurrentMediaTime()
    private var expected: Double?

    func start(_ action: PracticeAction, since start: TimeInterval,
               _ publish: @escaping (FrameWindow) -> Void) {
        // Preserve a completed portion of a short window without charging the
        // following action for earlier frames. Reuse an active display link.
        if link != nil, window.total > 0 { finish?(window) }
        last = start
        deadline = start + FrameWindow.initialDuration
        expected = nil
        window = FrameWindow(action: action)
        finish = publish
        guard link == nil else { return }
        let driver = CADisplayLink(target: self, selector: #selector(frame(_:)))
        // Observe the system cadence. Sampling must not itself request a
        // high refresh rate, enumerate windows or change Low Power behavior.
        link = driver
        driver.add(to: .main, forMode: .common)
    }
    @objc private func frame(_ driver: CADisplayLink) {
        let now = CACurrentMediaTime()
        let interval = driver.targetTimestamp - driver.timestamp
        let first = window.total == 0
        window.record(now - last, expected: expected ?? interval)
        if first && window.total > 0 {
            deadline = FrameWindow.deadline(start: last, first: now)
        }
        last = now
        expected = interval
        if now >= deadline {
            let publish = finish
            stop()
            publish?(window)
        }
    }
    func stop() {
        link?.invalidate()
        link = nil
        finish = nil
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Read aggregate timings in the isolated UI fixtures. Updating this modifier
/// never invalidates the question, action buttons or progress bar.
struct SimulatorFrameReport: ViewModifier {
    private static let enabled = ProcessInfo.processInfo.environment["PRACTICE_FRAME_REPORT"] == "1"
    @ViewBuilder func body(content: Content) -> some View {
        if Self.enabled {
            let samples = PracticeMetrics.shared.frames
            let report = PracticeAction.allCases.compactMap { action -> String? in
                guard let stats = PracticeFrameStats(samples, for: action) else { return nil }
                return "\(action.rawValue)=\(stats.count),\(stats.median),\(stats.p95),\(stats.peak),\(stats.long),\(stats.total)"
            }
            let arrivals = PracticeMetrics.shared.samples.sorted()
            let entry = Self.arrivalReport(arrivals)
            let motion = PracticeAction.allCases.compactMap { action -> String? in
                guard let gaps = TransitionStats(samples, for: action) else { return nil }
                return "\(action.rawValue)=\(gaps.count),\(gaps.median),\(gaps.p95),\(gaps.peak),\(gaps.long),\(gaps.total)"
            }
            let original = (report + [entry]).joined(separator: " ")
            content.accessibilityValue(Text(verbatim: original + "|motion|" + motion.joined(separator: " ")))
        } else { content }
    }

    // View creation and the first display callback are separate events.
    // Report only timings from the isolated simulator fixtures.
    private static func arrivalReport(_ ms: [Int]) -> String {
        guard let last = ms.last else { return "" }
        let median = (ms[(ms.count - 1) / 2] + ms[ms.count / 2]) / 2
        return "arrival=\(ms.count),\(median),\(ms[(ms.count * 95 - 1) / 100]),\(last)"
    }
}
#endif

struct PracticeUsage {
    var images = 0, sounds = 0, dictionary = 0, failed = 0
}

struct FlaggedQuestions: View {
    let journal: TrainingJournal
    var body: some View {
        List {
            let rows = journal.records.issues ?? []
            if rows.isEmpty {
                ContentUnavailableView("暂无反馈", systemImage: "flag", description: Text("揭晓后在单词详解中点旗标记录。"))
            }
            ForEach(rows.reversed()) { row in
                VStack(alignment: .leading, spacing: 6) {
                    Text(row.word).font(.headline)
                    Text(row.reasons.joined(separator: " · "))
                    Text(row.labels.joined(separator: " / ")).font(.subheadline)
                    Text(row.kind + " · " + row.date.formatted()).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.navigationTitle("异常题目 · 仅本机")
    }
}
