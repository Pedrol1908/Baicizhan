import SwiftUI
import UniformTypeIdentifiers

struct TrainingDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
    let bytes: Data

    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw StudyArchive.Issue.damaged }
        self.bytes = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

struct BackupCenter: View {
    let journal: TrainingJournal
    @State private var document: TrainingDocument?
    @State private var format: UTType = .json
    @State private var exporting = false
    @State private var importing = false
    @State private var pending: StudyArchive?
    @State private var confirmation = false
    @State private var busy = false
    @State private var status = ""
    @State private var undo = false

    var body: some View {
        Form {
            Section {
                Button("保存 JSON 备份", systemImage: "externaldrive.badge.plus") { export(.json) }
                    .accessibilityIdentifier("backup.json")
                Button("导出作答明细 CSV", systemImage: "tablecells") { export(.commaSeparatedText) }
                    .accessibilityIdentifier("backup.csv")
            } header: { Text("保存到「文件」") }
            footer: {
                Text("JSON 包含本机答题历史、专项训练、易混词、笔记、收藏和词本。CSV 仅供查阅。文件未加密，请妥善保管。")
            }
            Section {
                Button("选择 JSON 备份", systemImage: "arrow.down.doc") {
                    status = ""
                    pending = nil
                    importing = true
                }.accessibilityIdentifier("backup.import")
                if let pending {
                    let records = pending.records
                    LabeledContent("备份时间", value: pending.created.formatted())
                    LabeledContent("作答记录", value: "\(records.insights?.rounds.values.reduce(0) { $0 + $1.count } ?? 0) 条")
                    LabeledContent("个人词卡", value: "\(records.insights?.cards.count ?? 0) 张")
                    LabeledContent("易混词", value: "\(records.pairs.count) 对")
                    Button("恢复这份备份", role: .destructive) { confirmation = true }
                }
                if undo {
                    Button("撤销刚才的恢复") {
                        do {
                            try journal.undoRestore()
                            undo = false
                            status = "已还原恢复前的记录。"
                        } catch { status = error.localizedDescription }
                    }
                }
            } header: { Text("恢复本机训练记录") }
            footer: {
                Text("账号备份仅适用于本机原有账号档案。游客档案单独保存。单个 JSON 文件限 32 MB。恢复不会改变登录状态、官方计划、待同步记录、练习进度或设置。")
            }
            if busy { ProgressView("正在处理") }
            if !status.isEmpty { Text(status).font(.callout) }
        }
        .disabled(busy)
        .navigationTitle("导出与备份").navigationBarTitleDisplayMode(.inline)
        .fileExporter(isPresented: $exporting, document: document, contentType: format,
                      defaultFilename: format == .json ? "单词练习-本机备份" : "单词练习-作答明细") { result in
            switch result {
            case .success: status = "文件已保存。"
            case .failure(let error): status = error.localizedDescription
            }
            document = nil
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do { load(try result.get()) }
            catch { status = error.localizedDescription }
        }
        .alert("替换当前本机训练记录？", isPresented: $confirmation) {
            Button("取消", role: .cancel) {}
            Button("确认恢复", role: .destructive) {
                guard let pending else { return }
                do {
                    try journal.restore(pending)
                    self.pending = nil
                    undo = true
                    status = "恢复完成。离开本页前可撤销。"
                } catch { status = error.localizedDescription }
            }
        } message: { Text("备份后的笔记和训练变化会被替换。恢复前将自动保留一份本机副本。") }
    }

    private func export(_ type: UTType) {
        guard !busy else { return }
        busy = true
        status = ""
        let scope = journal.backupScope, data = journal.records
        Task {
            defer { busy = false }
            do {
                let raw = try await Task.detached(priority: .userInitiated) {
                    if type == .json { return try StudyArchive.encode(data, profile: scope) }
                    return StudyArchive.csv(data)
                }.value
                format = type
                document = TrainingDocument(raw)
                exporting = true
            } catch { status = error.localizedDescription }
        }
    }

    private func load(_ url: URL) {
        busy = true
        let scope = journal.backupScope
        Task {
            defer { busy = false }
            do {
                pending = try await Task.detached(priority: .userInitiated) {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    guard let bytes = try file.read(upToCount: StudyArchive.limit + 1) else { throw StudyArchive.Issue.damaged }
                    return try StudyArchive.decode(bytes, profile: scope)
                }.value
            } catch { status = error.localizedDescription }
        }
    }
}
