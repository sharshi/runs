#include <string.h>
#include <unity.h>
#include "TreadmillCore.h"

using namespace treadmill;

static Session s;
void setUp() { s.reset(); s.setCircumference(2000); s.setNextId(7); }
void tearDown() {}

/// Pulses every `every` ms from `from` to `to`, both included.
static void belt(uint64_t from, uint64_t to, uint64_t every) {
  for (uint64_t t = from; t <= to; t += every) s.pulse(t);
}

void filterCountsOnePulsePerPass() {
  PulseFilter f(100, 4000);
  TEST_ASSERT_FALSE(f.edge(true, 1000));
  TEST_ASSERT_TRUE(f.edge(false, 3000));
  TEST_ASSERT_FALSE(f.edge(false, 3001));   // no change of level
  TEST_ASSERT_FALSE(f.edge(true, 20000));   // a spike
  TEST_ASSERT_FALSE(f.edge(false, 20050));
  TEST_ASSERT_FALSE(f.edge(true, 5000 + 20000));
  TEST_ASSERT_TRUE(f.edge(false, 27000));
  TEST_ASSERT_FALSE(f.edge(true, 27100));   // bounce right after
  TEST_ASSERT_FALSE(f.edge(false, 27400));
}

void aNudgeDoesNotStartARun() {
  s.pulse(1000); s.pulse(1500);
  s.pulse(9000);
  TEST_ASSERT_FALSE(s.active());
  s.pulse(9500); s.pulse(10000);
  TEST_ASSERT_TRUE(s.active());
  TEST_ASSERT_EQUAL(3, s.revolutions());
  TEST_ASSERT_EQUAL(1000, s.elapsedMs(10000));
  TEST_ASSERT_EQUAL(7, s.id());
}

void distanceSpeedAndStops() {
  belt(1000, 61000, 100);  // 200 mm each 100 ms is 2 m/s
  TEST_ASSERT_EQUAL(601, s.revolutions());
  TEST_ASSERT_DOUBLE_WITHIN(0.001, 120.2, s.meters());
  TEST_ASSERT_DOUBLE_WITHIN(0.01, 2.0, s.speed(61000));
  TEST_ASSERT_DOUBLE_WITHIN(0.01, 0.4, s.speed(61500));  // overdue
  TEST_ASSERT_TRUE(s.moving(63999));
  TEST_ASSERT_FALSE(s.moving(64000));
  TEST_ASSERT_EQUAL_DOUBLE(0, s.speed(64000));
  belt(121000, 181000, 100);
  TEST_ASSERT_EQUAL(120000, s.movingMs());
  TEST_ASSERT_EQUAL(180000, s.elapsedMs(181000));
  TEST_ASSERT_EQUAL(19, s.bucketCount());
  TEST_ASSERT_EQUAL(100, s.bucket(0));
  TEST_ASSERT_EQUAL(0, s.bucket(8));
  uint32_t sum = 0;
  for (uint16_t i = 0; i < s.bucketCount(); i++) sum += s.bucket(i);
  TEST_ASSERT_EQUAL(s.revolutions(), sum);
}

void aLongRestStartsANewRun() {
  belt(1000, 2000, 100);
  uint64_t later = 2000 + kNewSessionAfterMs;
  belt(later, later + 200, 100);
  TEST_ASSERT_EQUAL(8, s.id());
  TEST_ASSERT_EQUAL(3, s.revolutions());
}

void circumferenceIsLimited() {
  s.setCircumference(50);
  TEST_ASSERT_EQUAL(2000, s.circumference());
  s.setCircumference(1503);
  TEST_ASSERT_EQUAL(1503, s.circumference());
}

// The same bytes are decoded by the app's checks in Checks/main.swift.
void packets() {
  belt(1000, 61000, 100);
  uint8_t out[20];
  const uint8_t status[] = {1, 3, 7, 0, 0x59, 2, 0, 0, 0xD0, 0x07, 0x54, 0xEC, 0, 0, 0xF4, 1, 0, 0, 60, 0};
  TEST_ASSERT_EQUAL(20, encodeStatus(s, 61500, false, out));
  TEST_ASSERT_EQUAL_UINT8_ARRAY(status, out, 20);
  const uint8_t log[] = {7, 0, 5, 0, 7, 0, 100, 0, 1, 0};
  TEST_ASSERT_EQUAL(10, encodeLog(s, 5, out));
  TEST_ASSERT_EQUAL_UINT8_ARRAY(log, out, 10);
  TEST_ASSERT_EQUAL(8, encodeRsc(s, 61000, out));
  const uint8_t rsc[] = {0x02, 0x00, 0x02, 0, 0xB2, 0x04, 0, 0};
  TEST_ASSERT_EQUAL_UINT8_ARRAY(rsc, out, 8);
  TEST_ASSERT_EQUAL(9, encodeFtms(s, 61000, out));
  const uint8_t ftms[] = {0x04, 0x04, 0xD0, 0x02, 120, 0, 0, 60, 0};
  TEST_ASSERT_EQUAL_UINT8_ARRAY(ftms, out, 9);
}

void commands() {
  const uint8_t set[] = {1, 0xA0, 0}, bad[] = {9, 0, 0};
  TEST_ASSERT_TRUE(parseCommand(set, 3).kind == CommandKind::circumference);
  TEST_ASSERT_EQUAL(160, parseCommand(set, 3).value);
  TEST_ASSERT_TRUE(parseCommand(set, 2).kind == CommandKind::none);
  TEST_ASSERT_TRUE(parseCommand(bad, 3).kind == CommandKind::none);
}

int main() {
  UNITY_BEGIN();
  RUN_TEST(filterCountsOnePulsePerPass);
  RUN_TEST(aNudgeDoesNotStartARun);
  RUN_TEST(distanceSpeedAndStops);
  RUN_TEST(aLongRestStartsANewRun);
  RUN_TEST(circumferenceIsLimited);
  RUN_TEST(packets);
  RUN_TEST(commands);
  return UNITY_END();
}
