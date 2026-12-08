# Architecture

**Scope of what exists today (2026-12-07):** the tested WalkingPad turned out to be a Mi Home Wi-Fi device (`HARDWARE_COMPATIBILITY.md` §7), so the shipped remote talks **miIO over Wi-Fi**, in `Sources/WalkingPadKit/MiIO/`. The Bluetooth stack described in §2-§4 is still here as read-only diagnostics. The command-path design of §5 was implemented for miIO with these rules:

1. Never START on connect; no auto-resume after a reconnect.
2. STOP pre-empts everything (pending start sequence, speed changes) and goes on the wire synchronously, then is resent every 250 ms.
3. STOP is **confirmed** only by an acknowledgement plus fresh telemetry at 0 km/h within a speed-dependent deadline (6-12 s); otherwise the UI shows *STOP NOT CONFIRMED* until the belt reports 0. Silence or a lost connection never means stopped.
4. START only on fresh (< 3 s) idle telemetry; the sequence is power on (if off), `set_mode [1]` (manual), `set_state ["run"]`, each acknowledged, aborted if STOP was pressed meanwhile. AUTO mode is never selected.
5. Speed changes only while running with fresh telemetry, coalesced to one target, at least 0.7 s apart, within a user cap (default 4.0 km/h, max 6.0).
6. Requests are an allow-list (`MiIORequest`); a speed outside 0.5 … 6.0 km/h in 0.5 steps cannot be constructed.

The rules live in `WalkingPadRemoteSafety` (pure state machine) and `WalkingPadRemoteViewModel`, and are tested against a simulated treadmill in `Tests/WalkingPadKitTests/MiIOTests.swift`. Walks (iOS): `WalkSessionTracker` turns the treadmill's running totals, which do not reset on START, into one record per walk (pure, `Codable`, tested in `WalkSessionTests.swift`), including walks that happened entirely while the app was away (totals up between two idle readings; times estimated, from the app's last START when one is pending); the view model feeds it every fresh status, keeps every finished walk for 90 days in `WalkJournal` (saved or not), and queues new walks for a `WalkSessionSink` while saving is on; earlier unsaved walks are queued only on the owner's request (`saveEarlierWalks`). The app's `HealthWalkWriter` is that sink: a write-only Indoor Walk workout with steps and distance, idempotent through HealthKit sync identifiers. Tracking only reads; it never sends a command. The Android app is a line-by-line Kotlin port: `android/core` holds `MiioCodec`, `WalkingPadMiioClient`, `RemoteSafety` and `RemoteController` (plain JVM, confined to the main thread in the app), tested the same way in `android/core/src/test`. A change to a safety rule goes into both. The sections below are the original Bluetooth design.

---

## 1. Goals and non-goals

| Goals | Non-goals |
|---|---|
| Native iOS remote: scan, connect, status, START/STOP/speed (Phase 3) | Backend, account, cloud, analytics |
| Hardware-verified protocol support only | Supporting layouts nobody has evidenced |
| Motor safety over features (STOP first, unknown ≠ stopped) | Background control, widgets, Siri, Watch |
| Every value shown is device-reported | Estimated calories, "smoothed" speed |
| Zero third-party dependencies | Reusing WalkingPadSDK as a dependency (SECURITY_AUDIT.md §1) |

---

## 2. Layers

```
 SwiftUI Views (App/)                       no CoreBluetooth import, no bytes
        │  intents (startScan, connect, …)            ▲ @Observable state
        ▼                                             │
 WalkingPadViewModel  (Presentation/)  ── depends on protocol WalkingPadDiagnosticsClient
        │                                             ▲ SessionUpdate (phase, telemetry, disconnected…)
        ▼                                             │
 ┌──────────────── WalkingPadKit (BLE/, Core/) ───────────────────────────────┐
 │ CoreBluetoothDiagnosticsClient   ← public façade; every op → ProbePolicy     │
 │   ├─ WalkingPadBluetoothManager   (owns CBCentralManager, central delegate)  │
 │   ├─ WalkingPadDeviceScanner      (discovery, retains CBPeripheral)          │
 │   ├─ WalkingPadConnectionManager  (one peripheral; GATT ops are `internal`)  │
 │   ├─ GATTLayoutClassifier → WalkingPadProtocolDetector (Go/No-Go)            │
 │   └─ WalkingPadTelemetryService   (pure: bytes → snapshots, staleness)       │
 │ [Phase 3, gated] WalkingPadSafetyController → WalkingPadCommandService       │
 │                  → WalkingPadProtocol (WiLinkProtocol | FTMSProtocol)        │
 └──────────────────────────────────────────────────────────────────────────────┘
```

`Core/` imports only Foundation and is pure: classifier, detector, parsers, policy, telemetry pipeline and report. `BLE/` is the only place that imports CoreBluetooth (`#if canImport(CoreBluetooth)`). The view model and the views never see a characteristic, a UUID used as an address, or a byte array they could send.

### Required components → files

| Component | Phase 2 file | Phase 3 change |
|---|---|---|
| WalkingPadBluetoothManager | `BLE/WalkingPadBluetoothManager.swift` | none |
| WalkingPadDeviceScanner | `BLE/WalkingPadDeviceScanner.swift` | none |
| WalkingPadConnectionManager | `BLE/WalkingPadConnectionManager.swift` | adds a write path used only by CommandService |
| WalkingPadProtocol | - | `Core/Protocol/WalkingPadProtocol.swift` + one adapter per verified layout |
| WalkingPadProtocolDetector | `Core/WalkingPadProtocolDetector.swift` (+ `GATTLayoutClassifier.swift`) | selects the adapter; refuses unknown layouts |
| WalkingPadCommandService | - | `BLE/WalkingPadCommandService.swift` |
| WalkingPadTelemetryService | `Core/TelemetryModels.swift` | none |
| WalkingPadSafetyController | - | `Core/WalkingPadSafetyController.swift` (pure state machine) |
| WalkingPadViewModel | `Presentation/WalkingPadViewModel.swift` (read-only) | adds intents → SafetyController |
| SwiftUI Views | `App/WalkingPadRemote/Views/*` | adds `RemoteView` |

---

## 3. Concurrency model

**Rule:** everything that touches CoreBluetooth or mutable BLE state is `@MainActor`, and the central is created with `queue: .main`. Delegate callbacks, state and continuations therefore all live on one executor. There are no locks, no `@unchecked Sendable` and no `nonisolated(unsafe)` (compare SECURITY_AUDIT.md A-10: 20 unchecked-Sendable sites in WalkingPadSDK).

Why not a custom `actor`? Actors are re-entrant. Every `await` inside an actor method lets another call interleave, which is exactly the "two commands read the same `lastCommandTime`" race in A-10. The main actor is re-entrant too. The difference is that this design keeps every decision **synchronous** and only `await`s on I/O. One place where that matters, in `CoreBluetoothDiagnosticsClient.sendStatusQuery`:

```swift
// Record *before* awaiting. Check-then-act across an `await` is a race even on one actor.
policy.recordWrite(at: now)
telemetry.recordStatusQuerySent()
_ = try await connection.write(key, bytes: frame, timeout: configuration.gattTimeout)
```

**Callback → async bridge:** `Core/PendingOperation.swift` wraps one delegate callback in a `CheckedContinuation` and guarantees exactly one resume, whichever comes first: the callback, a timeout, or task cancellation. CoreBluetooth never times out a `connect` by itself; without this, a dropped advertisement leaves the UI "connecting" forever.

```swift
let bytes = try await readOp.run(timeout: .seconds(5)) { peripheral.readValue(for: c) }
// in peripheral(_:didUpdateValueFor:error:)
readOp.resolve(.success([UInt8](c.value ?? Data())))   // late duplicates are ignored
```

On disconnect, `WalkingPadConnectionManager.handleDisconnect` fails every pending operation, so no `await` outlives the link.

---

## 4. Telemetry model

- `TelemetrySnapshot` holds device-reported values only. `nil` means "not sent". WiLink has no calories, and the UI says so.
- `BeltState` is `.idle | .running | .unverified(raw) | .unknown`. Codes the sources disagree on are shown raw (HARDWARE_COMPATIBILITY.md E-4).
- **Freshness** (`TelemetryFreshness.evaluate`) is defined once and shared by the service and the view model: fresh ≤ 3 s, otherwise stale, otherwise link lost. **Only fresh telemetry may be presented as current.** Stale and post-disconnect values are history, shown dimmed with "last seen".
- `markLinkLost()` resets the frame assembler, so a fragment from the old link can never be completed by bytes from a new one.

---

## 5. [Phase 3, gated] Command path and motor safety

### 5.1 Types that make unsafe states unrepresentable

```swift
/// The only speed type the command path accepts. No public raw-byte API anywhere (fixes A-06).
public struct SpeedTenths: Sendable, Hashable, Comparable {
    public let value: UInt8
    /// nil outside the *verified* range intersected with the user's cap, e.g. 5…40 (0.5–4.0 km/h).
    public init?(_ tenths: Int, allowed: ClosedRange<UInt8>) { … }
}

public enum MotorIntent: Sendable, Equatable { case start, stop, setSpeed(SpeedTenths) }

public enum StopOutcome: Sendable, Equatable {
    case confirmed(after: Duration)            // fresh telemetry: speed 0 and belt idle (or FTMS 0x02/0x01)
    case notConfirmed(reason: String)          // frames sent, no confirming telemetry before the deadline
    case notSent(reason: String)               // not connected / no write path. Never silently dropped
}
```

### 5.2 WalkingPadSafetyController (pure state machine, no I/O)

| State | Entered when | START | Speed ± | STOP |
|---|---|---|---|---|
| `unknown` | app launch, every (re)connect, telemetry stale, link lost | ✗ | ✗ | sent (best effort, outcome reported) |
| `idle` | fresh telemetry: belt idle, speed 0 | ✓ once | ✗ (A-01, B-01: speed must never start the belt) | ✓ (no-op confirm) |
| `starting` | START accepted | ✗ (no repeated START) | ✗ | ✓ pre-empts |
| `running(speed)` | fresh telemetry: belt running | ✗ | ✓ coalesced, throttled | ✓ |
| `stopping` | STOP accepted | ✗ | ✗ | ✓ (already in progress) |
| `stopNotConfirmed` | STOP deadline passed without confirmation | ✗ | ✗ | ✓ retry |
| `disconnected` | link lost | ✗ | ✗ | `notSent`. The UI shows *use the treadmill's controls* |

Rules the state machine enforces (each one becomes a unit test, IMPLEMENTATION_PLAN.md §3):

1. **Never START after connect.** Connecting always enters `unknown`. Only an explicit START tap in `idle`, with fresh telemetry, sends START.
2. **No auto-resume.** On reconnect the queue is empty and the state is `unknown`. Nothing is replayed.
3. **STOP pre-empts.** `requestStop()` is synchronous. It cancels the pending START or speed change, clears the queue, and hands STOP to the command service **before any `await`**. STOP is exempt from command spacing (C-01, B-04).
4. **STOP is confirmed or reported as unconfirmed.** WiLink: send `F7 A2 01 00 A3 FD`, re-send every 300 ms (Write Command has no acknowledgement), poll status, confirm on fresh speed 0 + belt idle, deadline 5 s. FTMS: Control Point `08 01`, wait for the CP indication *and* Machine Status `02 01` or speed 0. Anything else ends as `notConfirmed`.
5. **Disconnect never means stopped** (A-09, B-02). It means `disconnected` → `unknown`.
6. **Speed changes** only in `running` with fresh telemetry. They are coalesced (the latest target wins) and spaced ≥ 690 ms by `remaining = minSpacing − elapsed` (C-01).
7. **Mode:** Manual only. AUTO is never selected implicitly (B-01: AUTO starts the belt on some units). Auto mode is exposed only if T-5 verifies it.
8. **Speed range:** `allowed = verifiedRange ∩ userCap`, with a default cap of 4.0 km/h. It comes from FTMS `2AD4` when present, otherwise from documented WiLink limits (0.5–6.0), whichever is narrower.

### 5.3 WalkingPadCommandService

- One in-flight command, owned on the main actor. The public API is `send(_ intent: MotorIntent)`, which is **internal** to WalkingPadKit and called only by the safety controller.
- Encoding lives in the `WalkingPadProtocol` adapters (`WiLinkProtocol`, `FTMSProtocol`). The adapter is chosen by `WalkingPadProtocolDetector`, and only for a layout recorded as GO. FEE7 gets an adapter only if T-3 passes with your explicit authorisation.
- Writes only to the characteristic the detector identified (fixes A-04, A-13). No preference (`F7 A6`), history, mode-AUTO or OTA encoders exist.

---

## 6. UI

**Phase 2 (built):** device list → device diagnostics (assessment, device info, GATT tree, notifications, share report) → read-only live telemetry. Every screen carries the banner *"This app cannot start or stop the treadmill."* There are **no disabled START/STOP buttons**: a greyed-out STOP still reads as "a STOP exists here".

**Phase 3 (gated) `RemoteView`:**

- Large speed readout (device-reported, dimmed when stale) and a belt-state badge (`UNKNOWN` in orange).
- A large **STOP**, always visible. When disconnected it still responds, showing **"Not connected. STOP cannot be sent. Use the treadmill's power switch."** instead of doing nothing (A-03).
- START (enabled only in `idle`), plus −/+ (enabled only in `running`). Each tap is one intent, with no auto-repeat.
- After a STOP, show a transient result: "Stopped ✓", or a persistent red **"STOP NOT CONFIRMED"** banner until fresh telemetry confirms it.
- Settings: speed cap, units, about/diagnostics. No "raw command" screen, ever.

---

## 7. Lifecycle, background, identity

- **No `bluetooth-central` background mode** (`App/project.yml`). In the background, iOS suspends the app and the link may drop. The firmware's reaction is unknown (U-5, T-4), so the app makes **no** motor decision on backgrounding. Phase 3 shows a warning before the app is backgrounded while the belt is running, and on return it starts from `unknown`.
- **No state restoration.** A restored central would reconnect without user intent (WalkingPadSDK reruns handshakes on restoration).
- **Identity:** the user selects a `CBPeripheral.identifier`. On every connect the GATT layout is re-classified, and Phase 3 refuses to command if the layout differs from the one recorded at GO time.

---

## 8. Security and privacy

- There is no network code at all. The only data that leaves the device is the diagnostic report, and only through the share sheet, when the user chooses. The serial number is redacted.
- Peripheral-supplied strings are sanitised (control characters, Markdown pipes, backticks) before they reach the terminal or a report.
- Parsers are bounds-checked (`ByteReader`) and fuzzed (`ParserFuzzTests`). The assembler buffer is capped at 64 bytes.
- The treadmill's lack of authentication cannot be fixed by an app (SECURITY_AUDIT.md §7). README → *Known limitations* states this.

---

## 9. Testing strategy

| Layer | How | Where |
|---|---|---|
| Parsers, classifier, detector, policy, telemetry | Pure unit tests. Vectors from executed reference code | `Tests/WalkingPadKitTests/*` |
| View model | Mock `WalkingPadDiagnosticsClient` | `ViewModelTests` |
| Robustness | Deterministic fuzzing (SplitMix64 seeds) | `ParserFuzzTests`, `run_swift_checks.sh` (SDK) |
| [Phase 3] Safety controller | Table-driven state-machine tests, one per rule in §5.2 | planned, IMPLEMENTATION_PLAN.md §3 |
| [Phase 3] Command service | `FakePeripheral` behind the connection manager's write seam | planned |
| Hardware | Only the controlled procedures T-0…T-5 | IMPLEMENTATION_PLAN.md §2 |
