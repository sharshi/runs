// Everything about measuring the belt that doesn't need the board, so it can be tested on a computer.
// The bytes sent over Bluetooth are described in ../../../PROTOCOL.md.
#pragma once
#include <stddef.h>
#include <stdint.h>

namespace treadmill {

// Belt travel per pulse, in tenths of a millimeter.
constexpr uint16_t kDefaultCircumference = 1600;   // about a 2 inch roller; calibrate from the app
constexpr uint16_t kMinCircumference = 100, kMaxCircumference = 20000;
constexpr uint32_t kStopAfterMs = 3000;            // no pulse for this long: the belt has stopped
constexpr uint32_t kNewSessionAfterMs = 30 * 60 * 1000;
constexpr uint8_t kPulsesToStart = 3;              // one nudge of the roller doesn't start a run
constexpr uint32_t kBucketMs = 10000;
constexpr uint16_t kBuckets = 2160;                // six hours of 10 second counts
constexpr uint8_t kBucketsPerChunk = 7;            // fits the smallest Bluetooth packet

/// Turns the sensor's output changes into one pulse per magnet pass, ignoring noise.
class PulseFilter {
public:
  explicit PulseFilter(uint32_t minLowUs = 100, uint32_t minIntervalUs = 4000)
      : minLowUs_(minLowUs), minIntervalUs_(minIntervalUs) {}
  /// `low` is true while the magnet is at the sensor. Returns true when a pass completes.
  bool edge(bool low, uint64_t us);

private:
  uint32_t minLowUs_, minIntervalUs_;
  uint64_t fellAt_ = 0, lastPulse_ = 0;
  bool low_ = false, any_ = false;
};

/// One run: from the first movement until it's reset, or until the belt starts again after a long rest.
class Session {
public:
  void setCircumference(uint16_t tenthsOfMm);
  uint16_t circumference() const { return travel_; }
  /// The number given to the next session, so the phone can tell sessions apart.
  void setNextId(uint16_t id) { nextId_ = id; }
  uint16_t nextId() const { return nextId_; }

  void pulse(uint64_t ms);
  void reset();

  bool active() const { return active_; }
  uint16_t id() const { return id_; }
  uint32_t revolutions() const { return revolutions_; }
  double meters() const { return revolutions_ * (travel_ / 10000.0); }
  bool moving(uint64_t ms) const { return active_ && ms - last_ < kStopAfterMs; }
  double speed(uint64_t ms) const;  // meters per second
  uint32_t elapsedMs(uint64_t ms) const { return active_ ? uint32_t(ms - start_) : 0; }
  uint32_t idleMs(uint64_t ms) const { return active_ ? uint32_t(ms - last_) : 0; }
  uint32_t movingMs() const { return movingMs_; }
  uint16_t bucketCount() const { return active_ ? used_ : 0; }
  uint16_t bucket(uint16_t i) const { return i < used_ ? buckets_[i] : 0; }

private:
  void count(uint64_t ms);
  uint16_t travel_ = kDefaultCircumference, id_ = 0, nextId_ = 1, used_ = 0;
  bool active_ = false;
  uint64_t start_ = 0, last_ = 0;
  uint32_t revolutions_ = 0, movingMs_ = 0;
  uint16_t buckets_[kBuckets] = {};
  uint64_t pending_[kPulsesToStart] = {};
  uint8_t pendingCount_ = 0;
  uint64_t recent_[8] = {};
  uint8_t recentCount_ = 0, recentNext_ = 0;
};

// Packets. Each returns the number of bytes written. All are little-endian.
size_t encodeStatus(const Session&, uint64_t ms, bool simulated, uint8_t out[20]);
size_t encodeLog(const Session&, uint16_t from, uint8_t out[20]);
size_t encodeRsc(const Session&, uint64_t ms, uint8_t out[8]);    // Running Speed and Cadence, 0x2A53
size_t encodeFtms(const Session&, uint64_t ms, uint8_t out[9]);   // Fitness Machine treadmill data, 0x2ACD

enum class CommandKind : uint8_t { none, circumference, reset, log };
struct Command { CommandKind kind; uint16_t value; };
Command parseCommand(const uint8_t* data, size_t length);

}  // namespace treadmill
