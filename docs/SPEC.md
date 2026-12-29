# Personal Fitness App: What I Want

A fitness app for my own iPhone. It keeps what I like about Apple's Fitness app and goes further, so I don't need to open Apple's app anymore.

This describes features only. How to build it is open.

## Basics

- iOS only.
- Personal app, running locally on my phone.
- Uses my Apple Health data.
- Insights come from plain calculations. AI isn't needed.

## Rings and stats

- Show my activity rings.
- Show my stats and charts, nicer looking than Apple's.

## Share images

This should be beautiful, and it's a big part of the app.

- The route map is in the image.
- I choose which stats appear.
- I set up the type of image I want once, and every run after that uses it. I don't want to redo it each time.
- The look is consistent across runs: same fonts, colors and feel. Only the placement changes.

### Dynamic layout

The layout adapts to the shape of the route. I say what I want shown, and the app works out where it goes.

- Stats go in the empty areas, clear of the route.
- Example: if the route hugs the bottom, the stats move to the top.
- Margins adjust to the route and to what's being placed.
- However many stats I pick, the numbers should be laid out beautifully.

### Smart border

The image has a border that makes room for the route. Think of how a good text underline skips the tail of a "g" or "y" instead of cutting through it.

- Where the route comes near an edge, the border breaks or fades there.
- Everywhere else, the border continues as normal.
- It should look deliberate, with the route and frame fitting together.

## Comparisons

Show how I'm doing against my past self:

- Compared to last time, last week and last year.
- Pace, including grade adjusted pace (GAP), so hills are accounted for.
- Hills: for example, "you ran more hills this year than last year."
- Weight: for example, "you weigh more than last time but you're only a little slower, so you may actually be fitter."

## Running measures

| Measure | What it tells me |
|---|---|
| Grade adjusted pace | My effort-equivalent pace once hills are accounted for |
| Aerobic decoupling | How much heart rate drifts relative to pace between the first and second half of a run. Less drift suggests better endurance; under about 5% is a common benchmark for steady runs |
| Efficiency | Speed relative to heart rate. A rising trend over months suggests I'm getting fitter |
| Training load | How hard each run was, and how my recent load compares with my longer-term average. Flags big jumps and drop-offs |
| Cadence and stride length | How the two combine to produce my speed, and how that changes over time |
| VO2 max | The trend in Apple's estimate, shown alongside everything else |

## The full picture

The measures matter most in combination. The app should put them together and say what they mean in plain words, for example:

> You're three pounds heavier, but your efficiency is up and your heart rate drifted less. You're likely fitter.

It should compare similar runs, and only draw a conclusion when the data supports it.
