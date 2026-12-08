<p align="center"><img src="design/play-store-icon-512.png" width="128" alt="App icon: a walking pad with Wi-Fi arcs"></p>

# WalkingPad Remote

[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE) ![iOS 17+](https://img.shields.io/badge/iOS-17%2B-blue) ![Android 8.0+](https://img.shields.io/badge/Android-8.0%2B-3DDC84) ![Swift 6](https://img.shields.io/badge/Swift-6-orange) ![Kotlin](https://img.shields.io/badge/Kotlin-2.2-7F52FF)

An iPhone and Android remote for **KingSmith WalkingPad** treadmills that are set up in the **Xiaomi Mi Home** app. It talks to the treadmill directly over your home Wi-Fi (the local miIO protocol), so you can start, stop and change speed from your phone when the physical remote is lost or broken.

- Native apps: Swift 6 / SwiftUI for iOS 17+, Kotlin / Jetpack Compose for Android 8.0+.
- No cloud, no account, no analytics, no third-party dependencies.
- Safety-first: STOP is always on screen and is only reported as done when the treadmill confirms it.
- iPhone: optionally saves each walk to Apple Health (steps and distance as an Indoor Walk).
- Tested on real hardware: a WalkingPad A1 Pro (WPA1F), Mi Home model `ksmb.walkingpad.v1`.
- Open source (MIT). Compatibility reports for other models are very welcome: see [Contributing](#contributing).

> **Safety first.** A treadmill can hurt people. This app is not made or endorsed by KingSmith or Xiaomi, and comes with no warranty. **If your phone loses Wi-Fi or the app leaves the screen, the belt keeps running**: the treadmill has no "dead man" timeout for the network. Always keep the treadmill's own power switch within reach, and keep children and pets away from the belt.

## Status

| | iOS | Android |
|---|---|---|
| Builds and tests | 89 Swift tests | 24 Kotlin tests (same vectors and safety rules) |
| Real treadmill | Status, START, STOP, speed verified (`ksmb.walkingpad.v1`) | Run on an emulator only so far; its packets are byte-identical to the code verified on the treadmill |
| App stores | Not published. Install from source (below) | Not published. Install from source (below) |

## Does it work with my treadmill?

| Your treadmill | Status |
|---|---|
| Shows up in the **Mi Home** app as a WalkingPad, model `ksmb.walkingpad.v1` | **Verified** (A1 Pro WPA1F, firmware 2.0.5, MCU 0057) |
| Shows up in Mi Home with another `ksmb.walkingpad.*` model | **Likely**, untested. These share python-miio's command set. Run the read-only check (step 2) first |
| Works only with the **KS Fit / WalkingPad app** over Bluetooth | **Not supported** for control. Different protocol. The read-only Bluetooth probe in this repo can tell you what your unit speaks |

Quick test: if your treadmill is in the Mi Home app, it is the Wi-Fi kind this app is for.

## What the app does

| | |
|---|---|
| **STOP** | Huge red button, always enabled. Sends STOP at once, resends until the treadmill acknowledges **and** reports 0 km/h. If that does not happen in time, a red banner says *STOP NOT CONFIRMED: use the power switch*. It never pretends the belt stopped |
| **START** | Enabled only when the app has fresh status and the belt is idle. Sends power on (if needed), manual mode, run. The belt starts after the treadmill's own ~4 s countdown, at its start speed |
| **− / +** | 0.5 km/h steps, only while the belt is running, never above your speed cap (4.0 km/h by default, up to 6.0 in Settings) |
| **Status** | Speed, time, distance, steps and calories, as reported by the treadmill once a second. Old values are dimmed and the belt state turns UNKNOWN |
| **Walks** | Below the status: this walk's own steps, distance and time, then the last walk. The treadmill's totals keep counting across walks, so the app keeps the totals at the start of each walk and shows the difference |
| **Apple Health** (iPhone, optional) | With *Save walks to Apple Health* on in Settings, each finished walk is added as an **Indoor Walk** workout with the treadmill's steps and walking distance. Details below |

The app never starts the belt on its own (not on connect, not after a reconnect), and it only ever uses manual mode.

## What you need

- **iPhone:** a Mac with **Xcode 16 or newer** and an iPhone on **iOS 17 or newer**.
- **Android:** a phone on **Android 8.0 or newer**, and a computer with JDK 17+ and the Android SDK (Android Studio installs both) to build the app.
- For iPhone, an Apple ID. A free one works, but the app then expires after 7 days and you build it again.
- The treadmill set up in Mi Home and connected to your Wi-Fi.
- Three values for it: **token**, **IP address** and **device ID** (step 1).

## 1. Get the token, IP and device ID

The token is the device's local encryption key. Mi Home does not show it, but [Xiaomi Cloud Tokens Extractor](https://github.com/PiotrMachowski/Xiaomi-cloud-tokens-extractor) can read it from your own Mi Home account:

1. Run the extractor and sign in with your Mi Home account (pick the server region your app uses).
2. Find the WalkingPad entry (model `ksmb.walkingpad.v1` or similar). Note its **ID** (the device ID), **IP** and **TOKEN** (32 hex characters).
3. In your router, reserve that IP for the treadmill (DHCP reservation), so it does not change.

Treat the token like a password: anyone on your home network who has it can control the treadmill. If you remove and re-add the treadmill in Mi Home, it gets a new token.

## 2. Check from the Mac (optional, read-only)

This confirms the token and shows what your treadmill reports. It sends reads only.

```bash
# store the token in the macOS Keychain (you are prompted for it, nothing is echoed)
security add-generic-password -a miio -s chudo/walkingpad/miio-token -w

swift build
.build/debug/walkingpad-probe miio-status --ip 192.168.1.50 --did 123456789
```

Expected output: the model and firmware from `miIO.info`, then a line such as `status: mode 2, speed 0.0 km/h, time 0 s, distance 0 m, steps 0, 0.0 kcal`. *No reply* means wrong IP or the Mac is on another network; *wrong token* means the token does not match.

## 3. Install the app (iPhone)

```bash
brew install xcodegen
cd App
cp Signing.xcconfig Signing.local.xcconfig   # then put your Apple team ID and a bundle ID of your own in it
xcodegen generate
open WalkingPadRemote.xcodeproj              # choose your iPhone and press Run
```

Your team ID is in Xcode → Settings → Accounts. `Signing.local.xcconfig` is ignored by git.

Command-line install instead of Xcode's Run button (iPhone connected and unlocked):

```bash
xcodebuild -project WalkingPadRemote.xcodeproj -scheme WalkingPadRemote -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath build/dd -allowProvisioningUpdates build
xcrun devicectl list devices                 # find your iPhone's identifier
xcrun devicectl device install app --device <identifier> build/dd/Build/Products/Debug-iphoneos/WalkingPadRemote.app
```

## 3b. Install the app (Android)

```bash
cd android
./gradlew :app:assembleDebug                       # needs JDK 17+ and ANDROID_HOME (or Android Studio)
adb install app/build/outputs/apk/debug/app-debug.apk
```

Or open the `android` folder in Android Studio and press Run. The Android app is a port of the iOS one with the same safety rules; its protocol code lives in a plain Kotlin module (`android/core`) that is tested on the JVM with the same vectors as the Swift code. It has been run on an emulator, not yet against a real treadmill.

## 4. Set it up on the phone

On first launch the app opens Settings:

1. **IP address** and **device ID** from step 1. With a device ID set, the app refuses any other device at that address.
2. **Token**: paste it once. It is stored in the iPhone's Keychain (this device only), or on Android encrypted with a key in the Android Keystore, and never shown again.
3. **Speed cap**: 4.0 km/h by default.
4. Tap **Save**. On iPhone, **Allow** when iOS asks for Local Network access.

The main screen should then say **Live** and **STOPPED**. Do a first START and STOP while standing next to the treadmill.

### Apple Health (iPhone, optional)

Turn on **Save walks to Apple Health** in Settings and allow Steps, Walking + Running Distance and Workouts when Apple asks. The app only writes; it never reads your Health data.

- **What is saved:** after each walk (from the belt starting to the belt stopping), an Indoor Walk workout with the walk's steps and distance, with "WalkingPad" as the device. The treadmill counts distance in 10 m steps.
- **Not saved:** calories. The treadmill does not know your weight, and your iPhone or Watch already estimates them.
- **Phone locked during the walk:** the app pauses in the background, so the walk is saved when you open the app again. The times come from the treadmill's own running time, so they are still right. A walk is lost only if the treadmill reset its totals in the meantime (it does now and then, probably at standby).
- **Phone locked or app closed for the whole walk:** when you open the app, it sees that the treadmill's totals went up and records that as a walk. Steps, distance and belt time are exact. The time is estimated: the walk starts when the app's START was accepted, if it sent one, otherwise it ends when you opened the app. The remote shows it as "around" that time. Two walks in one such gap become one, and if the treadmill reset its totals in between, they are lost.
- **Not recorded:** a run with fewer than 10 steps (nobody on the belt, or the belt stopping itself seconds after START before you stepped on), and a walk that was already running when the app opened with no earlier reading to compare against.
- **Steps from two sources:** if your iPhone or Watch also counted steps during the walk, Health uses one source for that time, in the order under *Steps → Data Sources & Access* in the Health app. Put WalkingPad first if the treadmill's count should win.
- If a save fails (for example Health access was turned off), the remote says so and tries again the next time you open the app. Turning the switch off stops that retrying.
- **Earlier walks:** the app keeps every walk it recorded for 90 days, also while the switch is off. With the switch on, Settings offers *Save N earlier walks to Apple Health*; nothing earlier is saved until you tap it. Saving a walk twice replaces it in Health instead of doubling the steps. The treadmill keeps no walk history itself, so only walks the app recorded (seen, or noticed from the totals when it opened) can be saved.

## Good to know (measured on the real treadmill)

- **Empty belt:** the treadmill stops itself about 4 s after the belt starts if nobody is on it. That is the treadmill's own safety feature, not a bug.
- **Start:** about 4.4 s countdown, then ramps at about 0.5 km/h per second to its start speed.
- **Stop:** acknowledged within about a second; the belt itself takes about 3-4 s to come to rest from walking speed.
- **Wi-Fi:** a weak treadmill Wi-Fi signal loses packets. The app resends STOP, and on one occasion the treadmill ignored all commands for about 25 s. That is why STOP can end as *not confirmed* and why the power switch stays the primary stop.
- **Stepping off** while the belt runs: whether the treadmill stops by itself is not verified. Assume it does not.

The full evidence, with timestamps and raw logs, is in `HARDWARE_COMPATIBILITY.md` §7 (findings W-1 … W-20) and `docs/hardware-logs/`.

## How it works

The treadmill's Wi-Fi chip (MediaTek MT7697) speaks Xiaomi's legacy **miIO** protocol on UDP port 54321:

- A 32-byte "hello" returns the device ID and a clock stamp.
- Each request is JSON-RPC, encrypted with AES-128-CBC (key = MD5(token), IV = MD5(key + token)), framed by a 32-byte header with an MD5 checksum, and answered with the same `id`. Every command is therefore acknowledged or visibly lost.

The app sends **only** these requests (`Sources/WalkingPadKit/MiIO/MiIORequest.swift`):

| Purpose | Method | Params | Reply |
|---|---|---|---|
| Status | `get_prop` | `["all"]` | `["mode:1","time:12","sp:2.0","dist:10","cal:740","step:29"]`: mode (0 auto, 1 manual, 2 off), seconds, km/h, metres, calories ÷ 1000 = kcal, steps |
| Power on | `set_power` | `["on"]` | `["ok"]` |
| Manual mode | `set_mode` | `[1]` | `[1]` |
| Start | `set_state` | `["run"]` | `["ok"]`; refused (`-5000 not_supported`) in auto mode |
| Stop | `set_state` | `["stop"]` | `["ok"]` |
| Speed | `set_speed` | `[2.5]` | `["ok"]`; 0.5 … 6.0 km/h in 0.5 steps |

MIoT `get_properties` does not work on this firmware (it times out), so nothing relies on it.

## Build and test

```bash
swift build
swift test                        # 89 tests: codec vectors, safety rules, a simulated treadmill, BLE parsers, fuzzing
tools/audit/run_swift_checks.sh   # + SwiftLint and an iOS simulator build

cd android && ./gradlew :core:test   # 24 Kotlin tests: the same vectors, safety rules and simulated treadmill
```

The codec tests in both languages use vectors produced by an independent Python implementation, so both clients are byte-for-byte checked against it. From a computer on the same Wi-Fi, the Kotlin client can also do the read-only check: `./gradlew :core:installDist && core/build/install/core/bin/core --ip 192.168.1.50 --did 123456789`.

## Repository layout

```
Package.swift                          SwiftPM: WalkingPadKit (library), walkingpad-probe (macOS CLI), tests
Sources/WalkingPadKit/MiIO/            Wi-Fi remote: codec, request allow-list, UDP client, safety state machine, view model, settings
Sources/WalkingPadKit/Core/, BLE/      read-only Bluetooth diagnostics: GATT classifier, WiLink/FTMS parsers, probe policy
Sources/walkingpad-probe/              CLI: miio-status (Wi-Fi, read-only), scan / inspect (Bluetooth, read-only)
Tests/WalkingPadKitTests/              swift-testing suites
App/                                   iOS app (XcodeGen spec, SwiftUI views, icon, privacy manifest)
android/core/                          Kotlin/JVM: miIO codec, UDP client, safety rules, controller, read-only check
android/app/                           Android app (Jetpack Compose)
design/                                app icon source (SVG) and the Play Store icon
tools/miio/                            Python: read-only status probe and the controlled motor tests used to verify the protocol
tools/audit/                           security audit scripts, Semgrep rules, raw results
docs/hardware-logs/                    raw logs of every hardware test
```

## Documents

| File | What it answers |
|---|---|
| `HARDWARE_COMPATIBILITY.md` | What was tested on the real treadmill and what was found (Bluetooth §6, Wi-Fi §7) |
| `ARCHITECTURE.md` | How the app is built and how STOP is kept safe |
| `IMPLEMENTATION_PLAN.md` | The controlled hardware tests (T-0 … T-5) and how the project got here |
| `SECURITY_AUDIT.md` | Review of the open-source WalkingPad projects used as protocol references |
| `PRIVACY.md`, `SECURITY.md`, `CONTRIBUTING.md` | Privacy policy, how to report a vulnerability, how to contribute |

## Bluetooth diagnostics

This project started as a Bluetooth remote. The WPA1F tested here turned out to expose only Xiaomi's pairing service over Bluetooth, so control moved to Wi-Fi. The read-only Bluetooth probe is still included and is useful to find out what *your* WalkingPad speaks:

```bash
swift build -c release
.build/release/walkingpad-probe scan
.build/release/walkingpad-probe inspect "WalkingPad" --listen 20 --md probe.md --json probe.json
```

It cannot write to the treadmill. In the app it is under Settings → Bluetooth diagnostics. Procedure and safety notes: `HARDWARE_COMPATIBILITY.md` §3.

## Known limitations

- One treadmill, one phone. No watch app, no background operation: when the app leaves the screen it stops polling (the belt does **not** stop).
- The token is the only protection on your network. The protocol has no other authentication.
- Verified on one model and firmware. Others may differ; start with the read-only check.
- Calories are the treadmill's own estimate, shown on screen but never written to Apple Health.
- Apple Health is iPhone only for now. The Android app does not write to Health Connect yet.

## Privacy

The only network traffic is unicast UDP between the phone and the treadmill on your local network. The token is kept in the iPhone's Keychain, or on Android encrypted with an Android Keystore key, with backups turned off; IP, device ID and speed cap in the app's settings. If you turn on Apple Health, walks are written to Health on your iPhone and stay under Apple's Health privacy rules; the app reads nothing back. Nothing leaves your home network.

## Credits

- [python-miio](https://github.com/rytilahti/python-miio): miIO protocol and the WalkingPad command names.
- [Xiaomi Cloud Tokens Extractor](https://github.com/PiotrMachowski/Xiaomi-cloud-tokens-extractor): getting the token.
- [walkingpad-controller](https://github.com/mcdax/walkingpad-controller), [WalkingPadSDK](https://github.com/kkz6/WalkingPadSDK) and ph4-walkingpad: Bluetooth protocol references.

No code from these projects is included.

## Contributing

Contributions are welcome, from a compatibility report to code. The most useful one right now: if you own another WalkingPad that is in Mi Home, run the read-only check and [open a compatibility report](https://github.com/DeyvidDimitrov/walkingpad-remote/issues/new?template=compatibility_report.md) (never post your token). Code changes follow the safety rules in [CONTRIBUTING.md](CONTRIBUTING.md); everyone follows the [Code of Conduct](CODE_OF_CONDUCT.md). Security problems: [SECURITY.md](SECURITY.md).

## License

Open source under the [MIT License](LICENSE): you may use, copy, change and redistribute it, including commercially, as long as the copyright notice stays. Contributions are accepted under the same license.

"WalkingPad" and "KingSmith" are trademarks of their owners; "Mi Home" and "Xiaomi" of Xiaomi. This project is not affiliated with them. Privacy: the apps collect no data ([PRIVACY.md](PRIVACY.md)).
