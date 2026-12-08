# Privacy policy: WalkingPad Remote

Effective 2026-12-07. Applies to the WalkingPad Remote apps for iOS and Android built from this repository.

**The app collects no personal data.** Nothing you enter or do in the app is sent to the developer or to any third party.

## What the app stores, and where

- The treadmill's IP address, device ID and your speed cap: in the app's settings on your phone.
- The treadmill's token: on iPhone in the Keychain (this device only); on Android encrypted with a key held in the Android Keystore. It is excluded from backups and device transfers.

- The walks the app recorded in the last 90 days (start and end time, steps, distance, the treadmill's calorie estimate) and which of them were saved to Apple Health: in the app's settings on your phone.

Deleting the app deletes all of it.

## Apple Health (iPhone, only if you turn it on)

With "Save walks to Apple Health" on, the app writes each treadmill walk (start and end time, steps, walking distance) to Apple Health on your iPhone. It asks only for permission to write and never reads your Health data. What is in Health stays under Apple's Health privacy controls; the app does not send it anywhere, and it is not used for advertising or shared with anyone. You can turn the switch off, or remove the app's access in the Health app, at any time. Walks already saved stay in Health until you delete them there.

## Network use

The app talks only to your own treadmill, directly over your home Wi-Fi (UDP port 54321), to read its status and to start, stop or change its speed when you tap. There is no server, no cloud account, no analytics, no advertising and no tracking.

## Permissions

- **Local network (iOS) / Internet (Android):** to reach the treadmill on your home network.
- **Bluetooth (iOS, optional):** only if you open the Bluetooth diagnostics screen, to read the treadmill's Bluetooth services. Nothing is stored or sent.

## Children

The app does not collect data from anyone, including children.

## Changes and contact

Changes to this policy are published in this file, with its history on GitHub. Questions: open an issue at https://github.com/DeyvidDimitrov/walkingpad-remote/issues.
