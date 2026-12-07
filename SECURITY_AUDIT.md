# Security Audit - WalkingPad Remote reference code

**Scope:** the two reference repositories plus the transitive code that actually implements the legacy (WiLink) protocol.
**Audit date:** 2026-12-07 · **Auditor role:** iOS / BLE protocol / application security review.
**Original repositories were not modified.** They were cloned read-only into `reference-repos/`. All scanning and reproduction happened in a scratch area.

| Component | Version audited | Language | Role for this project |
|---|---|---|---|
| [kkz6/WalkingPadSDK](https://github.com/kkz6/WalkingPadSDK) | `f5926d9` (2026-06-12), 10 commits | Swift 6 | Candidate for reuse |
| [mcdax/walkingpad-controller](https://github.com/mcdax/walkingpad-controller) | `be3b354` (2026-12-01), v1.2.0 | Python | Protocol reference only |
| ph4-walkingpad (PyPI, transitive via `[wilink]`) | 1.0.2 sdist, sha256 `37bffa8d…0e1fd6` verified | Python | The actual WiLink frame implementation |

---

## 1. Executive summary

Start with the conclusion that matters most:

1. **The WPA1F "telemetry-only" label is a software gate, not proven hardware behaviour.** walkingpad-controller disables control on the early WPA1F because only the status query was ever tested. The evidence is one June-2019 unit, and no motor command was ever sent to it (hass-walkingpad PR #27: *"No live belt commands were sent"*). Nobody has shown that control is impossible on a WPA1F, and nobody has shown that it works. Your unit is from 2020/07, so neither outcome can be assumed. See `HARDWARE_COMPATIBILITY.md`.
2. **These protocols have no authentication.** WiLink/F7 frames carry an 8-bit additive checksum and nothing else. FTMS "Request Control" takes no credential. The KingSmith "supplement unlock" token is computed from the device's own advertised name. Any nearby BLE central that connects first can send start or speed frames. A phone app cannot fix this, because the weakness is in the treadmill. See §5.
3. **WalkingPadSDK is not safe to reuse as-is.** It has one Critical and three High issues. The worst: **a speed change can start a stopped belt** (A-01). STOP has **no delivery confirmation and fails silently** (A-03). On FTMS devices it **writes an unsolicited legacy-opcode frame every second** without user action (A-04).
4. **walkingpad-controller is the higher-quality reference.** It has locks, halt generations, GATT-layout detection and 243 passing tests at 85% coverage. It still reports a **fabricated `STOPPED` state after a link drop** (B-02, reproduced). It treats **unacknowledged commands as success** on some devices (B-03). It leans on ph4-walkingpad, whose **command throttle does not work** (C-01, reproduced: 102 ms instead of the documented 690 ms).
5. **Supply chain:** at the versions resolved today, neither tree has a known vulnerability (pip-audit and osv-scanner, both checked against a planted vulnerable package). The `[wilink]` extra still **executes three unmaintained sdists' `setup.py`** at install time. Its open-ended floors (`setuptools>=1.0`, `future`, `requests`) **allow versions with High-CVSS advisories** to satisfy it.

**Reuse decision:** no code from either repository ships in this app as a dependency. WalkingPadSDK is used as a reading reference. walkingpad-controller (and ph4) serve as the protocol reference: frame layouts, the A1 GATT layout and the FTMS stop sequence. Every reused *idea* is re-implemented with the remediations below, and tests target these findings specifically. That is how "critical and high issues in reused code are addressed": the flawed code is not reused.

### Finding counts

| | Critical | High | Medium | Low | Info |
|---|---|---|---|---|---|
| WalkingPadSDK | 1 | 3 | 7 | 5 | 3 |
| walkingpad-controller | 0 | 0 | 6 | 5 | 3 |
| ph4-walkingpad (transitive) | 0 | 1* | 3 | 2 | 0 |

\* High only for users of ph4's own CLI (cloud login). walkingpad-controller does not reach it.

### Classification used

- **Confirmed (code)**: the defect is shown by reading the source; the behaviour follows from the code without any device-specific assumption.
- **Confirmed (dynamic)**: reproduced by running the real code against a fake GATT client in this audit.
- **Potential (device-dependent)**: the code does something risky; the real-world impact depends on firmware behaviour that was not observed.

**Severity rubric** (adjusted for a *motorised* device):

| Severity | Meaning here |
|---|---|
| Critical | Can put the belt in motion or speed it up without explicit user intent, or can stop STOP from working |
| High | STOP cannot be confirmed or fails silently; unsolicited writes to a motor-control channel; supply-chain code execution |
| Medium | Wrong safety-relevant state shown to the user, unvalidated persistent device settings, races in the command path |
| Low | Hardening, spoofing surface, robustness |
| Info | Observations, positives, test-coverage facts |

---

## 2. Method and tooling (what actually ran)

| Tool | Target | Result | Notes |
|---|---|---|---|
| **Manual review** | All source in both repos and ph4-walkingpad 1.0.2 | Basis of most findings | Every source file was read, not only the READMEs |
| **Gitleaks** 8.x (built from source) | Full git history of both repos; ph4 sdist (dir mode) | 0 leaks | |
| **Bandit** 1.9.4 | walkingpad-controller `src` and `tests`; ph4 | src: 4 Low (3× `assert`, 1× B311 `random`). ph4: B324 MD5, 3× B113 no timeout, B110/B112 | See C-04, B-10 |
| **Semgrep** 1.188 (offline) | Registry rules (`python`, `swift`, `generic/secrets`, cloned from git) and the custom rules in `tools/audit/semgrep/ble-safety.yaml` | Registry Python: 18 results. 7 are false positives (`is_connected` is a bleak property). Real hits: MD5 password and `requests` without timeout in ph4. Custom: 49 results backing A-03, A-06, A-10, B-05 | Raw output in `tools/audit/results/` |
| **osv-scanner** 2.7.1 | Fully pinned Linux and macOS trees (31 distinct packages: 28 Linux, 26 macOS) | 0 vulns at current resolution. Floors scan: see §6. Raw: `results/osv_scanner_{linux,macos}.json` | **Offline DB** (OSV GCS export). `api.osv.dev` and `api.deps.dev` are blocked here. A planted `requests==2.25.0` was detected, so the pipeline works |
| **pip-audit** 2.10 (`-s pypi`, `--no-deps`) | Same pins | 0 vulns | Canary `urllib3==1.26.4` was detected. Raw: `results/pip_audit_{linux,macos}.json` |
| **OSV GitHub Actions DB** | walkingpad-controller workflows | 3 advisories match the actions used. The current refs resolve past all three | See B-13 |
| **pytest + coverage** | walkingpad-controller | **243 passed, 85% line coverage** (WiLink backend 70%) | Fake GATT clients, no radio |
| **Dynamic repro** | ph4 throttle (C-01), FTMS disconnect state (B-02) | Both confirmed | `tools/audit/python-repro/` |
| **SwiftLint, `swift test`, Swift parser fuzzing** | WalkingPadSDK | **NOT RUN** | No Swift toolchain was available in this environment: Docker Hub rate-limited (429), other registries' blob CDNs blocked by network policy, Ubuntu 24.04 ships no `swiftlang`. `download.swift.org` was later allowed with your approval, but the session's safety classifier refused the download and that was not worked around. `tools/audit/run_swift_checks.sh` runs all three on your Mac |

**Not available here (policy-blocked hosts):** `api.osv.dev`, `api.deps.dev`, `semgrep.dev` registry, `download.swift.org` (see the row above), GitHub Advisory REST/GraphQL. GHSA coverage for PyPI and GitHub Actions comes from OSV's mirror of GHSA records in the offline export.

> Scanner silence is **not** treated as evidence of security anywhere in this report. Every Critical and High finding below came from manual review.

---

## 3. Repository A - WalkingPadSDK (`f5926d9`)

Paths are relative to `Sources/WalkingPadSDK/`.

### A-01 · Critical · Confirmed (code) - A speed change starts the belt (FTMS)
**Where:** `Controller/WalkingPadController.swift:134-145` (`setSpeed`), `:293-302` (`sendFTMSControlAndStart`), `:419-430`.
**What:** `setSpeed()` calls `sendFTMSControlAndStart()`, which writes Request Control **and Start/Resume (`0x07`)** whenever `ftmsControlRequested == false`. That flag is false after every `connect()`, and after any Fitness Machine Status "stopped", "paused" or "control lost" event. A "+" tap on a stopped belt therefore starts it. `stopBelt()` does not reset the flag, so the behaviour also depends on which event arrived last.
**Impact:** unintended motor start. This violates the requirement "never start without explicit START".
**Fix (implemented by design in this project):** START is the only operation that may emit a start opcode. Speed commands are refused unless fresh telemetry confirms the belt is running.

### A-02 · High · Confirmed (code), impact Potential - A delayed speed write survives STOP
**Where:** `WalkingPadController.swift:369-377`.
**What:** once telemetry shows the belt running, an **untracked `Task`** writes `SetTargetSpeed` 300 ms later. `stopBelt()` clears `pendingStartSpeed` but cannot cancel that Task. Sequence: user presses STOP → STOP is written → 300 ms later `SetTargetSpeed(pending)` is written. Whether a target-speed write during run-down re-accelerates the belt depends on the firmware.
**Fix:** every delayed or pending command is a stored, cancellable operation. STOP cancels all pending operations *before* it writes (see `ARCHITECTURE.md` §5).

### A-03 · High · Confirmed (code) - STOP has no confirmation; failures are silent
**Where:** `BLE/WalkingPadPeripheral.swift:70-78` (returns silently if the characteristic is nil), `:379-389` (`didWriteValueFor` only logs), `Controller/WalkingPadController.swift:109-119, 304-312, 439-441` (errors only logged), `BLE/WalkingPadConnection.swift:144-150`.
**What:** every control API returns `Void`. When disconnected, or before discovery finishes, `stopBelt()` does nothing and reports nothing. Legacy writes are Write Without Response, so there is no link-layer acknowledgement at all. Semgrep rule `swift-fire-and-forget-ble-write` flags all four write sites.
**Impact:** the UI cannot tell the user "STOP was not delivered".
**Fix:** STOP returns a tri-state outcome: `confirmed` (telemetry shows 0 km/h), `sentUnconfirmed`, or `notSent`. The UI must show the last two prominently.

### A-04 · High · Potential (device-dependent) - Unsolicited legacy-opcode frame every second
**Where:** `Protocol/FTMSProtocol.swift:56-60`, `Controller/WalkingPadController.swift:176-187, 269-271, 352-361`.
**What:** on any FTMS device that also exposes FFC2 or FFF2, the SDK writes `F7 A2 01 A3 FD` to **both** characteristics every second from the moment the device is ready, with no user action. In the legacy F7/WiLink protocol `F7 A2 01 xx` is **change speed**, and `0xA3` = 163 → 16.3 km/h. The frame is 5 bytes instead of 6 and the checksum does not match the F7 rule, so a strict parser should drop it. That behaviour was not verified. On Sperax/WLT6200 hardware FFF2 is the run-command channel (different framing).
**Fix:** never write to a characteristic whose protocol was not positively identified. No periodic writes except a documented status query on a positively identified protocol.

### A-05 · Medium · Confirmed (code) - FTMS Machine Status opcodes misdecoded; the safety-key stop is ignored
**Where:** `Protocol/FTMSProtocol.swift:192-218`. The tests assert the wrong mapping at `Tests/WalkingPadSDKTests/FTMSTests.swift:155-169`.
**What:** `0x08` (FTMS: *Target Power Changed*) is decoded as `controlPermissionLost`. `0xFF` (the real *Control Permission Lost*) becomes `nil`. `0x03` (*Stopped by Safety Key*) becomes `nil`. walkingpad-controller's `const.py:153-174` and its KS Fit captures (`docs/ftms-protocol-reference.md` §6.3) agree with the spec.
**Fix:** full opcode table. Safety-key stop and control-loss are explicit events that the safety controller handles.

### A-06 · Medium · Confirmed (code) - Silent integer truncation in public encoders
**Where:** `Protocol/WalkingPadCommand.swift:10-14` (`UInt8(speed & 0xFF)`), `Protocol/FTMSProtocol.swift:39-41`, `Protocol/ByteUtils.swift:4-8`.
**What:** `changeSpeed(-1)` → `F7 A2 01 FF A2 FD` (25.5 km/h). `changeSpeed(300)` → 4.4 km/h. `changeSpeed(256)` → 0. `WalkingPadController.setSpeed` clamps to 0…60 first, so that path is safe. The encoder and `WalkingPadConnection.write(_:)` are **public**, though, so any consumer can send arbitrary frames.
**Repro:** arithmetic from the code above. `tools/audit/run_swift_checks.sh` executes it on macOS (not run here).
**Fix:** speeds are a validated value type (`SpeedTenths`) built through a failable initializer. Raw writes are not exposed outside the protocol layer.

### A-07 · Medium · Confirmed (code) - Unvalidated persistent device-setting writes
**Where:** `Controller/WalkingPadController.swift:217-240`, `Protocol/WalkingPadCommand.swift:44-85`.
**What:** `setMaxSpeed(Int)`, `setStartSpeed`, child-lock and sensitivity are written with no range checks (24-bit value field). These change **persistent firmware preferences**, including the maximum speed. Whether the firmware clamps them is unknown.
**Fix:** out of scope for this app. No preference writes are implemented.

### A-08 · Medium · Confirmed (code) - Unverified proprietary handshake sent automatically
**Where:** `Controller/WalkingPadController.swift:244-265`, `Protocol/KingSmithProtocol.swift:62-76`.
**What:** on connect, for legacy-protocol devices that expose the KingSmith service, the SDK writes an init frame that **identifies the phone as model "Z1D"** (`5A 31 44`), then a timestamp frame with unexplained constant bytes and two queries. None of this was verified on other models.

### A-09 · Medium · Confirmed (code) - Stale telemetry after an unexpected disconnect
**Where:** `Controller/WalkingPadController.swift:74-86` versus `:346-350`, `BLE/WalkingPadConnection.swift:209-217`.
**What:** only an explicit `disconnect()` clears `currentStatus`. After a link drop the UI keeps showing the last speed and belt state as if they were current. `ftmsControlRequested` is not reset either.
**Fix:** on link loss, belt state becomes `unknown(lastSeen:)` and is shown as such. It is never `stopped`.

### A-10 · Medium · Confirmed (code) - Data races and a racy command spacer
**Where:** `@unchecked Sendable` on all four core classes (`Controller:9`, `Connection:38`, `Peripheral:20`, `Scanner:19`), `nonisolated(unsafe)` UUID statics, unstructured `Task {}` at `Controller:154, 255, 373`, and `enforceCommandSpacing` at `Controller:304-321`.
**What:** mutable state is touched from the main queue (CoreBluetooth callbacks) and from global-executor Tasks with no isolation. Two concurrent `sendCommand` calls read the same `lastCommandTime` and both send immediately. STOP waits behind the spacer (up to 0.69 s). Semgrep flagged 20 unchecked-Sendable sites and 11 swallowed-cancellation sites.
**Fix:** one `@MainActor` (or custom actor) owner of BLE state, a serial command queue, and STOP that bypasses spacing and pre-empts the queue.

### A-11 · Medium · Confirmed (code) - Belt state inferred from speed alone; More-Data frames misread
**Where:** `Protocol/FTMSProtocol.swift:85-90, 164`.
**What:** `beltState = speed > 0 ? .running : .idle`. A frame with FTMS flag bit 0 ("More Data") carries no speed, so it decodes as 0 km/h and **idle** while the belt moves.

### A-12 · Low - Implausible-speed frames silently dropped
`FTMSProtocol.swift:159-162` discards the entire frame when speed exceeds 12 km/h. A fault reading turns into stale data instead of a visible error.

### A-13 · Low - Promiscuous subscription and parser input from unknown characteristics
`WalkingPadPeripheral.swift:294-309, 368-371` subscribes to every notify/indicate characteristic on every service. On non-FTMS devices it forwards data from *any* characteristic to the legacy status parser.

### A-14 · Low - Identification by advertised name only
`Protocol/WalkingPadConstants.swift:39`, `BLE/WalkingPadScanner.swift:116-121`. Any peripheral named `KS-…`, `walkingpad…` or `ph-…` is listed. Names are trivially spoofable.

### A-15 · Low - Background state restoration reconnects silently
`BLE/WalkingPadScanner.swift:42-45` uses another app's restore identifier (`com.gigcodes.walkero.central`). After a background relaunch the SDK re-adopts the peripheral and reruns the handshake and polling (A-04, A-08) with nobody present.

### A-16 · Low - `Sendable` struct holds a non-Sendable `CBPeripheral`
`Models/WalkingPadDevice.swift:4-13`, possible only because of `@preconcurrency import`.

### A-17 · Info - WPA1F not recognised
`knownCharSets` (`WalkingPadConstants.swift:13-29`) lists only the FE00, FFF0 and FFC0 services. The early WPA1F layout (FE01/FE02 under **FEE7**) fails with "Device does not support any known protocol". FFF0 devices are assumed to speak F7, which is wrong for Sperax/WLT6200 hardware.

### A-18 · Info - Logging
Release builds disable logging (`SDKLogger.swift`). DEBUG builds log device names, identifiers and raw frames. No secrets exist to leak.

### A-19 · Info - Tests
The README says 55 tests; there are **74** `@Test` cases. All of them cover encoding/decoding and models. **None** exercise the controller, connection lifecycle, disconnection, spacing, or start/stop semantics. Several **assert A-05**. Not executed here (no toolchain).

---

## 4. Repository B - walkingpad-controller (`be3b354`, v1.2.0)

Paths are relative to `src/walkingpad_controller/`.

### B-01 · Medium · Confirmed (code), documented - Speed and mode controls double as START
`ftms.py:1924-1952` (`set_speed` starts a stopped belt), `controller.py:637-638` (`switch_mode(AUTO)` → `start()`). This is documented, but any UI that wires "+" to `set_speed` can start the belt with a tap.

### B-02 · Medium · **Confirmed (dynamic)** - Fabricated "STOPPED" after a link drop
`ftms.py:454-479`. Reproduction (`tools/audit/python-repro/ftms_disconnect_state.py`):
```
before drop: 3.0 km/h ACTIVE
after drop : 0.0 km/h STOPPED | connected: False
```
`BeltState.UNKNOWN` exists but is not used here. Home Assistant dashboards would show "stopped" for a belt that may still be running.

### B-03 · Medium · Confirmed (code) - Unacknowledged commands count as success on pre-amble devices
`ftms.py:1122-1123` and `:1628-1657`. On MC-21-family devices, a CP timeout makes `stop()` return `True` with no confirmation.

### B-04 · Medium · Confirmed (code) - STOP can wait behind an in-flight ack
`ftms.py:1545` (`stop()` takes `_op_lock`), with all CP writes serialised on `_cp_lock` and a 5 s ack timeout (`:79`). `_note_halt()` aborts waits for motion, but not an in-flight ack wait. Worst-case STOP latency is about 5 s plus a REQUEST_CONTROL.

### B-05 · Medium · Confirmed (code) - WiLink path: no confirmation, no serialisation
`wilink.py:217-226`. `stop()` returns `True` once the GATT write returns, not once the belt has stopped. WiLink commands share no lock. The throttle underneath is broken (C-01).

### B-06 · Medium · Supply chain - see §6 (open floors, no lockfile, sdist code execution).

### B-07 · Low - Device-reported speed range trusted without bounds
`ftms.py:550-575, 1954-1979`. A malformed `0x2AD4` value (for example a max of 655.35 km/h) becomes the clamp. `set_target_inclination` (`:1981-1998`) is not clamped at all.

### B-08 · Low - FTMS "More Data" flag ignored
`ftms.py:761` assumes instantaneous speed is always present, which contradicts the FTMS spec (absent when bit 0 is set).

### B-09 · Low - Name-first protocol selection
`controller.py:215-245`. Spoofable. The WPA1F telemetry-only decision, however, comes from GATT layout (`controller.py:278-282`). That part is correct.

### B-10 · Low - First status event after subscribing is dropped as a replay
`ftms.py:925-972`. A genuine safety-key event in the first 2 s could be discarded.

### B-11 · Low - "Unlock" token derived from the public name
`supplement.py:31-39`: last four characters of the advertised name plus a nonce. This is not authentication. Bandit's B311 (`random`) at `ftms.py:1825` is therefore irrelevant.

### B-12 · Info - Hardware scripts named `test_*.py`
`tests/test_real_device.py`, `tests/commands/test_start.py` and others **start the belt** on the first `KS-HD-Z1D` found, with no confirmation prompt. Verified: none defines a `test_` function, so `pytest` does not run them. The naming is a footgun, not a live hazard.

### B-13 · Info - CI supply chain
Actions are pinned by mutable tag, and `pypa/gh-action-pypi-publish` by the branch `release/v1`. Dependabot covers `github-actions` only, not pip. Positive: PyPI Trusted Publishing (OIDC), `contents: read` defaults.

### B-14 · Info - Positives worth copying
GATT-layout detection of the early A1, independent of the name (`a1.py:44-71`). Frame reassembly with checksum and bounded buffer (`a1.py:79-118`). Halt generation counter, so STOP cancels pending starts. Disconnect wakes all waiters. Never replays commands after reconnect. **243 tests pass, 85% coverage.**

---

## 5. Transitive - ph4-walkingpad 1.0.2 (the real WiLink implementation)

### C-01 · Medium · **Confirmed (dynamic)** - Command throttle sleeps for the elapsed time, not the remaining time
`ph4_walkingpad/pad.py:333-339`: `to_sleep = max(0, min(now - last, 0.69))`. Repro (`tools/audit/python-repro/ph4_throttle.py`, real `pad.py`, fake client):
```
start=f7a20401a7fd stop=f7a20100a3fd gap=102 ms (documented minimum 690 ms)
```
There is no lock either.

### C-02 · Medium · Confirmed (code) - Status frames accepted without length or checksum checks
`pad.py:167-189`: the only check is the 2-byte header. Short frames raise `IndexError`, which a blanket `except` swallows (`:301-303`). On the FE00 path, corrupt or spoofed frames are accepted as truth. walkingpad-controller validates checksums only on the A1 path.

### C-03 · Medium · Confirmed (code) - Opaque and persistent commands exposed
`pad.py:129-138` (`PAYLOADS_255`, undocumented `0xA5` frames), `:374-376` (`cmd_162_3_7`), `:378-408` (max speed, start speed, auto-start, child lock), all without validation.

### C-04 · High (ph4 CLI users only; unreachable from walkingpad-controller) - Cloud credential handling
`upload.py:42-52`: the login credential is the **unsalted MD5 of the password** (a password-equivalent). `requests` calls have no timeout. `profile.py:74-100` persists the **plaintext password and JWT** in a JSON profile.

### C-05 · Low - Packaging
Sdist only, so `setup.py` runs at install. Last release 2024-09. Classifiers still claim Python 2.6–3.5. Pins `aioconsole==0.3.1` (2020, sdist only) and pulls `ph4-acmd2` (sdist only) → `cmd2==1.5.0` (2021). Depends on the PyPI `asyncio` name, which is now an **empty 4.0.0 placeholder** (verified: the wheel has no code, sha256 `c1eddb06…cc88b`), so it is harmless.

### C-06 · Low - Write type left to the library
`pad.py:341-345` calls `write_gatt_char(..., response=None)`. Relevant because the early WPA1F rejects Write Requests (ATT `0x80`).

---

## 6. Dependency audit

### 6.1 Direct and transitive dependencies

**WalkingPadSDK:** no package dependencies (`Package.swift`: Apple frameworks only - CoreBluetooth, Foundation, os, Observation). No `Package.resolved`, which is correct for a library.

**walkingpad-controller:** resolved on 2026-12-07 with wheels only. pip evaluates environment markers against the host, so the macOS list was corrected by hand from bleak's metadata. Full lists are in `tools/audit/results/`.

| Package | Resolved | Why it is here | Maintenance | Dist | Known vulns (resolved) |
|---|---|---|---|---|---|
| bleak | 3.1.0 | direct | active | wheel | none |
| bleak-retry-connector | 4.7.1 | direct | active | wheel | none |
| bluetooth-adapters, aiooui, uart-devices, usb-devices, dbus-fast | 2.4.0 / 0.1.11 / 0.1.1 / 0.5.1 / 5.2.0 | Linux only, via bleak / retry-connector | active | wheel | none |
| pyobjc-core, -framework-CoreBluetooth, -libdispatch | 13.1 | macOS only, via bleak | active | wheel | none |
| **ph4-walkingpad** | 1.0.2 | `[wilink]` | last release 2024-09 | **sdist only** | none |
| **ph4-acmd2** | 1.0.0 | via ph4 | last release 2024-09 | **sdist only** | none |
| **aioconsole** | **0.3.1 (exact pin, 2020)** | via ph4 | upstream active (0.9.0); pin stale | **sdist only** | none |
| cmd2 | 1.5.0 (exact pin via ph4-acmd2, 2021) | via ph4-acmd2 | upstream active; pin stale | wheel | none |
| future | 1.0.0 | via ph4 | **deprecated** | wheel | none |
| six | 1.17.0 | via ph4 | low activity | wheel | none |
| asyncio | 4.0.0 | via ph4 | **empty placeholder** | wheel | none |
| coloredlogs, humanfriendly | 15.0.1 (2021) / 10.1 | via ph4 | **unmaintained** | wheel | none |
| blessed, jinxed, wcwidth | 1.53.0 / 2.1.1 / 0.9.6 | via ph4 (terminal UI) | active | wheel | none |
| requests, urllib3, idna, certifi, charset-normalizer | 2.34.2 / 2.8.0 / 3.21 / 2026.11.20 / 3.5.3 | via ph4 (cloud upload) | active | wheel | none |
| setuptools | 84.2.1 | via ph4 runtime requirement | active | wheel | none |
| attrs, colorama, pyperclip | - | via cmd2 | active | wheel | none |

**Results:** pip-audit (PyPI service) found **0**. osv-scanner (offline OSV DB, PyPI) found **0**. Both detected planted vulnerable packages, so the zero results are meaningful.

### 6.2 Floors permit vulnerable versions (pre-existing environments)

pip leaves an already-satisfied requirement alone. A machine that already has old packages keeps them. Scanning the *lowest* versions the manifests allow:

| Constraint (source) | Allows | Example advisories (osv offline) |
|---|---|---|
| `setuptools>=1.0` (ph4) | 1.0 … | PYSEC-2022-43012 (8.7), PYSEC-2025-49 (8.8), PYSEC-2026-1918 (8.8) |
| `future` (ph4, unbounded) | 0.18.2 | PYSEC-2022-42991 (8.7) |
| `requests` (ph4, unbounded) | 2.0.0 … | PYSEC-2018-28 (7.5), PYSEC-2026-1872/1873/2275 |
| `bleak>=0.20.0`, `bleak-retry-connector>=3.0.0` | floors | none found |

### 6.3 Integrity and provenance
- ph4-walkingpad sdist hash matched PyPI's published sha256. `setup.py` was read and is benign (an optional `pypandoc` import).
- No lockfile and no hash pinning in walkingpad-controller, so installs are not reproducible.
- WalkingPadSDK: single maintainer, 10 commits, repository created 2026-02. No signed tags or releases checked (the GitHub API is not reachable here).

---

## 7. BLE protocol security (requirement §3C)

| Question | Finding | Confidence |
|---|---|---|
| Pairing or bonding required? | Neither code base pairs, bonds, or handles insufficient-authentication/encryption errors. The WPA1F PR obtained status over an unbonded link. | [Likely] no pairing for WiLink/F7. [Unverified] on your unit, and the probe will show it |
| Authentication implemented? | **None.** F7/WiLink: additive 8-bit checksum. FTMS: Request Control has no credential. KS supplement "unlock" = name-derived token (B-11). | [Certain] from code |
| Can any nearby client send commands? | For FE00 WiLink and FTMS devices, yes: ph4-walkingpad is widely used without pairing. Only one central at a time; the first to connect wins. | [Likely] |
| Encrypted connection required on command characteristics? | No evidence in either repo. The probe records whether reads or subscriptions fail with insufficient authentication or encryption. | [Unverified] |
| Replay risk | Frames have no nonce, sequence or time, so any captured frame replays verbatim (for example `F7 A2 04 01 A7 FD` = start). | [Certain] |
| Command injection | Fixed binary frames with no string interpretation. The "injection" risk is simply "an attacker can write arbitrary frames". | [Certain] |
| Speed or start without authorisation | Yes on any device that accepts the documented frames. | [Likely] |
| Dangerous proprietary functions | Persistent max-speed and start-speed preferences, auto-start ("intelligent start"), child lock, mode switch to AUTO (belt starts on foot detection), undocumented `0xA5`/`A2 03 07` frames. | [Certain] they exist in code. [Unverified] firmware effect |
| Firmware update / OTA exposed | KS Fit reverse-engineering lists an **OTA service `32e2314c-…-fdf1/fdf2` on legacy WiLink and supplement devices**, plus `enterOTAMode` on the supplement channel (`docs/ftms-protocol-reference.md:45-46, 387, 417-419`). | [Likely] it may be present on your unit; the probe flags it. This app **never** writes to it |
| Denial of service | An attacker who connects first holds the single slot and locks out the legitimate app. | [Likely] |

**What this app can and cannot do about it:** it cannot add authentication to the treadmill. It *can* pin to the user-selected peripheral identifier, re-verify the GATT layout on every connect, refuse unknown layouts, never expose raw writes, and never write to OTA or preference characteristics. The remaining risk belongs to the hardware and is listed in `README.md` → Known limitations.

---

## 8. Hardware safety review (requirement §3D)

| Question | Answer | Basis |
|---|---|---|
| Could an unauthorised BLE client start the belt? | **Yes** on any device that accepts documented WiLink or FTMS start frames (no auth, §7). **Unknown** for the early WPA1F (FEE7). | [Likely] / [Unverified] |
| Can speed change unexpectedly? | Through other clients, yes (same reasoning). Through reference code: A-01, A-02, A-04, B-01. | [Certain] for the code paths |
| Is STOP reliable? | WiLink STOP = "set speed 0" as Write Without Response, with **no acknowledgement**. Only polled telemetry can confirm it. Neither reference confirms STOP on WiLink. FTMS has CP acks, but B-03 and B-04 apply. | [Certain] from code |
| What happens when BLE disconnects during operation? | **Unknown.** Neither repo documents or tests firmware behaviour, and neither sends anything on disconnect. **This audit assumes the belt keeps running.** | [Unverified]. Needs a controlled test (`IMPLEMENTATION_PLAN.md` T-4) |
| Could reconnect logic resume movement? | SDK: not directly, but the first speed tap after a reconnect starts the belt (A-01), and state restoration reruns handshakes. Python: no replay. | [Certain] from code |
| Firmware-level speed limit? | Product max for the A1 / A1 Pro is about 6 km/h. Both references clamp to 0.5–6.0 in software. The *max-speed preference is writable* (A-07, C-03), so the cap may be configurable rather than a hard limit. | [Likely] / [Unverified] |

---

## 9. Remediation mapping into this project

| Finding(s) | Remediation in this project | Where |
|---|---|---|
| A-01, B-01 | START is the only start path. Speed changes refused unless telemetry shows running. AUTO mode is never selected implicitly. | `ARCHITECTURE.md` §5 (Phase 3, gated) |
| A-02, A-10, B-04 | Single-owner command queue on `@MainActor`. STOP pre-empts and cancels everything. No unstructured Tasks in the command path. | `ARCHITECTURE.md` §5 |
| A-03, B-03, B-05 | STOP outcome is tri-state, confirmed only by fresh telemetry. The UI shows "STOP NOT CONFIRMED". | `ARCHITECTURE.md` §5–6 |
| A-04, A-08, A-13 | Writes only to positively identified protocol characteristics. The probe's write allowlist is a single frame (§3.1 of `HARDWARE_COMPATIBILITY.md`). OTA and preference characteristics are hard-blocked. | `Sources/WalkingPadKit/Core/ProbePolicy.swift` (+ `ProbePolicyTests`) |
| A-05 | Full FTMS status opcode table, including `0x03` and `0xFF`. | `Sources/WalkingPadKit/Core/FTMSTreadmillData.swift` (+ `FTMSMachineStatusTests`) |
| A-06 | `SpeedTenths` value type with a failable initializer. No public raw-byte API. | Phase 3 (gated) |
| A-09, B-02 | `BeltState.unknown` after link loss. Never "stopped" without evidence. | `Sources/WalkingPadKit/Core/TelemetryModels.swift` (+ `TelemetryServiceTests`, `ViewModelTests.unexpectedDisconnect`) |
| A-11, B-08 | More-Data flag honoured. Belt state taken from the device's own field where one exists; FTMS belt state is flagged `beltStateIsInferred`. | `Sources/WalkingPadKit/Core/FTMSTreadmillData.swift`, `TelemetryModels.swift` |
| C-01 | Spacing computed as `remaining = minSpacing − elapsed`. STOP exempt. | Phase 3 (gated) |
| C-02 | Length plus checksum plus terminator check before any field is read. Streaming reassembler with a bounded buffer. | `Sources/WalkingPadKit/Core/WiLinkStatusFrame.swift` (+ assembler and fuzz tests) |
| A-14 | Device identity = user-selected `CBPeripheral.identifier`, plus a GATT-layout fingerprint on every connect. | `Sources/WalkingPadKit/Core/GATTLayoutClassifier.swift`, `WalkingPadProtocolDetector.swift` |
| §6 | The iOS app has **zero third-party dependencies**. | `Package.swift`, `project.yml` |

---

## 10. Known limitations of this audit

- **No Swift code was compiled or executed in this environment.** That covers WalkingPadSDK and this project's Swift code alike. SwiftLint did not run. The session's network policy was later widened (with your approval) to `download.swift.org`, but the session's own safety classifier then refused the toolchain download. That was not worked around. `tools/audit/run_swift_checks.sh` runs on macOS: `swift test` for this project, WalkingPadSDK's suite plus characterisation tests for A-05, A-06 and A-11, deterministic parser fuzzing of both code bases, SwiftLint, and an unsigned iOS simulator build.
- What *was* executed for the Swift side: every test vector in `Tests/` was produced by running the reference Python parsers (`tools/audit/python-repro/cross_validate_vectors.py`) and an executed port of this project's assembler/FTMS logic (`derive_test_vectors.py`); outputs in `tools/audit/results/`. Semgrep (custom rules) and Gitleaks were run over this project's own sources (`results/semgrep_walkingpadkit_triage.md`).
- No physical device was available. Every statement about firmware behaviour is marked [Likely], [Guessing] or [Unverified].
- The GitHub Advisory API and `api.osv.dev` were unreachable. Coverage comes from OSV's offline export, which includes GHSA records for PyPI and GitHub Actions.
- Sperax (`sperax.py`) was skimmed, not audited line by line. It is irrelevant to KingSmith hardware.
- ph4-walkingpad's CLI (`main.py`, `analysis.py`, `cal.py`) was reviewed for credential handling only.

## 11. Unverified assumptions (each must be confirmed before Phase 3)

| # | Assumption | How to verify |
|---|---|---|
| U-1 | The user's WPA1F (2020/07) exposes FE00 **or** FEE7 | Read-only probe (`HARDWARE_COMPATIBILITY.md` §3) |
| U-2 | No pairing or encryption is required | Probe logs ATT errors on read and subscribe |
| U-3 | `F7 A2 00 00 A2 FD` (status query) is side-effect free | Third-party hardware evidence for FEE7 only (PR #27). Probe Level 1 is opt-in |
| U-4 | WiLink STOP = `F7 A2 01 00 A3 FD` (speed 0) stops the belt | Controlled test T-2, belt idle first |
| U-5 | The belt keeps running when BLE drops | Controlled test T-4 |
| U-6 | Firmware clamps speed to ≤ 6.0 km/h | Not tested. The app enforces its own conservative cap |
| U-7 | An OTA service may be present on your unit | Probe flags `32e2314c-…` |
