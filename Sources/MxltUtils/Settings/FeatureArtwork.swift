import SwiftUI

/// Small, scalable illustrations of the actual control used by each feature.
struct FeatureArtwork: View {
    let section: SettingsSection

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if section == .quit { Windows() } else { Mouse() }
            }
            .frame(width: 120, height: 92)
            .scaleEffect(min(proxy.size.width / 120, proxy.size.height / 92))
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }

    private struct Windows: View {
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            ZStack {
                shape.fill(LinearGradient(colors: [Color(red: 1, green: 0.65, blue: 0.32), .copper],
                                          startPoint: .topLeading, endPoint: .bottom))
                    .overlay(shape.strokeBorder(.black.opacity(0.12)))
                    .frame(width: 78, height: 54)
                    .rotationEffect(.degrees(9)).offset(x: 10, y: -7)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Circle().fill(.red).frame(width: 8, height: 8)
                        Circle().fill(.orange).frame(width: 6, height: 6)
                        Circle().fill(.green).frame(width: 6, height: 6)
                    }
                    .padding(.leading, 8).frame(height: 18)
                    Color.black.opacity(0.1).frame(height: 1)
                    HStack(spacing: 0) {
                        Color.black.opacity(0.055).frame(width: 22)
                        VStack(alignment: .leading, spacing: 5) {
                            Capsule().fill(.black.opacity(0.19)).frame(width: 32, height: 4)
                            Capsule().fill(.black.opacity(0.1)).frame(width: 42, height: 3)
                            Capsule().fill(.black.opacity(0.1)).frame(width: 26, height: 3)
                        }.padding(.leading, 9)
                        Spacer(minLength: 0)
                    }
                }
                .frame(width: 84, height: 58)
                .background(LinearGradient(colors: [.white, Color(white: 0.91)], startPoint: .top, endPoint: .bottom))
                .clipShape(shape).overlay(shape.strokeBorder(.black.opacity(0.18), lineWidth: 1))
                .shadow(color: .black.opacity(0.19), radius: 3, y: 3)
                .rotationEffect(.degrees(-6)).offset(x: -6, y: 4)

                Image(systemName: "cursorarrow")
                    .font(.system(size: 26, weight: .black)).foregroundStyle(.white)
                    .overlay(Image(systemName: "cursorarrow").font(.system(size: 21, weight: .bold)).foregroundStyle(.black))
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 2).offset(x: -28, y: -1)
            }
            .shadow(color: .black.opacity(0.1), radius: 6, y: 4)
        }
    }

    private struct Mouse: View {
        var body: some View {
            let shell = RoundedRectangle(cornerRadius: 28, style: .continuous)
            ZStack {
                ForEach([-1.0, 1.0], id: \.self) { side in
                    Image(systemName: "arrow.up.and.down")
                        .font(.system(size: 25, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.copper)
                        .offset(x: side * 42, y: side * 8)
                }
                ZStack {
                    shell.fill(LinearGradient(colors: [.gray, .white, .gray], startPoint: .leading, endPoint: .trailing))
                        .offset(y: 3)
                    shell.fill(LinearGradient(colors: [Color(white: 0.77), .white, Color(white: 0.97),
                                                       Color(white: 0.88), Color(white: 0.72)],
                                              startPoint: .leading, endPoint: .trailing))
                        .overlay(shell.strokeBorder(.black.opacity(0.13)))
                        .overlay(shell.inset(by: 1.5).stroke(.white.opacity(0.6), lineWidth: 1.5))
                    Path { path in
                        path.move(to: CGPoint(x: 27, y: 0))
                        path.addLine(to: CGPoint(x: 27, y: 35))
                        path.move(to: CGPoint(x: 1, y: 30))
                        path.addQuadCurve(to: CGPoint(x: 53, y: 30), control: CGPoint(x: 27, y: 40))
                    }.stroke(.black.opacity(0.28), lineWidth: 1)
                    Capsule().fill(Color(white: 0.26))
                        .frame(width: 12, height: 25)
                        .overlay {
                            Capsule().fill(LinearGradient(colors: [.orange, .copper, Color(red: 0.82, green: 0.27, blue: 0.03)],
                                                          startPoint: .leading, endPoint: .trailing))
                                .frame(width: 9, height: 21)
                            VStack(spacing: 2) {
                                ForEach(0..<5) { _ in Capsule().fill(.black.opacity(0.27)).frame(width: 7, height: 1) }
                            }
                        }
                        .shadow(color: .white, radius: 1, y: 1)
                        .offset(y: -18)
                }
                .frame(width: 54, height: 78)
                .rotationEffect(.degrees(13))
                .shadow(color: .black.opacity(0.18), radius: 3, y: 4)
                .shadow(color: .black.opacity(0.1), radius: 7, y: 5)
            }
        }
    }
}

struct InstallerArtwork: View {
    var body: some View {
        let drive = RoundedRectangle(cornerRadius: 9, style: .continuous)
        ZStack {
            drive.fill(LinearGradient(colors: [Color(white: 0.52), Color(white: 0.74), Color(white: 0.47)],
                                      startPoint: .leading, endPoint: .trailing))
                .offset(y: 4)
            drive.fill(LinearGradient(colors: [.white, Color(white: 0.83)], startPoint: .top, endPoint: .bottom))
                .overlay(drive.strokeBorder(.black.opacity(0.17)))
            Image(systemName: "eject.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.3), .copperFill],
                                                startPoint: .top, endPoint: .bottom))
            Capsule().fill(.black.opacity(0.48)).frame(width: 12, height: 2)
                .offset(x: 15, y: 22)
        }
        .frame(width: 60, height: 40)
        .rotationEffect(.degrees(-8))
        .shadow(color: .black.opacity(0.16), radius: 3, y: 3)
        .accessibilityHidden(true)
    }
}
