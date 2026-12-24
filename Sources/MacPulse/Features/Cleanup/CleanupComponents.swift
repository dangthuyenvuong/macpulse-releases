import SwiftUI

/// Soft, wobbly organic shape used for the glossy mockup icons.
struct BlobShape: Shape {
    var lobes: Int = 4
    var wobble: CGFloat = 0.10
    var phase: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radiusX = rect.width / 2
        let radiusY = rect.height / 2
        let count = max(lobes * 2, 6)

        var points: [CGPoint] = []
        for index in 0..<count {
            let angle = CGFloat(index) / CGFloat(count) * 2 * .pi + phase - .pi / 2
            let scale = index.isMultiple(of: 2) ? 1 : (1 - wobble)
            points.append(
                CGPoint(
                    x: center.x + cos(angle) * radiusX * scale,
                    y: center.y + sin(angle) * radiusY * scale
                )
            )
        }

        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)

        for index in 0..<count {
            let previous = points[(index - 1 + count) % count]
            let current = points[index]
            let next = points[(index + 1) % count]
            let afterNext = points[(index + 2) % count]

            let control1 = CGPoint(
                x: current.x + (next.x - previous.x) / 6,
                y: current.y + (next.y - previous.y) / 6
            )
            let control2 = CGPoint(
                x: next.x - (afterNext.x - current.x) / 6,
                y: next.y - (afterNext.y - current.y) / 6
            )
            path.addCurve(to: next, control1: control1, control2: control2)
        }

        path.closeSubpath()
        return path
    }
}

/// A glassy gel icon: gradient blob, highlight, rim and a symbol inside.
struct GlossyIcon: View {
    let symbol: String
    let colors: [Color]
    var size: CGFloat = 140
    var rotation: Double = 0
    var symbolScale: CGFloat = 0.32

    private var topColor: Color { colors.first ?? .white }
    private var bottomColor: Color { colors.last ?? .black }

    var body: some View {
        ZStack {
            BlobShape()
                .fill(
                    LinearGradient(
                        colors: [topColor, bottomColor],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay {
                    BlobShape()
                        .stroke(
                            LinearGradient(
                                colors: [.white.opacity(0.55), .black.opacity(0.30)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: max(1, size * 0.012)
                        )
                }
                .shadow(color: .black.opacity(0.42), radius: size * 0.10, y: size * 0.055)

            BlobShape()
                .fill(
                    LinearGradient(
                        colors: [.white.opacity(0.38), .white.opacity(0.05), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .padding(size * 0.025)
                .blendMode(.softLight)

            Image(systemName: symbol)
                .font(.system(size: size * symbolScale, weight: .semibold))
                .foregroundStyle(.white.opacity(0.94))
                .shadow(color: .black.opacity(0.35), radius: size * 0.03, y: size * 0.02)
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(rotation))
    }
}

struct CleanupPillButton: View {
    enum Style {
        case subtle
        case solid
    }

    let title: String
    var style: Style = .subtle
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(
                    style == .solid
                        ? Color(red: 0.05, green: 0.18, blue: 0.10)
                        : Color.white.opacity(0.92)
                )
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background {
                    Capsule()
                        .fill(
                            style == .solid
                                ? Color.white.opacity(0.94)
                                : Color.white.opacity(0.12)
                        )
                }
                .overlay {
                    Capsule()
                        .strokeBorder(
                            Color.white.opacity(style == .solid ? 0 : 0.16),
                            lineWidth: 1
                        )
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Round glowing orb button used for Run / Scan actions.
struct CircleActionButton: View {
    let title: String
    let tint: Color
    var diameter: CGFloat = 96
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.55))
                    .frame(width: diameter + 18, height: diameter + 18)
                    .blur(radius: 20)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                tint.opacity(0.20),
                                tint.opacity(0.75),
                                tint,
                            ],
                            center: .center,
                            startRadius: diameter * 0.10,
                            endRadius: diameter * 0.58
                        )
                    )
                    .overlay {
                        Circle()
                            .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                    }
                    .overlay {
                        Circle()
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                            .padding(6)
                    }
                    .overlay {
                        Circle()
                            .fill(Color.black.opacity(0.22))
                            .padding(11)
                            .blur(radius: 5)
                    }
                    .frame(width: diameter, height: diameter)
                    .shadow(color: .black.opacity(0.4), radius: 12, y: 7)

                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

struct CleanupBackButton: View {
    let action: () -> Void

    var body: some View {
        IconButton(
            title: "Back", icon: "chevron.left", iconSize: 12, weight: .bold,
            tint: Color.white.opacity(0.9), side: 32, action: action
        )
    }
}
