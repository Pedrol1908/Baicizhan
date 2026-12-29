import SwiftUI

struct PocketDrillArt: View {
    enum Icon {
        case microphone, keyboard, duel

        // One bit per dot. Draw the same silhouettes in every LCD palette.
        var dots: [UInt16] {
            switch self {
            case .microphone: [0x03c0,0x07e0,0x0660,0x07e0,0x0660,0x17e8,0x13c8,0x0810,0x07e0,0x0180,0x0180,0x07e0]
            case .keyboard: [0x01e0,0x0120,0x0100,0x7ffe,0x8001,0xaaaa,0x8001,0xd555,0x8001,0x9ff9,0x8001,0x7ffe]
            case .duel: [0x8001,0xc003,0x6006,0x300c,0x1818,0x0c30,0x0660,0x03c0,0x0660,0x1ff8,0x1818,0x300c]
            }
        }
    }

    let icon: Icon
    let title: String
    let hint: String
    @Environment(\.pocketInk) private var ink
    @Environment(\.studyFonts) private var fonts

    var body: some View {
        HStack(spacing: 12) {
            Canvas { context, _ in
                var shape = Path()
                for (y, row) in icon.dots.enumerated() {
                    for x in 0..<16 where row & (1 << (15 - x)) != 0 {
                        shape.addRect(CGRect(x: CGFloat(x * 3), y: CGFloat(y * 3), width: 3, height: 3))
                    }
                }
                context.fill(shape, with: .color(ink), style: FillStyle(antialiased: false))
            }.frame(width: 48, height: 36).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(fonts.chinese(18, .headline, relativeTo: .headline))
                Text(hint).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }.foregroundStyle(ink).padding(.vertical, 4)
    }
}
