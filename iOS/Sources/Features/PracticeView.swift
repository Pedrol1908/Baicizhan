import AVFoundation
import SwiftUI

/// Measure each label at its final column width, then give every tile the tallest height.
private struct ChoiceGridLayout: Layout {
    private let gap: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = proposed
        } else {
            let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
            width = ideal * 2 + gap
        }
        let column = ProposedViewSize(width: max(0, (width - gap) / 2), height: nil)
        let height = (subviews.map { $0.sizeThatFits(column).height }.max() ?? 0).rounded(.up)
        let rows = CGFloat((subviews.count + 1) / 2)
        return CGSize(width: width, height: rows * height + (rows - 1) * gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let rows = CGFloat((subviews.count + 1) / 2)
        let width = max(0, (bounds.width - gap) / 2)
        let height = max(0, (bounds.height - (rows - 1) * gap) / rows)
        for (index, tile) in subviews.enumerated() {
            let x = bounds.minX + CGFloat(index % 2) * (width + gap)
            let y = bounds.minY + CGFloat(index / 2) * (height + gap)
            tile.place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                       proposal: ProposedViewSize(width: width, height: height))
        }
    }
}

@MainActor
final class WordSpeech {
    static let shared = WordSpeech()
    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVPlayer?

    func say(_ word: String, audioURL: String? = nil) {
        stop()
        if let audioURL, let url = URL(string: audioURL) {
            player = AVPlayer(url: url)
            player?.play()
            return
        }
        let speech = AVSpeechUtterance(string: word)
        speech.voice = AVSpeechSynthesisVoice(language: "en-US")
        speech.rate = 0.45
        synthesizer.speak(speech)
    }

    func stop() {
        player?.pause()
        player = nil
        synthesizer.stopSpeaking(at: .immediate)
    }
}

struct PracticeView: View {
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .body) private var answerMarkWidth: CGFloat = 22
    @FocusState private var spellingFocused: Bool
    @State private var spelling = ""
    @State private var hintVisible = false
    @State private var nextLoading = false
    let store: StudyStore
    let account: AccountSession
    let roundID: UUID
    let openRound: (UUID) -> Void

    private var round: StudyRound? {
        guard store.state.round?.id == roundID else { return nil }
        return store.state.round
    }

    private var receipt: StudyReceipt? {
        store.state.receipts.last { $0.id == roundID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let round, let prompt = round.current, let word = word(for: prompt) {
                    VStack(spacing: 0) {
                        header(round)
                        practice(round, prompt: prompt, word: word)
                    }
                } else if let receipt {
                    result(receipt)
                } else {
                    ContentUnavailableView("练习无法继续", systemImage: "exclamationmark.circle")
                }
            }
            .background(StudyTheme.background)
            .toolbar(.hidden, for: .navigationBar)
        }
        .tint(StudyTheme.accent)
        .onChange(of: round?.current?.id, initial: true) { _, _ in
            spelling = ""
            hintVisible = false
            spellingFocused = false
            if let round, let prompt = round.current,
               (prompt.kind == .listening || prompt.kind == .audioWord), round.feedback == nil,
               let word = word(for: prompt) {
                WordSpeech.shared.say(word.text, audioURL: word.audioUS)
            }
        }
        .onDisappear { WordSpeech.shared.stop() }
        .task(id: receipt?.id) {
            guard let receipt, receipt.topics != nil, receipt.synced != true else { return }
            while account.busy { try? await Task.sleep(for: .milliseconds(200)) }
            if await account.submit(receipt) {
                store.markSynced(receipt.id, synced: true)
            }
        }
        .alert("操作未完成", isPresented: Binding(
            get: { store.alert != nil },
            set: { shown in if !shown { store.alert = nil } }
        )) {
            Button("好", role: .cancel) { store.alert = nil }
        } message: {
            Text(store.alert ?? "")
        }
    }

    private func word(for prompt: StudyPrompt) -> VocabularyWord? {
        store.state.words.first { $0.id == prompt.wordID }
    }

    private func header(_ round: StudyRound) -> some View {
        let percent = Int((Double(round.position + 1) / Double(max(1, round.prompts.count))) * 100)
        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34, alignment: .leading)
                }
                .accessibilityLabel("返回今天")
                Text(round.mode == .learning ? "需学习 \(round.wordIDs.count)" : "需复习 \(round.wordIDs.count)")
                    .font(.headline)
                Spacer()
                Text("当前进度：\(percent)%")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            ProgressView(value: Double(round.position + 1), total: Double(max(1, round.prompts.count)))
                .tint(StudyTheme.accent)
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(StudyTheme.background)
    }

    private func practice(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> some View {
        let showingBack = round.feedback?.correct == true && showsDetail(round, prompt: prompt, word: word)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if showingBack {
                    detailCard(word)
                } else {
                    questionCard(round, prompt: prompt, word: word)
                    if prompt.kind == .spelling {
                        spellingInput(feedback: round.feedback)
                    } else {
                        optionGrid(prompt, feedback: round.feedback)
                    }
                    if let feedback = round.feedback {
                        Label(feedback.correct ? "答对了" : "正确答案是 \(feedback.expected)",
                              systemImage: feedback.correct ? "checkmark.circle.fill" : "xmark.circle")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(feedback.correct ? StudyTheme.accent : Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: 600)
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .id(showingBack)
        .id(prompt.id)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let feedback = round.feedback {
                feedbackBar(feedback, round: round)
            } else {
                actionBar(word)
            }
        }
    }

    private func questionCard(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> some View {
        let showMedia = prompt.kind == .sentence || (round.mode == .review && prompt.kind == .meaning)
        let showSentence = prompt.kind == .sentence || (round.mode == .review && prompt.kind == .meaning)
        return VStack(spacing: 14) {
            if showMedia {
                media(word)
            }
            if prompt.kind == .audioWord {
                Button {
                    WordSpeech.shared.say(word.text, audioURL: word.audioUS)
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 34, weight: .medium))
                        .frame(width: 78, height: 78)
                        .background(StudyTheme.accent.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放发音")
            } else {
                Text(word.text)
                    .font(.system(size: 36, weight: .bold))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            phoneticRow(word)
            if showSentence, let sentence = word.example {
                VStack(alignment: .leading, spacing: 8) {
                    highlightedSentence(sentence, word: word.text)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                    if (hintVisible || round.feedback?.correct == false), let translation = word.exampleTranslation {
                        Text(translation)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(.background, in: RoundedRectangle(cornerRadius: 22))
    }

    private func media(_ word: VocabularyWord) -> some View {
        Group {
            if let imageURL = word.imageURL, let url = URL(string: imageURL) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if phase.error != nil {
                        mediaPlaceholder
                    } else {
                        ZStack {
                            mediaPlaceholder
                            ProgressView()
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 18))
            } else {
                mediaPlaceholder
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
            }
        }
    }

    private var mediaPlaceholder: some View {
        ZStack {
            LinearGradient(colors: [StudyTheme.accent.opacity(0.12), Color(.secondarySystemBackground)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "photo")
                .font(.largeTitle)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
    }

    private func phoneticRow(_ word: VocabularyWord) -> some View {
        HStack(spacing: 8) {
            if let phonetic = word.phoneticUS {
                Text("美 \(phonetic)")
            } else if let phonetic = word.phoneticUK {
                Text("英 \(phonetic)")
            }
            if word.audioUS != nil || word.phoneticUS != nil {
                Button {
                    WordSpeech.shared.say(word.text, audioURL: word.audioUS)
                } label: {
                    Image(systemName: "speaker.wave.2")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放单词发音")
            }
            if let phonetic = word.phoneticUK {
                Text("英 \(phonetic)")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
    }

    private func highlightedSentence(_ sentence: String, word: String) -> Text {
        guard let range = sentence.range(of: word, options: .caseInsensitive) else {
            return Text(sentence)
        }
        let before = String(sentence[..<range.lowerBound])
        let match = String(sentence[range])
        let after = String(sentence[range.upperBound...])
        return Text(before) + Text(match).bold() + Text(after)
    }

    private func optionGrid(_ prompt: StudyPrompt, feedback: AnswerFeedback?) -> some View {
        ChoiceGridLayout {
            ForEach(prompt.choices, id: \.self) { choice in
                option(choice, feedback: feedback)
            }
        }
    }

    private func option(_ choice: String, feedback: AnswerFeedback?) -> some View {
        let isExpected = feedback?.expected == choice
        let isMiss = feedback?.response == choice && feedback?.correct == false
        return Button {
            store.answer(choice, roundID: roundID)
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Text(choice)
                    .font(.body.weight(.medium))
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isMiss ? "xmark.circle.fill" : "checkmark.circle.fill")
                    .frame(width: answerMarkWidth)
                    .foregroundStyle(isMiss ? Color.red : StudyTheme.accent)
                    .opacity(isExpected || isMiss ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, minHeight: 88, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                isExpected ? StudyTheme.accent.opacity(0.12) :
                    (isMiss ? Color.red.opacity(0.12) : Color(.secondarySystemGroupedBackground)),
                in: RoundedRectangle(cornerRadius: 16)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(isExpected ? StudyTheme.accent.opacity(0.55) :
                                      (isMiss ? Color.red.opacity(0.45) : .clear), lineWidth: 1)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .disabled(feedback != nil)
        .accessibilityLabel(Text(choice))
        .accessibilityValue(isExpected ? "正确答案" : (isMiss ? "答错" : ""))
        .accessibilityIdentifier("practice.choice")
    }

    private func spellingInput(feedback: AnswerFeedback?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("输入英文单词", text: $spelling)
                .font(.title3.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($spellingFocused)
                .disabled(feedback != nil)
                .padding(14)
                .background(.background, in: RoundedRectangle(cornerRadius: 14))
                .onSubmit { submitSpelling() }
            if feedback == nil {
                Button("确认拼写") { submitSpelling() }
                    .buttonStyle(.glassProminent)
                    .disabled(spelling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func submitSpelling() {
        guard !spelling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.answer(spelling, roundID: roundID)
        spellingFocused = false
    }

    private func actionBar(_ word: VocabularyWord) -> some View {
        HStack(spacing: 28) {
            Button {
                hintVisible.toggle()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "lightbulb")
                    Text("提示").font(.caption)
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(hintVisible)
            Button {
                if let url = word.sentenceAudioURL {
                    WordSpeech.shared.say(word.example ?? word.text, audioURL: url)
                } else {
                    WordSpeech.shared.say(word.text, audioURL: word.audioUS)
                }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "speaker.wave.2")
                    Text("发音").font(.caption)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .font(.system(size: 20, weight: .medium))
        .foregroundStyle(StudyTheme.accent)
        .padding(.horizontal, 42)
        .padding(.vertical, 10)
        .background(.regularMaterial)
    }

    private func feedbackBar(_ feedback: AnswerFeedback, round: StudyRound) -> some View {
        Button {
            spelling = ""
            hintVisible = false
            store.advance(roundID: roundID)
        } label: {
            Text(!feedback.correct && round.needsCorrection == true ? "重新作答" :
                (round.position + 1 == round.prompts.count ? "结算本组" : "下一题"))
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .accessibilityIdentifier("practice.advance")
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.regularMaterial)
    }

    private func showsDetail(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> Bool {
        if prompt.kind == .sentence { return true }
        return round.missedWords.contains(word.id)
    }

    private func detailCard(_ word: VocabularyWord) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(word.text)
                    .font(.system(size: 38, weight: .bold))
                Spacer()
                Label("答对了", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(StudyTheme.accent)
            }
            phoneticRow(word)
            Text(word.meaning)
                .font(.title3)
                .fixedSize(horizontal: false, vertical: true)
            if let sentence = word.example {
                VStack(alignment: .leading, spacing: 8) {
                    highlightedSentence(sentence, word: word.text)
                        .font(.body)
                    if let translation = word.exampleTranslation {
                        Text(translation).font(.subheadline).foregroundStyle(.secondary)
                    }
                    media(word)
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .padding(20)
        .background(.background, in: RoundedRectangle(cornerRadius: 22))
    }

    private func result(_ receipt: StudyReceipt) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label("\(receipt.mode.title)完成", systemImage: "checkmark.seal.fill")
                    .font(.title.weight(.semibold))
                    .foregroundStyle(StudyTheme.accent)
                LabeledContent("本组单词", value: "\(receipt.wordCount) 词")
                LabeledContent("答对", value: "\(receipt.correctAnswers) / \(receipt.attempts) 题")
                LabeledContent("答错过的词", value: "\(receipt.missedWords) 词")
                if let ids = receipt.wordIDs {
                    Divider()
                    ForEach(ids, id: \.self) { id in
                        if let word = store.state.words.first(where: { $0.id == id }) {
                            LabeledContent(word.text, value: word.meaning)
                        }
                    }
                }
                if receipt.topics != nil {
                    Label(receipt.synced == true ? "已同步到百词斩账号" : "正在同步到百词斩账号…",
                          systemImage: receipt.synced == true ? "checkmark.icloud" : "arrow.triangle.2.circlepath")
                        .font(.footnote)
                        .foregroundStyle(receipt.synced == true ? StudyTheme.accent : .secondary)
                } else {
                    Text("本组进度已保存在此 iPhone")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if hasNextGroup(receipt) {
                    Button {
                        Task { await startNext(receipt) }
                    } label: {
                        if nextLoading {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text("下一组").frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(nextLoading)
                }
                Button { dismiss() } label: {
                    Text("休息一下").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
            .padding(24)
            .frame(maxWidth: 460, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 24))
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }

    private func hasNextGroup(_ receipt: StudyReceipt) -> Bool {
        if receipt.topics != nil {
            return account.plan?.nextGroup(receipt.mode, at: .now) != nil
        }
        return !store.state.available(receipt.mode, now: .now).isEmpty
    }

    private func startNext(_ receipt: StudyReceipt) async {
        if receipt.topics != nil, let plan = account.plan,
           let group = plan.nextGroup(receipt.mode, at: .now) {
            nextLoading = true
            defer { nextLoading = false }
            do {
                let words = try await account.loadGroupWords(for: group)
                if let id = store.begin(group, words: words) { openRound(id) }
            } catch {
                store.alert = "载入下一组失败：\(error.localizedDescription)"
            }
            return
        }
        if let id = store.begin(receipt.mode) { openRound(id) }
    }
}
