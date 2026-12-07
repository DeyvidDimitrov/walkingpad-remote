#!/usr/bin/env bash
# Runs every Swift check the audit could NOT run in its Linux container (no Swift toolchain there):
#   1. WalkingPadKit (this project): swift build + swift test (mocked BLE + parser fuzzing, no hardware)
#   2. WalkingPadSDK: its own test suite + audit reproduction + parser fuzz tests, on a throw-away COPY
#   3. SwiftLint over both
#   4. iOS app build for the simulator (unsigned), if XcodeGen is installed
#
# Usage:  tools/audit/run_swift_checks.sh [path/to/WalkingPadSDK]
#         Without a path, WalkingPadSDK is cloned at the audited commit into a temp dir.
# Needs:  macOS, Xcode 16+ (Swift 6). Optional: brew install swiftlint xcodegen
# Output: tools/audit/results/macos/*.txt
# Nothing here talks to Bluetooth or to the treadmill.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/tools/audit/results/macos"
SDK_COMMIT="f5926d9a10b21b783e2e4c30f15ca7dff04d0280"
mkdir -p "$OUT"

[[ "$(uname)" == "Darwin" ]] || { echo "macOS only (CoreBluetooth, Xcode)."; exit 69; }
command -v swift >/dev/null || { echo "Swift not found. Install Xcode 16 or newer."; exit 69; }
swift --version 2>&1 | tee "$OUT/swift_version.txt"

status=0
step() { printf '\n== %s\n' "$1"; }

step "1. WalkingPadKit: build + tests"
if (cd "$ROOT" && swift build 2>&1 | tee "$OUT/walkingpadkit_build.txt" && swift test 2>&1 | tee "$OUT/walkingpadkit_test.txt"); then
  echo "WalkingPadKit: OK"
else
  echo "WalkingPadKit: FAILED (see $OUT/walkingpadkit_*.txt)"; status=1
fi

step "2. WalkingPadSDK on a copy (the reference checkout is never modified)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
if [[ $# -ge 1 ]]; then
  cp -R "$1" "$WORK/sdk"
else
  git clone --quiet https://github.com/kkz6/WalkingPadSDK "$WORK/sdk"
  git -C "$WORK/sdk" checkout --quiet "$SDK_COMMIT"
fi
rm -rf "$WORK/sdk/.build"
echo "audited commit: $SDK_COMMIT  | copy HEAD: $(git -C "$WORK/sdk" rev-parse HEAD 2>/dev/null || echo n/a)" | tee "$OUT/walkingpadsdk_commit.txt"

# Characterisation tests: each PASSES when the audited defect is present.
cat > "$WORK/sdk/Tests/WalkingPadSDKTests/AuditReproTests.swift" <<'SWIFT'
import Testing
@testable import WalkingPadSDK

@Suite("SECURITY_AUDIT repro: passing = defect confirmed")
struct AuditReproTests {
    @Test("A-06: out-of-range speed is truncated, not rejected")
    func speedTruncation() {
        #expect(WalkingPadCommand.changeSpeed(300)[3] == 0x2C)   // 30.0 km/h requested -> 4.4 km/h sent
        #expect(WalkingPadCommand.changeSpeed(-1)[3] == 0xFF)    // negative -> 25.5 km/h encoded
    }

    @Test("A-05: 0x08 (Target Power Changed) decoded as control lost; 0xFF and 0x03 dropped")
    func machineStatusOpcodes() {
        #expect(FTMSParser.parseMachineStatus([0x08]) == .controlPermissionLost)
        #expect(FTMSParser.parseMachineStatus([0xFF]) == nil)
        #expect(FTMSParser.parseMachineStatus([0x03]) == nil)
    }

    @Test("Fuzz: 20k deterministic random inputs through every SDK parser (a crash fails the run)")
    func fuzzParsers() {
        var rng = SplitMix64(seed: 0x5EED_A1F0)
        for _ in 0..<20_000 {
            let length = Int(rng.next() % 41)
            let bytes = (0..<length).map { _ in UInt8(truncatingIfNeeded: rng.next()) }
            for header in [[], [0xF8, 0xA2], [0xF7, 0xA2]] as [[UInt8]] {
                let input = header + bytes
                _ = FTMSParser.parseTreadmillData(input)
                _ = FTMSParser.parseMachineStatus(input)
                _ = FTMSParser.parseVendorStepCount(input)
                _ = WalkingPadParser.parseStatus(input)
                _ = WalkingPadParser.parseLastRecord(input)
                _ = KingSmithParser.parseStatus(input)
            }
        }
    }

    @Test("A-11: More Data flag ignored; bytes after the flags are read as speed")
    func moreDataIgnored() {
        let status = FTMSParser.parseTreadmillData([0x01, 0x00, 0x96, 0x00])
        #expect(status?.speed == 15)
        #expect(status?.beltState == .running)
    }
}

struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
SWIFT
if (cd "$WORK/sdk" && swift test 2>&1 | tee "$OUT/walkingpadsdk_test.txt"); then
  echo "WalkingPadSDK tests (incl. audit repro): all passed => A-05, A-06, A-11 confirmed by execution"
else
  echo "Some WalkingPadSDK tests failed. Read $OUT/walkingpadsdk_test.txt: a failing AuditRepro test means that finding did NOT reproduce, so update SECURITY_AUDIT.md."
  status=1
fi

step "3. SwiftLint"
if command -v swiftlint >/dev/null; then
  swiftlint lint --quiet "$WORK/sdk/Sources" > "$OUT/swiftlint_walkingpadsdk.txt" 2>&1 || true
  (cd "$ROOT" && swiftlint lint --quiet Sources Tests App > "$OUT/swiftlint_walkingpadkit.txt" 2>&1) || true
  wc -l "$OUT"/swiftlint_*.txt
else
  echo "SwiftLint not installed (brew install swiftlint). Skipped." | tee "$OUT/swiftlint_skipped.txt"
fi

step "4. iOS app (simulator build, unsigned)"
if command -v xcodegen >/dev/null; then
  (cd "$ROOT/App" && xcodegen generate --quiet && xcodebuild -project WalkingPadRemote.xcodeproj -scheme WalkingPadRemote \
    -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build 2>&1 | tail -40 | tee "$OUT/ios_build.txt") \
    || { echo "iOS build FAILED"; status=1; }
else
  echo "XcodeGen not installed (brew install xcodegen). Skipped; see README for manual Xcode setup." | tee "$OUT/ios_build_skipped.txt"
fi

printf '\nResults in %s\n' "$OUT"
exit $status
