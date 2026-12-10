import AVFoundation
import SwiftUI

@MainActor
final class WordSpeech {
    static let shared = WordSpeech()
    private let synthesizer = AVSpeechSynthesizer()

    func say(_ word: String) {
        synthesizer.stopSpeaking(at: .immediate)
        let speech = AVSpeechUtterance(string: word)
        speech.voice = AVSpeechSynthesisVoice(language: "en-US")
        speech.rate = 0.45
        synthesizer.speak(speech)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}

struct PracticeView: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var spellingFocused: Bool
    @State private var spelling = ""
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
                    practice(round, prompt: prompt, word: word)
                } else if let receipt {
                    result(receipt)
                } else {
                    ContentUnavailableView("练习无法继续", systemImage: "exclamationmark.circle")
                }
            }
            .background(StudyTheme.background)
            .navigationTitle(round?.mode.title ?? "结算")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .tint(StudyTheme.accent)
        .onChange(of: round?.current?.id, initial: true) { _, _ in
            spelling = ""
            spellingFocused = false
            if let round, let prompt = round.current,
               (prompt.kind == .listening || prompt.kind == .audioWord), round.feedback == nil, let word = word(for: prompt) {
                WordSpeech.shared.say(word.text)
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

    private func hasNextGroup(_ receipt: StudyReceipt) -> Bool {
        if receipt.topics != nil {
            return account.plan?.nextGroup(receipt.mode, at: .now) != nil
        }
        return !store.state.available(receipt.mode, now: .now).isEmpty
    }

    private func startNext(_ receipt: StudyReceipt) -> UUID? {
        if receipt.topics != nil, let plan = account.plan,
           let group = plan.nextGroup(receipt.mode, at: .now) {
            return store.begin(group, plan: plan)
        }
        return store.begin(receipt.mode)
    }

    private func practice(_ round: StudyRound, prompt: StudyPrompt, word: VocabularyWord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("第 \(round.position + 1) / \(round.prompts.count) 题")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    ProgressView(value: Double(round.position), total: Double(max(1, round.prompts.count)))
                        .accessibilityLabel("本组练习进度")
                }
                question(prompt, word: word)
                if prompt.kind == .spelling {
                    spellingInput(feedback: round.feedback)
                } else {
                    VStack(spacing: 10) {
                        ForEach(prompt.choices, id: \.self) { choice in
                            option(choice, feedback: round.feedback)
                        }
                    }
                }
            }
            .frame(maxWidth: 600)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if let feedback = round.feedback { feedbackBar(feedback) }
        }
    }

    private func question(_ prompt: StudyPrompt, word: VocabularyWord) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(prompt.kind.instruction)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            switch prompt.kind {
            case .meaning:
                HStack {
                    Text(word.text).font(.largeTitle.weight(.semibold))
                    audioButton(word)
                }
            case .sentence:
                Text(word.example ?? word.text)
                    .font(.title2.weight(.medium))
            case .listening, .audioWord:
                audioButton(word).labelStyle(.titleAndIcon)
            case .spelling:
                Text(word.meaning).font(.title2.weight(.medium))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 23))
    }

    private func audioButton(_ word: VocabularyWord) -> some View {
        Button("播放发音", systemImage: "speaker.wave.2") { WordSpeech.shared.say(word.text) }
            .buttonStyle(.bordered)
    }

    private func option(_ choice: String, feedback: AnswerFeedback?) -> some View {
        let isExpected = feedback?.expected == choice
        let isMiss = feedback?.response == choice && feedback?.correct == false
        return Button {
            store.answer(choice, roundID: roundID)
        } label: {
            HStack(spacing: 12) {
                Text(choice).font(.body.weight(.medium))
                Spacer(minLength: 6)
                if isExpected { Image(systemName: "checkmark.circle.fill").foregroundStyle(StudyTheme.accent) }
                if isMiss { Image(systemName: "xmark.circle.fill").foregroundStyle(.orange) }
            }
            .foregroundStyle(.primary)
            .padding(16)
            .background(isExpected ? StudyTheme.accent.opacity(0.1) : Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(feedback != nil)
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

    private func feedbackBar(_ feedback: AnswerFeedback) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                feedback.correct ? "答对了" : "正确答案是 \(feedback.expected)",
                systemImage: feedback.correct ? "checkmark.circle.fill" : "xmark.circle"
            )
            .font(.subheadline.weight(.medium))
            .foregroundStyle(feedback.correct ? StudyTheme.accent : Color.orange)
            Button {
                spelling = ""
                store.advance(roundID: roundID)
            } label: {
                Text(!feedback.correct && round?.needsCorrection == true ? "重新作答" :
                    (round.map { $0.position + 1 == $0.prompts.count } == true ? "结算本组" : "下一题"))
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.regularMaterial)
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
                        if let id = startNext(receipt) { openRound(id) }
                    } label: {
                        Text("下一组").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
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
}
