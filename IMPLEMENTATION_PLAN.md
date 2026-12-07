# Implementation Plan

## 1. Where things stand

| Phase | Status | Evidence |
|---|---|---|
| 1. Security audit | **Done** | `SECURITY_AUDIT.md`, `tools/audit/` |
| 2. Read-only compatibility tooling | **Code done, not compiled here** (no Swift toolchain in the authoring environment) | `Sources/`, `Tests/`, `App/`. Run `tools/audit/run_swift_checks.sh` |
| 2. Hardware observation | **Pending: needs your treadmill** | `HARDWARE_COMPATIBILITY.md` §3, §6 |
| 3. Motor control | **Gated. Not started on purpose** | Requires a recorded GO in `HARDWARE_COMPATIBILITY.md` §6 |

### Your next three actions

1. On your Mac: `tools/audit/run_swift_checks.sh`. Fix any compile errors before anything touches the treadmill. Report back what failed; the code was written without a compiler.
   An independent review (no compiler, read-only) flagged one possible Swift 6 error that was left as is: if `WalkingPadBluetoothManager.centralManager(_:didDiscover:advertisementData:rssi:)` fails with *"non-sendable parameter type '[String : Any]'…"*, make that one witness `nonisolated`, build the `AdvertisementSnapshot` there (mark `snapshot(…)` `nonisolated`), and forward with `MainActor.assumeIsolated { onDiscover?(peripheral, snapshot) }`. The delegate queue is `.main`, so the assumption holds.
2. Run test **T-0** (the read-only probe) and fill in `HARDWARE_COMPATIBILITY.md` §6.
3. Decide based on the outcome. FE00/FTMS with telemetry → continue with T-1. FEE7 → decide whether to authorise T-2/T-3 for that layout (default: no). Telemetry-only → stop motor-control work.

---

## 2. Controlled hardware procedures

General rules for **every** procedure:

- **Nobody stands on the belt** unless the step explicitly says so. The operator stands beside the deck with a hand on the **power switch** (or the plug), and the phone or Mac is within 2 m.
- Treadmill on a clear floor, with nothing within 1 m behind the deck.
- Every frame that is sent is one the procedure names, byte for byte. No variations, no "let's also try…".
- **Abort** (cut power) if anything happens that the step did not predict: movement, a beep pattern, display error, or a speed you did not command.
- Record each run in the template in §2.7 and commit it next to `HARDWARE_COMPATIBILITY.md`.

### T-0: Read-only probe (allowed now)

| | |
|---|---|
| Goal | Determine the layout and whether status telemetry flows (U-1, U-2, U-7) |
| Frames sent | None (passive). With `--status-query`, only `F7 A2 00 00 A2 FD`, ≤ 1/s |
| Procedure | `HARDWARE_COMPATIBILITY.md` §3 |
| Pass | Report produced; assessment recorded in §6 |
| Abort | Any belt movement or display change during a probe means **stop the project** and report it. A read-only probe must never cause one |

### T-1: Telemetry truth test (no motor frames from the app)

| | |
|---|---|
| Precondition | T-0 shows valid status frames |
| Goal | Prove that telemetry reflects reality, *before* relying on it to confirm STOP. Learn the belt codes the references disagree on (E-4) |
| Procedure | App on *Live telemetry* (status query on if needed). With the treadmill's **own** controls (Auto mode / on-device button), start the belt at minimum speed, change speed once, stop. Note what the display shows against what the app shows, second by second |
| Pass | Speed in the app matches the display within 1 s; belt code goes 0 → (transitional?) → 1 → 0. Every transitional code is recorded |
| Fail | Mismatch or lag > 2 s → **NO-GO**: STOP confirmation would be unreliable |

### T-2: STOP frame with the belt idle

| | |
|---|---|
| Precondition | T-1 passed. GO recorded for FE00/FTMS, **or** your explicit written authorisation for FEE7 |
| Goal | Prove the write path accepts the STOP frame (ATT level) without any motion risk, and that it is idempotent on an idle belt (U-4, first half) |
| Frame | WiLink `F7 A2 01 00 A3 FD` (speed 0) **once**. FTMS: `00` (request control), then `08 01` (stop) |
| Pass | No ATT error (FTMS: CP indication `80 08 01`); belt state stays idle; nothing moves |
| Fail | ATT error or any reaction → stop and record. On FEE7 this result is still **not** evidence that START or speed frames work |

### T-3: START → STOP at minimum speed, empty belt

| | |
|---|---|
| Precondition | T-2 passed. Phase 3 build with the SafetyController and the tests in §3 green |
| Goal | Prove START and STOP work, and measure STOP-to-confirmed latency (U-4) |
| Frames | START `F7 A2 04 01 A7 FD` (or FTMS `07`), then after the belt runs for 3 s, STOP via the app's STOP button |
| Repeat | 5 times, with ≥ 30 s between runs |
| Pass | Belt starts only on START; STOP reaches **confirmed** within 3 s on every run; median latency recorded |
| Fail | Any unconfirmed STOP, or a start without START → **NO-GO for control** |

### T-4: Behaviour on BLE loss (U-5)

| | |
|---|---|
| Precondition | T-3 passed |
| Goal | Learn what the firmware does when the link drops while the belt is running |
| Procedure | Start at minimum speed via the app, nobody on the belt. Then switch Bluetooth off on the phone (Control Center). Watch the belt for 10 s, then stop it with the **power switch** or on-device control. Switch Bluetooth back on, reconnect, and check that the app shows `unknown` until fresh telemetry arrives and sends nothing on its own |
| Record | "belt kept running" / "belt stopped after N s" / other |
| Consequence | If it keeps running, the RemoteView's disconnect banner says so explicitly. Either way, no app logic assumes it stopped |

### T-5: Speed change and limits (only after T-3/T-4)

| | |
|---|---|
| Goal | Verify ± steps and the app's clamp |
| Frames | Speed frames for 0.5 → 1.0 → 1.5 → 1.0 km/h only, belt empty, then STOP |
| Never | Send out-of-range or boundary-probing speeds to "see what the firmware does" (U-6 stays an app-side cap) |
| Pass | Telemetry follows each step within 2 s; the app refuses a tap above the cap without sending anything |

### 2.7 Record template

```
Test: T-_   Date:            Unit label: WPA1F 2020/07   Firmware (DIS 2A26):
Layout: FE00 / FEE7 / FTMS   App build (git sha):
Frames sent (exact hex):
Observed (display / belt / app), with timestamps:
Result: PASS / FAIL / ABORTED   Operator:
```

---

## 3. Phase 3 work breakdown (only after GO)

| Milestone | Content | Tests (mocked BLE, no hardware) |
|---|---|---|
| M1 Types | `SpeedTenths` (failable), `MotorIntent`, `StopOutcome` | speed conversion (tenths ↔ km/h ↔ FTMS hundredths), invalid speed rejection (0, negative, > cap, > 255), no raw-byte API compiles from outside the module |
| M2 Protocol adapters | `WalkingPadProtocol`; `WiLinkProtocol` (+FEE7 variant only if authorised), `FTMSProtocol` | encoding vectors from ph4 (`f7a20401a7fd`, `f7a20100a3fd`, `f7a20114b7fd`), FTMS CP encodings, CP response parsing |
| M3 SafetyController | pure state machine (ARCHITECTURE.md §5.2) | one table-driven test per rule: no START after connect; no repeated START; speed refused unless running + fresh; STOP pre-empts pending; disconnect → `unknown`; reconnect replays nothing; stale → `unknown`; STOP while disconnected → `notSent` |
| M4 CommandService | serial queue, spacing, STOP exemption, re-send + confirm loop | with `FakePeripheral`: duplicate commands coalesced, cancellation of pending speed by STOP, STOP confirmed by fake telemetry, STOP `notConfirmed` on silence, unexpected disconnect mid-STOP, throttle formula (C-01) |
| M5 RemoteView | UI per ARCHITECTURE.md §6 | view-model tests: STOP always actionable, "STOP NOT CONFIRMED" shown, no START button in `unknown` |
| M6 Hardware | T-2 … T-5 in order | records committed |

**Exit criteria for a usable remote:** all M1–M5 tests green on macOS, T-2 to T-5 passed and recorded, and every remaining U-assumption in SECURITY_AUDIT.md §11 either verified or explicitly accepted in README → *Known limitations*.

---

## 4. Estimates (solo, evenings)

| Item | Effort | Confidence |
|---|---|---|
| Compile fixes for Phase 2 code on Xcode | 0.5–2 h | [Guessing]. Written without a compiler; expect a handful of fixes |
| T-0 + T-1 | 1 h | [Likely] |
| M1–M5 | 3–5 days | [Likely] if FE00/FTMS; FEE7 adds unknowns |
| T-2 – T-5 | 2 h | [Likely] |
