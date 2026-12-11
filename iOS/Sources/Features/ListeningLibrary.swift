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

private struct ListeningPlayer: View {
    let url: URL
    let title: String
    @State private var player = AVPlayer()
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
        .onDisappear { stop(); player.replaceCurrentItem(with: nil) }
        .onChange(of: phase) { _, phase in if phase != .active { stop() } }
        .onChange(of: speed) { _, rate in if audioActive { player.rate = rate } }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            guard let ended = note.object as? AVPlayerItem, ended === player.currentItem else { return }
            stop()
            seek(0)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               type == AVAudioSession.InterruptionType.began.rawValue { stop() }
        }
    }

    private func start() {
        stop()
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
        player.seek(to: CMTime(seconds: max(0, position), preferredTimescale: 600))
    }

    private func clock(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
