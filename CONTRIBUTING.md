# Contributing

Thanks for helping. This project controls a treadmill that people stand on, so safety rules come first. Contributions of all sizes are welcome: compatibility reports, bug reports, docs, tests and code.

## The most useful contribution: a compatibility report

Only one model is verified (WalkingPad A1 Pro WPA1F, Mi Home `ksmb.walkingpad.v1`). If you have another WalkingPad in Mi Home, run the **read-only** check and open a [compatibility report](https://github.com/DeyvidDimitrov/walkingpad-remote/issues/new?template=compatibility_report.md):

```bash
swift build && .build/debug/walkingpad-probe miio-status --ip <ip> --did <device id>
# or, with a JDK: cd android && ./gradlew :core:installDist && core/build/install/core/bin/core --ip <ip> --did <device id>
```

**Never post your token**, your Mi Home login, or the output of the token extractor. The read-only tools never print the token.

## Safety rules for code changes

1. **No new motor command without hardware evidence.** START, STOP, speed and mode requests are an allow-list (`MiIORequest.swift`, `MiioRequest.kt`). Add a method only with a log from a real treadmill (see `docs/hardware-logs/`) and the model and firmware it came from.
2. **STOP stays the strongest action.** It must stay visible and enabled, go on the wire at once, cancel pending START and speed changes, and be reported as confirmed only on an acknowledgement plus a reported speed of 0.
3. **Silence never means stopped.** Lost Wi-Fi or stale status shows UNKNOWN, never "stopped".
4. **Never start the belt on its own:** not on connect, not after a reconnect.
5. **iOS and Android behave the same.** A change to the safety rules goes into both `WalkingPadRemoteSafety.swift` / `WalkingPadRemoteViewModel.swift` and `RemoteSafety.kt` / `RemoteController.kt`, with tests on both sides.
6. **Hardware tests need a person next to the treadmill**, with the belt empty unless the test needs a walker, and the power switch within reach.

## Build and test

```bash
swift build && swift test                  # Swift library, CLI and tests (macOS)
cd App && xcodegen generate                # iOS app; signing: copy Signing.xcconfig to Signing.local.xcconfig
cd android && ./gradlew :core:test :app:assembleDebug   # Kotlin tests and the Android app (JDK 17+)
```

A pull request should keep all tests green and add tests for new behaviour. The simulated treadmill in both test suites is the place to reproduce a bug without hardware.

## Pull requests

- One topic per pull request; describe what you changed and how you tested it (simulated or real treadmill, which model).
- Do not commit tokens, IP addresses, device IDs, MAC addresses or Bluetooth scans of your home. `.gitignore` covers the usual files; check `git diff --cached` anyway.
- Use plain language in docs and UI text.

## License of contributions

This project is open source under the [MIT License](LICENSE). By submitting a contribution you agree that it is licensed under the same MIT License, and that you have the right to submit it.

## Code of conduct

Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).
