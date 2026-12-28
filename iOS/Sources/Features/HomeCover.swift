import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

/// The system picker grants access only to the chosen item. Keep one bounded,
/// oriented JPEG in private application support, outside study data and exports.
actor CoverFile {
    private let directory: URL
    private var url: URL { directory.appendingPathComponent("cover.jpg") }

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("HomeAppearance", isDirectory: true)) {
        self.directory = directory
    }

    static func thumbnail(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }

    func read() throws -> CGImage? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Self.thumbnail(Data(contentsOf: url))
    }

    func replace(with data: Data) throws -> CGImage {
        let bitmap = try Self.thumbnail(data)
        let output = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(writer, bitmap, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        try Task.checkCancellation()
        try (output as Data).write(to: url, options: [.atomic, .completeFileProtection])
        return bitmap
    }

    func remove() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}

@Observable @MainActor
final class HomeCover {
    static let shared = HomeCover()
    private let file = CoverFile()
    private(set) var image: CGImage?
    private(set) var busy = false
    private var loaded = false
    var error: String?

    func load() async {
        guard !loaded, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            image = try await file.read()
            loaded = true
        } catch { self.error = "无法读取封面，请重新选择照片或恢复默认山景。" }
    }

    func change(_ item: PhotosPickerItem?) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if let item {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                image = try await file.replace(with: data)
            } else {
                try await file.remove()
                image = nil
            }
            loaded = true
            error = nil
        } catch {
            self.error = item == nil ? "恢复失败，请稍后重试。" : "未能载入这张照片，已保留原封面。请检查照片能否在本机打开。"
        }
    }
}

struct CoverEditor: View {
    @State private var selection: PhotosPickerItem?
    @AppStorage("study.cover.position") private var position = 0.5
    @Environment(\.studyAppearance) private var theme
    private var cover: HomeCover { .shared }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    Label("今日计划", systemImage: "book").font(.subheadline.weight(.medium))
                    Text("新学与复习").font(.title2.bold())
                    Text("从这里继续学习").font(.subheadline)
                }
                .foregroundStyle(theme.ink)
                .padding(20)
                .frame(maxWidth: .infinity, minHeight: 176, alignment: .leading)
                .background { PlanSky() }
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .listRowInsets(EdgeInsets())
                .accessibilityHidden(true)
                PhotosPicker(selection: $selection, matching: .images) {
                    HStack {
                        Label(cover.image == nil ? "从相册选择" : "更换照片", systemImage: "photo.on.rectangle")
                        Spacer()
                        if cover.busy { ProgressView() }
                    }
                }
                .disabled(cover.busy)
                .accessibilityIdentifier("cover.choose")
                if cover.image != nil {
                    VStack(alignment: .leading) {
                        Text("取景位置")
                        Slider(value: $position, in: 0...1) {
                            Text("取景位置")
                        } minimumValueLabel: { Text("左上") } maximumValueLabel: { Text("右下") }
                    }.font(.subheadline)
                }
                if cover.image != nil || cover.error != nil {
                    Button("恢复默认山景", systemImage: "arrow.counterclockwise") {
                        Task { await cover.change(nil); if cover.error == nil { position = 0.5 } }
                    }.disabled(cover.busy).accessibilityIdentifier("cover.reset")
                }
                if let message = cover.error { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("照片仅保存在这台设备上，供本机各账号共用。更换或恢复封面不会修改相册原图。")
            }
        }
        .navigationTitle("首页封面").navigationBarTitleDisplayMode(.inline)
        .task { await cover.load() }
        .onChange(of: selection) { _, item in
            guard let item else { return }
            selection = nil
            Task { await cover.change(item); if cover.error == nil { position = 0.5 } }
        }
    }
}
