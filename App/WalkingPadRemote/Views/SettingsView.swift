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
    @State private var saveToHealth = false
    @State private var healthNote: String?
    @State private var loaded = false
    /// Saving is on and allowed (the switch flips first and waits for Apple's answer).
    @State private var healthActive = false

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

            if HealthWalkWriter.isAvailable {
                Section {
                    Toggle("Save walks to Apple Health", isOn: Binding(get: { saveToHealth }, set: setSaveToHealth))
                    if let healthNote {
                        Text(healthNote).font(.footnote).foregroundStyle(.orange)
                    }
                    if healthActive {
                        EarlierWalksRow(earlier: remote.earlierWalks, queued: remote.walks.pending.count,
                                        error: remote.walkSaveError, save: remote.saveEarlierWalks)
                    }
                } header: {
                    Text("Apple Health")
                } footer: {
                    Text("After each walk, adds an Indoor Walk with the steps and distance the treadmill counted. Calories are not saved: the treadmill does not know your weight. If your iPhone or Watch also counted those steps, Health uses one source, in the order under Steps → Data Sources & Access. Walks recorded while this is off stay on this iPhone for \(WalkJournal.keepDays) days, and you can save them here later. A walk done with the app closed is picked up from the treadmill's totals the next time you open the app, with an estimated time.")
                }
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

    /// Once per opening: onAppear fires again on the way back from Bluetooth diagnostics, and a
    /// second load would throw away what was typed.
    private func load() {
        guard !loaded else { return }
        loaded = true
        let values = WalkingPadRemoteSettings.load()
        host = values.host
        deviceID = values.deviceID.map(String.init) ?? ""
        capHalfSteps = values.speedCap.halfSteps
        hasToken = values.hasToken
        saveToHealth = HealthWalkWriter.isEnabled
        healthActive = saveToHealth
        if saveToHealth && !HealthWalkWriter.shared.canWrite {
            healthNote = "Apple Health access is off, so walks are not saved. Turn it on in the Health app: profile picture → Apps → WalkingPad."
        }
    }

    /// Takes effect at once, like any iOS switch; Save and Cancel only cover the treadmill fields.
    /// Apple shows its permission sheet only the first time; after a "Don't Allow" only the
    /// Health app can turn access back on.
    private func setSaveToHealth(_ on: Bool) {
        healthNote = nil
        saveToHealth = on
        guard on else {
            applyHealthChoice(false)
            return
        }
        Task {
            let allowed = (try? await HealthWalkWriter.shared.requestAccess()) ?? false
            guard saveToHealth else { return } // switched off again while Apple's sheet was up
            if allowed {
                applyHealthChoice(true)
            } else {
                saveToHealth = false
                healthNote = "Apple Health did not allow it. Turn it on in the Health app: profile picture → Apps → WalkingPad, then try again."
            }
        }
    }

    private func applyHealthChoice(_ on: Bool) {
        HealthWalkWriter.isEnabled = on
        healthActive = on
        remote.walkSink = HealthWalkWriter.sinkIfEnabled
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

/// Offers the walks recorded while saving was off; Health gets them only when the owner taps.
/// While they go through it shows how many are left, or why they stopped.
private struct EarlierWalksRow: View {
    let earlier: [WalkSessionRecord]
    let queued: Int
    let error: String?
    let save: @MainActor () -> Void

    var body: some View {
        if queued > 0 {
            if let error {
                Text("Not in Apple Health yet: \(error). Tries again when you open the app.")
                    .font(.footnote).foregroundStyle(.orange)
            } else {
                Label("Saving \(Self.walks(queued)) to Apple Health…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        if let first = earlier.first {
            Button(action: save) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Save \(earlier.count) earlier \(earlier.count == 1 ? "walk" : "walks") to Apple Health")
                    Text("\(earlier.reduce(0) { $0 + $1.steps }.formatted()) steps since \(first.start.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private static func walks(_ count: Int) -> String { count == 1 ? "1 walk" : "\(count) walks" }
}
