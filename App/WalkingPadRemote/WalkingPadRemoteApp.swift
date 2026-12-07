import SwiftUI
import WalkingPadKit

/// Composition root. The remote (Wi-Fi, miIO) is the main screen; the original read-only
/// Bluetooth diagnostics stay reachable from Settings. Neither touches the network or Bluetooth
/// at launch: the remote connects when its screen appears, Bluetooth only on a scan.
@main
struct WalkingPadRemoteApp: App {
    @State private var remote = WalkingPadRemoteViewModel(
        configuration: WalkingPadRemoteSettings.configuration(),
        speedCap: WalkingPadRemoteSettings.load().speedCap)
    @State private var diagnostics = WalkingPadViewModel(client: CoreBluetoothDiagnosticsClient())

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                RemoteView()
            }
            .environment(remote)
            .environment(diagnostics)
        }
    }
}
