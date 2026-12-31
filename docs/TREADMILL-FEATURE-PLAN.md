# Treadmile rollout plan

Decided December 31, 2026.

## What ships when

| Version | Contents |
|---|---|
| **1.0** | The running recap and share cards (the app as it is without Treadmile). Treadmile is off. |
| **1.1** or later | Treadmile: sensor support, the Apple Watch app, the build guide and demo mode. |

**We don't sell hardware.** People build the sensor themselves from parts they buy elsewhere.

## The feature flag

Treadmile is off unless `Treadmile.xcconfig` is included. Off means:

- The Treadmile code in the iPhone app isn't compiled, and there's no Treadmile row in Settings.
- There's no Bluetooth or Health-write permission text, and the app only reads Apple Health.
- The Watch app isn't put inside the iPhone app. Xcode still builds it, so the watchOS platform must be installed.

To build with it while developing, add this to `Local.xcconfig`:

```
#include "Treadmile.xcconfig"
```

To ship it, add the same line to `Config.xcconfig`, above the line that includes `Local.xcconfig`. A release
built on a Mac picks up `Local.xcconfig` too, so **remove your line before archiving 1.0**.

The small shared math files in `Runs/Core` are compiled either way. They use no Bluetooth or Health.

## Before submitting 1.0

- [ ] No `Treadmile.xcconfig` line in `Local.xcconfig` or `Config.xcconfig`.
- [ ] Archive, then look inside the app: there's **no `Watch` folder**, and `Info.plist` has no
      `NSBluetoothAlwaysUsageDescription` or `NSHealthUpdateUsageDescription`.
- [ ] No Treadmile row in Settings.

## Before submitting 1.1

- [ ] The sensor tested on a real treadmill (`docs/MONDAY.md`), and the Watch app on a real Watch.
- [ ] This branch's firmware merged to `main`, so the guide's GitHub link works, and the repository public.
- [ ] Every parts link opened once. The M5Stack and magnet links haven't been checked.
- [ ] Turn the flag on in `Config.xcconfig` and raise the version number.
- [ ] App Store: Watch screenshots, updated description, privacy answers and `docs/privacy.md` checked.
- [ ] App Review notes, for example: "No hardware is needed. Settings, Treadmill sensor, Try a demo run, wait a
      minute, Finish and save. On the Watch, open Treadmile, Try a demo, Start, Stop. Demo runs are not written
      to HealthKit (guideline 5.1.3)."

## Demo mode

For App Review, and for anyone without a sensor. It plays a made-up run with live distance and pace.

- On the iPhone, saving keeps the run in Treadmile, labelled as a demo.
- On the Watch, it shows what was "run" at the end. Heart rate is the Watch's real reading.
- **Demo runs are never written to Apple Health.** App Review guideline 5.1.3(ii) forbids writing false data to
  HealthKit, and made-up miles would also count toward your totals and recaps.

## Build guide

In the app under Settings, Treadmill sensor, Build your own sensor. It shows the safety notes first, and the
steps once they're acknowledged: parts, wiring, firmware, mounting, calibration.

Safety notes: unplug the treadmill before mounting anything; keep wires and the sensor away from the moving belt
and roller; you build it at your own risk; changing the treadmill may affect its warranty. They're plain
warnings, not legal advice.

## Affiliate links, later

The links are plain. `BuildGuide.affiliateTags` in `Runs/Core/BuildGuide.swift` adds a tag to one store's links.
Before adding one:

- Say in the guide that the links earn money, next to the links. The US FTC requires it, and so do most programs.
- Read the program's rules for apps. Amazon Associates has its own conditions for links inside mobile apps.
- Change the guide's "These stores aren't ours" line to match.
