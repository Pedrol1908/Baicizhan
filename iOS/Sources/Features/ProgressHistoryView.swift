import SwiftUI

struct ProgressHistoryView: View {
    let store: StudyStore
    let account: AccountSession
    var showsOverview = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if showsOverview {
                    Section("学习概览") {
                        NavigationLink {
                            StudyDashboard(store: store, account: account)
                        } label: {
                            Label("学习数据中心", systemImage: "chart.xyaxis.line")
                        }.accessibilityIdentifier("progress.dashboard")
                        NavigationLink { QualityReport(store: store) } label: {
                            Label("学习质量与趋势", systemImage: "chart.bar.xaxis")
                        }.accessibilityIdentifier("progress.trend")
                        if account.signedIn, account.planIsCurrent, let plan = account.plan, plan.isCurrent(at: .now) {
                            NavigationLink { MemoryWordsView(account: account, bookID: plan.bookId) } label: {
                                Label("记忆曲线", systemImage: "waveform.path.ecg")
                            }.accessibilityIdentifier("progress.memory")
                            NavigationLink {
                                List {
                                    ForEach(ReviewCalendar(plan: plan, at: .now).upcoming) { day in
                                        NavigationLink {
                                            MemoryWordsView(account: account, bookID: plan.bookId, filter: .day(day.id))
                                        } label: {
                                            LabeledContent(day.label, value: "预计 \(day.topics.count) 词")
                                        }
                                    }
                                }.navigationTitle("未来 7 天")
                            } label: {
                                Label("复习日历", systemImage: "calendar")
                            }.accessibilityIdentifier("progress.calendar")
                        } else {
                            NavigationLink { LearningAnalysis(journal: store.training) } label: {
                                Label("本机记忆预测", systemImage: "brain.head.profile")
                            }
                        }
                    }
                }
                if account.signedIn {
                    Section {
                        if let entries = account.bookProgress {
                            if entries.isEmpty {
                                Text("账号书架暂无词书").foregroundStyle(.secondary)
                            }
                            ForEach(entries) { entry in
                                let book = account.officialBooks.first { $0.id == entry.id }
                                if let book {
                                    NavigationLink {
                                        OfficialBookDetail(book: book, account: account, allowsSwitch: false)
                                    } label: {
                                        progressRow(entry, book: book)
                                    }
                                    .accessibilityIdentifier("progress.book.\(entry.id)")
                                } else {
                                    progressRow(entry, book: nil)
                                }
                            }
                        } else if account.progressUnavailable {
                            Button("读取账号词书进度失败，点此重试") { Task { await account.refreshBooks() } }
                        } else {
                            ProgressView("正在读取账号词书进度…")
                        }
                    } header: {
                        Text("我的词书进度")
                    } footer: {
                        if account.catalogUnavailable {
                            Text("官方词书目录读取失败，下拉可重试。")
                        } else if let time = account.booksReadAt {
                            Text("账号进度更新于 \(time.formatted(date: .omitted, time: .standard))")
                        }
                    }
                } else {
                    Section("本机学习统计") {
                        LabeledContent("已学词数", value: store.state.progress.count.formatted())
                        LabeledContent("完成组数", value: store.state.receipts.count.formatted())
                    }
                }
                Section("结算记录") {
                    if store.state.receipts.isEmpty {
                        Text("完成一组练习后，结算会显示在这里。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.state.receipts.reversed()) { receipt in
                        if receipt.wordIDs?.isEmpty == false {
                            NavigationLink {
                                ReceiptDetailView(store: store, receipt: receipt)
                            } label: {
                                receiptRow(receipt)
                            }
                        } else {
                            receiptRow(receipt)
                        }
                    }
                }
                Section("同步状态") {
                    LabeledContent("练习结算记录", value: "本机保存")
                    LabeledContent("待同步到账号", value: "\(store.state.pendingSync.count) 组")
                    LabeledContent("百词斩账号计划", value: account.plan != nil ? "已读取" : (account.signedIn ? "待读取" : "待登录"))
                }
            }
            .refreshable { await account.refreshBooks() }
            .navigationTitle(showsOverview ? "进度" : (account.signedIn ? "词书与结算" : "结算记录"))
            .navigationBarTitleDisplayMode(showsOverview ? .automatic : .inline)
            .toolbar {
                if !showsOverview {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                }
            }
        }
    }

    private func progressRow(_ entry: AccountBookProgress, book: OfficialBook?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(book?.name ?? "词书 #\(entry.id)").font(.headline)
            BookProgressDetail(entry: entry, total: book?.totalWords)
        }
        .padding(.vertical, 3)
    }

    private func receiptRow(_ receipt: StudyReceipt) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(receipt.mode.title) · \(receipt.wordCount) 词")
                Text(receipt.date, format: .dateTime.month().day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if receipt.missedWords > 0 {
                    Text("答错过 \(receipt.missedWords) 词")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(receipt.accuracy, format: .percent.precision(.fractionLength(0)))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ReceiptDetailView: View {
    let store: StudyStore
    let receipt: StudyReceipt

    var body: some View {
        let cards = ReceiptCards(receipt: receipt, state: store.state)
        List {
            Section {
                LabeledContent("本组作答", value: "\(receipt.correctAnswers) / \(receipt.attempts) 题答对")
                LabeledContent("答错过的词", value: "\(receipt.missedWords) 词")
                if receipt.nativeRound != nil {
                    LabeledContent("账号同步", value: receipt.synced == true ? "已确认" : "待核对")
                }
            } header: {
                Text(receipt.date, format: .dateTime.year().month().day().hour().minute())
            } footer: {
                Text("本机保存的这次练习，包含订正与回练。")
            }
            if !cards.missed.isEmpty {
                Section {
                    RecallButton(title: "回看错词", words: cards.missed, pronunciation: store.state.allowsReplay)
                }
            }
            ReportCard(receipt: receipt, store: store, cards: cards)
            if !cards.words.isEmpty {
                Section {
                    RecallButton(title: "回看全组", words: cards.words, pronunciation: store.state.allowsReplay)
                }
            }
            Section("本组单词") {
                if !cards.hasMissList && receipt.missedWords > 0 {
                    Text("旧记录只保存了错词数量。").font(.footnote).foregroundStyle(.secondary)
                }
                if cards.words.count < receipt.wordCount {
                    Text("部分历史词卡已不可用。").font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(cards.words) { word in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(word.text).font(.headline)
                            if cards.missedIDs.contains(word.id) {
                                Label("答错过", systemImage: "arrow.counterclockwise.circle")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text(word.meaning).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(receipt.mode.title + "记录")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BookProgressDetail: View {
    let entry: AccountBookProgress?
    let total: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let learned = entry?.learned, let total {
                Text("已学 \(learned) / \(total) 词")
                if total > 0 && learned <= total {
                    ProgressView(value: Double(learned), total: Double(total))
                        .accessibilityHidden(true)
                }
            } else if let learned = entry?.learned {
                Text("已学 \(learned) 词 · 总词数待获取")
            } else if let total {
                Text("共 \(total) 词 · 暂无账号进度")
            } else {
                Text("词数待获取")
            }
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }
}
