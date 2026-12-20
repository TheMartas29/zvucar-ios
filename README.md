# zvuCar (iOS)

iPhone app for the [audi-q7-bose-dsp](https://github.com/TheMartas29/audi-q7-bose-dsp) project: it controls the Raspberry Pi DSP in
the car over Bluetooth LE. SwiftUI, iOS 15+, no accounts, no network, no tracking.

Author: Roman Martínek ([TheMartas29](https://github.com/TheMartas29))

<p>
  <img src="screenshots/01-home.png" width="220" alt="home">
  <img src="screenshots/02-eq.png" width="220" alt="eq">
</p>

## What it does

- volume, balance, fader, 10-band EQ, loudness
- per speaker: level, mute, polarity, high/low pass (LR4), 3 parametric EQ bands, delay
- time alignment from the seat position (distances to each speaker)
- speaker mapping and test tone per channel, to find which output drives which speaker
- presets on the Pi, built-in sound profiles
- device settings: chimes, priority phone
- demo mode: a fake Pi in memory, try the whole app without hardware

Protocol: [docs/PROTOCOL.md](docs/PROTOCOL.md) (same as `pi/dsp/PROTOKOL.md` in the main repo).

## Build

Requirements: Xcode 16 or newer, an Apple ID (free is fine for your own phone),
[xcodegen](https://github.com/yonaskolb/XcodeGen) if you change `project.yml`.

1. Set your signing team. Either in Xcode (target Zvukar > Signing & Capabilities > Team),
   or in `project.yml` (`DEVELOPMENT_TEAM: YOUR_TEAM_ID`) and run `xcodegen generate`.
2. Change the bundle id prefix `com.example` to your own (`bundleIdPrefix` and
   `PRODUCT_BUNDLE_IDENTIFIER` in `project.yml`), bundle ids must be unique per team.
3. Open `Zvukar.xcodeproj`, pick your iPhone, Run.

Do not commit your Team ID.

Old iOS 15 phones that current Xcode no longer pairs: `./deploy.sh <device UDID>` builds Release and
installs with [ios-deploy](https://github.com/ios-control/ios-deploy) over the cable.

## Demo mode

In the simulator the app starts in demo mode. On a phone: status tab > "demo režim".
Nothing is sent to the car.

## Tests

```bash
xcodebuild -project Zvukar.xcodeproj -scheme Zvukar \
  -destination 'platform=iOS Simulator,name=<simulator>' test
```

Unit tests check framing against golden vectors (`ZvukarTests/Resources/PROTOKOL_VEKTORY.json`),
models, ranges, the store against the demo device, and snapshots. UI tests run in demo mode.

## Note

The UI is in Czech for now (lowercase, short labels). Translations are welcome.

## Disclaimer

Not affiliated with Audi AG or Bose Corporation. Audi, Bose and MMI are trademarks of their owners.

## License

[MIT](LICENSE)
