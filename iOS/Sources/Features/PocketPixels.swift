import SwiftUI

/// One path per sprite. Keep the small LCD artwork static during taps and turns.
private struct PocketBitmap {
    let path: Path
    let size: CGSize

    init(_ rows: [String]) {
        let width = rows.first?.count ?? 0
        size = CGSize(width: width, height: rows.count)
        var shape = Path()
        for (y, line) in rows.enumerated() {
            for (x, pixel) in line.enumerated() where pixel == "#" {
                shape.addRect(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        path = shape
    }

    func draw(_ context: inout GraphicsContext, color: Color, left: CGFloat, top: CGFloat, width: CGFloat) {
        let factor = width / size.width
        let transform = CGAffineTransform(translationX: left, y: top).scaledBy(x: factor, y: factor)
        context.fill(path.applying(transform), with: .color(color), style: FillStyle(antialiased: false))
    }

    static let cloud = PocketBitmap([
        "................................",
        "...........########.............",
        "...........########.............",
        "........####.....#####..........",
        "........####........##..........",
        "........##..........##..........",
        "....######..........#######.....",
        "....######..........#######.....",
        "....##...................##.....",
        "###############################.",
        "###############################.",
        "................................"
    ])
    static let spark = PocketBitmap([
        "....................",
        ".....##.............",
        ".....##.............",
        ".....##.............",
        ".....##.............",
        "..########..........",
        "..########..........",
        ".....##.............",
        ".....##.........#...",
        ".....##.........#...",
        ".....##.......#####.",
        "................#...",
        "................#...",
        "...................."
    ])
    static let trees = PocketBitmap([
        "................................................",
        "...........................##...................",
        "...........................##...................",
        "...........................##...................",
        ".........................######.................",
        ".........................######.................",
        "...........##............######.................",
        "...........##..........##########...............",
        "...........##..........##########...............",
        ".........######........##########...............",
        ".........######..........######.................",
        ".........######.......############..............",
        ".......##########.....############..............",
        ".......##########.....############..............",
        ".......##########.......########................",
        "........#######......##############.............",
        "........#######......##############.............",
        "......############.##################...........",
        "......############.##################....#......",
        "......############.........##............#..#...",
        "...........##..............##............####...",
        "...........##..............##............##.....",
        "..##########################################....",
        "................................................",
        "########...........######............####......."
    ])
    static let reader = PocketBitmap([
        "....................................",
        "....................................",
        "......#####.............#####.......",
        "......#####.............#####.......",
        "......########.......########.......",
        "......##..####.......####..##.......",
        "......##..###############..##.......",
        "......##.....#########.....##.......",
        "....####...................####.....",
        "....####...................####.....",
        "....##.......................##.....",
        "..####.......................####...",
        "..####....##...........##....####...",
        "..####....##...........##.....###...",
        "..###.....##.....##....##.....###...",
        "..###.........##.##.##........###...",
        "..###.........###..###........###...",
        "..###.........................###...",
        "..##..#######..........#######.##...",
        "..###############..##############...",
        "..########...##########...#####.....",
        "........##.......##.......##........",
        "........##.......##.......##........",
        ".....#####.......##.......#####.....",
        "......#######....##....#######......",
        "......########################......",
        "............###########.............",
        ".##################################.",
        "....................................",
        ".....#########........#######......."
    ])
}

/// Share one live typeface across long words, phrases and the answer panel.
/// A regular headword shrinks as a unit instead of breaking in the middle.
struct PocketHeadword: View {
    @Environment(\.studyFonts) private var fonts
    let text: String
    let size: CGFloat

    static func lines(_ text: String) -> Int {
        text.count > 26 || text.contains(where: \.isWhitespace) ? 2 : 1
    }

    var body: some View {
        Text(verbatim: text)
            .font(fonts.english(size, .system(size: size, weight: .bold), weight: .bold))
            .lineLimit(Self.lines(text)).minimumScaleFactor(0.18)
            .multilineTextAlignment(.center)
            .accessibilityLabel(Text(verbatim: text))
    }
}

struct PocketWord: View {
    @Environment(\.studyFonts) private var fonts
    let text: String
    let ipa: String?
    let ink: Color
    let scene: Bool

    // Five columns, seven rows and two descenders. Fall back to live text
    // for case-sensitive words, phrases and characters outside the alphabet.
    private static let alphabet: [Character: [Int]] = [
        "a":[0,0,14,1,15,17,15], "b":[16,16,30,17,17,17,30], "c":[0,0,15,16,16,16,15],
        "d":[1,1,15,17,17,17,15], "e":[0,0,14,17,31,16,15], "f":[3,4,15,4,4,4,4],
        "g":[0,0,15,17,17,17,15,1,14], "h":[16,16,30,17,17,17,17], "i":[4,0,12,4,4,4,14],
        "j":[2,0,6,2,2,2,2,18,12], "k":[16,16,18,20,24,20,18], "l":[12,4,4,4,4,4,14],
        "m":[0,0,26,21,21,21,21], "n":[0,0,30,17,17,17,17], "o":[0,0,14,17,17,17,14],
        "p":[0,0,30,17,17,17,30,16,16], "q":[0,0,15,17,17,17,15,1,1], "r":[0,0,22,25,16,16,16],
        "s":[0,0,15,16,14,1,30], "t":[8,8,30,8,8,8,6], "u":[0,0,17,17,17,17,15],
        "v":[0,0,17,17,17,10,4], "w":[0,0,17,17,21,21,10], "x":[0,0,17,10,4,10,17],
        "y":[0,0,17,17,17,17,15,1,14], "z":[0,0,31,2,4,8,31]
    ]

    var body: some View {
        let pixels = fonts.drawsOriginalPixels && !text.isEmpty && text.count <= 12 && text.allSatisfy { Self.alphabet[$0] != nil }
        let landscape = scene && pixels && text.count <= 7 && (ipa?.count ?? 0) < 22
        GeometryReader { box in
            let w = box.size.width, h = box.size.height
            ZStack {
                if landscape {
                    Canvas { context, _ in
                        PocketBitmap.cloud.draw(&context, color: ink.opacity(0.66), left: w * 0.04, top: h * 0.13, width: w * 0.12)
                        PocketBitmap.spark.draw(&context, color: ink, left: w * 0.89, top: h * 0.11, width: w * 0.07)
                        PocketBitmap.trees.draw(&context, color: ink, left: 0, top: h * 0.65, width: w * 0.175)
                        PocketBitmap.reader.draw(&context, color: ink, left: w * 0.825, top: h * 0.50, width: w * 0.175)
                    }.accessibilityHidden(true)
                }
                VStack(spacing: 3) {
                    if pixels {
                        Canvas { ctx, size in
                            let columns = CGFloat(text.count * 6 - 1)
                            let unit = min(size.width / columns, size.height / 9)
                            let leading = (size.width - unit * columns) / 2
                            let top = (size.height - unit * 9) / 2
                            var path = Path()
                            for (i, c) in text.enumerated() {
                                for (r, bits) in (Self.alphabet[c] ?? []).enumerated() {
                                    for b in 0..<5 where bits & (16 >> b) != 0 {
                                        let x = leading + CGFloat(i * 6 + b) * unit
                                        path.addRect(CGRect(x: x, y: top + CGFloat(r) * unit, width: unit, height: unit))
                                    }
                                }
                            }
                            ctx.fill(path, with: .color(ink), style: FillStyle(antialiased: false))
                        }
                        .frame(maxHeight: h * 0.56)
                        .accessibilityElement(children: .ignore).accessibilityLabel(text)
                    } else {
                        PocketHeadword(text: text, size: min(74, max(14, h * 0.35)))
                    }
                    if let ipa, !ipa.isEmpty {
                        let clean = ipa.trimmingCharacters(in: CharacterSet(charactersIn: "/[] "))
                        let size = min(22, max(13, h * 0.155))
                        let line = "/\(clean)/"
                        Text(verbatim: line)
                            .font(fonts.phonetic(size, .system(size: size, weight: .medium), text: line))
                            .lineLimit(1).minimumScaleFactor(0.42)
                    }
                }
                .frame(width: w * (landscape ? 0.635 : 0.97))
            }
            .frame(width: w, height: h)
        }.foregroundStyle(ink)
    }
}
