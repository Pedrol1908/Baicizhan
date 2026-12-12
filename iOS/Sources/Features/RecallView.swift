import SwiftUI

struct RecallButton: View {
    let title: String
    let words: [VocabularyWord]
    let pronunciation: Bool
    @State private var deck: RecallDeck?

    var body: some View {
        Button {
            guard !words.isEmpty else { return }
            WordSpeech.shared.stop()
            deck = RecallDeck(words)
        } label: {
            Label("\(title) · \(words.count) 词", systemImage: "rectangle.stack")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .disabled(words.isEmpty)
        .accessibilityIdentifier("recall.open")
        .sheet(item: $deck) { selected in
            RecallView(title: title, pronunciation: pronunciation, deck: selected)
        }
    }
}

private struct RecallView: View {
    let title: String
    let pronunciation: Bool
    @State private var deck: RecallDeck
    @State private var reverse = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.studyAppearance) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase

    init(title: String, pronunciation: Bool, deck: RecallDeck) {
        self.title = title
        self.pronunciation = pronunciation
        _deck = State(initialValue: deck)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if let word = deck.current {
                        Picker("回想方向", selection: $reverse) {
                            Text("看词想义").tag(false)
                            Text("看义想词").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: reverse) { _, _ in
                            WordSpeech.shared.stop()
                            deck.hide()
                        }

                        VStack(spacing: 8) {
                            HStack {
                                Text("第 \(deck.round) 轮")
                                Spacer()
                                Text("\(deck.index + 1) / \(deck.cards.count)").monospacedDigit()
                            }
                            .font(.subheadline.weight(.medium))
                            ProgressView(value: Double(deck.index), total: Double(deck.cards.count))
                        }
                        card(word)
                        if deck.revealed {
                            let layout = typeSize.isAccessibilitySize
                                ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                            layout {
                                Button {
                                    rate(word, again: true)
                                } label: {
                                    Label("再练一次", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.glass)
                                .accessibilityIdentifier("recall.again")
                                Button {
                                    rate(word, again: false)
                                } label: {
                                    Label("想起来了", systemImage: "checkmark").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.glassProminent)
                                .accessibilityIdentifier("recall.gotIt")
                            }
                        } else {
                            Button {
                                deck.reveal(word.id)
                            } label: {
                                Text(reverse ? "显示单词" : "显示释义").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .accessibilityIdentifier("recall.reveal")
                        }
                    } else {
                        summary
                    }
                    Text("自主回看不会改变学习进度或复习日期。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .controlSize(.large)
                .frame(maxWidth: 520)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .background(theme.canvas.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("recall.close")
                }
            }
        }
        .tint(theme.accent)
        .onChange(of: phase) { _, newPhase in if newPhase != .active { WordSpeech.shared.stop() } }
        .onDisappear { WordSpeech.shared.stop() }
    }

    private func card(_ word: VocabularyWord) -> some View {
        VStack(spacing: 18) {
            if reverse {
                Text(word.studyMeaning).font(.title2.bold())
            }
            if !reverse || deck.revealed {
                VStack(spacing: 8) {
                    Text(word.text).font(.largeTitle.bold())
                        .accessibilityIdentifier("recall.word")
                    if let phonetic = word.phoneticUS ?? word.phoneticUK, !phonetic.isEmpty {
                        Text(phonetic).font(.body).foregroundStyle(.secondary)
                    }
                    if pronunciation {
                        Button("播放读音", systemImage: "speaker.wave.2.fill") {
                            WordSpeech.shared.say(word.text, audioURL: word.audioUS ?? word.audioUK)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                    }
                }
            }
            if deck.revealed {
                if !reverse {
                    Divider()
                    Text(word.meaning).font(.title3.weight(.medium))
                        .accessibilityIdentifier("recall.meaning")
                }
                if let example = word.example, !example.isEmpty {
                    Text(example)
                    if let translation = word.exampleTranslation, !translation.isEmpty {
                        Text(translation).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: 200)
        .padding(22)
        .background { PlanCardFill(corner: 26) }
    }

    private func rate(_ word: VocabularyWord, again: Bool) {
        WordSpeech.shared.stop()
        deck.rate(word.id, again: again)
    }

    private var summary: some View {
        VStack(spacing: 20) {
            Image(systemName: "checkmark.circle").font(.largeTitle).foregroundStyle(theme.accent)
            Text("本轮回看完成").font(.title2.bold()).accessibilityIdentifier("recall.finished")
            Text("已回看 \(deck.cards.count) 词 · 再练 \(deck.repeatCards.count) 词")
                .foregroundStyle(.secondary)
            if !deck.repeatCards.isEmpty {
                Button {
                    deck.restart(onlyMarked: true)
                } label: {
                    Text("只练标记的 \(deck.repeatCards.count) 词").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("recall.repeat")
            }
            Button {
                deck.restart(onlyMarked: false)
            } label: {
                Text("全部再看一遍").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
        }
        .padding(.vertical, 24)
    }
}
