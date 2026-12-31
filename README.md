<img src="docs/images/icon.png" width="80" alt="Runs app icon">

# Treadmile

Treadmile is a [DIY treadmill speed and distance sensor](#the-treadmill-sensor) with an Apple Watch app. It lives in Runs, my iPhone app, which is what most of this page is about.

Version 1.0 on the App Store is the running recap and share cards. Treadmile comes in a later update; it's switched off until then. See the [rollout plan](docs/TREADMILL-FEATURE-PLAN.md).

I wanted nicer pictures of my runs, so I made this. It's an iPhone app that reads your runs from Apple Health and draws each one as a card you can share. It also makes videos of your month or year.

![Run cards in different colors and fonts, each with a route on a map](docs/images/cards.jpg)

## Cards

<p>
  <img src="docs/images/wall.gif" width="280" alt="Scrolling through a grid of runs, then shuffling the looks">
  <img src="docs/images/style.gif" width="280" alt="Changing the look of one run and dragging a slider to make the route thicker">
</p>

The main screen is a grid of all your runs, each in a random style. The shuffle button gives them all new ones. If you'd rather have every run match, pick one style in Settings.

Open a run to change its map, colors, fonts, stats and border. The stats move around to stay off the route, and the border breaks where the route crosses it. Treadmill runs have no route, so they get a heart rate line or laps of a track instead.

When a new run syncs you get a notification, and tapping it opens the card.

## Videos

<p>
  <img src="docs/images/recap.gif" width="280" alt="Recap video of a year, drawing the routes month by month">
  <img src="docs/images/heat-map.gif" width="280" alt="Heat map video, with runs building up on a dark map">
</p>

The recap (left) draws all your routes while the miles add up. The heat map (right) piles them onto one map, then zooms in on the route you run most. Both work for a single month or a whole year, and there are a few color themes. These GIFs are sped up 2x.

## Hiding where you live

<img src="docs/images/paint-roads.gif" width="280" alt="Painting over roads on a map to hide them">

Sharing a map of your runs can show people where you live. By default the app cuts off the start and finish of every route. You can also paint over specific roads, or set a home area, and the app won't draw routes there.

There's no account or server. The app does ask Apple for map images, and sends it a rough location to look up city names.

## The treadmill sensor

**Build it yourself; no hardware is sold.** To turn the feature on in a build, add `#include "Treadmile.xcconfig"` to `Local.xcconfig`. The app then has the parts list, wiring, safety notes and steps under Settings, Treadmill sensor, and a demo run for trying it without a sensor (demo runs aren't written to Apple Health).

> **Safety:** unplug the treadmill before mounting anything, and keep the wires and sensor away from the moving belt and roller. You build it at your own risk, and changing your treadmill may affect its warranty.

GPS is no help indoors. A magnet on the treadmill's front roller and a $6 sensor measure the belt instead. Parts arrive Monday, January 4, 2027; none of it has run on real hardware yet.

![Treadmile: magnet on the roller, Hall sensor, three jumper wires and an ATOM Lite, which talks over Bluetooth to an Apple Watch that records one Indoor Run in Apple Health, or to the Runs iPhone app](docs/treadmile-overview.svg)

### On your Apple Watch

Open Treadmile, tap **Start**, run, tap **Stop**. It shows heart rate, pace, distance and whether the sensor is connected. You get one Indoor Run in Apple Health, with the Watch's heart rate and energy (so your Activity rings fill) and the roller's distance. The iPhone can stay in another room.

### Without a Watch

The sensor counts on its own. When you're done, open Runs, then Settings, Treadmill sensor, and tap **Finish and save**. That screen is also where you calibrate.

### Parts

| Part | Price |
|---|---|
| M5Stack Official ATOM Lite (ESP32-PICO-D4, USB-C, BLE + Wi-Fi; bottom female header sockets 3V3, GND, G22, G19, G23, G33, G21, G25) | not listed |
| [Ransanx KY-003 Hall Effect Sensor Module A3144E, 3.3V–5V, 6-pack](https://www.amazon.com/dp/B0F32JZWM7) | $5.99 |
| [California JOS 40pcs 20 cm Male-to-Female Dupont Jumper Wires](https://www.amazon.com/dp/B0BRTHR2RL) | $4.59 |
| Magnet: use the front roller's own if it has one. Cuttable bendy magnet rolls (on hand) for first tests | |

Also needed, not ordered: a USB-C data cable and USB power.

### Wiring

| ATOM Lite | KY-003 |
|---|---|
| 3V3 | VCC |
| GND | GND |
| G33 | S |

The signal is on G33 because the board has to wake from deep sleep on it, and G22 can't do that.

**Test the A3144 at 3.3 V before mounting it, and never wire it to the 5V pin.** The chip's datasheet asks for 4.5 V or more, so check that yours works ([how](docs/MONDAY.md#3-bench-test-the-sensor-at-33-v-before-mounting)).

### Bike or rower, on battery

The same firmware works with a magnet on an exercise bike's or rowing machine's flywheel. A unit set to **bike** or **rower** (in the app, or flashed with `pio run -e bike -t upload` or `-e rower`) has its own calibration and goes into deep sleep after 5 idle minutes. Turning the flywheel or pressing the button wakes it. A treadmill unit stays awake unless you turn sleep on. Bike and rower sessions show in the app but aren't saved to Apple Health.

Battery life is limited by the sensor, which has to stay powered to wake the board. Expect several milliamps while asleep (not measured yet): days to a couple of weeks on a small battery, not months. **Many power banks switch off at so low a draw**, and then nothing can wake the unit, so use one with an always-on or low-current mode. Feed it through USB-C; don't wire a bare battery cell to the header pins.

### More

- [Rollout plan](docs/TREADMILL-FEATURE-PLAN.md): the feature flag, demo mode and what's left before release
- [Monday checklist](docs/MONDAY.md): wiring, bench test, flashing, mounting and calibration
- [Firmware](treadmile/firmware), built with PlatformIO
- [Bluetooth protocol](treadmile/PROTOCOL.md)

## Building it

You need Xcode (I use 27) and iOS 17 or later, plus watchOS 10 or later for the Watch app. There are no packages to install.

To try it in the simulator, open `Runs.xcodeproj`, run it, and tap "Try sample runs".

To run it on your phone, first create `Local.xcconfig` next to `Config.xcconfig`:

```
DEVELOPMENT_TEAM = ABCDE12345
PRODUCT_BUNDLE_IDENTIFIER = com.yourname.runs
```

It's in `.gitignore`, so your team ID won't get committed.

The layout, stats, privacy and treadmill math code is in `Runs/Core` and has tests that run without Xcode:

```sh
swiftc -O -swift-version 5 Runs/Core/*.swift Checks/main.swift -o /tmp/runs-check && /tmp/runs-check
```

Notes on how the rest of the code is laid out are in [`CLAUDE.md`](CLAUDE.md).

## Not done yet

Activity rings, charts, training load, and comparing a run with similar older ones. There's a longer list in [`docs/SPEC.md`](docs/SPEC.md).

## License

[MIT](LICENSE). The runs in the screenshots are made up. Their routes, and the sample routes in the app, use street data © OpenStreetMap contributors ([ODbL](https://opendatacommons.org/licenses/odbl/)). The maps are Apple's.
