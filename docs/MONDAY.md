# Monday, January 4: parts day

## Before Monday (no parts needed)

- [ ] Build the app in Xcode and fix any errors. **The treadmill code for the iPhone has not been compiled yet**;
      only its math has been tested.
- [ ] Install PlatformIO (the VS Code extension, or `pip install platformio`), then build and test the firmware:

```bash
cd treadmill-sensor/firmware && pio test -e native && pio run -e atom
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
| **G22** | yellow | **S** (signal) |

- [ ] Go by the labels printed on your sensor board; clones differ.
- [ ] **Never use the ATOM's 5V pin.** The sensor's output follows its supply, and 5 V on G22 can damage the board.
- [ ] One wire is 20 cm. If you need more, plug a second one's male end into the first one's female end.

## 2. Flash it

```bash
cd treadmill-sensor/firmware && pio run -e atom -t upload && pio device monitor
```

You should see `Ready. 160 mm per pulse.` and a blinking blue light. If no serial port appears, try another
cable, then M5Stack's USB driver.

| Light | Meaning |
|---|---|
| blinking blue / steady blue | waiting for a phone / phone connected |
| white flash | pulse from the sensor |
| green | belt moving |
| amber | stopped partway through a run |
| purple | pretending |
| red | refused to pretend, because a real run is waiting |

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
- [ ] Hold the button again to go back to the real sensor.
- [ ] Real test: wave the magnet for a minute, wait a few seconds, tap **Finish and save**. Check the run in the
      Health app, then delete it (swipe the row under Saved).

## 5. Mount it

> **Safety:** unplug the treadmill and take out the safety key before removing any cover. There's mains voltage
> under the motor hood, and capacitors can hold it for a few minutes. Don't touch the motor board.

- [ ] Stick the magnet to the **end** of the front roller, or its side face, clear of the belt. Epoxy, or
      strong tape wrapped over it: it mustn't fly off.
- [ ] Fix the sensor so its marked face is a few mm from the magnet as it passes.
- [ ] Route the wires away from the belt, roller, drive belt and motor. Tape them down.
- [ ] Turn the belt by hand: exactly **one** flash per roller turn.
- [ ] Refit the cover and put the ATOM somewhere outside it if you can.

## 6. Calibrate (Runs, Settings, Treadmill sensor)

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

- [ ] With a Watch: start **Indoor Run** on it, run, stop the belt, **end the Watch workout**, wait a minute for
      it to reach the phone, then **Finish and save**. With the setting at "Unless my Watch already did", Runs
      shows the Watch's run with the sensor's distance, and writes no second workout.
- [ ] Without a Watch: run, stop the belt, **Finish and save**. Runs writes an indoor run to Health.
- [ ] Compare with the treadmill's display, and check the card in Runs.
