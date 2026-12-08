import SwiftUI
import WalkingPadKit

/// The remote (ARCHITECTURE.md §6, Phase 3). STOP is always visible and always does something.
/// START is enabled only on a fresh idle belt, − / + only while running. Every number is
/// device-reported; stale values are dimmed and the belt state turns UNKNOWN.
struct RemoteView: View {
    @Environment(WalkingPadRemoteViewModel.self) private var remote
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var stopTaps = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let now = ContinuousClock.now
            let belt = remote.belt(now: now)
            let fresh = remote.safety.isFresh(now: now)
            let status = remote.status

            VStack(spacing: 14) {
                ConnectionLine(connection: remote.connection, fresh: fresh)
                StopOutcomeBanner(outcome: remote.lastStopOutcome)
                BeltBadge(belt: belt)

                VStack(spacing: 2) {
                    Text(fresh ? status?.speedKmh.map { String(format: "%.1f", $0) } ?? "-" : "-")
                        .font(.system(size: 88, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(remote.speedTarget.map { "km/h  →  \(String(format: "%.1f", $0.kmh))" } ?? "km/h")
                        .font(.title3).foregroundStyle(.secondary)
                }

                Grid(horizontalSpacing: 24, verticalSpacing: 8) {
                    GridRow {
                        Stat(title: "Time", value: status?.elapsedSeconds.map(Self.clock))
                        Stat(title: "Distance", value: status?.distanceMeters.map { "\($0) m" })
                    }
                    GridRow {
                        Stat(title: "Steps", value: status?.steps.map { "\($0)" })
                        Stat(title: "Calories", value: status?.kcal.map { String(format: "%.1f kcal", $0) })
                    }
                }
                .opacity(fresh ? 1 : 0.4)

                WalkLine(current: remote.currentWalk, last: remote.lastWalk, save: remote.lastWalkSave)

                HStack(spacing: 12) {
                    Button { remote.speedDown() } label: {
                        Image(systemName: "minus").frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .disabled(!remote.canChangeSpeed(by: -1, now: now))
                    .accessibilityLabel("Slower")

                    Button { remote.start() } label: {
                        Text("START").frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .disabled(!remote.canStart(now: now))

                    Button { remote.speedUp() } label: {
                        Image(systemName: "plus").frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .disabled(!remote.canChangeSpeed(by: 1, now: now))
                    .accessibilityLabel("Faster")
                }
                .font(.title2.bold())
                .buttonStyle(.bordered)

                Button {
                    stopTaps += 1
                    remote.stop()
                } label: {
                    Text("STOP")
                        .font(.system(size: 44, weight: .heavy, design: .rounded))
                        .frame(maxWidth: .infinity, minHeight: 120)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .sensoryFeedback(.impact(weight: .heavy), trigger: stopTaps)
                .accessibilityHint("Stops the belt. Always available.")

                if let message = remote.message {
                    Text(message).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
                }
                Spacer(minLength: 0)
                Text("If this phone loses Wi-Fi, the belt keeps running. Step off or use the treadmill's power switch. Speed cap \(String(format: "%.1f", remote.speedCap.kmh)) km/h.")
                    .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding()
        }
        .navigationTitle("WalkingPad")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
            }
        }
        .sheet(isPresented: $showSettings) { NavigationStack { SettingsView() } }
        .onAppear {
            if remote.configuration == nil { showSettings = true } else { remote.activate() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: remote.activate()
            case .background: remote.deactivate()
            default: break
            }
        }
    }

    static func clock(_ seconds: Int) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

private struct Stat: View {
    let title: String
    let value: String?
    var body: some View {
        VStack(spacing: 2) {
            Text(value ?? "-").font(.title3.monospacedDigit().bold())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// This walk's own numbers (the treadmill's totals above keep counting across walks), or the
/// last walk and whether it reached Apple Health.
private struct WalkLine: View {
    let current: WalkSessionRecord?
    let last: WalkSessionRecord?
    let save: WalkingPadRemoteViewModel.WalkSaveState?

    var body: some View {
        if let current {
            Text("This walk: \(Self.summary(current))")
                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
        } else if let last {
            VStack(spacing: 2) {
                Text("Last walk \(Self.when(last)): \(Self.summary(last))")
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                switch save {
                case .saved?:
                    Label("Saved to Apple Health", systemImage: "heart.fill").font(.caption).foregroundStyle(.pink)
                case .saving?:
                    Text("Saving to Apple Health…").font(.caption).foregroundStyle(.secondary)
                case .notSaved(let why)?:
                    Text("Not in Apple Health yet: \(why). Tries again when you open the app.")
                        .font(.caption).foregroundStyle(.orange)
                case .off?, nil:
                    EmptyView()
                }
            }
            .multilineTextAlignment(.center)
        }
    }

    static func summary(_ walk: WalkSessionRecord) -> String {
        let distance = walk.meters < 1000 ? "\(walk.meters) m" : String(format: "%.2f km", Double(walk.meters) / 1000)
        let minutes = Int(walk.duration / 60)
        let length = minutes > 0 ? "\(minutes) min" : "\(Int(walk.duration)) s"
        return "\(walk.steps.formatted()) steps, \(distance), \(length)"
    }

    /// "around" when the app did not see the walk and its time is estimated.
    static func when(_ walk: WalkSessionRecord) -> String {
        let time = walk.end.formatted(date: Calendar.current.isDateInToday(walk.end) ? .omitted : .abbreviated, time: .shortened)
        return walk.timeEstimated ? "around \(time)" : time
    }
}

private struct BeltBadge: View {
    let belt: RemoteBeltState
    var body: some View {
        let (text, color): (String, Color) = switch belt {
        case .unknown: ("UNKNOWN", .orange)
        case .idle: ("STOPPED", .secondary)
        case .starting: ("STARTING…", .blue)
        case .running: ("RUNNING", .green)
        case .stopping: ("STOPPING…", .red)
        case .stopNotConfirmed: ("STOP NOT CONFIRMED", .red)
        }
        Text(text)
            .font(.headline)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

private struct ConnectionLine: View {
    let connection: WalkingPadRemoteViewModel.Connection
    let fresh: Bool
    var body: some View {
        let (text, color): (String, Color) = switch connection {
        case .notConfigured: ("Not set up. Open Settings.", .orange)
        case .idle: ("Paused", .secondary)
        case .connecting: ("Connecting…", .secondary)
        case .connected: fresh ? ("Live", .green) : ("Waiting for the treadmill…", .orange)
        case .failed(let why): (why, .orange)
        }
        Text(text).font(.footnote).foregroundStyle(color).multilineTextAlignment(.center)
    }
}

private struct StopOutcomeBanner: View {
    let outcome: RemoteStopOutcome?
    var body: some View {
        switch outcome {
        case .confirmed(let after)?:
            Label("Stopped (\(String(format: "%.1f", Double(after.components.seconds) + Double(after.components.attoseconds) / 1e18)) s)",
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green).font(.subheadline.bold())
        case .notConfirmed?:
            Text("STOP NOT CONFIRMED. Use the treadmill's power switch or step off.")
                .font(.headline).foregroundStyle(.white).multilineTextAlignment(.center)
                .padding(10).frame(maxWidth: .infinity)
                .background(.red, in: RoundedRectangle(cornerRadius: 10))
        case .notSent(let why)?:
            Text(why)
                .font(.headline).foregroundStyle(.white).multilineTextAlignment(.center)
                .padding(10).frame(maxWidth: .infinity)
                .background(.red, in: RoundedRectangle(cornerRadius: 10))
        case nil:
            EmptyView()
        }
    }
}
