# Treadmile: Monday, January 4 (parts day)

## Before Monday (no parts needed)

- [ ] **Turn Treadmile on:** add `#include "Treadmile.xcconfig"` to `Local.xcconfig`. It's off otherwise, and
      the app has no treadmill screen. (Remove the line before archiving version 1.0.)
- [ ] After building, try the demo: Settings, Treadmill sensor, **Try a demo run**.
- [ ] Build in Xcode and fix any errors. **The treadmill code for the iPhone and the whole Watch app have not been
      compiled yet**; only their shared math has been tested. The `Runs` scheme builds both (Xcode needs the
      watchOS platform installed).
- [ ] Put it on your iPhone, then the Watch: turn on Developer Mode on the Watch (Settings, Privacy &
      Security), and run the `RunsWatch` scheme on it. It shows up as **Treadmile**. Allow Health and Bluetooth.
- [ ] Install PlatformIO (the VS Code extension, or `pip install platformio`), then build and test the firmware:

```bash
cd treadmile/firmware && pio test -e native && pio run -e atom
```

- [ ] Find a **USB-C data cable** and a USB power supply for the ATOM Lite. They aren't in the order.
      A charge-only cable won't flash it. Use a wall charger or power bank, not the treadmill's USB port,
      which may cut power and lose the run.
- [ ] Look for an existing magnet on the front roller (treadmill **unplugged**; see the safety note below).
- [ ] If there isn't one, consider ordering a small neodymium disc magnet (about 8 × 3 mm). The bendy roll
      magnet is weak and is striped with alternating poles, so it may give no pulse, or several per turn.

## 1. Wire it (board unplugged)

The wires are male-to-female: **male end into the ATOM Lite's socket, female end onto the sensor's pin**.

| ATOM Lite | Wire (suggested color) | KY-003 |
|---|---|---|
| **3V3** | red | **VCC** (`+`, usually the middle pin) |
| **GND** | black | **GND** (`−`) |
| **G33** | yellow | **S** (signal) |

- [ ] Go by the labels printed on your sensor board; clones differ.
- [ ] **Never use the ATOM's 5V pin.** The sensor's output follows its supply, and 5 V on G33 can damage the board.
- [ ] One wire is 20 cm. If you need more, plug a second one's male end into the first one's female end.

## 2. Flash it

```bash
cd treadmile/firmware && pio run -e atom -t upload && pio device monitor
```

You should see `Treadmile ready. 160.0 mm per pulse, sleep after 0 min (0 = never).` and a blinking blue light. If no serial port appears, try another
cable, then M5Stack's USB driver.

| Light | Meaning |
|---|---|
| blinking blue / steady blue | waiting for a phone / phone connected |
| white flash | pulse from the sensor |
| green | belt moving |
| amber | stopped partway through a run |
| purple | pretending |
| red | refused to pretend, because a real run is waiting |
| off | asleep (only with sleep turned on), or no power |

## 3. Bench test the sensor at 3.3 V, before mounting

The A3144 chip's datasheet asks for 4.5 V or more, although this module is sold as 3.3–5 V. Most work at
3.3 V, but test yours, and a spare or two.

- [ ] Wave a magnet past the black sensor. It only senses one pole: if nothing happens, flip the magnet.
- [ ] Each pass gives one white flash, one `Pulse N` line, and usually the sensor board's own light.
- [ ] Do 50 passes and check the count says 50 more.
- [ ] Note the largest gap that still works. Mount closer than that.

If none of the six works reliably, don't move it to 5 V. Get a Hall switch rated for 3.3 V (DRV5023 or A3213),
or power it from 5 V only with a voltage divider on S.

## 4. Try the whole path without the treadmill

- [ ] Hold the ATOM's button for 1.5 s (purple). It now pretends the belt is moving; click to change speed.
- [ ] On the iPhone: Runs, Settings, Treadmill sensor. Allow Bluetooth. Watch the distance climb.
- [ ] After 30 seconds or so, tap **End pretend run**. It should report a distance. This tests fetching the run
      from the sensor. Pretend runs are never saved or written to Health.
- [ ] On the Watch: open Treadmile, wait for the green dot, tap **Start**. Heart rate, pace and distance should
      move. Tap **Stop**: it says no workout was saved, because the run was pretend.
- [ ] Hold the button again to go back to the real sensor.
- [ ] Real Watch test: tap **Start**, wave the magnet for two minutes, stop, tap **Stop**. Health should show
      exactly one Indoor Run, with distance and heart rate. Walk out of Bluetooth range partway through another
      one while still waving (or unpair and return): the distance should catch up.
- [ ] Real iPhone test: wave the magnet for a minute, wait a few seconds, tap **Finish and save**. Check the run in the
      Health app, then delete it (swipe the row under Saved).

## Optional: sleep, and a bike or rower unit

- [ ] In Runs, Settings, Treadmill sensor, set **Sleep when idle** to 1 minute. Leave the magnet alone: the light
      goes out and the app loses the sensor.
- [ ] Wave the magnet: it should reappear within a few seconds. Sleep again, and wake it with the button.
- [ ] Sleep it with the magnet held right at the sensor, then take the magnet away. It should still wake.
- [ ] Pedal or wave long enough to count a distance, let it sleep, wake it: the count should still be there.
- [ ] Set the treadmill unit back to **Never**.
- [ ] For a bike or rower, flash with `pio run -e bike -t upload` (or `-e rower`), and in the app choose it under
      **Connect to**. A board that's been set up before keeps its stored machine: change it under
      **This unit is on a**. Then calibrate by known distance; the starting figures are placeholders.
- [ ] On battery, check that the power bank is still on after 30 minutes of the unit sleeping. If it isn't, it
      can't wake: use a bank with an always-on mode.

## 5. Mount it

> **Safety:** unplug the treadmill and take out the safety key before removing any cover. There's mains voltage
> under the motor hood, and capacitors can hold it for a few minutes. Don't touch the motor board.

- [ ] Stick the magnet to the **end** of the front roller, or its side face, clear of the belt. Epoxy, or
      strong tape wrapped over it: it mustn't fly off.
- [ ] Fix the sensor so its marked face is a few mm from the magnet as it passes.
- [ ] Route the wires away from the belt, roller, drive belt and motor. Tape them down.
- [ ] Turn the belt by hand: exactly **one** flash per roller turn.
- [ ] Refit the cover and put the ATOM somewhere outside it if you can.

## 6. Calibrate the treadmill (Runs, Settings, Treadmill sensor)

**Belt laps (best):**

- [ ] Measure the belt's full loop (mark it, and advance it by hand, measuring as you go).
- [ ] Put a tape mark on the belt. Start the treadmill slowly, then tap **Start counting** as the mark passes
      a fixed point.
- [ ] Count at least 10 passes (20 is better), stop on the mark, enter the belt length and the count, and tap
      **Use this**.

**Known distance (quicker):** walk at least half a mile and enter what the treadmill shows. This is only as
good as the treadmill's own figure.

- [ ] Check: calibrate, then count another 10 laps. The distance should be within 1% of 10 × the belt length.

## 7. First run

**With the Watch (the usual way)**

- [ ] Open Treadmile on the Watch, check the green dot, tap **Start**, then start the belt.
- [ ] Stop the belt, wait a few seconds, tap **Stop**. Don't also start Apple's Workout app.
- [ ] Check Health and Fitness: one Indoor Run, with heart rate, distance and your rings. Then check the card in Runs.

If the sensor is out of reach when you tap Stop, the workout saves with what it had. Use **Finish and save** on
the iPhone: Runs then shows the full distance on that same workout, without writing another.

**Without a Watch**

- [ ] Run, stop the belt, then on the iPhone: **Finish and save**. Runs writes an indoor run to Health.

**Either way:** compare with the treadmill's display.
