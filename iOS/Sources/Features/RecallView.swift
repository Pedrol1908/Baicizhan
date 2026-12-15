import SwiftUI

struct RecallButton: View {
    let title: String
    let words: [VocabularyWord]
    let pronunciation: Bool
    var identifier: String = "recall.open"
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
        .accessibilityIdentifier(identifier)
        .sheet(item: $deck) { selected in
            RecallView(title: title, pronunciation: pronunciation, deck: selected)
        }
    }
}

private struct RecallView: View {
    let title: String
    let pronunciation: Bool
    @State private var deck: RecallDeck
    @State private var style: RecallStyle = .word
    @State private var spelling = ""
    @FocusState private var editing: Bool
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
                        modePicker
                            .disabled(deck.submitted != nil)
                            .onChange(of: style) { _, next in
                                WordSpeech.shared.stop()
                                editing = false
                                spelling = ""
                                deck.hide()
                                if next == .dictation { pronounce(word) }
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
                        actions(word)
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
            .scrollDismissesKeyboard(.interactively)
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
        .onChange(of: deck.current?.id) { _, _ in
            if let word = deck.current, style == .dictation { pronounce(word) }
        }
        .onChange(of: phase) { _, newPhase in if newPhase != .active { WordSpeech.shared.stop() } }
        .onDisappear { WordSpeech.shared.stop() }
    }

    private var modePicker: some View {
        Picker("回看方式", selection: $style) {
            ForEach(RecallStyle.available(pronunciation: pronunciation)) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("recall.style")
    }

    @ViewBuilder
    private func actions(_ word: VocabularyWord) -> some View {
        if deck.revealed {
            if let correct = deck.typedCorrectly {
                Button {
                    rate(word, again: !correct)
                } label: {
                    Text(correct ? "继续" : "加入再练并继续").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("recall.advance")
            } else {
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
            }
        } else if style.requiresInput {
            Button {
                submit(word)
            } label: {
                Text("核对拼写").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .accessibilityIdentifier("recall.check")
            .disabled(spelling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("想不起来，查看答案") {
                editing = false
                WordSpeech.shared.stop()
                deck.submit("", for: word.id)
            }
            .accessibilityIdentifier("recall.skip")
        } else {
            Button {
                deck.reveal(word.id)
            } label: {
                Text(style == .meaning ? "显示单词" : "显示释义").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .accessibilityIdentifier("recall.reveal")
        }
    }

    private func submit(_ word: VocabularyWord) {
        guard !spelling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        editing = false
        WordSpeech.shared.stop()
        deck.submit(spelling, for: word.id)
    }

    private func pronounce(_ word: VocabularyWord) {
        guard pronunciation, phase == .active else { return }
        WordSpeech.shared.say(word.text, audioURL: word.audioUS ?? word.audioUK)
    }

    private func card(_ word: VocabularyWord) -> some View {
        VStack(spacing: 18) {
            if style == .meaning || style == .spelling {
                Text(word.studyMeaning).font(.title2.bold())
            }
            if style.requiresInput && !deck.revealed {
                if style == .dictation {
                    Button("重听单词", systemImage: "speaker.wave.2.fill") { pronounce(word) }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("recall.listen")
                }
                TextField("输入英文单词", text: $spelling)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($editing)
                    .onSubmit { submit(word) }
                    .accessibilityIdentifier("recall.input")
            }
            if let correct = deck.typedCorrectly {
                if correct {
                    Label("拼写正确", systemImage: "checkmark.circle").foregroundStyle(theme.accent)
                } else if let answer = deck.submitted, !answer.isEmpty {
                    Text("你拼成了「\(answer)」").foregroundStyle(.secondary)
                        .accessibilityIdentifier("recall.wrong")
                    if let correction = word.spellingCorrection(answer) {
                        Text(correction).font(.subheadline).foregroundStyle(theme.accent)
                            .accessibilityIdentifier("recall.correction")
                    }
                }
            }
            if style == .word || deck.revealed {
                VStack(spacing: 8) {
                    Text(word.text).font(.largeTitle.bold())
                        .accessibilityIdentifier("recall.word")
                    if let phonetic = word.phoneticUS ?? word.phoneticUK, !phonetic.isEmpty {
                        Text(phonetic).font(.body).foregroundStyle(.secondary)
                    }
                    if pronunciation {
                        Button("播放读音", systemImage: "speaker.wave.2.fill") {
                            pronounce(word)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.glass)
                    }
                }
            }
            if deck.revealed {
                if style == .word || style == .dictation {
                    Divider()
                    Text(word.meaning).font(.title3.weight(.medium))
                        .accessibilityIdentifier("recall.meaning")
                }
                MemoryTipView(word)
                if let example = word.example, !example.isEmpty {
                    Text(example)
                    if pronunciation {
                        SentenceSpeechButton(sentence: example, audio: word.sentenceAudioURL)
                            .buttonStyle(.glass)
                    }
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
        editing = false
        spelling = ""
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
            .accessibilityIdentifier("recall.restart")
        }
        .padding(.vertical, 24)
    }
}
