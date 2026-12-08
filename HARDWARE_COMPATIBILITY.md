# Hardware Compatibility: KingSmith WalkingPad WPA1F (2020/07)

**Status 2026-12-07: BLE NO-GO (only Xiaomi `FE95`). Wi-Fi miIO: the unit is a Mi Home `ksmb.walkingpad.v1`; START, STOP and speed verified on hardware (§7, W-14 … W-20); the iPhone remote (Phase 3) is built on it. Open: step-off self-stop unverified, one 25 s unresponsive window unexplained (W-17).**

Phase 2 has to answer one question with evidence: does *your* unit expose a writable control interface whose motor commands are documented and confirmable? Nothing in this repository has observed your unit yet. The only thing that can turn the default NO-GO into a GO is the read-only probe report (§3) for your specific treadmill.

---


> **Own a different WalkingPad?** Run the read-only check and open a compatibility report on GitHub (see `CONTRIBUTING.md`). Only `ksmb.walkingpad.v1` (A1 Pro WPA1F, firmware 2.0.5) is verified so far.

## 1. The decision, before the details

| If the probe finds… | Decision | What happens next |
|---|---|---|
| **WiLink FE00** (FE01 subscribable, FE02 writable) **and** valid status frames | **GO, pending controlled test** | Phase 3 may start. The first motor frame is sent only under `IMPLEMENTATION_PLAN.md` T-1 → T-4 |
| **FTMS 1826** with Treadmill Data **and** a Control Point (write + indicate) **and** valid frames | **GO, pending controlled test** | Same. FTMS is preferred because its commands are acknowledged |
| **Early-A1 FEE7** (FE01 indicate, FE02 write-without-response), even with valid status frames | **UNDETERMINED → NO-GO by default** | Stop. You decide whether to authorise **one** documented test (`IMPLEMENTATION_PLAN.md` §T-2/T-3). No brute force, ever |
| A status channel but no writable command channel | **TELEMETRY-ONLY → NO-GO** | Motor-control work stops. The read-only dashboard is what you get. See §5 |
| None of the above | **NO-GO** | Not a supported WalkingPad interface |
| Any GO layout but **zero valid status frames** | Downgraded to **UNDETERMINED** | A STOP that can never be confirmed must never be offered |

This table is implemented verbatim in `Sources/WalkingPadKit/Core/WalkingPadProtocolDetector.swift` and covered by `DetectorTests`.

**The uncomfortable part.** [Certain] The only public observation of a WPA1F is one June-2019 unit (hass-walkingpad PR #27). It used FEE7, and **no motor command was ever sent to it**. [Guessing] Your 2020/07 unit could expose either layout. KingSmith moved A1 production to FE00 at some point, but nobody has published the date or serial range. If you get FEE7, the honest answer today is "unknown". This project will not turn "unknown" into "works" by trying commands until something moves.

---

## 2. Evidence: protocols vs. reference repositories

### 2.1 Protocol coverage

| Protocol / layout | Service | WalkingPadSDK (`f5926d9`) | walkingpad-controller (`be3b354`) + ph4-walkingpad 1.0.2 | Motor control evidenced on real hardware? | Relevance to WPA1F |
|---|---|---|---|---|---|
| WiLink / F7, standard | `FE00` (`FE01` notify, `FE02` write) | Yes ("legacy") | Yes, via ph4 | [Likely] yes: ph4 controls the A1, and R1 Pro reportedly works too (ph4 README, issue #1) | [Guessing] possible |
| WiLink / F7, early A1 | `FEE7` (`FE01` indicate, `FE02` write-without-response) | **No** | Yes, **telemetry only by design** (`a1.py`, `_wilink_transport.py:174`) | **No.** Only the status query was ever sent (PR #27) | [Certain] matches the only WPA1F on record |
| Bluetooth SIG FTMS | `1826` (`2ACD`, `2AD9`, `2ADA`, …) | Yes | Yes | [Likely] on KS-HD-* units (walkingpad-controller docs) | [Guessing] unlikely on a 2020 A1 |
| KingSmith supplement | `24E2521C-…0A00FDF7` | Yes (`KingSmithProtocol.swift`) | Yes (name-derived unlock, B-10) | Vendor-specific | Not used by this project |
| `FFF0` / `FFC0` | - | Treated as "newer KS-HD" legacy | `FFF0` is **Sperax** (another vendor's protocol) | Conflicting | **Not** treated as WiLink here: conflicting evidence means an unknown layout, so NO-GO |
| OTA (firmware update) | `32E2314C-…FDF1/FDF2` | Not referenced | Documented (KS Fit reverse engineering) | n/a | **Never** written. The probe flags it |

### 2.2 Assumption and evidence log

Every protocol fact this project relies on, with its source and confidence. The test vectors in `Tests/` were produced by *running* the reference code (`tools/audit/python-repro/cross_validate_vectors.py`, output `tools/audit/results/cross_validate_vectors.txt`).

| # | Fact | Evidence | Confidence |
|---|---|---|---|
| E-1 | Status frame: 20 bytes, `F8 A2 … sum FD`. Belt [2], speed in 0.1 km/h [3], mode [4], time BE24 s [5..7], distance BE24 in 10 m [8..10], steps BE24 [11..13] | ph4 `pad.py` parser; real README capture `f8a2013c…e3fd` decodes to 6.0 km/h, 554 s, 790 m, 977 steps in ph4 **and** in WalkingPadKit's tests | [Certain] for FE00 units. [Likely] for FEE7 (PR #27 shows `F8 A2` frames) |
| E-2 | Checksum = `(bytes[1] + … + bytes[n-3]) & 0xFF`, for commands and status | ph4 `fix_crc`; three real captures verify | [Certain] |
| E-3 | Belt codes 0 = idle, 1 = running | Agreement across ph4, SDK and walkingpad-controller | [Likely] |
| E-4 | Belt codes 2/4/5/9 | **Sources disagree** (SDK: 4 paused, 5 starting. Controller: 2 paused, 5 standby, 9 starting. ph4 README shows 5 with mode 2) | [Unverified]. Shown raw as "unverified" |
| E-5 | Mode 0 auto, 1 manual, 2 standby | All three sources agree | [Likely] |
| E-6 | Status query `F7 A2 00 00 A2 FD` | ph4 polls with it. PR #27 sent it to a WPA1F (FEE7) and received status | [Likely] side-effect free (U-3) |
| E-7 | START `F7 A2 04 01 A7 FD`, STOP = speed 0 `F7 A2 01 00 A3 FD`, speed `F7 A2 01 <tenths> crc FD` | ph4 `pad.py`. Bytes regenerated by running ph4 | [Likely] on FE00. **[Unverified] on FEE7** |
| E-8 | FEE7 rejects Write Requests (ATT 0x80) and needs Write Command | PR #27 log; `a1.py` docstring | [Likely] (one unit) |
| E-9 | FEE7 splits status frames across indications (1+19, 16+4) | PR #27; walkingpad-controller `A1FrameAssembler` tests | [Likely] (one unit). The assembler handles any split |
| E-10 | WiLink frames carry **no calories** | No calorie field in any parser | [Certain]. The UI says "not reported by this device" |
| E-11 | FTMS Treadmill Data: bit 0 *More Data* means speed **absent** | Bluetooth SIG FTMS 1.0. Both references ignore it (A-11) | [Certain] per spec |
| E-12 | FTMS bit 13 = KingSmith steps (uint16 + pad byte) | walkingpad-controller `ftms.py` (from KS Fit) | [Likely] |
| E-13 | WalkingPadSDK's "real capture" `84 24 …` (14 bytes) sets bit 13 but has no step bytes | SDK `FTMSTests.swift:9-31` | [Unverified] whether real devices send this. Tolerated and flagged (`vendorExtensionTruncated`) |
| E-14 | FTMS Machine Status 0x08 = Target Power Changed; 0xFF = Control Permission Lost; 0x03 = Safety Key | FTMS 1.0 spec | [Certain] per spec (SDK mis-decodes, A-05) |
| E-15 | No pairing or encryption on WiLink | Neither reference pairs. PR #27 read without pairing | [Likely] (U-2). The probe logs any ATT security error |
| E-16 | Only one central can connect at a time | Common for this class of BLE controller; walkingpad-controller docs | [Likely] |
| E-17 | Belt behaviour when BLE drops | **No evidence anywhere** | [Unverified] (U-5). Assumed *keeps running* |

---

## 3. The read-only probe

Two front-ends share the same policy-gated core (`CoreBluetoothDiagnosticsClient` + `ProbePolicy`):

- **macOS CLI** `walkingpad-probe`: fastest, produces a Markdown/JSON report.
- **iOS app** (diagnostics screens): same data, plus a live read-only telemetry dashboard and a share sheet.

### 3.1 What the probe does and does not do

| Allowed | Mechanism |
|---|---|
| Scan, connect, discover every service/characteristic with properties | - |
| Read **only** Generic Access, Device Information, Battery and FTMS feature/range characteristics | `ProbePolicy.readAllowlist` |
| Subscribe **only** to `FE01` under FE00/FEE7 and to FTMS `2ACD`/`2ADA`/`2AD3` | `ProbePolicy.subscribeAllowlist` (scoped by service) |
| Write **exactly one frame**, `F7 A2 00 00 A2 FD` (status query), to `FE02`, only with `--status-query` / the in-app toggle, ≤ 1 per second, ≤ 600 per session | `ProbePolicy.evaluate(.write…)` |
| **Never**: FTMS Control Point, KingSmith vendor channels, preference frames (`F7 A6`), OTA, any other byte sequence | Hard-blocked in `ProbePolicy.hardBlock`; `ProbePolicyTests.motorFramesDenied` |

The GATT read/subscribe/write methods are `internal` to WalkingPadKit, so neither the CLI nor the app can reach them except through the policy.

### 3.2 Safety preconditions (even though the probe is read-only)

1. The treadmill is on and in **standby**. Nobody on the belt, nothing on the belt.
2. The physical power switch or plug is within reach.
3. The official app is closed on every phone, and any third-party integration (Home Assistant, etc.) is stopped. Only one central can connect.
4. The phone or Mac is within 2 m.

### 3.3 Running it on a Mac

```bash
cd walkingpad-remote
swift build -c release
.build/release/walkingpad-probe scan                       # Terminal asks for Bluetooth permission the first time
.build/release/walkingpad-probe inspect "WalkingPad" --listen 20 --md probe-passive.md --json probe-passive.json
# Only if the passive run shows a WiLink layout but zero status frames:
.build/release/walkingpad-probe inspect "WalkingPad" --listen 20 --status-query --md probe-query.md --json probe-query.json
```

`inspect` accepts a name substring or the identifier printed by `scan`. The serial number is redacted unless you pass `--include-serial`.

### 3.4 Running it on an iPhone

Build the app (README → *Build*). Then: Scan → tap your treadmill → read the **Remote-control assessment** card → *Live telemetry* → *Share diagnostic report*.

### 3.5 What to send back to decide

The Markdown report. The decision line, the GATT table and the first notifications are enough. Record the result in §6 below.

---

## 4. Interpreting the report

- **Assessment line**: the §1 decision, computed from the GATT table plus observed frames.
- **Rejected frames > 0**: the parser refused something (length, header, checksum or terminator). A few during connection are normal. Many means the layout assumption is wrong. Treat it as UNDETERMINED.
- **`fragment buffered`** entries on `FEE7/FE01` are the 1+19 / 16+4 split (E-9). They are expected.
- **Unrecognised writable characteristics** are listed and never written.
- **OTA present**: informational. It changes nothing except reinforcing "never write unknown characteristics".
- **ATT errors on read/subscribe** (in *Errors*): evidence about pairing (U-2). Do not "fix" them by forcing pairing.

---

## 5. If the answer is NO-GO (telemetry-only, undetermined-and-not-authorised, or unknown)

What this project will **not** do: bypass firmware restrictions, brute-force or fuzz undocumented command bytes against the treadmill, exploit the missing authentication, write to OTA or preference characteristics, or flash firmware. Each of these can produce unexpected belt motion or brick the controller.

Legitimate alternatives, in rough order of effort:

| Option | Notes | Confidence |
|---|---|---|
| **Replacement remote from KingSmith or WalkingPad support / authorised resellers** | The A1 remote is a separate RF/BLE accessory and is sold as a spare part in many regions. This is the actual fix for "remote is missing" | [Likely] available. Availability by region [Guessing] |
| **Official WalkingPad / KS Fit app** | If your unit's firmware supports app control, the vendor app is the supported path. Check whether it can *control* your unit or only shows data | [Likely] supports A1 telemetry. [Guessing] whether it controls a 2020 WPA1F |
| **Auto mode on the device** | The belt speed follows your position on the deck, firmware-controlled with no phone needed. Switch modes with the on-device button | [Likely] present on A1. Exact button sequence per manual |
| **Use this app read-only** | Live speed, time, distance and steps from your own treadmill, with no cloud and no account | [Certain] works on any layout that streams status |
| **Contact KingSmith about a firmware update** | Only through the official app/update path. Never through the OTA characteristic from third-party code | [Guessing] |

---

## 6. Observation record (fill in after the probe)

Full report: `docs/hardware-logs/probe.md`. The raw scans with the treadmill on and off are not published: they list the neighbours' devices.

| Field | Value |
|---|---|
| Probe date | 2026-12-07, passive BLE probe, report written 17:10:41 EET |
| Advertised name / services | `mi_mtk`, no advertised services. Manufacturer data is a Xiaomi MiBeacon: company `0x038F`, product ID `0x014B`, MAC `64:90:C1:xx:xx:xx` (Xiaomi OUI) |
| Layout found | **None** of FE00 / FEE7 / FTMS. Only Xiaomi `FE95`: `0001` write+notify, `0002` read, `0004` read, `0005` write+notify, `0010` write. Nothing was read, subscribed or written (all denied by `ProbePolicy`) |
| Valid status frames (passive / with query) | 0 / not run (there is no WiLink channel to query) |
| Assessment | `noGo` |
| ATT errors | None. The device dropped the connection at the end ("Unexpected disconnect") |
| OTA present | No KingSmith OTA service |
| **Final Go/No-Go** | **BLE: NO-GO, confirmed.** [Likely] `FE95` is Xiaomi's own authenticated BLE service (Mi Home binding), not a treadmill control channel. **Wi-Fi (miIO): UNDETERMINED, see §7** |

---

## 7. Wi-Fi (miIO) observation

The BLE name `mi_mtk` suggested a Xiaomi Mi Home device on a MediaTek Wi-Fi + BLE chip, so one read-only miIO discovery check was run from the Mac on the home Wi-Fi: a single 32-byte miIO "hello" broadcast to UDP 54321, nothing else. Bytes 16-31 of any reply (where old firmware leaks the device token) were never printed.

**Raw output (2026-12-07, about 17:41 EET):**

```
<treadmill-ip> bytes: 32 header: 2131002000000000<did-hex>00000763 token in reply: no
done
```

| Field | Bytes | Value |
|---|---|---|
| Magic / length | `2131 0020` | miIO packet, 32 bytes |
| Device ID (DID) | `<did-hex>` | <DID>. Not a secret; it identifies the device when fetching its token |
| Stamp | `00000763` | 1891 s since the device powered on, so on since about 17:09-17:10 EET |
| Token | bytes 16-31 | **Not in the reply.** It has to come from the owner's own Mi Home account |

`arp -n <treadmill-ip>` → `64:90:c1:xx:xx:xx`, the same MAC as in the `mi_mtk` BLE advertisement (`xx xx xx C1 90 64`, reversed).

**What it means**

| # | Finding | Confidence |
|---|---|---|
| W-1 | The `mi_mtk` BLE radio and the miIO device at <treadmill-ip> are one chip | [Certain] (same MAC) |
| W-2 | That chip is the treadmill's controller | [Certain]. Confirmed 2026-12-07 17:44: Mi Home app → "Walking Pad" → Network info shows IP <treadmill-ip> and MAC 64:90:C1:xx:xx:xx |
| W-3 | This WPA1F is a Mi Home (Wi-Fi) edition, not the BLE-WiLink edition seen in hass-walkingpad PR #27 | [Certain]. It is paired to the owner's Mi Home account and connected in "WAN connection" mode |
| W-4 | Public prior art controls Mi Home WalkingPads over miIO (python-miio `Walkingpad` integration for `ksmb.walkingpad.*`: status via `get_prop`, plus power / start / stop / speed / mode) | [Likely]. **Not yet read in this repo.** Read the source before relying on any method name. This unit is `ksmb.walkingpad.v1`; whether that integration lists v1 (not only later versions) is [Unverified] |
| W-5 | miIO is request/response JSON-RPC: every command gets a reply with the same id, so a STOP can be confirmed. FEE7 has no such acknowledgement | [Certain] per the miIO protocol |
| W-6 | The IP comes from DHCP and can change | [Certain]. Rediscover by DID with the hello, or reserve its IP in the router |
| W-7 | The treadmill's Wi-Fi link is weak: signal 32 %, RSSI -67 dBm, packet loss 7.10 % (Mi Home's own warning threshold is 5 %), 2.4 GHz channel 5 | [Certain], Mi Home Network info, 2026-12-07 17:44. **Safety impact:** about 1 in 14 packets is lost, so a single STOP can go missing. Any motor design must resend STOP until it is acknowledged and show "STOP not confirmed" otherwise. The treadmill's own controls stay the primary stop. Improving the link (router or extender closer) is advised before any motor test |
| W-8 | The treadmill speaks **legacy miIO** locally (`get_prop`), not MIoT. MIoT `get_properties` (siid 2, piid 1-8) got no reply on the first try and `{"code": -9999, "message": "user ack timeout"}` after 4042 ms on the retry | [Certain] for this firmware, read-only probe 2026-12-07 18:00. Do not build on MIoT `get_properties` / `action` for this unit |
| W-9 | Firmware: `fw_ver` 2.0.5, `mcu_fw_ver` 0057, `miio_ver` 0.0.8, `hw_ver` MTK7697, `wifi_fw_ver` 20200703173559 (matches the 2020/07 build). RSSI -60 dBm at 18:00 | [Certain], `miIO.info` |
| W-10 | Status reads work. In standby: `get_prop ["all"]` → `mode:2, time:0, sp:0.0, dist:0, cal:0, step:0`; `power` "off"; `mode` 2; `start_speed` 2.0; `sensitivity` 2. Same property names and format as python-miio's `ksmb.walkingpad.v3`, so this v1 firmware probably shares the v3 command set (`set_power`, `set_state` run/stop, `set_speed`, `set_mode`, `set_start_speed`, `set_sensitivity`, `set_lock`). Unlike BLE (E-10), Wi-Fi status includes calories | Reads: [Certain]. Shared command set: [Likely]. Any command on v1: [Unverified], none sent |
| W-11 | Device-side `exe_time` for reads was 84-663 ms, before network time | [Certain] for reads. STOP latency [Unverified]. With W-7, plan for a STOP to take up to about a second to be confirmed |
| W-12 | Mode codes (python-miio v3): 0 auto, 1 manual, 2 off. Observed mode 2 with power "off" agrees | [Likely] |
| W-13 | What the belt does if Wi-Fi drops while it runs | [Unverified], no evidence (same gap as E-17). Assume it **keeps running** |
| W-14 | First motor test, 2026-12-07 18:13, owner present, belt empty (`tools/miio/miio_motor_test.py --t3`, log `docs/hardware-logs/t3-run.md`). Start state: power "on", **mode 0 (auto)**, `state` "stop" (the `state` property exists). T-2: `set_state ["stop"]` on the idle belt → `["ok"]`, nothing moved. **`set_state ["run"]` → `{"code": -5000, "message": "not_supported"}`**, belt did not move. Closing STOP → `["ok"]`, confirmed in 1.2 s on the idle belt. 31 packets, 0 timeouts | [Certain]. The python-miio v3 start command is not accepted by this v1 in auto mode. Whether it works in manual mode (`set_mode [1]` first) is [Unverified]. No other command was tried |
| W-15 | **START and STOP work in manual mode.** 2026-12-07 18:15, owner present, belt empty (`--t3 --manual`, log `docs/hardware-logs/t3-manual-run.md`). `set_mode [1]` → `[1]`, mode now 1. `set_state ["run"]` → `["ok"]`; after the treadmill's own countdown the belt moved at 4.4 s and ramped 0.4 → 2.0 km/h (the start-speed setting) in about 2 s; `state` "run". `set_state ["stop"]` → `["ok"]` on the **first** send (1.0 s incl. the status read); the belt decelerated 2.0 → 1.2 → 0.5 → 0.0 and STOP was confirmed (ack + speed 0) **2.8 s** after the first STOP. 42 packets, 0 timeouts. Telemetry tracked reality: `time` and `cal` counted up while running, `dist`/`step` stayed 0 with nobody on the belt | [Certain] for one run. T-3 asks for 5 runs (≤ 3 s each); 1 done. Most of the 2.8 s is the treadmill's own deceleration, not network delay |
| W-16 | **First real walk over Wi-Fi**, 2026-12-07 18:17-18:20, owner walking (`--walk 180 --manual`, log `docs/hardware-logs/walk-run.md`). Belt moved 4.5 s after RUN, held 2.0 km/h for 3 min. Final telemetry: `time` 189 s, `dist` 100 m (= 2.0 km/h x 3 min, so `dist` is metres in 10 m steps), `step` 277 (about 92/min), `cal` 6260 (about 6.3 kcal, so `cal` is small calories). Auto STOP: `["ok"]` on the first send, belt 2.0 → 0 and **confirmed in 2.8 s** again. 152 packets, 1 timeout (0.7 %), no effect on control | [Certain]. Telemetry matches reality while walking, which is what T-1 asks for |
| W-17 | **T-5 speed test FAILED with unpredicted behaviour**, 2026-12-07 18:22, belt empty (`--t5 --manual`, log `docs/hardware-logs/t5-run.md`). RUN ok, belt moving at 4.6 s. `set_speed [0.5]` → `["ok"]` while the belt was still ramping to its 2.0 start speed (read 1.1); it came down to 0.5 in 3.1 s (criterion ≤ 2 s). About 1 s later the **belt stopped by itself** (`time` frozen at 193, `sp` 0.0) with no STOP sent. For the next ~25 s the treadmill **did not acknowledge commands**: `set_speed [1.0]` no reply on 2 tries, `set_speed [1.5]` → `{"code": -9999, "message": "user ack timeout"}` (Wi-Fi chip got no answer from the motor board), next `set_speed [1.0]` no reply; 5 timeouts in 42 packets. Closing STOP confirmed in 1.2 s, final state stop, mode 1 | [Certain] as observed. Cause [Unverified]: candidates are (a) a self-stop at 0.5 km/h or with an empty belt, (b) a speed command during the start ramp upsetting the motor board. **Safety impact:** a window of ~25 s where commands, including STOP, may not be acknowledged. The app must show "not confirmed" in such a window and the treadmill's own stop stays primary. T-5 aborted; no further speed commands until the cause is understood |
| W-18 | **The treadmill stops itself when the belt is empty.** Control run 2026-12-07 18:26, belt empty, START only, no speed command (`--t3 --manual --hold 10`, log `docs/hardware-logs/t3-hold10-run.md`): belt moved at 4.4 s, reached 2.0 km/h, held about 1 s, then decelerated 2.0 → 1.4 → 0.5 → 0 on its own about 4 s after it began moving (`time` frozen at 199). The second speed attempt (`--t5b`, log `docs/hardware-logs/t5b-run.md`) shows the same: 2.0 → 1.7 → 1.5 → 1.0 → 0 about 3 s after moving, with all commands acknowledged and 0 timeouts (its "steady" check fired early on a repeated ramp reading, a probe bug, fixed by not relying on it). Earlier START/STOP tests stopped the belt within about 4 s, so they could not show this | Empty-belt self-stop: [Certain] (3 runs). **This resolves W-17 to cause (a)** [Likely]; whether `set_speed` works on v1 is still [Unverified] because it was never tested with a load. [Likely] the same feature stops the belt when the walker steps off; verify while walking. A speed test needs someone on the belt; the 25 s unacknowledged window in W-17 is still unexplained |
| W-19 | **`set_speed` works on v1 with a walker on the belt.** 2026-12-07 18:28, owner walking, owner's explicit go to deviate from T-5's "belt empty" because of W-18 (`--t5load --manual`, log `docs/hardware-logs/t5load-run.md`). Steady at the 2.0 start speed, then `set_speed [2.5]`, `[2.0]`, `[1.5]`: every reply `["ok"]`, telemetry ramped smoothly about 0.5 km/h per second and reached each target in **2.0 / 2.4 / 2.1 s** (measured from the send, including 0.4-0.6 s device `exe_time`). STOP from 1.5 km/h: `["ok"]` on the first send, belt already slowing at 1.0 s (1.4 km/h), confirmed at speed 0 after **3.8 s**. 55 packets, 0 timeouts. `step` counted with the walker | [Certain] for this run. Strictly, T-5's "≤ 2 s" is missed by up to 0.4 s and T-3's "STOP confirmed ≤ 3 s" by 0.8 s; both are the treadmill's own ramp/brake rate (about 0.5 km/h/s), not network delay. Proposal: judge STOP by "acknowledged ≤ 1.5 s and speed falling", and full standstill by the ramp, about 1 s per 0.5 km/h |
| W-20 | **Lost-phone test (T-4, adapted).** 2026-12-07 18:30, owner walking (`--t4 --manual`, log `docs/hardware-logs/t4-run.md`). Router not switched off (it would also cut this session); instead the controller sent **nothing for 15 s**. Belt **kept running** at 2.0 km/h (`time` 223 → 239, `step` 302 → 333). Then `set_speed [2.5]` as the walker's cue to step off: reached 2.5 in 1.2 s. `step` stopped at 345 about 7 s after the cue (walker off); the belt **kept running at 2.5 km/h for the remaining ~3 s** of the 10 s watch, no self-stop. Backup STOP: `["ok"]` first send, confirmed at 0 in **3.7 s**. 63 packets, 2 timeouts | No keep-alive: [Certain], a dead phone leaves the belt running. Self-stop after a walker steps off: **[Unverified]**, not seen within ~3 s (the empty-start self-stop in W-18 took 3-4 s, so the window was too short). Retest with a longer watch before relying on it. Until then the app must assume the belt runs on after the phone is gone. Owner's impression afterwards: "when I stepped down it stopped itself"; the log puts the deceleration at the backup STOP (10.4 s after the cue, about 3 s after the last step), so this stays [Unverified]. The owner chose to skip the longer retest |
| W-21 | **The totals are not per walk.** From the logs of 2026-12-07 18:13-18:30: `time`, `dist`, `cal` and `step` kept counting across every START and STOP: walk-run 0 → 277 steps; the empty-belt runs t5, t5b and t3-hold10 added 3-4 s each and 0 steps; t5load (walker) 277 → 294; t4 294 → 333 or more. A read after a later walk the same evening showed 120 s and 185 steps, so they had been reset in between. `time` advances only while the belt moves; an empty-belt run adds no steps. When the reset happens (standby, power, mode change) is not measured. The remote therefore records walks as differences (`WalkSessionTracker`) | [Observed] in the logs; reset trigger [Unverified] |

**Decision (updated after W-14 … W-20): GO for the Wi-Fi remote, with the limits in W-17 … W-20.** Original text, kept for the record: *Wi-Fi miIO telemetry is confirmed. Motor control over miIO is a candidate for "GO, pending controlled test", not GO.* Met: readable status (W-10), acknowledged request/response (W-5), a documented command set on the sibling v3 model (W-4). Not yet met: any v1 command verified, STOP latency and loss while walking (W-7, W-11), belt behaviour on Wi-Fi loss (W-13). No motor command has been sent. The first one goes only through `IMPLEMENTATION_PLAN.md` T-1 → T-4 adapted to miIO, with the owner's explicit go. The §1 table and `WalkingPadProtocolDetector` cover BLE only and were not changed.

**Next steps, same read-only-first rule as §3:**

1. ~~**Confirm W-2.**~~ Done 2026-12-07 via the Mi Home app (W-2).
2. ~~**Get the token.**~~ Done 2026-12-07 with Xiaomi Cloud Tokens Extractor (Mi Home server `cn`). Device record: name "Walking Pad", DID <DID>, **model `ksmb.walkingpad.v1`**, IP <treadmill-ip>, MAC 64:90:C1:xx:xx:xx. Token stored only in the macOS Keychain: service `chudo/walkingpad/miio-token`, account `miio`. Read it with `security find-generic-password -a miio -s chudo/walkingpad/miio-token -w`. Never put it in this repo or any doc. Note: the token was shown once in a chat transcript on 2026-12-07. It only works from the home LAN; to rotate it, remove and re-add the treadmill in Mi Home, then extract again.
3. ~~**Read-only miIO probe.**~~ Done 2026-12-07 18:00 with `tools/miio/miio_status_probe.py` (fixed read list only, ≤ 1 packet/s, token from Keychain, guard and packet format tested against a local fake device first). 9 packets: 1 hello + 8 reads, 1 timeout (the MIoT request). Report: `docs/hardware-logs/miio-probe.md`. Results: W-8 … W-10.
4. **Telemetry while walking (read-only).** Start the belt with the treadmill's own control or the Mi Home app, then run the probe with `--watch 60 --md miio-walk.md`. Confirm `sp`, `time`, `dist`, `step` change and note the belt-state codes while running and stopping.
5. Only then adapt `IMPLEMENTATION_PLAN.md` T-1 → T-4 to miIO for the first motor command.
