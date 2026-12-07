import Foundation
import WalkingPadKit

/// `walkingpad-probe`: the Phase 2 hardware-compatibility tool (macOS).
///
///     walkingpad-probe scan [--seconds 10] [--all]
///     walkingpad-probe inspect <name-or-identifier> [--listen 15] [--status-query]
///                      [--json report.json] [--md report.md] [--include-serial]
///
/// It never sends a motor command. The only write it can make is the WiLink status query
/// `F7 A2 00 00 A2 FD`, and only with `--status-query`. Enforcement is `ProbePolicy`, not this file.
@main
@MainActor
struct ProbeCommand {

    static func main() async {
        #if os(macOS)
        let arguments = Array(CommandLine.arguments.dropFirst())
        do {
            switch arguments.first {
            case "scan":
                try await scan(Options(arguments.dropFirst()))
            case "inspect":
                try await inspect(Options(arguments.dropFirst()))
            case "miio-status":
                try await miioStatus(Options(arguments.dropFirst()))
            default:
                printUsage()
                exit(64)
            }
        } catch {
            fputs("error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
        exit(0)
        #else
        fputs("walkingpad-probe needs CoreBluetooth (macOS).\n", stderr)
        exit(69)
        #endif
    }

    static func printUsage() {
        print("""
        usage:
          walkingpad-probe scan [--seconds N] [--all]
          walkingpad-probe inspect <name-or-identifier> [--listen N] [--status-query]
                           [--json FILE] [--md FILE] [--include-serial]
          walkingpad-probe miio-status --ip IP [--did DID]   (or WALKINGPAD_IP / WALKINGPAD_DID)
                           Wi-Fi reads only; token from Keychain chudo/walkingpad/miio-token

        READ-ONLY: never sends motor-control commands. --status-query allows exactly one frame
        (F7 A2 00 00 A2 FD, the WiLink status query) at most once per second.
        """)
    }

    /// Read-only Wi-Fi check of the Swift miIO client against the real treadmill: hello, then
    /// `miIO.info` and status reads. A motor request cannot be built here (see the guard below).
    static func miioStatus(_ options: Options) async throws {
        let env = ProcessInfo.processInfo.environment
        guard let host = options.value("--ip") ?? env["WALKINGPAD_IP"] else {
            print("miio-status needs --ip (or WALKINGPAD_IP)")
            exit(64)
        }
        let did = (options.value("--did") ?? env["WALKINGPAD_DID"]).flatMap { UInt32($0) }
        guard let token = keychainToken() else {
            print("No token in the Keychain. Store it once (you are prompted, nothing is echoed):")
            print("  security add-generic-password -a miio -s chudo/walkingpad/miio-token -w")
            exit(65)
        }
        let client = WalkingPadMiIOClient(configuration: .init(host: host, expectedDeviceID: did, token: token))
        print("walkingpad-probe \(WalkingPadKitInfo.version): miIO reads only, target \(host)")
        let found = try await client.handshake()
        print("hello: DID \(found)")
        let reads: [MiIORequest] = [.info, .statusAll, .property(.power), .property(.mode), .property(.startSpeed), .property(.state)]
        for request in reads {
            precondition(!request.isMotorCommand, "miio-status is read-only")
            let started = ContinuousClock.now
            let reply = try await client.send(request)
            let elapsed = started.duration(to: .now).components
            let ms = elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
            if let error = reply.error {
                print("> \(request.method) \(request.paramsJSON): device error \(error.code) \(error.message) (\(ms) ms)")
            } else if request == .info, case .object(let info)? = reply.result {
                // Only harmless identity fields; miIO.info also carries the token, uid and Wi-Fi name.
                let keep = ["model", "fw_ver", "mcu_fw_ver", "hw_ver", "miio_ver"]
                print("> miIO.info: " + keep.compactMap { k in info[k].map { "\(k) \(render($0))" } }.joined(separator: ", ") + " (\(ms) ms)")
            } else if request == .statusAll, let st = WalkingPadMiIOStatus(allResult: reply.result) {
                func f<T>(_ v: T?) -> String { v.map { "\($0)" } ?? "?" }
                print("> status: mode \(f(st.mode)), speed \(f(st.speedKmh)) km/h, time \(f(st.elapsedSeconds)) s, "
                      + "distance \(f(st.distanceMeters)) m, steps \(f(st.steps)), \(st.kcal.map { String(format: "%.1f", $0) } ?? "?") kcal (\(ms) ms)")
            } else {
                print("> \(request.method) \(request.paramsJSON): \(reply.result.map(render) ?? "-") (\(ms) ms)")
            }
        }
        print("packets sent \(client.packetsSent), timeouts \(client.timeouts)")
        client.close()
    }

    static func render(_ value: JSONValue) -> String {
        switch value {
        case .null: "null"
        case .bool(let b): "\(b)"
        case .number(let n): n == n.rounded() && abs(n) < 1e15 ? "\(Int(n))" : "\(n)"
        case .string(let s): s
        case .array(let items): "[" + items.map(render).joined(separator: ", ") + "]"
        case .object(let fields): "{" + fields.keys.sorted().map { "\($0): \(render(fields[$0]!))" }.joined(separator: ", ") + "}"
        }
    }

    static func keychainToken() -> MiIOToken? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-a", "miio", "-s", "chudo/walkingpad/miio-token", "-w"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard process.terminationStatus == 0 else { return nil }
        return MiIOToken(hex: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func banner(level: ProbePolicy.Level) {
        print("walkingpad-probe \(WalkingPadKitInfo.version)")
        print("Mode: \(level == .passive ? "PASSIVE (no writes at all)" : "STATUS QUERY (one allowlisted frame, ≤ 1/s)")")
        print("This tool cannot start, stop or change the speed of the treadmill.")
        print("Keep the belt clear and the treadmill's own controls within reach anyway.\n")
    }

    #if os(macOS)
    static func scan(_ options: Options) async throws {
        banner(level: .passive)
        let client = CoreBluetoothDiagnosticsClient()
        try await client.prepare(timeout: .seconds(10))
        let seconds = options.int("--seconds") ?? 10
        let showAll = options.flag("--all")
        let state = ProbeState()
        print("Scanning \(seconds) s\(showAll ? "" : " (WalkingPad-like devices only; --all to show everything)")…")
        try client.startScan { device in
            guard showAll || device.advertisement.looksLikeWalkingPad, !state.seen.contains(device.id) else { return }
            state.seen.insert(device.id)
            let ad = device.advertisement
            print("""
            • \(ad.displayName)  rssi \(ad.rssi) dBm
                id        \(device.id.uuidString)
                services  \(ad.serviceUUIDs.isEmpty ? "(none advertised)" : ad.serviceUUIDs.joined(separator: ", "))
                mfr data  \(ad.manufacturerData.map { Hex.string($0) } ?? "(none)")
            """)
        }
        try await Task.sleep(for: .seconds(seconds))
        client.stopScan()
        print("\nDone. Next: walkingpad-probe inspect \"<name or id>\" --listen 15")
    }

    static func inspect(_ options: Options) async throws {
        guard let query = options.positional.first else {
            printUsage()
            exit(64)
        }
        let level: ProbePolicy.Level = options.flag("--status-query") ? .statusQuery : .passive
        let listen = max(0, min(options.int("--listen") ?? 15, 600))
        banner(level: level)

        let client = CoreBluetoothDiagnosticsClient(
            configuration: .init(redactSerial: !options.flag("--include-serial")))
        try await client.prepare(timeout: .seconds(10))

        print("Looking for \"\(query)\" (20 s)…")
        let device = try await client.find(query, timeout: .seconds(20))
        print("Found \(device.advertisement.displayName) [\(device.id.uuidString)]. Connecting…")

        let state = ProbeState()
        let info = try await client.connect(device.id, level: level) { update in
            switch update {
            case .phase(let phase):
                print("  phase: \(phase.rawValue)")
            case .observed(let value):
                state.notifications += 1
                print("  +\(value.millisecondsSinceConnect) ms  \(value.service)/\(value.characteristic)  \(value.hex)  \(value.decoded)")
            case .telemetry:
                break // already printed via .observed
            case .machineStatus(let status):
                print("  FTMS machine status: \(status)")
            case .disconnected(let reason, let unexpected):
                state.disconnected = true
                print(unexpected
                      ? "  ⚠️ UNEXPECTED DISCONNECT\(reason.map { ": \($0)" } ?? ""). Belt state unknown."
                      : "  disconnected")
            }
        }

        print("\nGATT: \(info.inventory.services.count) services, layout:")
        print("  WiLink: \(info.layout.wilinkChannels.map { "\($0.variant.rawValue) (status subscribable: \($0.statusIsSubscribable), command writable: \($0.commandIsWritable))" }.joined(separator: "; ").ifEmpty("none"))")
        print("  FTMS: \(info.layout.ftms.map { "present (control point usable: \($0.controlPointIsUsable))" } ?? "none")")
        print("  OTA present: \(info.layout.hasOTA)  vendor supplement: \(info.layout.hasKingSmithSupplement)")
        print("\nListening \(listen) s…")

        var queryDenied = false
        for _ in 0..<listen where !state.disconnected {
            if level == .statusQuery, !queryDenied, !info.layout.wilinkChannels.isEmpty {
                do {
                    try await client.sendStatusQuery()
                } catch {
                    queryDenied = true
                    print("  status query stopped: \(error.localizedDescription)")
                }
            }
            try await Task.sleep(for: .seconds(1))
        }

        guard let report = client.currentReport(listenSeconds: listen) else {
            throw WalkingPadBLEError.notConnected
        }
        await client.disconnect()

        let markdown = report.markdown()
        print("\n" + markdown)
        if let path = options.value("--json") {
            try report.jsonData().write(to: URL(fileURLWithPath: path))
            print("JSON report written to \(path)")
        }
        if let path = options.value("--md") {
            try markdown.write(toFile: path, atomically: true, encoding: .utf8)
            print("Markdown report written to \(path)")
        }
        if state.notifications == 0 {
            print("\nNo notifications were received. If the layout is WiLink, re-run with --status-query.")
        }
    }
    #endif
}

/// Mutable state shared with the update closure. A reference type instead of captured locals:
/// `@MainActor` closures are implicitly `@Sendable` in Swift 6 and cannot mutate captured `var`s.
@MainActor
final class ProbeState {
    var notifications = 0
    var disconnected = false
    var seen = Set<UUID>()
}

struct Options {
    let positional: [String]
    private let named: [String: String]
    private let flags: Set<String>

    private static let valued: Set<String> = ["--seconds", "--listen", "--json", "--md", "--ip", "--did"]

    init(_ arguments: ArraySlice<String>) {
        var positional: [String] = []
        var named: [String: String] = [:]
        var flags: Set<String> = []
        var iterator = arguments.makeIterator()
        while let argument = iterator.next() {
            if Self.valued.contains(argument) {
                named[argument] = iterator.next()
            } else if argument.hasPrefix("--") {
                flags.insert(argument)
            } else {
                positional.append(argument)
            }
        }
        self.positional = positional
        self.named = named
        self.flags = flags
    }

    func flag(_ name: String) -> Bool { flags.contains(name) }
    func value(_ name: String) -> String? { named[name] }
    func int(_ name: String) -> Int? { named[name].flatMap { Int($0) } }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
