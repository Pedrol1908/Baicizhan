import AVFoundation
import SwiftUI

/// Each screen fetches its own level of the official audio catalog on entry.
struct ListeningLibrary: View {
    let account: AccountSession

    var body: some View {
        AudioCatalogList(empty: "官方目录暂无四六级听力分类", load: account.listening.categories) { category in
            NavigationLink(category.name) {
                AudioCatalogList(empty: "这个分类暂无试卷", load: { try await account.listening.papers(category: category.id) }) { paper in
                    NavigationLink(paper.name) {
                        AudioCatalogList(empty: "这套试卷暂无音轨", load: { try await account.listening.tracks(exam: paper.id) }) { track in
                            if let url = track.url {
                                NavigationLink {
                                    ListeningPlayer(url: url, title: track.title)
                                } label: {
                                    Label(track.title, systemImage: "waveform")
                                }
                            } else {
                                LabeledContent(track.title, value: "音源暂不可用")
                            }
                        }
                        .navigationTitle(paper.name)
                    }
                }
                .navigationTitle(category.name)
            }
        }
        .navigationTitle("四六级听力")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AudioCatalogList<Item: Identifiable, Row: View>: View {
    let empty: String
    let load: () async throws -> [Item]
    @ViewBuilder let row: (Item) -> Row
    @State private var items: [Item]?
    @State private var error: String?
    @State private var request = 0

    var body: some View {
        List {
            if let error {
                Text(error).foregroundStyle(.secondary)
                Button("重试") { request += 1 }
            } else if let items {
                if items.isEmpty { Text(empty).foregroundStyle(.secondary) }
                ForEach(items, content: row)
            } else {
                ProgressView("正在读取百词斩音频目录…")
            }
        }
        .task(id: request) {
            error = nil
            do {
                let result = try await load()
                try Task.checkCancellation()
                items = result
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .toolbar {
            Button("刷新", systemImage: "arrow.clockwise") { request += 1 }.labelStyle(.iconOnly)
        }
    }
}

struct ListeningLoop: Equatable {
    private(set) var a: Double?
    private(set) var b: Double?

    mutating func markStart(at seconds: Double, duration: Double) {
        guard seconds.isFinite, duration.isFinite, seconds >= 0, seconds < duration else { return }
        a = seconds
        b = nil
    }

    func canEnd(at seconds: Double, duration: Double) -> Bool {
        guard let a else { return false }
        return seconds.isFinite && duration.isFinite && seconds > a && seconds <= duration
    }

    mutating func markEnd(at seconds: Double, duration: Double) {
        guard canEnd(at: seconds, duration: duration) else { return }
        b = seconds
    }

    func position(for seconds: Double) -> Double {
        guard let a, let b else { return seconds }
        return seconds < a || seconds >= b ? a : seconds
    }
}

private struct ListeningPlayer: View {
    let url: URL
    let title: String
    @State private var player = AVPlayer()
    @State private var loop = ListeningLoop()
    @State private var speed: Float = 1
    @State private var audioActive = false
    @State private var sessionError: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Form {
            Section {
                Label(title, systemImage: "headphones").font(.title3.bold())
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    let item = player.currentItem
                    let elapsed = player.currentTime().seconds
                    let duration = item?.duration.seconds ?? .nan
                    if item?.status == .failed || sessionError != nil {
                        Text(sessionError ?? "官方音频加载失败").foregroundStyle(.secondary)
                        Button("重新加载") { start() }
                    } else {
                        if duration.isFinite && duration > 0 && elapsed.isFinite {
                            Slider(value: Binding(get: { min(max(0, elapsed), duration) },
                                                  set: { seek($0) }), in: 0...duration)
                                .accessibilityLabel("播放位置")
                            Text("\(clock(elapsed)) / \(clock(duration))").font(.caption.monospacedDigit())
                            loopControls(elapsed: elapsed, duration: duration)
                        }
                        HStack {
                            Button("后退 10 秒", systemImage: "gobackward.10") { seek(max(0, elapsed - 10)) }
                            Spacer()
                            Button(audioActive ? "暂停" : "播放", systemImage: audioActive ? "pause.fill" : "play.fill") {
                                if audioActive { stop() } else { play() }
                            }
                            Spacer()
                            Button("前进 10 秒", systemImage: "goforward.10") { seek(elapsed + 10) }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .font(.title2)
                        if audioActive && player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                            ProgressView("正在缓冲…")
                        }
                    }
                }
            }
            Section {
                Picker("播放速度", selection: $speed) {
                    ForEach([Float(0.75), 1, 1.25, 1.5], id: \.self) { rate in
                        Text("\(Double(rate).formatted())×").tag(rate)
                    }
                }
            }
        }
        .navigationTitle("听力精听")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { start() }
        .onDisappear { stop(); clearLoop(); player.replaceCurrentItem(with: nil) }
        .onChange(of: phase) { _, phase in if phase != .active { stop() } }
        .onChange(of: speed) { _, rate in if audioActive { player.rate = rate } }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            guard let ended = note.object as? AVPlayerItem, ended === player.currentItem else { return }
            if let a = loop.a, let b = loop.b {
                guard audioActive, player.currentTime().seconds >= b - 0.05 else { return }
                seek(a)
            } else {
                stop()
                seek(0)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               type == AVAudioSession.InterruptionType.began.rawValue { stop() }
        }
    }

    private func loopControls(elapsed: Double, duration: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(loop.b == nil ? "A–B 循环" : "正在循环 A–B").font(.subheadline.weight(.medium))
                Spacer()
                if loop.a != nil { Button("清除", action: clearLoop) }
            }
            HStack(spacing: 12) {
                Button(loop.a.map { "A  " + markerTime($0) } ?? "设起点 A") {
                    player.currentItem?.forwardPlaybackEndTime = .invalid
                    loop.markStart(at: player.currentTime().seconds, duration: duration)
                }
                .disabled(elapsed >= duration)
                Button(loop.b.map { "B  " + markerTime($0) } ?? "设终点 B") {
                    let position = player.currentTime().seconds
                    guard loop.canEnd(at: position, duration: duration), let a = loop.a else { return }
                    loop.markEnd(at: position, duration: duration)
                    player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: position, preferredTimescale: 600)
                    seek(a)
                }
                .disabled(!loop.canEnd(at: elapsed, duration: duration))
            }
            .buttonStyle(.bordered)
            .monospacedDigit()
        }
        .buttonStyle(.borderless)
    }

    private func markerTime(_ seconds: Double) -> String {
        String(format: "%d:%04.1f", Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60))
    }

    private func clearLoop() {
        player.currentItem?.forwardPlaybackEndTime = .invalid
        loop = ListeningLoop()
    }

    private func start() {
        stop()
        clearLoop()
        sessionError = nil
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        play()
    }

    private func play() {
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try audio.setActive(true)
            audioActive = true
            player.playImmediately(atRate: speed)
        } catch { sessionError = "无法启动音频播放" }
    }

    private func stop() {
        player.pause()
        if audioActive {
            audioActive = false
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    private func seek(_ seconds: Double) {
        guard seconds.isFinite else { return }
        let duration = player.currentItem?.duration.seconds ?? .nan
        let position = duration.isFinite ? min(duration, seconds) : seconds
        let time = CMTime(seconds: max(0, loop.position(for: position)), preferredTimescale: 600)
        guard let item = player.currentItem else { return }
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            Task { @MainActor in
                guard finished, audioActive, player.currentItem === item else { return }
                player.playImmediately(atRate: speed)
            }
        }
    }

    private func clock(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
