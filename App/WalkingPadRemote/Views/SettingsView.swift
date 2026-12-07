import SwiftUI
import WalkingPadKit

/// Connection settings. The token goes to the Keychain (this device only) and is never shown
/// again; leave the field empty to keep the stored one.
struct SettingsView: View {
    @Environment(WalkingPadRemoteViewModel.self) private var remote
    @Environment(\.dismiss) private var dismiss

    @State private var host = ""
    @State private var deviceID = ""
    @State private var token = ""
    @State private var capHalfSteps = WalkingPadRemoteViewModel.defaultSpeedCap.halfSteps
    @State private var hasToken = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("IP address, e.g. 192.168.1.50", text: $host)
                    .keyboardType(.decimalPad)
                    .textInputAutocapitalization(.never)
                TextField("Device ID (from Mi Home)", text: $deviceID)
                    .keyboardType(.numberPad)
            } header: {
                Text("Treadmill on your Wi-Fi")
            } footer: {
                Text("Reserve this IP for the treadmill in your router so it does not change. The device ID makes the app refuse any other device at that address.")
            }

            Section {
                SecureField(hasToken ? "Stored. Leave empty to keep it" : "32 hex characters", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
            } header: {
                Text("Token")
            } footer: {
                Text("From your Mi Home account (Xiaomi Cloud Tokens Extractor). Stored only in this iPhone's Keychain.")
            }

            Section {
                Stepper(value: $capHalfSteps, in: 4...12) {
                    Text("Speed cap: \(String(format: "%.1f", Double(capHalfSteps) / 2)) km/h")
                }
            } footer: {
                Text("+ never goes above this. The treadmill's maximum is 6.0 km/h.")
            }

            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }

            Section {
                NavigationLink("Bluetooth diagnostics") { DeviceListView() }
            } footer: {
                Text("The original read-only Bluetooth probe. This treadmill is controlled over Wi-Fi; Bluetooth only shows Xiaomi's pairing service (HARDWARE_COMPATIBILITY.md §6).")
            }
        }
        .navigationTitle("Settings")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
        }
        .onAppear(perform: load)
    }

    private func load() {
        let values = WalkingPadRemoteSettings.load()
        host = values.host
        deviceID = values.deviceID.map(String.init) ?? ""
        capHalfSteps = values.speedCap.halfSteps
        hasToken = values.hasToken
    }

    private func save() {
        error = nil
        let trimmedHost = host.trimmingCharacters(in: .whitespaces)
        guard !trimmedHost.isEmpty else { error = "Enter the treadmill's IP address."; return }
        let did: UInt32?
        if deviceID.trimmingCharacters(in: .whitespaces).isEmpty {
            did = nil
        } else if let parsed = UInt32(deviceID.trimmingCharacters(in: .whitespaces)) {
            did = parsed
        } else {
            error = "The device ID is a number, e.g. 123456789 (Mi Home calls it DID)."
            return
        }
        var newToken: MiIOToken?
        if !token.isEmpty {
            guard let parsed = MiIOToken(hex: token) else { error = "The token must be exactly 32 hex characters."; return }
            newToken = parsed
        } else if !hasToken {
            error = "Paste the token once. It is stored in the Keychain."
            return
        }
        guard let cap = WalkingPadSpeed(halfSteps: capHalfSteps) else { return }
        do {
            try WalkingPadRemoteSettings.save(host: trimmedHost, deviceID: did, speedCap: cap, token: newToken)
        } catch {
            self.error = error.localizedDescription
            return
        }
        token = ""
        if let configuration = WalkingPadRemoteSettings.configuration() {
            remote.configure(configuration, speedCap: cap)
        }
        dismiss()
    }
}
