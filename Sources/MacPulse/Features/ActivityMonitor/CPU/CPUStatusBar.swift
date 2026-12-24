import Charts
import MacPulseCore
import SwiftUI

struct CPUStatusBar: View {
    let snapshot: CPUSnapshot?
    let samples: [CPUSnapshot]
    let processCount: Int

    var body: some View {
        HStack(spacing: 0) {
            loadSection
                .frame(maxWidth: .infinity)

            divider

            statsColumn([
                ("User:", percent(snapshot?.userPercent)),
                ("System:", percent(snapshot?.systemPercent)),
                ("Idle:", percent(snapshot?.idlePercent)),
            ])
            .frame(maxWidth: .infinity)

            divider

            statsColumn([
                ("Load 1m:", number(snapshot?.loadAverage1, digits: 2)),
                ("Load 5m:", number(snapshot?.loadAverage5, digits: 2)),
                ("Load 15m:", number(snapshot?.loadAverage15, digits: 2)),
                ("Processes:", processCount.formatted()),
            ])
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 18)
        .frame(height: 112)
        .background(PanelBackground())
    }

    private var loadSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text("CPU LOAD")
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.7)
                    .foregroundStyle(Theme.tertiaryText)

                Spacer()

                Circle()
                    .fill(Theme.chartUsed)
                    .frame(width: 6, height: 6)

                Text(percent(snapshot?.usedPercent))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
            }

            if samples.count > 1 {
                loadChart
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

    private var loadChart: some View {
        let endDate = snapshot?.timestamp ?? Date()
        let startDate = max(
            endDate.addingTimeInterval(-60),
            samples.first?.timestamp ?? endDate
        )

        return Chart {
            ForEach(samples) { sample in
                AreaMark(
                    x: .value("Time", sample.timestamp),
                    y: .value("Load", sample.usedPercent)
                )
                .interpolationMethod(.linear)
                .foregroundStyle(
                    LinearGradient(
                        colors: [
                            Theme.chartUsed.opacity(0.40),
                            Theme.chartUsed.opacity(0.03),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }

            ForEach(samples) { sample in
                LineMark(
                    x: .value("Time", sample.timestamp),
                    y: .value("Load", sample.usedPercent)
                )
                .interpolationMethod(.linear)
                .foregroundStyle(Theme.chartUsed)
                .lineStyle(StrokeStyle(lineWidth: 1.3))
            }
        }
        .chartXScale(domain: startDate...endDate)
        .chartYScale(domain: 0...100)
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

    private func percent(_ value: Double?) -> String {
        number(value, digits: 1).appending(value == nil ? "" : "%")
    }

    private func number(_ value: Double?, digits: Int) -> String {
        guard let value else { return "—" }
        return value.formatted(
            .number.precision(.fractionLength(digits))
        )
    }
}
