<img src="docs/images/icon.png" width="80" alt="Treadmile app icon">

# Treadmile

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

## Building it

You need Xcode (I use 27) and iOS 17 or later. There are no packages to install.

To try it in the simulator, open `Runs.xcodeproj`, run it, and tap "Try sample runs".

To run it on your phone, first create `Local.xcconfig` next to `Config.xcconfig`:

```
DEVELOPMENT_TEAM = ABCDE12345
PRODUCT_BUNDLE_IDENTIFIER = com.yourname.runs
```

It's in `.gitignore`, so your team ID won't get committed.

The layout, stats and privacy code is in `Runs/Core` and has tests that run without Xcode:

```sh
swiftc -O -swift-version 5 Runs/Core/*.swift Checks/main.swift -o /tmp/runs-check && /tmp/runs-check
```

Notes on how the rest of the code is laid out are in [`CLAUDE.md`](CLAUDE.md).

## Not done yet

Activity rings, charts, training load, and comparing a run with similar older ones. There's a longer list in [`docs/SPEC.md`](docs/SPEC.md).

## License

[MIT](LICENSE). The runs in the screenshots are made up. Their routes, and the sample routes in the app, use street data © OpenStreetMap contributors ([ODbL](https://opendatacommons.org/licenses/odbl/)). The maps are Apple's.
