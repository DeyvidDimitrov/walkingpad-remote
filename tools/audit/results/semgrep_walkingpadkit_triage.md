# Semgrep self-scan of this project (custom rules `ble-safety.yaml`)

Command: `semgrep scan --config tools/audit/semgrep/ble-safety.yaml Sources App Tests` (Semgrep 1.188, offline).
Raw output: `semgrep_walkingpadkit.json`. 27 files scanned, 11 results, 3 parse errors (Semgrep's Swift support is experimental).

| # | Rule | Location | Verdict | Reason |
|---|------|----------|---------|--------|
| 1–3 | swift-unstructured-task-in-ble-path | `App/.../DeviceListView.swift:30,45,55` | Accepted | SwiftUI button and `onChange` handlers that start a view-model intent. These are not on the BLE command path; the view model owns every BLE call. Phase 3 STOP does **not** rely on UI Task ordering (ARCHITECTURE.md §5: `SafetyController.requestStop()` is synchronous and pre-empts before any `await`). |
| 4 | swift-swallowed-cancellation | `BLE/WalkingPadBluetoothManager.swift:49` | **False positive** | Code is `try await Task.sleep`, not `try?`. Semgrep's Swift matcher does not distinguish the two. |
| 5 | swift-swallowed-cancellation | `BLE/WalkingPadDeviceScanner.swift:67` | **False positive** | Same: `try await`. |
| 6 | swift-swallowed-cancellation | `Core/PendingOperation.swift:42` | Accepted | Real `try?`, followed immediately by `guard !Task.isCancelled else { return }`. A cancelled timeout must not resolve the operation. |
| 7 | swift-swallowed-cancellation | `Presentation/WalkingPadViewModel.swift:198` | Accepted | Real `try?` inside `while !Task.isCancelled`. The loop condition re-checks cancellation. |
| 8–9 | swift-swallowed-cancellation | `walkingpad-probe/ProbeCommand.swift:79,137` | **False positive** | `try await`. |
| 10 | swift-fire-and-forget-ble-write | `BLE/WalkingPadConnectionManager.swift:168` | Accepted, by design | Write Command to FE02, used only for the status query. The method returns `.sentWithoutResponse`, so the caller knows nothing confirmed it. The early WPA1F rejects Write Requests. |
| 11 | swift-fire-and-forget-ble-write | `BLE/WalkingPadConnectionManager.swift:177` | **False positive** | Write Request inside `PendingOperation.run`, awaited until `didWriteValueFor` or timeout. |

Cross-check against the audit: all 11 `swift-swallowed-cancellation` hits in WalkingPadSDK (`semgrep_custom.json`) were re-read by hand and every one is a genuine `try? await Task.sleep`, so the over-match above does not affect SECURITY_AUDIT.md A-10.

Gitleaks 8.x over this project: `no leaks found` (`gitleaks_walkingpad_remote.json`).
