# Privacy policy: WalkingPad Remote

Effective 2026-12-07. Applies to the WalkingPad Remote apps for iOS and Android built from this repository.

**The app collects no personal data.** Nothing you enter or do in the app is sent to the developer or to any third party.

## What the app stores, and where

- The treadmill's IP address, device ID and your speed cap: in the app's settings on your phone.
- The treadmill's token: on iPhone in the Keychain (this device only); on Android encrypted with a key held in the Android Keystore. It is excluded from backups and device transfers.

Deleting the app deletes all of it.

## Network use

The app talks only to your own treadmill, directly over your home Wi-Fi (UDP port 54321), to read its status and to start, stop or change its speed when you tap. There is no server, no cloud account, no analytics, no advertising and no tracking.

## Permissions

- **Local network (iOS) / Internet (Android):** to reach the treadmill on your home network.
- **Bluetooth (iOS, optional):** only if you open the Bluetooth diagnostics screen, to read the treadmill's Bluetooth services. Nothing is stored or sent.

## Children

The app does not collect data from anyone, including children.

## Changes and contact

Changes to this policy are published in this file, with its history on GitHub. Questions: open an issue at https://github.com/DeyvidDimitrov/walkingpad-remote/issues.
