import SwiftUI
import UIKit
import XCTest
@testable import VocabularyPractice

final class StudyFontTests: XCTestCase {
    @MainActor func testAppRegistersBothLanguagesAndIncludesLicense() throws {
        let files = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UIAppFonts") as? [String])
        for (filename, postscript) in [
            ("ark-pixel-12px-proportional-zh_hans.ttf", StudyFonts.hans),
            ("ark-pixel-10px-proportional-latin.ttf", StudyFonts.latin10),
            ("ark-pixel-12px-proportional-latin.ttf", StudyFonts.latin12),
            ("PocketPhonetic.ttf", StudyFonts.ipaFace)
        ] {
            XCTAssertTrue(files.contains(filename))
            XCTAssertNotNil(Bundle.main.url(forResource: filename, withExtension: nil))
            let face = try XCTUnwrap(UIFont(name: postscript, size: 24))
            XCTAssertEqual(face.fontName, postscript)
        }
        let license = try XCTUnwrap(Bundle.main.url(forResource: "ArkPixel-OFL", withExtension: "txt"))
        let content = try String(contentsOf: license, encoding: .utf8)
        XCTAssertTrue(content.contains("TakWolf"))
        XCTAssertTrue(content.contains("SIL OPEN FONT LICENSE Version 1.1"))
    }

    @MainActor func testPocketHeadwordsAndFeedbackSharePixelDefaults() {
        let pocket = StudyFonts(pocket: true)
        let classic = StudyFonts()
        let fallback = Font.system(size: 29, weight: .bold, design: .rounded)
        XCTAssertNotEqual(pocket.cacheKey, classic.cacheKey)
        XCTAssertEqual(classic.english(29, fallback), fallback)
        XCTAssertEqual(pocket.english(29, fallback), .custom(StudyFonts.latin12, fixedSize: 29))
        for word in ["adapt", "internationalization", "Non-English", "o’clock", "École"] {
            XCTAssertEqual(PocketHeadword.lines(word), 1)
            XCTAssertEqual(pocket.choice(word, size: 19), .custom(StudyFonts.latin12, fixedSize: 19))
        }
        XCTAssertEqual(PocketHeadword.lines("take into consideration"), 2)
        XCTAssertEqual(pocket.chinese(17, .body), .custom(StudyFonts.hans, fixedSize: 17))
        XCTAssertEqual(classic.chinese(17, .body), .body)
        let explicit = StudyFonts(zh: .system, en: .rounded, pocket: true)
        XCTAssertEqual(explicit.chinese(17, .body), .body)
        XCTAssertEqual(explicit.english(29, .body, weight: .bold), fallback)
        XCTAssertFalse(explicit.drawsOriginalPixels)
        let mnemonic = "记住 adapt to a new school，适应新学校。"
        XCTAssertNotEqual(pocket.mixed(mnemonic, size: 17, original: .body),
                          StudyFonts(en: .ark10, pocket: true).mixed(mnemonic, size: 17, original: .body))
    }

    @MainActor func testPocketPhoneticsKeepStressAndFallbackByWholeLine() {
        let ipa = "/ˌɪntərˌnæʃənələˈzeɪʃən/ ɜː ɑ̃ ɚ ɔɪ ʊ ʒ ɡ ð θ ŋ"
        for face in [EnglishFace.original, .ark10, .ark12] {
            let fonts = StudyFonts(en: face, pocket: true)
            XCTAssertEqual(fonts.phonetic(17, .body, text: ipa), .custom(StudyFonts.ipaFace, fixedSize: 17))
            XCTAssertEqual(fonts.phonetic(17, .body, text: ipa + "未收录"), .body)
        }
        XCTAssertEqual(StudyFonts().phonetic(17, .body, text: ipa), .body)
        XCTAssertEqual(StudyFonts(en: .system, pocket: true).phonetic(17, .body, text: ipa), .body)
    }

    func testEnglishAndChineseAreIndependent() {
        let original = StudyFonts()
        let zhOnly = StudyFonts(zh: .ark12)
        let enOnly = StudyFonts(en: .ark10)
        XCTAssertNotEqual(ChineseFace.preference, EnglishFace.preference)
        XCTAssertTrue(zhOnly.drawsOriginalPixels)
        XCTAssertFalse(enOnly.drawsOriginalPixels)
        XCTAssertEqual(original.choice("adapt", size: 19), zhOnly.choice("adapt", size: 19))
        XCTAssertNotEqual(original.choice("adapt", size: 19), enOnly.choice("adapt", size: 19))
        XCTAssertEqual(original.choice("适应", size: 19), enOnly.choice("适应", size: 19))
        XCTAssertNotEqual(original.choice("适应", size: 19), zhOnly.choice("适应", size: 19))
        XCTAssertTrue(StudyFonts.containsHan("v. 适应、改编"))
        XCTAssertFalse(StudyFonts.containsHan("well-being"))
    }

    @MainActor func testFontPairsDoNotReuseEarlierMeasurements() {
        var style = ChoiceTypography(size: 19, dense: false, tight: false, type: .large, bold: false,
                                     locale: "zh-Hans", rtl: false, scale: 3)
        let labels = ["adopt", "v. 适应", "apply", "apply to"]
        var signatures = Set<String>()
        for zh in ChineseFace.allCases {
            for en in EnglishFace.allCases {
                style.fonts = StudyFonts(zh: zh, en: en)
                XCTAssertTrue(signatures.insert(style.signature(labels)).inserted)
                XCTAssertEqual(style.signature(labels), style.signature(Array(labels.reversed())))
            }
        }
        let title = "v. 改编；n. 采用、采纳"
        let original = MeaningLabel(text: title, fontSize: 18).formatted()
        let changed = MeaningLabel(text: title, fontSize: 18, fonts: StudyFonts(zh: .ark12)).formatted()
        XCTAssertNotEqual(original, changed)
        XCTAssertEqual(original, MeaningLabel(text: title, fontSize: 18).formatted())
    }
}
