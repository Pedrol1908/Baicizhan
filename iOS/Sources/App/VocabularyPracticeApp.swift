import SwiftUI

@main
@MainActor
struct VocabularyPracticeApp: App {
    @State private var store = StudyStore()

    var body: some Scene {
        WindowGroup {
            RootView(store: store)
        }
    }
}

private struct RoundPresentation: Identifiable {
    let id: UUID
}

enum StudyTheme {
    static let accent = Color(red: 0.06, green: 0.45, blue: 0.38)
    static let background = Color(.systemGroupedBackground)
}

struct RootView: View {
    let store: StudyStore
    @State private var account = AccountSession()
    @Environment(\.scenePhase) private var phase
    @State private var presentation: RoundPresentation?

    var body: some View {
        TabView {
            Tab("今天", systemImage: "sun.max") {
                TodayView(store: store, account: account, openRound: { presentation = RoundPresentation(id: $0) })
            }
            Tab("词库", systemImage: "books.vertical") {
                LibraryView(store: store)
            }
            Tab("进度", systemImage: "chart.bar.xaxis") {
                ProgressHistoryView(store: store, account: account)
            }
        }
        .tint(StudyTheme.accent)
        .task(id: phase) {
            if phase == .active { await account.refreshIfNeeded() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .sheet(item: $presentation) { item in
            PracticeView(store: store, roundID: item.id) { next in
                presentation = RoundPresentation(id: next)
            }
        }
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
