import SwiftUI
import CoreText

enum ChineseFace: String, CaseIterable {
    case automatic, system, ark12
    static let preference = "study.font.zh"
    var title: String {
        switch self {
        case .automatic: "跟随界面"
        case .system: "系统默认"
        case .ark12: "方舟像素 12px"
        }
    }
}

enum EnglishFace: String, CaseIterable {
    case original, system, serif, rounded, ark10, ark12
    static let preference = "study.font.en"
    var title: String {
        switch self {
        case .original: "跟随界面"
        case .system: "系统无衬线"
        case .serif: "系统衬线"
        case .rounded: "系统圆体"
        case .ark10: "方舟像素 10px"
        case .ark12: "方舟像素 12px"
        }
    }
}

/// Font names come from the original TTF name table, not the file names.
/// The grid sizes in the names do not constrain the final point size.
struct StudyFonts: Equatable {
    static let hans = "Ark-Pixel-12px-Prop-zh-Hans-Regular"
    static let latin10 = "Ark-Pixel-10px-Prop-latin-Regular"
    static let latin12 = "Ark-Pixel-12px-Prop-latin-Regular"

    static let ipaFace = "PocketPhonetic-Regular"
    private static let ipaCharacters: CFCharacterSet? = {
        let face = CTFontCreateWithName(ipaFace as CFString, 17, nil)
        guard CTFontCopyPostScriptName(face) as String == ipaFace else { return nil }
        return CTFontCopyCharacterSet(face)
    }()

    var zh: ChineseFace = .automatic
    var en: EnglishFace = .original
    var pocket = false
    var cacheKey: String { (pocket ? "pocket/" : "classic/") + zh.rawValue + "/" + en.rawValue }
    var drawsOriginalPixels: Bool { en == .original }
    var pixelChinese: Bool { zh == .ark12 || (zh == .automatic && pocket) }
    private var pixelEnglish: Bool { en == .ark10 || en == .ark12 || (en == .original && pocket) }

    private func pixel(_ name: String, _ size: CGFloat, _ style: Font.TextStyle?) -> Font {
        if let style { return .custom(name, size: size, relativeTo: style) }
        // Geometry-based and pre-scaled sizes should not scale a second time.
        return .custom(name, fixedSize: size)
    }

    func chinese(_ size: CGFloat, _ original: Font, relativeTo style: Font.TextStyle? = nil) -> Font {
        pixelChinese ? pixel(Self.hans, size, style) : original
    }

    func english(_ size: CGFloat, _ original: Font, weight: Font.Weight = .regular,
                 relativeTo style: Font.TextStyle? = nil) -> Font {
        let design: Font.Design
        switch en {
        case .original: return pocket ? pixel(Self.latin12, size, style) : original
        case .ark10: return pixel(Self.latin10, size, style)
        case .ark12: return pixel(Self.latin12, size, style)
        case .system: design = .default
        case .rounded: design = .rounded
        case .serif: design = .serif
        }
        if let style { return .system(style, design: design, weight: weight) }
        return .system(size: size, weight: weight, design: design)
    }

    // Never mix a fallback glyph into the middle of a pronunciation. Preserve
    // the complete Unicode string (including combining marks) for VoiceOver.
    func phonetic(_ size: CGFloat, _ original: Font, relativeTo style: Font.TextStyle? = nil,
                  text: String) -> Font {
        guard pocket && pixelEnglish, let characters = Self.ipaCharacters,
              text.unicodeScalars.allSatisfy({ CFCharacterSetIsLongCharacterMember(characters, $0.value) }) else {
            return original
        }
        return pixel(Self.ipaFace, size, style)
    }

    /// A mnemonic or gloss may contain a headword in the other language.
    /// Keep it in a single Text so it wraps and reads as a single sentence.
    func mixed(_ text: String, size: CGFloat, original: Font, relativeTo style: Font.TextStyle? = nil) -> Text {
        let zhFont = chinese(size, original, relativeTo: style)
        let enFont = english(size, original, relativeTo: style)
        guard Self.containsHan(text) else { return Text(verbatim: text).font(enFont) }
        guard zhFont != enFont, text.contains(where: { $0.isASCII && $0.isLetter }) else {
            return Text(verbatim: text).font(zhFont)
        }
        var result = AttributedString(text)
        for run in text.split(whereSeparator: { !$0.isASCII && $0 != "’" && $0 != "‑" }) {
            if run.contains(where: \.isLetter), let span = Range(run.startIndex..<run.endIndex, in: result) {
                result[span].font = enFont
            }
        }
        return Text(result).font(zhFont)
    }

    static func containsHan(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: true
            default: false
            }
        }
    }

    func choice(_ text: String, size: CGFloat) -> Font {
        let original = Font.system(size: size, weight: .semibold)
        return Self.containsHan(text) ? chinese(size, original) : english(size, original, weight: .semibold)
    }
}

private struct StudyFontsKey: EnvironmentKey {
    static let defaultValue = StudyFonts()
}

extension EnvironmentValues {
    var studyFonts: StudyFonts {
        get { self[StudyFontsKey.self] }
        set { self[StudyFontsKey.self] = newValue }
    }
}

struct StudyFontScope: ViewModifier {
    var pocket: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(ChineseFace.preference) private var zh = ChineseFace.automatic
    @AppStorage(EnglishFace.preference) private var en = EnglishFace.original

    func body(content: Content) -> some View {
        content.environment(\.studyFonts, StudyFonts(zh: zh, en: en, pocket: pocket && !typeSize.isAccessibilitySize))
    }
}

struct StudyFontLink: View {
    var body: some View {
        NavigationLink { StudyFontSettings() } label: {
            Label("中英文字体", systemImage: "textformat")
        }
        .accessibilityIdentifier("settings.fonts")
    }
}

struct StudyFontSettings: View {
    @AppStorage(ChineseFace.preference) private var zh = ChineseFace.automatic
    @AppStorage(EnglishFace.preference) private var en = EnglishFace.original
    @AppStorage(PocketMode.preference) private var pocket = false
    private var fonts: StudyFonts { StudyFonts(zh: zh, en: en, pocket: pocket) }

    var body: some View {
        Form {
            Section("预览") {
                VStack(spacing: 10) {
                    if pocket && fonts.drawsOriginalPixels {
                        PocketWord(text: "adapt", ipa: nil, ink: .primary, scene: false)
                            .frame(height: 68)
                    } else {
                        Text(verbatim: "adapt")
                            .font(fonts.english(34, .largeTitle.bold(), weight: .bold, relativeTo: .largeTitle))
                    }
                    Text(verbatim: "/əˈdæpt/")
                        .font(fonts.phonetic(17, .body, relativeTo: .body, text: "/əˈdæpt/")).foregroundStyle(.secondary)
                    Text("适应，调整").font(fonts.chinese(20, .title3.weight(.semibold), relativeTo: .title3))
                    Divider()
                    if pocket {
                        PocketHeadword(text: "internationalization", size: 24)
                    }
                    Text(verbatim: "We adapt to change.")
                        .font(fonts.english(17, .system(.body, design: .serif), relativeTo: .body))
                    Text("我们适应变化。").font(fonts.chinese(17, .body, relativeTo: .body))
                }
                .multilineTextAlignment(.center)
                .environment(\.studyFonts, fonts)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .accessibilityIdentifier("fonts.preview")
            }
            Section {
                Picker("中文字体", selection: $zh) {
                    ForEach(ChineseFace.allCases, id: \.self) { face in Text(face.title).tag(face) }
                }.pickerStyle(.menu).accessibilityIdentifier("fonts.chinese")
                Picker("英文字体", selection: $en) {
                    ForEach(EnglishFace.allCases, id: \.self) { face in Text(face.title).tag(face) }
                }.pickerStyle(.menu).accessibilityIdentifier("fonts.english")
            } footer: {
                Text("跟随界面时，掌机使用像素字体，经典界面保留原样。掌机的音标跟随英文像素风格，遇到未收录的符号时整行使用系统字体。10px 和 12px 表示字形网格。")
            }
            Section {
                Button("恢复默认字体") { zh = .automatic; en = .original }
                    .disabled(zh == .automatic && en == .original)
                    .accessibilityIdentifier("fonts.reset")
                NavigationLink("方舟像素字体许可") {
                    ScrollView {
                        Text(verbatim: Self.license).font(.footnote).textSelection(.enabled)
                            .padding().frame(maxWidth: .infinity, alignment: .leading)
                    }.navigationTitle("Ark Pixel Font").navigationBarTitleDisplayMode(.inline)
                }
            } footer: {
                Text("方舟像素字体由 TakWolf 设计。Pocket Phonetic 在其拉丁字形基础上补充英语音标，两者均采用 SIL Open Font License 1.1。")
            }
        }
        .navigationTitle("中英文字体").navigationBarTitleDisplayMode(.inline)
    }

    private static let license: String = {
        guard let url = Bundle.main.url(forResource: "ArkPixel-OFL", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "Ark Pixel Font © 2021 TakWolf · SIL Open Font License 1.1 · https://openfontlicense.org"
        }
        return text
    }()
}
