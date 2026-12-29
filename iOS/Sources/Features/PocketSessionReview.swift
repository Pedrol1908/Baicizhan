import SwiftUI

struct PocketSessionReview: View {
    let entries: [AnswerTrace]
    let store: StudyStore
    let resume: () -> Void
    @Environment(\.studyFonts) private var fonts
    @State private var selected = 0
    @State private var settings = false

    private var current: AnswerTrace? {
        guard entries.indices.contains(selected) else { return nil }
        return entries[entries.count - selected - 1]
    }

    var body: some View {
        PocketSessionFrame(enabled: !settings, speechTitle: "朗读回顾单词",
                           speak: current != nil && store.state.allowsReplay ? play : nil,
                           confirmTitle: "继续学习", choose: move, confirm: finish,
                           settings: { settings = true }, back: finish) { palette in
            VStack(spacing: 0) {
                HStack {
                    Label("暂停学习", systemImage: "pause.circle.fill").font(.headline)
                    Spacer()
                    Text("本组回顾 · \(entries.count)").font(.caption.monospacedDigit())
                }.padding(13)
                Divider()
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("暂停计时中。作答前隐藏可能泄露答案的记录。返回后可手动继续自动切题。")
                                .font(fonts.chinese(13, .footnote))
                                .fixedSize(horizontal: false, vertical: true)
                            if entries.isEmpty {
                                Text("本组暂无可回顾的答案").font(.subheadline).padding(.vertical)
                            }
                            ForEach(entries.reversed()) { item in
                                let active = current?.id == item.id
                                Button {
                                    selected = entries.count - 1 - (entries.firstIndex { $0.id == item.id } ?? 0)
                                    play()
                                } label: {
                                    entry(item, active: active, palette: palette)
                                }
                                .buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                                .id(item.id)
                            }
                        }.padding(11)
                    }.onChange(of: selected) { _, _ in
                        if let current { scroll.scrollTo(current.id) }
                    }
                }
                Divider()
                Button(action: finish) {
                    Label("继续学习", systemImage: "play.fill")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 46)
                        .contentShape(.rect)
                }.buttonStyle(.plain).accessibilityIdentifier("session.continue")
            }
        }
        .onDisappear { WordSpeech.shared.stop() }
        .sheet(isPresented: $settings) {
            PocketSessionSettings(store: store, close: { settings = false })
        }
    }

    private func entry(_ item: AnswerTrace, active: Bool, palette: PocketPalette) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: item.correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                Text(item.term).font(fonts.english(19, .headline))
                Spacer()
                Text(String(format: "%.1f s", Double(item.milliseconds) / 1000))
                    .font(.caption.monospacedDigit())
            }
            Text(item.meaning).font(fonts.chinese(15, .subheadline))
            if !item.correct { Text("你的答案  " + item.picked).font(.footnote.bold()) }
            Text((item.cue ?? item.kind.instruction) + (item.correction ? " · 订正" : "") + (item.assisted ? " · 已提示" : ""))
                .font(.caption).opacity(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading).padding(10)
        .foregroundStyle(active ? palette.lcd : palette.ink)
        .background(palette.ink.opacity(active ? 1 : 0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func move(_ direction: PocketDirection) {
        guard !entries.isEmpty else { return }
        let delta = direction == .up || direction == .left ? -1 : 1
        selected = PocketSelection.step(selected, by: delta, count: entries.count)
        PocketFX.play(.move)
    }

    private func play() {
        guard let current, store.state.allowsReplay else { return }
        WordSpeech.shared.say(current.term)
    }

    private func finish() {
        WordSpeech.shared.stop()
        resume()
    }
}
