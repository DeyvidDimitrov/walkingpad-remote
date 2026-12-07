# Security

## Reporting a vulnerability

Please report security problems privately through GitHub: **Security → Report a vulnerability** on this repository. Do not open a public issue for them, and never include your treadmill's token.

Especially relevant here: anything that could start the belt or change its speed without the user's tap, stop STOP from working or from being reported correctly, leak the token, or let another device impersonate the treadmill.

## How the app protects you, and its limits

- The token stays on the phone: iOS Keychain (this device only), Android Keystore encryption, no backups.
- The app talks only to the treadmill's IP and checks its device ID.
- The miIO protocol itself has no other authentication: anyone on your home network who has the token can control the treadmill. Keep the token private, and re-add the treadmill in Mi Home to get a new one if it leaks.
