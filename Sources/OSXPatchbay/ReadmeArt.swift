import SwiftUI

/// Wide picture for the README: the real panel below a menu bar, in front of large cables.
struct ReadmeHero: View {
    let model: PatchModel
    private let size = CGSize(width: 1200, height: 720)

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Theme.rgb(0x2C3A47), Theme.rgb(0x12161B)], startPoint: .topLeading, endPoint: .bottomTrailing)
            cable(from: 190, to: 590, Theme.rgb(0x9CC2FF))
            cable(from: 400, to: 250, Theme.rgb(0xC9A2FF))
            cable(from: 600, to: 420, Theme.amber)
            HStack(spacing: 6) {
                CableGlyph().stroke(Theme.amber, style: StrokeStyle(lineWidth: 1.8, lineCap: .round)).frame(width: 18, height: 18)
                Text("3").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.amber)
            }
            .padding(.horizontal, 10).frame(height: 26)
            .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
            .frame(maxWidth: .infinity).frame(height: 36)
            .background(.black.opacity(0.45))
            PatchbayView(model: model)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.edge))
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel).shadow(color: .black.opacity(0.55), radius: 40, y: 18))
                .padding(.top, 74)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private func cable(from: CGFloat, to: CGFloat, _ color: Color) -> some View {
        let start = CGPoint(x: 150, y: from), end = CGPoint(x: size.width - 150, y: to)
        return ZStack {
            CableShape(from: start, to: end).stroke(color, style: StrokeStyle(lineWidth: 20, lineCap: .round))
            ForEach([start, end], id: \.x) { point in
                Circle().fill(color).frame(width: 58, height: 58)
                    .overlay(Circle().fill(Theme.rgb(0x15191E)).frame(width: 26, height: 26))
                    .position(point)
            }
        }
    }
}

struct CableGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 2, y: 13)); path.addLine(to: CGPoint(x: 5, y: 13))
        path.addQuadCurve(to: CGPoint(x: 7.8, y: 11), control: CGPoint(x: 6.7, y: 13))
        path.move(to: CGPoint(x: 10.2, y: 7))
        path.addQuadCurve(to: CGPoint(x: 13, y: 5), control: CGPoint(x: 11.3, y: 5)); path.addLine(to: CGPoint(x: 16, y: 5))
        path.move(to: CGPoint(x: 2, y: 5)); path.addLine(to: CGPoint(x: 5, y: 5))
        path.addCurve(to: CGPoint(x: 13, y: 13), control1: CGPoint(x: 9.5, y: 5), control2: CGPoint(x: 8.5, y: 13))
        path.addLine(to: CGPoint(x: 16, y: 13))
        return path
    }
}

struct ReadmeLogo: View {
    let dark: Bool
    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: Bundle.main.image(forResource: "AppIcon") ?? NSImage()).resizable().frame(width: 120, height: 120)
            (Text("OSX ").foregroundColor(dark ? .white : Theme.rgb(0x1F2023))
                + Text("Patchbay").foregroundColor(dark ? Theme.amber : Theme.rgb(0xE58E0A)))
                .font(.system(size: 68, weight: .bold, design: .rounded))
        }
        .fixedSize()
    }
}
