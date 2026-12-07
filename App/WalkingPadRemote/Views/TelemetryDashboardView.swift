import SwiftUI
import WalkingPadKit

/// Read-only dashboard. Every number is device-reported. When the device does not send a value,
/// the UI says so instead of estimating it. When telemetry is stale or the link is down, values
/// are shown as history ("last seen …") and the belt state is UNKNOWN.
struct TelemetryDashboardView: View {
    @Environment(WalkingPadViewModel.self) private var viewModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let now = ContinuousClock.now
            let freshness = viewModel.freshness(now: now)
            let snapshot = viewModel.latestTelemetry
            let isFresh = freshness == .fresh
            let speedText: String = isFresh ? (snapshot?.speedKmh.map { String(format: "%.1f", $0) } ?? "-") : "-"

            ScrollView {
                VStack(spacing: 24) {
                    ReadOnlyBanner()
                        .padding()
                        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))

                    BeltStateBadge(state: viewModel.beltState(now: now))

                    VStack(spacing: 4) {
                        Text(speedText)
                            .font(.system(size: 96, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("km/h").font(.title3).foregroundStyle(.secondary)
                        Text(freshnessText(freshness))
                            .font(.footnote)
                            .foregroundStyle(isFresh ? Color.secondary : Color.orange)
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                        Metric(title: "Distance", value: snapshot?.distanceMeters.map { "\($0) m" })
                        Metric(title: "Time", value: snapshot?.elapsedSeconds.map(Self.clock))
                        Metric(title: "Steps", value: snapshot?.steps.map { "\($0)" })
                        Metric(title: "Calories", value: snapshot?.caloriesKcal.map { "\($0) kcal" },
                               missing: "Not reported by this device")
                        Metric(title: "Mode", value: snapshot?.mode.map(Self.modeName))
                        Metric(title: "Source", value: snapshot.map(Self.sourceName))
                    }
                    .opacity(isFresh ? 1 : 0.5)
                }
                .padding()
            }
        }
        .navigationTitle("Live telemetry")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func freshnessText(_ freshness: TelemetryFreshness) -> String {
        switch freshness {
        case .fresh: return "Live"
        case .none: return viewModel.allowStatusQuery
            ? "No status received yet"
            : "No status received. Some units only report after a status query: enable it on the device list and reconnect."
        case .stale(let age): return "Stale: last update \(age.components.seconds) s ago"
        case .linkLost: return "Disconnected. Values below are history, not current."
        }
    }

    static func clock(_ seconds: UInt32) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func modeName(_ mode: WalkingPadMode) -> String {
        switch mode {
        case .auto: "Auto"
        case .manual: "Manual"
        case .standby: "Standby"
        case .unverified(let raw): "Unverified (\(raw))"
        }
    }

    static func sourceName(_ snapshot: TelemetrySnapshot) -> String {
        switch snapshot.source {
        case .wilinkStatusFrame: "WiLink status"
        case .ftmsTreadmillData: "FTMS (belt inferred)"
        }
    }
}

private struct BeltStateBadge: View {
    let state: BeltState

    var body: some View {
        Label(text, systemImage: icon)
            .font(.headline)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private var text: String {
        switch state {
        case .idle: "Belt idle"
        case .running: "Belt running"
        case .unverified(let raw): "Belt code \(raw) (meaning unverified)"
        case .unknown: "Belt state UNKNOWN"
        }
    }

    private var icon: String {
        switch state {
        case .idle: "pause.circle"
        case .running: "figure.walk.motion"
        case .unverified: "questionmark.circle"
        case .unknown: "exclamationmark.triangle"
        }
    }

    private var color: Color {
        switch state {
        case .idle: .secondary
        case .running: .green
        case .unverified, .unknown: .orange
        }
    }
}

private struct Metric: View {
    let title: String
    let value: String?
    var missing = "-"

    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value ?? missing)
                .font(value == nil ? .caption : .title2.monospacedDigit())
                .foregroundStyle(value == nil ? .secondary : .primary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 64)
        .padding(8)
        .background(HierarchicalShapeStyle.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }
}
