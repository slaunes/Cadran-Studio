import SwiftUI

/// The view's bounds follow the active display. The case extends past those bounds.
struct WatchCase: View {
    private let width: CGFloat = 432
    private let height: CGFloat = 514

    var body: some View {
        ZStack {
            controls

            rim(21, [0x424548, 0x101112, 0x08090a, 0x303134, 0x121314, 0x55585a, 0x424548])
                .shadow(color: .black.opacity(0.7), radius: 25, y: 22)
                .shadow(color: .black.opacity(0.55), radius: 6, y: 7)
            rim(20, [0x848689, 0x414244, 0x909295, 0x353639, 0x17181a, 0x54565a, 0xa2a5a9, 0x383a3c, 0x848689])
            rim(18.5, [0x515254, 0x303135, 0x696b6e, 0x46484a, 0x212327, 0x404143, 0x737678, 0x353537, 0x515254])
            rim(14, [0xb2b5b7, 0x323336, 0x87898d, 0x141619, 0x101114, 0x848789, 0xe7e8e9, 0x5d6062, 0xb2b5b7])
            rim(12.5, [0x18191a, 0x0d0e10, 0x050608, 0x111113, 0x18191a])
            rim(11, [0x414347, 0x0a0a0b, 0x19191b, 0x080809, 0x0a0a0b, 0x353639, 0x525458, 0x121315, 0x414347])
            rim(9, [0x151515, 0x030304, 0x020203, 0x070709, 0x151515])
            RoundedRectangle(cornerRadius: 101, style: .circular)
                .fill(Color.black)
                .frame(width: width, height: height)
                .blendMode(.destinationOut)
        }
        .frame(width: 600, height: 700)
        .compositingGroup()
        .frame(width: width, height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func rim(_ border: CGFloat, _ colors: [Int]) -> some View {
        RoundedRectangle(cornerRadius: 101 + border, style: .circular)
            .fill(AngularGradient(colors: colors.map(metal), center: .center))
            .frame(width: width + border * 2, height: height + border * 2)
    }

    private func metal(_ rgb: Int) -> Color {
        Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }

    private var controls: some View {
        let sheen = LinearGradient(
            colors: [0x111214, 0x7d7e81, 0xc3c5c6, 0x636468, 0x393a3c, 0x222326, 0x585a5d, 0x111113].map(metal),
            startPoint: .top, endPoint: .bottom
        )
        return ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(sheen)
                .frame(width: 12, height: 91)
                .offset(x: 235, y: 84)
            RoundedRectangle(cornerRadius: 3)
                .fill(sheen)
                .frame(width: 20, height: 58)
                .offset(x: 237, y: -114)
            ZStack {
                RoundedRectangle(cornerRadius: 5)
                    .fill(sheen)
                    .frame(width: 16, height: 74)
                Canvas { context, size in
                    for row in 0..<33 {
                        let t = (Double(row) - 16) / 16
                        let y = size.height / 2 * (1 + sin(t * 1.39))
                        let groove = CGRect(x: 0, y: y, width: size.width, height: 0.9)
                        context.fill(Path(groove), with: .color(.black.opacity(0.75)))
                        context.fill(Path(groove.offsetBy(dx: 0, dy: 1)), with: .color(.white.opacity(0.28)))
                    }
                }
                .frame(width: 12, height: 73)
                .offset(x: -1)
                Rectangle().fill(.black.opacity(0.35)).frame(width: 1, height: 69).offset(x: 5)
                Capsule().fill(metal(0xc04830)).frame(width: 1.5, height: 64).offset(x: 7)
                Capsule().fill(sheen).frame(width: 2, height: 62).offset(x: 9)
            }
            .offset(x: 245, y: -114)
        }
        .shadow(color: .black.opacity(0.6), radius: 3, x: 1, y: 3)
    }
}
