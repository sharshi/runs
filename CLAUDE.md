# Runs

Personal running app for one iPhone. The full feature list is in `docs/SPEC.md`; read it before planning new work.

## Working on it

- iOS 17+, SwiftUI, Swift 5 mode, no third-party packages. Open `Runs.xcodeproj` (built with Xcode 27).
- The `Runs/` folder is a synchronized group: new files in it join the app automatically. Don't edit `project.pbxproj` to add them.
- Treadmile is behind a flag that's off for version 1.0 (`TREADMILE`, set by `Treadmile.xcconfig`; include it from `Local.xcconfig`). Gate new iPhone treadmill code with `#if TREADMILE`, and build both ways. Rollout: `docs/TREADMILL-FEATURE-PLAN.md`.
- Build check: `xcodebuild -project Runs.xcodeproj -scheme Runs -destination 'generic/platform=iOS Simulator' build`
- Logic check (Mac or Linux, no Xcode needed), run from the repo root:
  `swiftc -O -swift-version 5 Runs/Core/*.swift Checks/main.swift -o /tmp/runs-check && /tmp/runs-check`
- Run the logic check after touching `Runs/Core`. Keep UIKit, MapKit and HealthKit out of `Runs/Core` so it keeps working.
- The simulator only has sample runs (tap Try sample runs). Real runs need the phone.

## Where things are

- `Runs/Core/LayoutEngine.swift`: places the route and stats, and cuts the smart border.
- `Runs/Core/IndoorArt.swift`: the heart rate line or track laps drawn for runs with no GPS. Laid out like a route.
- `Runs/Core/ImageStyle.swift`: every visual option, the starter looks, and shuffle.
- `Runs/Core/RunMath.swift`: grade adjusted pace, heart rate drift, climb, and the home circle.
- `Runs/Health`: Apple Health import, saved looks, privacy settings.
- `Runs/Health/RunWatcher.swift`: Health wakes the app for a new run, it posts a notification, and a tap opens the run in a random look. The picture is drawn on tap, because Health can't be read while the phone is locked.
- `Runs/Image/Cards.swift`: which look each card on the wall gets, saved cards, and `Backfill`, which gets every old run ready in the background. `Runs/Health/RunFiles.swift` saves each run's data. Both have a version number in the folder name: raise it when the drawing or the math changes.
- `Runs/Image/ShareImage.swift`: draws the picture over an Apple Maps snapshot.
- `Runs/Image/Glass.swift`: optional glass behind the stats, drawn pixel by pixel, because iOS's own glass can't be saved into a picture. `ImageStyle.backing` picks outline, glass, fade or none.
- `Runs/Views/WallView.swift`: the grid, with the month at the top. `RunView.swift`: one run, full screen, with the option trays from `Trays.swift`. `Controls.swift`: dials, switches and other shared controls.
- `Runs/Views/FilmView.swift`: the film button on the wall. Recap or heat map, for any month or year. `Runs/Image/Film.swift` has what both share: drawing helpers, and saving a video while it plays.
- `Runs/Core/RecapMath.swift`, `Runs/Image/RecapFilm.swift`: the recap. One plain background and no maps, because cutting between maps was too jarring. In a year, each month's runs draw together. Runs without GPS are drawn as their heart rate line. `RunWatcher.planRecap` sets up the notification for the first of the month.
- `Runs/Core/HeatMath.swift`, `Runs/Image/HeatFilm.swift`: the heat map. It groups runs by city, finds the usual route, and draws the film live while saving it as a video, for any month or year. Nothing is made until a theme is picked and Make the film is tapped. Themes are in `Runs/Image/HeatTheme.swift`, including one built from the current look.
- `Runs/Core/Hidden.swift`: everything kept off the pictures (home circle, painted roads, start and finish) and the one function that cuts a route. `Runs/Views/RoadPainter.swift` is where roads are painted.
- `docs/images`: the README's pictures and GIFs. Make them only from invented runs in the simulator, never from real ones. The wall and banner used a scratch copy with extra invented routes in other cities.
- `treadmile/`: Treadmile, the DIY treadmill sensor. Firmware for an ESP32 that counts the roller, and its Bluetooth protocol. Its math is in `firmware/lib/TreadmillCore`; test with `pio test -e native`. Its packets must match `Runs/Core/TreadmillMath.swift`; both test suites use the same bytes.
- `RunsWatch/`: the Treadmile Watch app. It shares `Core/RunMath.swift`, `Core/TreadmillMath.swift` and `Health/TreadmillSensor.swift` with the iPhone app (a membership exception on the `Runs` folder in `project.pbxproj`), so keep those free of UIKit and HealthKit. New shared files have to be added to that list.
- `Runs/Health/TreadmillSensor.swift` (Bluetooth), `TreadmillStore.swift` (the iPhone's only Health writing), `Runs/Views/TreadmillView.swift` (in Settings). Parts and setup: `README.md`, `docs/MONDAY.md`.
- `Tools/icon.swift`: draws the app icon. Change it there and rerun, not in the PNGs.

## Decisions so far

- The visual design is still being explored. Keep every style choice adjustable in the app; don't lock in one look.
- Stats sit straight on the map with a thin outline in the background color. Nothing that looks like a card goes behind them by default, so boxes stay optional.
- Stats wrap around the route: above and below first, sides when there's room. The route never crosses a stat.
- Settings chooses between a mix of looks and one look (yours) for every run. In the mix, each run has its own look, also when swiping between open runs, and the screen changes color with it. Opening a card makes its look the current one, and Undo goes back.
- The grid is three across, edge to edge, no gaps or captions. Cards show the lead stat and the date.
- The app has no color of its own. An open run takes the card's background, the wall takes the color of the month's newest card (or of your look), and controls are black or white, whichever reads better (`ImageStyle.onGround`, `Chrome`). Don't add an accent color.
- Sample runs never show by themselves. They're a button on the empty screen, and are never mixed with real runs.
- While a slider moves, the card is redrawn on a map that's already loaded (`sketch` in `ShareImage.make`). The exact map follows when it rests, and Share waits for it.
- Apple's Maps logo must stay readable: the border opens around it, and the route and stats keep off (`LayoutOptions.logo`).
- Undo covers every change to a look, and one slider drag is one step.
- Text can match the route color (`matchText`). Shuffled looks keep at least 4.5:1 contrast when it's on.
- To add a style option: a property with a default in `ImageStyle`, its use in `ShareImage`, a control in `Trays.swift`. If it only recolors the picture, add it to `ImageStyle.onlyRecolors` so it updates while dragging. `ImageStyle.decode` fills in defaults, so old saved looks keep loading.
- Insights are plain calculations, not AI, and are shown only when there are enough similar runs.
- The start and finish are hidden by default. The home circle is off-center on purpose, so it doesn't point at the door.
- The automatic circles alone cut too much. Where a run starts or ends on a painted road, only the paint is cut: no trimmed end and no heat map circle there.
- On the heat map, places where many runs start or finish are hidden for every run (`Privacy.busyEnds`), because dozens of trimmed starts would draw a ring around the front door. It follows the Hide start and finish setting. Sample runs skip it.
- Saved runs and cards stay in Caches on the phone and aren't backed up. Changing a privacy setting deletes the saved cards.

- The treadmill sensor keeps the run itself, so the iPhone app needs no background Bluetooth.
- The Watch turns off its own distance estimate, and marks its workout with `TreadmillMath.exactKey`. The iPhone never writes a second workout beside a marked one.
- The sensor signal is on G33, not G22, because deep sleep can only wake on an RTC pin.
- Calibration and sleep time are stored on each unit, per machine (treadmill, bike, rower), never on the phone. Treadmill units don't sleep by default. Only treadmill runs go to Health.
- We don't sell hardware. The app has a build-it-yourself guide (`TreadmillGuideView`, parts and links in `Runs/Core/BuildGuide.swift`).
- Demo runs are kept in the app and never written to Health.
- The product name Treadmile covers the sensor, its Watch app and the README title. The iPhone app is still Runs.
- A Watch workout can't be edited, so its treadmill distance is replaced inside Runs only, and the app's own copy is hidden (`TreadmillMath.match`).

## Known limits

- Apple Maps snapshots can't recolor single streets or hide street names. Tint, wash and saturation apply to the whole map. OpenFreeMap was discussed as a second map source.
- Treadmile hasn't run on real hardware yet. Parts arrive January 4, 2027.
- A sleeping unit still powers the Hall sensor (several mA), and many power banks switch off at that draw.
- The Watch app doesn't pick a workout back up if it crashes mid-run. The sensor still has the distance, so save from the iPhone.
- Heart rate drift is rough: it uses GPS distance and includes the warm-up.

## Not built yet

1. Activity rings
2. Stats and charts
3. Comparisons with last time, last week and last year, using similar runs (starting idea: distance within 15%, similar climb per mile, similar temperature)
4. Training load; trends for efficiency, cadence, stride length and VO2 max
5. Weight, logged about weekly: compare trends, and skip it when there's no recent reading
6. Plain-words insights that combine the above
7. Route film: one run draws itself on its map while the numbers count up, ending on the finished card.
