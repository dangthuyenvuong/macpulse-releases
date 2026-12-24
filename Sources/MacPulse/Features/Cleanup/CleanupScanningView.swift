import SwiftUI

struct CleanupScanningView: View {
    let model: CleanupViewModel
    let category: CleanupCategory?

    @State private var floating = false
    @State private var glowing = false

    private var accent: Color {
        category?.accent ?? Color(red: 0.30, green: 0.90, blue: 0.75)
    }

    private var iconColors: [Color] {
        category?.iconColors
            ?? [
                Color(red: 0.56, green: 0.96, blue: 0.86),
                Color(red: 0.04, green: 0.30, blue: 0.30),
            ]
    }

    private var iconSymbol: String {
        category?.symbol ?? "folder.fill"
    }

    private var subtitle: String {
        category?.scanSubtitle
            ?? "Looking for duplicates and potentially unneeded files."
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)

            ZStack {
                Circle()
                    .fill(accent.opacity(0.45))
                    .frame(width: 230, height: 230)
                    .blur(radius: 70)
                    .scaleEffect(glowing ? 1.12 : 0.88)

                GlossyIcon(
                    symbol: iconSymbol,
                    colors: iconColors,
                    size: 205,
                    rotation: 6,
                    symbolScale: 0.30
                )
                .offset(y: floating ? -8 : 8)
            }
            .frame(height: 280)

            Text("Digging through…")
                .font(.system(size: 28, weight: .medium, design: .rounded))
                .foregroundStyle(.white)

            Text(subtitle)
                .font(.system(size: 13.5))
                .foregroundStyle(Color.white.opacity(0.70))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .padding(.top, 8)
                .padding(.horizontal, 24)

            Spacer(minLength: 16)

            stopButton
                .padding(.bottom, 30)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            withAnimation(.easeInOut(duration: 2.1).repeatForever(autoreverses: true)) {
                floating = true
            }
            withAnimation(.easeInOut(duration: 1.7).repeatForever(autoreverses: true)) {
                glowing = true
            }
        }
    }

    private var stopButton: some View {
        Button {
            model.stopScan()
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.16), lineWidth: 4)

                Circle()
                    .trim(from: 0, to: max(model.progress, 0.02))
                    .stroke(
                        Color.white,
                        style: StrokeStyle(lineWidth: 4, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .shadow(color: accent.opacity(0.9), radius: 6)
                    .animation(.linear(duration: 0.08), value: model.progress)

                Circle()
                    .fill(Color.black.opacity(0.28))
                    .padding(10)
                    .overlay {
                        Circle()
                            .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
                            .padding(10)
                    }

                Text("Stop")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: 106, height: 106)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Stop scanning")
    }
}
