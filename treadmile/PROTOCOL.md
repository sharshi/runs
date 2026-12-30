# What Treadmile says over Bluetooth

The sensor advertises as `Treadmile`. All numbers are little-endian. The firmware writes these packets in
`firmware/lib/TreadmillCore`, and the app reads them in `Runs/Core/TreadmillMath.swift`. Both are tested
against the same bytes.

## Standard services

For other apps. Distance here is for the current session, using the circumference stored on the sensor.

| Service | Characteristic | Contents |
|---|---|---|
| Running Speed and Cadence `0x1814` | Measurement `0x2A53`, notify | speed (1/256 m/s), cadence (always 0, the belt can't tell), total distance (0.1 m) |
| | Feature `0x2A54`, read | total distance |
| Fitness Machine `0x1826` | Treadmill Data `0x2ACD`, notify | speed (0.01 km/h), total distance (m), elapsed time (s) |
| | Feature `0x2ACC`, read | total distance, elapsed time |

This is a small part of each standard: there's no control point, so nothing can drive the treadmill.

## Custom service `7a1e0001-5c1d-4b8e-9f2a-3d6c2b9a7e10`

### Status `7a1e0002-…`, read and notify once a second (20 bytes)

| Bytes | Field |
|---|---|
| 0 | version, 1 |
| 1 | bit 0 belt moving, bit 1 session active, bit 2 pretend |
| 2–3 | session number |
| 4–7 | pulses in this session |
| 8–9 | belt travel per pulse, 0.1 mm |
| 10–13 | ms since the session began |
| 14–17 | ms since the last pulse |
| 18–19 | seconds the belt has been moving |

The board has no clock. The phone dates a session by subtracting these from its own time.

### Control `7a1e0003-…`, write (3 bytes: code, then a 16-bit value)

| Code | Value |
|---|---|
| 1 | set belt travel per pulse in 0.1 mm, 100–20000 (kept through power off) |
| 2 | clear the session with this number, once the phone has saved it |
| 3 | send the log starting at this piece |

### Log `7a1e0004-…`, notify, in reply to code 3

Session number, first piece, total pieces, then up to 7 pulse counts, all 16-bit. Each piece is 10 seconds.
The sensor keeps six hours of them.

## Sessions

- Three pulses less than 3 s apart start one.
- No pulse for 3 s means the belt has stopped. The session stays open.
- It ends when the phone clears it, or when the belt moves again after 30 minutes' rest.
- It's held in memory, so unplugging the board loses it.
