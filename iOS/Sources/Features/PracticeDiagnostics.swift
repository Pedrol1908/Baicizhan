import SwiftUI
import Darwin

struct ExtraPreferences: View {
    @AppStorage("study.autoNext") private var autoNext = false
    @AppStorage("study.holdSeconds") private var holdSeconds = 0.0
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
                Stepper(holdSeconds == 0 ? "立即切题" : String(format: "停留 %.1f 秒", holdSeconds),
                        value: $holdSeconds, in: 0...5, step: 0.1)
            }
            Picker("答题字号", selection: $scale) {
                Text("小").tag(0.9)
                Text("标准").tag(1.0)
                Text("大").tag(1.15)
                Text("特大").tag(1.3)
            }
            Toggle("紧凑选项", isOn: $dense)
            Toggle("左手操作", isOn: $left)
            Picker("答题动效", selection: $motion) {
                Text("关闭").tag(0)
                Text("轻柔").tag(1)
                Text("标准").tag(2)
            }
        } header: { Text("阅读与切题") }
        footer: { Text("自动切题会结束当前朗读。最后一题需手动结算。左手操作将下一题放在左侧。") }
        Section {
            Stepper("单词自动朗读 \(repeats) 次", value: $repeats, in: 1...3)
            Stepper(String(format: "答题语速  %.2f×", speed), value: $speed, in: 0.6...1.4, step: 0.05)
            Toggle("揭晓后朗读例句", isOn: $sentences)
            Toggle("答错朗读正确词", isOn: $mistake)
            Toggle("答错对比朗读两个词", isOn: $contrast)
            Toggle("正确音效", isOn: $good)
            Toggle("错误音效", isOn: $bad)
        } header: { Text("声音细节") }
        footer: { Text("自动朗读遵循发音总开关。有误选词时优先对比朗读。音效独立于练习读音。") }
    }
}

@MainActor @Observable
final class PracticeMetrics {
    static let shared = PracticeMetrics()
    private(set) var samples: [Int] = []
    func finish(since start: TimeInterval) {
        let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        guard ms >= 0 else { return }
        samples = Array(samples.suffix(99)) + [ms]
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
            if usage.failed > 0 { LabeledContent("资源读取失败", value: "\(usage.failed) 次") }
            Button("刷新统计") { refresh += 1 }
            NavigationLink("异常题目 · \(journal.records.issues?.count ?? 0)") { FlaggedQuestions(journal: journal) }
        } header: { Text("本机诊断") }
        footer: { Text("统计最近 100 次从开始切题到新题视图出现的耗时，不等待动画结束。慢切题用于排查，不能直接推断掉帧。资源失败含断网和格式错误。") }
        .task(id: "\(refresh)-\(cleared)") {
            usage = await PracticeMedia.shared.usage()
            memory = PracticeMetrics.resident()
        }
    }
}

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
