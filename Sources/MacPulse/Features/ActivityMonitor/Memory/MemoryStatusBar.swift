import Charts
import MacPulseCore
import SwiftUI

struct MemoryStatusBar: View {
    let snapshot: MemorySnapshot?
    let samples: [MemorySnapshot]

    var body: some View {
        HStack(spacing: 0) {
            pressureSection
                .frame(maxWidth: .infinity)

            divider

            statsColumn([
                ("Physical Memory:", bytes(\.physicalBytes)),
                ("Memory Used:", bytes(\.usedBytes)),
                ("Cached Files:", bytes(\.cachedBytes)),
                ("Swap Used:", bytes(\.swapUsedBytes)),
            ])
            .frame(maxWidth: .infinity)

            divider

            statsColumn([
                ("App Memory:", bytes(\.appBytes)),
                ("Wired Memory:", bytes(\.wiredBytes)),
                ("Compressed:", bytes(\.compressedBytes)),
            ])
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 18)
        .frame(height: 112)
        .background(PanelBackground())
    }

    private var pressureSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text("MEMORY PRESSURE")
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.7)
                    .foregroundStyle(Theme.tertiaryText)

                Spacer()

                Circle()
                    .fill(pressureColor)
                    .frame(width: 6, height: 6)

                Text(snapshot?.pressure.label ?? "—")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
            }

            if samples.count > 1 {
                pressureChart
            } else {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Collecting…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.tertiaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.trailing, 14)
        .padding(.vertical, 14)
    }

    private var pressureChart: some View {
        let endDate = snapshot?.timestamp ?? Date()
        let startDate = max(
            endDate.addingTimeInterval(-60),
            samples.first?.timestamp ?? endDate
        )
        let maxBytes = max(Double(snapshot?.physicalBytes ?? 1), 1)

        return Chart {
            ForEach(samples) { sample in
                AreaMark(
                    x: .value("Time", sample.timestamp),
                    y: .value("Used", Double(sample.usedBytes))
                )
                .interpolationMethod(.linear)
                .foregroundStyle(
                    LinearGradient(
                        colors: [
                            pressureColor.opacity(0.42),
                            pressureColor.opacity(0.03),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }

            ForEach(samples) { sample in
                LineMark(
                    x: .value("Time", sample.timestamp),
                    y: .value("Used", Double(sample.usedBytes))
                )
                .interpolationMethod(.linear)
                .foregroundStyle(pressureColor)
                .lineStyle(StrokeStyle(lineWidth: 1.3))
            }
        }
        .chartXScale(domain: startDate...endDate)
        .chartYScale(domain: 0...maxBytes)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartPlotStyle { plot in
            plot
                .background(Theme.chartPlotBackground)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func statsColumn(_ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 8) {
                    Text(row.0)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(row.1)
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.divider)
            .frame(width: 1, height: 68)
    }

    private var pressureColor: Color {
        switch snapshot?.pressure {
        case .normal: Theme.green
        case .warning: Theme.yellow
        case .critical: Theme.red
        case .unknown, nil: Theme.chartUsed
        }
    }

    private func bytes(_ keyPath: KeyPath<MemorySnapshot, UInt64>) -> String {
        guard let snapshot else { return "—" }
        return MemoryFormat.bytes(snapshot[keyPath: keyPath])
    }
}
