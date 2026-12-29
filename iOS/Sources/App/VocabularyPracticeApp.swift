import SwiftUI

#if DEBUG && targetEnvironment(simulator)
private let reviewUIFixture = ProcessInfo.processInfo.environment["VOCABULARY_UI_TEST_PROGRESS"]
private let listeningUIFixture: URL? = ProcessInfo.processInfo.environment["VOCABULARY_UI_TEST_AUDIO"] == "silent"
    ? (try? SimulatorAudio.silentTrack()) : nil
#endif

@main
@MainActor
struct VocabularyPracticeApp: App {
    @State private var store = AccountProfiles().guestStore()

    #if DEBUG && targetEnvironment(simulator)
    init() {
        if let fixture = reviewUIFixture {
            let file = URL.temporaryDirectory.appending(path: "review-ui-test-\(UUID().uuidString).json")
            do {
                var bytes = Data(fixture.utf8)
                // Simulator only. Restore one long review queue through the same
                // decoder as an interrupted session. Normal group sizes stay intact.
                if ProcessInfo.processInfo.environment["PRACTICE_STRESS"] == "101" {
                    var payload = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
                    let words = try JSONDecoder().decode(StudyState.self, from: bytes).words
                    precondition(words.count == 101)
                    let queue = StudyRound(mode: .review, words: words, library: words)
                    payload["round"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(queue))
                    payload["automaticVoice"] = false
                    bytes = try JSONSerialization.data(withJSONObject: payload)
                }
                try bytes.write(to: file, options: .atomic)
            }
            catch { preconditionFailure("Cannot prepare the isolated review fixture: \(error)") }
            _store = State(initialValue: StudyStore(stateURL: file))
        }
    }
    #endif

    var body: some Scene {
        WindowGroup {
            RootView(store: store)
                .task { await Task.detached(priority: .utility) {
                    WordInsight.prepare()
                    _ = PaperIndex.uk.count
                    _ = WordSource.roots.count
                    _ = WordSource.all.count
                }.value }
                #if DEBUG && targetEnvironment(simulator)
                .preferredColorScheme(reviewUIFixture != nil && ProcessInfo.processInfo.arguments.contains("-previewDark") ? .dark : nil)
                #endif
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct TestPracticeViewport: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        let fixture = reviewUIFixture != nil ? ProcessInfo.processInfo.environment["PRACTICE_LAYOUT"] : nil
        switch fixture {
        case "compact": content.frame(width: 320, height: 530).clipped()
        case "large": content.dynamicTypeSize(.accessibility1).frame(width: 375, height: 615).clipped()
        default: content
        }
    }
}
#endif

extension EnvironmentValues {
    @Entry var practicePresented = false
}

private struct RoundPresentation: Identifiable {
    let id: UUID
}

enum StudyTheme {
    static let accent = Color(uiColor: .systemBlue)
    static let background = Color(.systemGroupedBackground)
}

struct RootView: View {
    let store: StudyStore
    @State private var account = AccountSession()


    #if DEBUG && targetEnvironment(simulator)
    init(store: StudyStore) {
        self.store = store
        if ProcessInfo.processInfo.environment["VOCABULARY_UI_TEST_ACCOUNT"] == "read-only" {
            _account = State(initialValue: SimulatorStudyAccount.makeSession())
        } else if reviewUIFixture != nil {
            _account = State(initialValue: AccountSession(client: AccountClient(configuration: .ephemeral)))
        }
    }
    #endif

    var body: some View {
        #if DEBUG && targetEnvironment(simulator)
        if let url = listeningUIFixture {
            NavigationStack { ListeningPlayer(url: url, title: "精听片段 · 测试数据", autoplay: false) }
        } else {
            tabs
        }
        #else
        tabs
        #endif
    }

    private var tabs: some View {
        let selected = account.profileStore ?? store
        return AccountTabs(store: selected, account: account)
            .id(ObjectIdentifier(selected))
            .onChange(of: ObjectIdentifier(selected)) { _, _ in
                Task { await PracticeMedia.shared.reset() }
            }
    }
}

private struct AccountTabs: View {
    let store: StudyStore
    let account: AccountSession
    @AppStorage(StudyAppearance.preference) private var appearance: StudyAppearance = .standard
    @Environment(\.scenePhase) private var phase
    @State private var presentation: RoundPresentation?
    var body: some View {
        TabView {
            Tab("今天", systemImage: "sun.max") {
                TodayView(store: store, account: account, openRound: { presentation = RoundPresentation(id: $0) })
            }
            Tab("词库", systemImage: "books.vertical") {
                LibraryView(store: store, account: account)
            }
            Tab("英语训练", systemImage: "waveform") {
                TrainingHome(store: store, account: account)
            }
            Tab("进度", systemImage: "chart.bar.xaxis") {
                ProgressHistoryView(store: store, account: account)
            }
            Tab("设置", systemImage: "gearshape") {
                SettingsView(store: store, account: account)
            }
        }
        .onAppear { RoundActivity.endPrevious() }
        .background {
            PracticeWidgetObserver(store: store, account: account, inPractice: presentation != nil)
        }
        .task(id: phase == .active && account.signedIn) {
            guard phase == .active, account.signedIn else { return }
            while !Task.isCancelled {
                await account.refreshBooks()
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        .tint(appearance.accent)
        .tabBarMinimizeBehavior(.onScrollDown)
        .environment(\.practicePresented, presentation != nil)
        .fullScreenCover(item: $presentation) { item in
            PracticeView(store: store, account: account, roundID: item.id) { next in
                presentation = RoundPresentation(id: next)
            }
            #if DEBUG && targetEnvironment(simulator)
            .modifier(TestPracticeViewport())
            #endif
        }
        .environment(\.studyAppearance, appearance)
        .modifier(StudyFontScope())
        .alert("操作未完成", isPresented: Binding(
            get: { store.alert != nil && presentation == nil },
            set: { shown in if !shown { store.alert = nil } }
        )) {
            Button("好", role: .cancel) { store.alert = nil }
        } message: {
            Text(store.alert ?? "")
        }
    }
}

/// Observe round state in this leaf. A new answer need not invalidate all
/// five tabs, their navigation stacks or the full-screen presentation.
private struct PracticeWidgetObserver: View {
    let store: StudyStore
    let account: AccountSession
    let inPractice: Bool
    @Environment(\.scenePhase) private var phase
    @State private var widgetDay = ReadingLibrary.day()

    private var snapshot: StudySnapshot? {
        .make(state: store.state, signedIn: account.signedIn, plan: account.planIsCurrent ? account.plan : nil, at: .now)
    }

    var body: some View {
        Color.clear.frame(width: 1, height: 1)
            .allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: PracticeWidgetUpdate.select(
                inPractice: inPractice, roundActive: store.state.round != nil,
                foreground: phase == .active, compute: { snapshot }
            ), initial: true) { _, update in
                if case .publish(let value) = update { StudySnapshot.publish(value) }
            }
            .task(id: phase) {
                guard phase == .active else { return }
                while !Task.isCancelled {
                    if widgetDay != ReadingLibrary.day() {
                        widgetDay = ReadingLibrary.day()
                        StudySnapshot.publish(snapshot)
                    }
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
    }
}
