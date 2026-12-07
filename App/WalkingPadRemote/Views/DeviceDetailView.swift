import SwiftUI
import WalkingPadKit

struct DeviceDetailView: View {
    @Environment(WalkingPadViewModel.self) private var viewModel

    var body: some View {
        List {
            Section {
                ReadOnlyBanner()
                if viewModel.lastDisconnectWasUnexpected {
                    Label("Connection lost. The belt state is UNKNOWN. Check the treadmill itself.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
                if let message = viewModel.errorMessage, !viewModel.lastDisconnectWasUnexpected {
                    Label(message, systemImage: "xmark.octagon").foregroundStyle(.red)
                }
            }

            Section("Connection") {
                HStack {
                    Text(viewModel.phase.rawValue.capitalized)
                    Spacer()
                    if viewModel.phase != .ready && viewModel.phase != .disconnected {
                        ProgressView()
                    }
                }
                if viewModel.connectedInfo != nil {
                    NavigationLink("Live telemetry") { TelemetryDashboardView() }
                }
            }

            if let assessment = viewModel.assessment {
                AssessmentSection(assessment: assessment)
            }

            if let info = viewModel.connectedInfo {
                if !info.deviceInformation.isEmpty {
                    Section("Device information") {
                        ForEach(info.deviceInformation.keys.sorted(), id: \.self) { key in
                            LabeledContent(key, value: info.deviceInformation[key] ?? "")
                        }
                    }
                }
                Section("GATT services (\(info.inventory.services.count))") {
                    ForEach(info.inventory.services, id: \.uuid) { service in
                        DisclosureGroup(service.uuid) {
                            ForEach(service.characteristics, id: \.uuid) { characteristic in
                                VStack(alignment: .leading) {
                                    Text(characteristic.uuid).font(.caption.monospaced())
                                    Text(characteristic.properties.labels.joined(separator: ", "))
                                        .font(.caption2)
                                        .foregroundStyle(characteristic.properties.isWritable ? Color.orange : Color.secondary)
                                }
                            }
                        }
                        .font(.callout.monospaced())
                    }
                }
            }

            if !viewModel.recentValues.isEmpty {
                Section("Recent notifications") {
                    // Offsets as ids: two notifications can share a millisecond timestamp.
                    ForEach(Array(viewModel.recentValues.reversed().enumerated()), id: \.offset) { item in
                        let value = item.element
                        VStack(alignment: .leading, spacing: 2) {
                            Text("+\(value.millisecondsSinceConnect) ms · \(value.characteristic)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(value.hex).font(.caption.monospaced())
                            if !value.decoded.isEmpty {
                                Text(value.decoded).font(.caption2)
                            }
                        }
                    }
                }
            }

            if let report = viewModel.report {
                Section {
                    ShareLink(item: report.markdown(), subject: Text("WalkingPad diagnostic report")) {
                        Label("Share diagnostic report", systemImage: "square.and.arrow.up")
                    }
                    Button("Refresh report") { viewModel.refreshReport() }
                } footer: {
                    Text("The serial number is redacted. The report contains no location and no account data.")
                }
            }
        }
        .navigationTitle(viewModel.connectedInfo.map { _ in "Device" } ?? "Connecting")
        .navigationBarTitleDisplayMode(.inline)
        // No `.onDisappear` → endSession here: pushing "Live telemetry" also fires onDisappear and
        // would drop the connection. The list view ends the session when this screen is popped.
    }
}

private struct AssessmentSection: View {
    let assessment: ControlAssessment

    var body: some View {
        Section("Remote-control assessment") {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(color)
            if let protocolInUse = assessment.protocolInUse {
                LabeledContent("Protocol", value: protocolInUse.rawValue)
            }
            ForEach(assessment.rationale, id: \.self) { line in
                Text(line).font(.footnote)
            }
            ForEach(assessment.warnings, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private var title: String {
        switch assessment.decision {
        case .goPendingControlledTest: "GO, pending controlled test"
        case .undetermined: "UNDETERMINED (treated as NO-GO)"
        case .telemetryOnly: "TELEMETRY ONLY (NO-GO for control)"
        case .noGo: "NO-GO"
        }
    }

    private var icon: String {
        assessment.decision == .goPendingControlledTest ? "checkmark.seal" : "hand.raised"
    }

    private var color: Color {
        switch assessment.decision {
        case .goPendingControlledTest: .green
        case .undetermined: .orange
        case .telemetryOnly, .noGo: .red
        }
    }
}
