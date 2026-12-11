import SwiftUI

struct AccountPlanCard: View {
    let account: AccountSession
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.studyAppearance) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    let now: Date
    @State private var showingLogin = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("百词斩账号", systemImage: "person.crop.circle")
                    .font(.headline)
                Spacer()
                if account.busy {
                    ProgressView().accessibilityLabel("正在连接")
                } else if account.signedIn {
                    Button("刷新", systemImage: "arrow.clockwise") {
                        Task {
                            async let books: Void = account.refreshBooks()
                            await account.refresh()
                            await books
                        }
                    }.labelStyle(.iconOnly)
                }
            }
            if account.signedIn {
                if let plan = account.plan {
                    if let book = plan.book {
                        Text(book.title).font(.title2.weight(.semibold))
                        if let entry = account.bookProgress?.first(where: { $0.id == plan.bookId }) {
                            BookProgressDetail(entry: entry, total: account.officialBooks.first { $0.id == entry.id }?.totalWords)
                        }
                        Text("每日新学 \(book.dailyNew) 词 · 每组 \(book.groupSize) 词")
                            .font(.subheadline).foregroundStyle(.secondary)
                        let currentDay = plan.studyDay(at: now) == plan.studyDay(at: plan.readAt)
                        if theme == .standard {
                            row(currentDay ? "今日新学" : "上次新学", book.learning)
                            row(currentDay ? "今日复习" : "上次复习", book.review)
                        } else {
                            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 24))
                            layout {
                                PlanMeter(title: currentDay ? "今日新学" : "上次新学", groups: book.learning)
                                PlanMeter(title: currentDay ? "今日复习" : "上次复习", groups: book.review)
                            }
                        }
                    } else {
                        Text("账号当前没有在学词书。")
                    }
                    Text("上次读取 \(plan.readAt.formatted(.dateTime.month().day().hour().minute()))")
                        .font(.caption).foregroundStyle(.secondary)
                    if let report = account.syncReport {
                        Text(report)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .foregroundStyle(.secondary)
                    }
                } else if account.busy {
                    Text("正在读取账号的今日计划…").foregroundStyle(.secondary)
                }
            } else {
                Button("登录查看今日计划") { showingLogin = true }
                    .buttonStyle(.glassProminent)
            }
            if let message = account.message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if account.signedIn {
                PlanCardFill(corner: 26)
            } else {
                RoundedRectangle(cornerRadius: 26)
                    .fill(theme == .standard ? Color(.systemBackground) : theme.homeSurface(in: colorScheme))
            }
        }
        .sheet(isPresented: $showingLogin) { AccountLoginView(account: account) }
    }

    private func row(_ label: String, _ groups: PlanGroups?) -> some View {
        LabeledContent(label, value: groups.map { "\($0.done) / \($0.total) 组" } ?? "暂无任务")
            .monospacedDigit()
    }
}

private struct AccountLoginView: View {
    let account: AccountSession
    @Environment(\.dismiss) private var dismiss
    @State private var phone = ""
    @State private var code = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("11 位手机号", text: $phone)
                        .textContentType(.telephoneNumber)
                        .keyboardType(.numberPad)
                        .disabled(account.busy)
                        .onChange(of: phone) { _, _ in code = "" }
                    HStack {
                        SecureField("6 位短信验证码", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .disabled(account.busy)
                        TimelineView(.periodic(from: .now, by: 1)) { clock in
                            let wait = max(0, Int(ceil(account.resendAfter.timeIntervalSince(clock.date))))
                            Button(wait > 0 ? "\(wait) 秒" : "获取验证码") {
                                Task { await account.sendCode(to: phone) }
                            }
                            .disabled(wait > 0 || account.busy || !AccountClient.isPhone(phone))
                        }
                    }
                } footer: {
                    Text("手机号和验证码直接提交给百词斩。登录后可读取当前词书与今日计划。")
                }
                Section {
                    Button {
                        Task {
                            await account.signIn(phone: phone, code: code)
                            if account.signedIn { dismiss() }
                        }
                    } label: {
                        HStack {
                            Text("登录并读取计划")
                            Spacer()
                            if account.busy { ProgressView() }
                        }
                    }
                    .disabled(account.busy || account.sentTo != phone || !AccountClient.isCode(code))
                    if let message = account.message {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    } else if account.sentTo == phone {
                        Text("验证码已发送").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("百词斩账号登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(account.busy)
                }
            }
            .interactiveDismissDisabled(account.busy)
        }
    }
}
