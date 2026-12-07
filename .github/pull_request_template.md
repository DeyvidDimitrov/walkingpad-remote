## What and why

## How it was tested

- [ ] `swift test`
- [ ] `cd android && ./gradlew :core:test`
- [ ] Simulated treadmill / real treadmill (model, firmware):

## Safety checklist

- [ ] No new motor command without a hardware log (CONTRIBUTING.md rule 1)
- [ ] STOP still always visible, immediate, and only "confirmed" on ack + speed 0
- [ ] Safety rule changes made in both the Swift and the Kotlin code, with tests
- [ ] No token, IP, device ID, MAC address or home Bluetooth scan in the diff
