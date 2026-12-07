# WalkingPad diagnostic report

- Generated: 2026-12-07T15:10:41Z
- Tool: WalkingPadKit 0.2.0-phase2-readonly
- Probe level: `passive` (no motor-control command was sent)
- Listen window: 20 s

## Assessment: **noGo**

- Protocol: none
- No FTMS, WiLink FE00 or early-A1 FEE7 layout found. This is not a supported WalkingPad interface.

Warnings:
- ⚠️ Unrecognised writable characteristics: FE95/0001, FE95/0005, FE95/0010. Never written.

## Telemetry observed

- Valid status frames: 0
- Rejected frames: 0
- Status queries sent: 0

## Advertisement

- Name: mi_mtk
- Advertised services: none
- Manufacturer data: 8F 03 0A 10 4B 01 00 xx xx xx C1 90 64 81
- RSSI: -59 dBm

## Device information

_None readable._

## GATT inventory

| Service | Characteristic | Properties |
|---|---|---|
| FE95 | 0001 | write, notify |
| FE95 | 0002 | read |
| FE95 | 0004 | read |
| FE95 | 0005 | write, notify |
| FE95 | 0010 | write |

## Operations denied by ProbePolicy

- read FE95/0002: Read of FE95/0002 is not on the allowlist
- read FE95/0004: Read of FE95/0004 is not on the allowlist
- subscribe FE95/0001: Subscription to FE95/0001 is not on the allowlist
- subscribe FE95/0005: Subscription to FE95/0005 is not on the allowlist

## Errors

- Unexpected disconnect: The specified device has disconnected from us.. Belt state is now UNKNOWN, not stopped.
