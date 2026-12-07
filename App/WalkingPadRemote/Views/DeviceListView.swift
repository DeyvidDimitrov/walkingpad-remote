import SwiftUI
import WalkingPadKit

struct DeviceListView: View {
    @Environment(WalkingPadViewModel.self) private var viewModel
    @State private var showDevice = false

    var body: some View {
        @Bindable var viewModel = viewModel

        List {
            Section {
                ReadOnlyBanner()
            }

            Section {
                Toggle("Allow status query", isOn: $viewModel.allowStatusQuery)
            } footer: {
                Text("Off: the app only reads and listens. On: it may also send the WiLink status query F7 A2 00 00 A2 FD (at most once per second), which some units need before they report status. It never sends start, stop or speed commands.")
            }

            Section(viewModel.isScanning ? "Scanning…" : "Devices") {
                if viewModel.devices.isEmpty {
                    Text(viewModel.isScanning ? "Looking for Bluetooth devices…" : "Tap Scan. Make sure the treadmill is on and not connected to another app or phone.")
                        .foregroundStyle(.secondary)
                }
                ForEach(viewModel.devices) { device in
                    Button {
                        showDevice = true
                        Task { await viewModel.connect(device) }
                    } label: {
                        DeviceRow(device: device)
                    }
                    .disabled(viewModel.phase != .disconnected)
                }
            }
        }
        .navigationTitle("WalkingPad")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(viewModel.isScanning ? "Stop" : "Scan") {
                    if viewModel.isScanning {
                        viewModel.stopScan()
                    } else {
                        Task { await viewModel.startScan() }
                    }
                }
            }
        }
        .navigationDestination(isPresented: $showDevice) {
            DeviceDetailView()
        }
        .onChange(of: showDevice) { _, isShown in
            if !isShown {
                Task { await viewModel.endSession() }
            }
        }
        .alert("Problem", isPresented: Binding(
            get: { @MainActor in viewModel.errorMessage != nil && !showDevice },
            set: { @MainActor in if !$0 { viewModel.dismissError() } }
        )) {
            Button("OK", role: .cancel) { viewModel.dismissError() }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }
}

private struct DeviceRow: View {
    let device: DiscoveredDevice

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(device.advertisement.displayName)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(device.advertisement.serviceUUIDs.isEmpty
                     ? "No services advertised"
                     : device.advertisement.serviceUUIDs.joined(separator: " · "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if device.advertisement.looksLikeWalkingPad {
                Image(systemName: "figure.walk")
                    .foregroundStyle(.tint)
            }
            Text("\(device.advertisement.rssi) dBm")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

/// Shown on every screen. There are no START/STOP controls in this build, not even disabled
/// ones, so the app can never imply it is a way to stop the belt.
struct ReadOnlyBanner: View {
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text("Read-only diagnostics").font(.headline)
                Text("This app cannot start or stop the treadmill. Use the treadmill's own controls, and keep them within reach.")
                    .font(.subheadline)
            }
        } icon: {
            Image(systemName: "exclamationmark.shield.fill")
                .foregroundStyle(.orange)
        }
    }
}
