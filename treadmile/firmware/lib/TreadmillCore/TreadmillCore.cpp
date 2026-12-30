#include "TreadmillCore.h"
#include <string.h>

namespace treadmill {

const char* profileName(Profile p) {
  switch (p) {
    case Profile::bike: return "Treadmile Bike";
    case Profile::rower: return "Treadmile Rower";
    default: return "Treadmile";
  }
}

uint16_t defaultCircumference(Profile p) {
  switch (p) {
    case Profile::bike: return 6000;
    case Profile::rower: return 5000;
    default: return kDefaultCircumference;
  }
}

uint8_t defaultSleepMinutes(Profile p) { return p == Profile::treadmill ? 0 : 5; }

bool IdleTimer::setMinutes(uint8_t minutes) {
  for (uint8_t i = 0; i < kSleepChoiceCount; i++) {
    if (kSleepChoices[i] == minutes) { choice_ = i; return true; }
  }
  return false;
}

bool IdleTimer::expired(uint64_t ms) const {
  return choice_ != 0 && ms >= last_ && ms - last_ >= uint64_t(minutes()) * 60000;
}

bool PulseFilter::edge(bool low, uint64_t us) {
  if (low == low_) return false;  // a repeated level means an edge was too short to see
  low_ = low;
  if (low) { fellAt_ = us; return false; }
  if (us - fellAt_ < minLowUs_) return false;
  if (any_ && us - lastPulse_ < minIntervalUs_) return false;
  any_ = true;
  lastPulse_ = us;
  return true;
}

void Session::setCircumference(uint16_t tenths) {
  if (tenths >= kMinCircumference && tenths <= kMaxCircumference) travel_ = tenths;
}

void Session::reset() {
  active_ = false;
  revolutions_ = 0; movingMs_ = 0; used_ = 0;
  pendingCount_ = 0; recentCount_ = 0; recentNext_ = 0;
  memset(buckets_, 0, sizeof buckets_);
}

void Session::pulse(uint64_t ms) {
  if (active_ && ms - last_ >= kNewSessionAfterMs) reset();
  if (!active_) {
    if (pendingCount_ && ms - pending_[pendingCount_ - 1] >= kStopAfterMs) pendingCount_ = 0;
    pending_[pendingCount_++] = ms;
    if (pendingCount_ < kPulsesToStart) return;
    active_ = true;
    id_ = nextId_++;
    start_ = last_ = pending_[0];
    for (uint8_t i = 0; i < pendingCount_; i++) count(pending_[i]);
    pendingCount_ = 0;
    return;
  }
  count(ms);
}

void Session::count(uint64_t ms) {
  if (ms - last_ < kStopAfterMs) movingMs_ += uint32_t(ms - last_);
  else recentCount_ = 0;  // speed starts over after a stop
  last_ = ms;
  revolutions_++;
  uint64_t i = (ms - start_) / kBucketMs;
  if (i < kBuckets) {
    if (buckets_[i] < UINT16_MAX) buckets_[i]++;
    if (i + 1 > used_) used_ = uint16_t(i + 1);
  }
  recent_[recentNext_] = ms;
  recentNext_ = (recentNext_ + 1) % 8;
  if (recentCount_ < 8) recentCount_++;
}

double Session::speed(uint64_t ms) const {
  if (!moving(ms) || recentCount_ < 2) return 0;
  uint64_t oldest = recent_[(recentNext_ + 8 - recentCount_) % 8];
  if (last_ == oldest) return 0;
  double between = double(last_ - oldest) / (recentCount_ - 1);
  // Once a pulse is overdue, the belt can only be going slower than that.
  double since = double(ms - last_);
  return travel_ / 10.0 / (since > between ? since : between);  // mm per ms is m/s
}

namespace {
struct Writer {
  uint8_t* out;
  size_t n;
  explicit Writer(uint8_t* to) : out(to), n(0) {}
  void u8(uint32_t v) { out[n++] = uint8_t(v); }
  void u16(uint32_t v) { u8(v); u8(v >> 8); }
  void u24(uint32_t v) { u16(v); u8(v >> 16); }
  void u32(uint32_t v) { u16(v); u16(v >> 16); }
};
uint16_t clamp16(double v) { return v > 65535 ? 65535 : v < 0 ? 0 : uint16_t(v + 0.5); }
}

size_t encodeStatus(const Session& s, uint64_t ms, const UnitState& unit, uint8_t out[20]) {
  Writer w{out};
  w.u8(1);
  w.u8((s.moving(ms) ? 1 : 0) | (s.active() ? 2 : 0) | (unit.simulated ? 4 : 0)
       | uint8_t(unit.profile) << 3 | (unit.sleepChoice & 7) << 5);
  w.u16(s.active() ? s.id() : 0);
  w.u32(s.revolutions());
  w.u16(s.circumference());
  w.u32(s.elapsedMs(ms));
  w.u32(s.idleMs(ms));
  w.u16(clamp16(s.movingMs() / 1000.0));
  return w.n;
}

size_t encodeLog(const Session& s, uint16_t from, uint8_t out[20]) {
  Writer w{out};
  uint16_t total = s.bucketCount();
  w.u16(s.active() ? s.id() : 0);
  w.u16(from);
  w.u16(total);
  for (uint32_t i = from; i < total && i < uint32_t(from) + kBucketsPerChunk; i++) w.u16(s.bucket(uint16_t(i)));
  return w.n;
}

size_t encodeRsc(const Session& s, uint64_t ms, uint8_t out[8]) {
  Writer w{out};
  double speed = s.speed(ms);
  w.u8(0x02 | (speed > 2.0 ? 0x04 : 0));       // has total distance; running rather than walking
  w.u16(clamp16(speed * 256));
  w.u8(0);                                     // cadence: the belt can't tell
  w.u32(uint32_t(s.meters() * 10 + 0.5));      // decimeters
  return w.n;
}

size_t encodeFtms(const Session& s, uint64_t ms, uint8_t out[9]) {
  Writer w{out};
  w.u16(0x0404);                               // total distance and elapsed time follow the speed
  w.u16(clamp16(s.speed(ms) * 360));           // 0.01 km/h
  w.u24(uint32_t(s.meters() + 0.5));
  w.u16(clamp16(s.elapsedMs(ms) / 1000.0));
  return w.n;
}

Command parseCommand(const uint8_t* d, size_t length) {
  if (length != 3) return {CommandKind::none, 0};
  uint16_t value = uint16_t(d[1] | d[2] << 8);
  switch (d[0]) {
    case 1: return {CommandKind::circumference, value};
    case 2: return {CommandKind::reset, value};
    case 3: return {CommandKind::log, value};
    case 4: return {CommandKind::profile, value};
    case 5: return {CommandKind::sleep, value};
    default: return {CommandKind::none, 0};
  }
}

}  // namespace treadmill
