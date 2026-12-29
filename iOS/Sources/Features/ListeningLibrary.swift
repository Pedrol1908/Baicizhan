import AVFoundation
import Combine
import SwiftUI

/// Each screen fetches its own level of the official audio catalog on entry.
struct ListeningLibrary: View {
    let account: AccountSession

    var body: some View {
        AudioCatalogList(empty: "官方目录暂无四六级听力分类", load: account.listening.categories) { category in
            papers(in: category)
        }
        .navigationTitle("四六级听力")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func papers(in category: ExamListItem) -> some View {
        AudioCatalogList(empty: "这个分类暂无试卷", load: { try await account.listening.papers(category: category.id) }) { paper in
            tracks(in: paper)
        }
        .navigationTitle(category.name)
    }

    private func tracks(in paper: ExamListItem) -> some View {
        AudioCatalogList(empty: "这套试卷暂无音轨", load: { try await account.listening.tracks(exam: paper.id) },
                         isTrack: true, enabled: { $0.url != nil }) { track in
            if let url = track.url {
                ListeningPlayer(url: url, title: track.title, journal: account.profileStore?.training)
            }
        }
        .navigationTitle(paper.name)
    }
}

private struct AudioCatalogList<Item: ExamSearchItem, Destination: View>: View {
    let empty: String
    let load: () async throws -> [Item]
    var isTrack = false
    var enabled: (Item) -> Bool = { _ in true }
    @ViewBuilder let destination: (Item) -> Destination
    @Environment(\.pocketFull) private var handheld
    @State private var items: [Item]?
    @State private var selected: Item.ID?
    @State private var error: String?
    @State private var request = 0
    @State private var search = ""

    var body: some View {
        Group {
            if let error {
                VStack(spacing: 12) {
                    Text(error).foregroundStyle(.secondary)
                    Button("重试") { refresh() }
                }.padding()
            } else if let items {
                let matches = items.filter { $0.matches(search) }
                if items.isEmpty {
                    Text(empty).foregroundStyle(.secondary)
                } else if matches.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else if handheld {
                    let rows = matches.map { item in
                        PocketRow(item.name, isTrack ? "waveform" : "folder.fill",
                                  detail: enabled(item) ? "" : "音源暂不可用", id: "audio.\(item.id)") {
                            if enabled(item) { selected = item.id }
                        }
                    }
                    PocketMenu(title: isTrack ? "选择音轨" : "选择目录", subtitle: "\(matches.count) 项", rows: rows)
                } else {
                    List(matches) { item in
                        if enabled(item) {
                            NavigationLink {
                                destination(item)
                            } label: {
                                if isTrack { Label(item.name, systemImage: "waveform") }
                                else { Text(item.name) }
                            }
                        } else {
                            LabeledContent(item.name, value: "音源暂不可用")
                        }
                    }
                }
            } else {
                ProgressView("正在读取百词斩音频目录…")
            }
        }
        .navigationDestination(item: $selected) { id in
            if let item = items?.first(where: { $0.id == id }) { destination(item) }
        }
        .searchable(text: $search, prompt: "按年份或名称搜索")
        .task(id: request) {
            guard items == nil else { return }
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
            Button("刷新", systemImage: "arrow.clockwise") { refresh() }.labelStyle(.iconOnly)
        }
    }

    private func refresh() {
        items = nil
        request += 1
    }
}

struct ListeningPlayer: View {
    let url: URL
    let title: String
    var autoplay = true
    var journal: TrainingJournal?
    @State private var logged = false
    @State private var playback = ListeningPlayback()
    @State private var scrubbing = false
    @State private var scrubTime: Double?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.pocketFull) private var handheld
    @Environment(\.pocketInk) private var ink
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pocketQuickSettings) private var settings

    var body: some View {
        @Bindable var model = playback
        Form {
            Section {
                if handheld {
                    HStack(spacing: 12) {
                        ArcadeSprite(icon: .tape).fill(ink, style: FillStyle(antialiased: false))
                            .frame(width: 72, height: 45).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(.headline)
                            Text("左右 ±0.5 秒 · 上设 A · 下设 B")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.accessibilityIdentifier("listening.cassette")
                } else {
                    Label(title, systemImage: "headphones").font(.title3.bold())
                }
                if let message = playback.error {
                    Text(message).foregroundStyle(.secondary)
                    Button("重新加载") { playback.load(url) }
                } else {
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        let elapsed = playback.elapsed
                        let duration = playback.duration
                        VStack(spacing: 14) {
                            if duration.isFinite, duration > 0, elapsed.isFinite {
                                scrubber(elapsed: elapsed, duration: duration)
                            }
                            transportControls
                            if playback.playing && (!playback.ready || playback.player.timeControlStatus == .waitingToPlayAtSpecifiedRate) {
                                ProgressView("正在缓冲…")
                            }
                        }
                    }
                }
            }
            if playback.error == nil {
                Section("播放速度") {
                    Picker("播放速度", selection: $model.speed) {
                        ForEach([Float(0.75), 1, 1.25, 1.5], id: \.self) { rate in
                            Text("\(Double(rate).formatted())×").tag(rate)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("listening.speed")
                }
                Section {
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        let elapsed = playback.elapsed
                        let duration = playback.duration
                        if playback.ready, duration.isFinite, duration > 0, elapsed.isFinite {
                            markerControls(elapsed: elapsed, duration: duration)
                        } else {
                            Text("音轨载入后可设置循环。").foregroundStyle(.secondary)
                        }
                    }
                    if playback.loop.segment != nil {
                        Picker("循环次数", selection: Binding(get: { playback.loop.limit },
                                                             set: { playback.setLimit($0) })) {
                            ForEach(ListeningLoop.Limit.allCases) { limit in Text(limit.label).tag(limit) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("listening.limit")
                        adjustment(.start)
                        adjustment(.end)
                    }
                } header: {
                    HStack {
                        Text("A–B 循环")
                        Spacer()
                        if playback.loop.a != nil {
                            Button("清除") { playback.clearLoop() }.accessibilityIdentifier("listening.clear")
                        }
                    }
                } footer: {
                    if playback.loop.segment != nil {
                        Text("每次微调 0.5 秒，从新的 A 点重听。进度条只显示这段音频。")
                    } else {
                        Text("先设起点 A，播放或拖到句尾后设终点 B。")
                    }
                }
                TranscriptControls(playback: playback, url: url)
            }
        }
        .navigationTitle(handheld ? "听力磁带" : "听力精听")
        .arcadeControls(handle)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { playback.load(url, autoplay: autoplay) }
        .onDisappear { playback.close() }
        .onChange(of: phase) { _, phase in if phase != .active { playback.stop() } }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime).receive(on: RunLoop.main)) { note in
            if let item = note.object as? AVPlayerItem, item === playback.player.currentItem {
                if !logged && playback.loop.segment == nil {
                    journal?.log("听力播至结尾")
                    logged = true
                }
                playback.ended(item)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime).receive(on: RunLoop.main)) { note in
            if let item = note.object as? AVPlayerItem { playback.failedToPlay(item) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main)) { note in
            if let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               type == AVAudioSession.InterruptionType.began.rawValue { playback.stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { note in
            if let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
               reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { playback.stop() }
        }
    }

    private func handle(_ key: PocketKey) {
        switch key {
        case .back: dismiss()
        case .settings: settings()
        case .confirm:
            if playback.error != nil { playback.load(url, autoplay: autoplay) }
            else if playback.playing { playback.stop() }
            else { playback.play() }
        case .left, .right, .up, .down, .speak:
            guard playback.ready, !scrubbing, playback.error == nil, playback.elapsed.isFinite,
                  playback.duration.isFinite, playback.duration > 0 else { return }
            switch key {
            case .left, .right:
                playback.seek(playback.elapsed + (key == .left ? -0.5 : 0.5))
            case .up: playback.markStart()
            case .down: playback.markEnd()
            case .speak:
                playback.seek(playback.loop.a ?? max(0, playback.elapsed - 10))
                playback.play()
            default: break
            }
        }
    }

    private func scrubber(elapsed: Double, duration: Double) -> some View {
        let bounds = playback.loop.segment ?? 0...duration
        let position = min(max(bounds.lowerBound, scrubTime ?? elapsed), bounds.upperBound)
        return VStack(spacing: 4) {
            Slider(value: Binding(get: { position }, set: { target in
                if scrubbing { scrubTime = target } else { playback.seek(target) }
            }), in: bounds, onEditingChanged: { editing in
                scrubbing = editing
                if !editing, let target = scrubTime {
                    scrubTime = nil
                    playback.seek(target)
                }
            })
            .accessibilityLabel("播放位置")
            .accessibilityIdentifier("listening.seek")
            HStack {
                Text(ListeningLoop.timeLabel(position, tenths: playback.loop.segment != nil))
                Spacer()
                if let segment = playback.loop.segment {
                    Text("片段 \(ListeningLoop.timeLabel(segment.upperBound - segment.lowerBound, tenths: true))")
                    Spacer()
                }
                Text(ListeningLoop.timeLabel(bounds.upperBound, tenths: playback.loop.segment != nil))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var transportControls: some View {
        HStack(spacing: 24) {
            Button("后退 10 秒", systemImage: "gobackward.10") {
                playback.seek(playback.elapsed - 10)
            }
            .accessibilityIdentifier("listening.backward")
            .disabled(!playback.ready)
            Button(playback.playing ? "暂停" : "播放", systemImage: playback.playing ? "pause.fill" : "play.fill") {
                if playback.playing { playback.stop() } else { playback.play() }
            }
            .accessibilityIdentifier("listening.toggle")
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            Button("前进 10 秒", systemImage: "goforward.10") {
                playback.seek(playback.elapsed + 10)
            }
            .accessibilityIdentifier("listening.forward")
            .disabled(!playback.ready)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.large)
        .font(.title2)
        .frame(maxWidth: .infinity)
    }

    private func markerControls(elapsed: Double, duration: Double) -> some View {
        let loop = playback.loop
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                Button {
                    playback.markStart()
                } label: {
                    Text(loop.a.map { "A  " + ListeningLoop.timeLabel($0, tenths: true) } ?? "设起点 A")
                        .frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("listening.markA")
                .disabled(scrubbing || elapsed >= duration)
                Button {
                    playback.markEnd()
                } label: {
                    Text(loop.b.map { "B  " + ListeningLoop.timeLabel($0, tenths: true) } ?? "设终点 B")
                        .frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("listening.markB")
                .disabled(scrubbing || !loop.canEnd(at: elapsed, duration: duration))
            }
            .buttonStyle(.glass)
            .monospacedDigit()
            if loop.segment != nil {
                let state = loop.finished ? "循环完成" : (playback.playing ? "正在循环" : "已暂停")
                Text("\(state) · 已听 \(loop.completed) 次").font(.subheadline.monospacedDigit())
                    .accessibilityIdentifier("listening.count")
            }
        }
    }

    private func adjustment(_ marker: ListeningLoop.Marker) -> some View {
        HStack {
            Text(marker == .start ? "微调起点 A" : "微调终点 B")
            Spacer()
            ForEach([-0.5, 0.5], id: \.self) { delta in
                Button(delta < 0 ? "−0.5" : "+0.5") { playback.adjust(marker, by: delta) }
                    .accessibilityLabel("\(marker.rawValue) 点\(delta < 0 ? "提前" : "延后")半秒")
                    .accessibilityIdentifier("listening.\(marker.rawValue).\(delta < 0 ? "earlier" : "later")")
                    .disabled(playback.loop.adjusting(marker, by: delta, duration: playback.duration) == nil)
            }
        }
        .buttonStyle(.bordered)
        .monospacedDigit()
    }
}
