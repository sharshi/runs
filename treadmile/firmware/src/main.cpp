// Treadmile, a speed and distance sensor for a treadmill, bike or rower: M5Stack ATOM Lite + KY-003 Hall sensor on G33.
// Wiring and flashing: ../../../docs/MONDAY.md. Bluetooth packets: ../../PROTOCOL.md.
#include <Arduino.h>
#include <NimBLEDevice.h>
#include <Preferences.h>
#include <driver/rtc_io.h>
#include <esp_sleep.h>
#include <esp_timer.h>
#include <sys/time.h>
#include "TreadmillCore.h"

using namespace treadmill;

// The sensor has to be on an RTC pin to wake the board from deep sleep. G22 isn't one; G33 is.
constexpr gpio_num_t kSensorPin = GPIO_NUM_33, kButtonPin = GPIO_NUM_39;
constexpr int kLedPin = 27;

// What a board is until the app says otherwise. See the bike and rower builds in platformio.ini.
#ifndef TREADMILE_PROFILE
#define TREADMILE_PROFILE 0
#endif
constexpr double kSimSpeeds[] = {1.4, 2.7, 4.0};  // walk, jog, run (m/s)

#define SERVICE_UUID "7a1e0001-5c1d-4b8e-9f2a-3d6c2b9a7e10"
#define STATUS_UUID  "7a1e0002-5c1d-4b8e-9f2a-3d6c2b9a7e10"
#define CONTROL_UUID "7a1e0003-5c1d-4b8e-9f2a-3d6c2b9a7e10"
#define LOG_UUID     "7a1e0004-5c1d-4b8e-9f2a-3d6c2b9a7e10"

// Sensor edges, passed from the interrupt to the loop.
struct Edge { uint64_t us; bool low; };
constexpr int kEdges = 64;
static volatile Edge edges[kEdges];
static volatile int edgeHead = 0, edgeTail = 0;

static void IRAM_ATTR onEdge() {
  int next = (edgeHead + 1) % kEdges;
  if (next == edgeTail) return;
  edges[edgeHead].us = esp_timer_get_time();
  edges[edgeHead].low = digitalRead(kSensorPin) == LOW;
  edgeHead = next;
}

static Session session;
static PulseFilter filter;
static Preferences prefs;
static bool simulating = false;
static int simSpeed = 1;
static uint32_t realPulses = 0;

// Commands arrive on the Bluetooth task and are carried out in the loop.
static QueueHandle_t commands;

static NimBLECharacteristic *statusChar, *logChar, *rscChar, *ftmsChar;

static Profile profile = Profile::treadmill;
static IdleTimer idleTimer;
static volatile bool goingToSleep = false;
static volatile bool phoneConnected = false;

// Time since power on, carried through deep sleep by the RTC clock. The RTC is less exact than the main
// clock, so it only fills in the time spent asleep.
static uint64_t clockOffsetMs = 0;
static uint64_t nowMs() { return esp_timer_get_time() / 1000 + clockOffsetMs; }

// Deep sleep loses ordinary memory, so an unsaved session waits here. Cleared by a reset or power cut.
constexpr uint32_t kKept = 0x54524D31;
RTC_DATA_ATTR static uint32_t keptMark = 0;
RTC_DATA_ATTR static uint32_t keptSize = 0;
RTC_DATA_ATTR static uint8_t keptSession[sizeof(Session)];

class ControlCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* c) override {
    NimBLEAttValue v = c->getValue();
    Command command = parseCommand(v.data(), v.size());
    if (command.kind != CommandKind::none) xQueueSend(commands, &command, 0);
  }
};

class ServerCallbacks : public NimBLEServerCallbacks {
  // Keep advertising, so a second device can listen too.
  void onConnect(NimBLEServer*) override { phoneConnected = true; NimBLEDevice::startAdvertising(); }
  void onDisconnect(NimBLEServer*) override { if (!goingToSleep) NimBLEDevice::startAdvertising(); }
};

// The name says what the unit is on. Only a treadmill unit offers the standard running services.
static void advertise() {
  NimBLEAdvertising* advertising = NimBLEDevice::getAdvertising();
  advertising->stop();
  NimBLEAdvertisementData ad, more;
  ad.setFlags(0x06);
  if (profile == Profile::treadmill) {
    ad.setCompleteServices16({NimBLEUUID((uint16_t)0x1814), NimBLEUUID((uint16_t)0x1826)});
    ad.setServiceData(NimBLEUUID((uint16_t)0x1826), std::string("\x01\x01\x00", 3));  // available; a treadmill
  }
  ad.setName(profileName(profile));
  more.setCompleteServices(NimBLEUUID(SERVICE_UUID));
  advertising->setAdvertisementData(ad);
  advertising->setScanResponseData(more);
  advertising->start();
}

static void setupBluetooth() {
  NimBLEDevice::init("Treadmile");
  NimBLEServer* server = NimBLEDevice::createServer();
  server->setCallbacks(new ServerCallbacks());

  NimBLEService* custom = server->createService(SERVICE_UUID);
  statusChar = custom->createCharacteristic(STATUS_UUID, NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::NOTIFY);
  logChar = custom->createCharacteristic(LOG_UUID, NIMBLE_PROPERTY::NOTIFY);
  custom->createCharacteristic(CONTROL_UUID, NIMBLE_PROPERTY::WRITE)->setCallbacks(new ControlCallbacks());
  custom->start();

  NimBLEService* rsc = server->createService(NimBLEUUID((uint16_t)0x1814));
  rscChar = rsc->createCharacteristic(NimBLEUUID((uint16_t)0x2A53), NIMBLE_PROPERTY::NOTIFY);
  const uint8_t rscFeature[] = {0x02, 0x00};  // total distance
  rsc->createCharacteristic(NimBLEUUID((uint16_t)0x2A54), NIMBLE_PROPERTY::READ)->setValue(rscFeature, sizeof rscFeature);
  rsc->start();

  NimBLEService* ftms = server->createService(NimBLEUUID((uint16_t)0x1826));
  ftmsChar = ftms->createCharacteristic(NimBLEUUID((uint16_t)0x2ACD), NIMBLE_PROPERTY::NOTIFY);
  const uint8_t ftmsFeature[] = {0x04, 0x10, 0, 0, 0, 0, 0, 0};  // total distance, elapsed time
  ftms->createCharacteristic(NimBLEUUID((uint16_t)0x2ACC), NIMBLE_PROPERTY::READ)->setValue(ftmsFeature, sizeof ftmsFeature);
  ftms->start();

  advertise();
}

// Each profile keeps its own calibration and sleep time.
static const char* key(const char* name) {
  static char out[12];
  snprintf(out, sizeof out, "%s%u", name, unsigned(profile));
  return out;
}

static void loadProfile() {
  session.setCircumference(prefs.getUShort(key("travel"), defaultCircumference(profile)));
  idleTimer.setMinutes(prefs.getUChar(key("sleep"), defaultSleepMinutes(profile)));
}

static void addPulse(uint64_t ms) {
  idleTimer.activity(ms);
  uint16_t before = session.nextId();
  session.pulse(ms);
  if (session.nextId() != before) prefs.putUShort("next", session.nextId());
}

static void handleCommands() {
  Command c;
  while (xQueueReceive(commands, &c, 0)) {
    idleTimer.activity(nowMs());
    switch (c.kind) {
      case CommandKind::circumference:
        session.setCircumference(c.value);
        prefs.putUShort(key("travel"), session.circumference());
        break;
      case CommandKind::profile:
        if (c.value >= kProfiles || c.value == uint16_t(profile)) break;
        profile = Profile(c.value);
        prefs.putUChar("profile", uint8_t(profile));
        session.reset();  // pulses from one machine mean nothing on another
        loadProfile();
        advertise();
        break;
      case CommandKind::sleep:
        if (c.value <= 255 && idleTimer.setMinutes(uint8_t(c.value))) prefs.putUChar(key("sleep"), idleTimer.minutes());
        break;
      case CommandKind::reset:  // only the session the phone has saved
        if (session.active() && session.id() == c.value) session.reset();
        break;
      case CommandKind::log: {
        uint8_t packet[20];
        size_t n = encodeLog(session, c.value, packet);
        logChar->setValue(packet, n);
        logChar->notify();
        break;
      }
      case CommandKind::none: break;
    }
  }
}

// Hold the button for 1.5 s to start or stop pretending. While pretending, a click changes speed.
// Pretend runs are marked as such and never mixed with a real one.
static void handleButton(uint64_t ms) {
  static uint64_t downAt = 0;
  static bool done = false, first = true;
  bool down = digitalRead(kButtonPin) == LOW;
  // A press that woke the board does nothing else, however long it's held.
  if (first) { first = false; if (down) { downAt = ms; done = true; return; } }
  if (down) idleTimer.activity(ms);
  if (down && !downAt) { downAt = ms; done = false; }
  if (down && !done && ms - downAt >= 1500) {
    done = true;
    if (simulating || !session.active()) {
      simulating = !simulating;
      session.reset();
      Serial.println(simulating ? "Pretending" : "Listening to the sensor");
    } else {
      Serial.println("A real run is waiting. Save it in the app, or unplug the board, first.");
      neopixelWrite(kLedPin, 40, 0, 0);
      delay(600);
    }
  }
  if (!down && downAt) {
    if (!done && simulating && ms - downAt > 30) {
      simSpeed = (simSpeed + 1) % 3;
      Serial.printf("Pretend speed %.1f m/s\n", kSimSpeeds[simSpeed]);
    }
    downAt = 0;
  }
}

static void simulate(uint64_t ms) {
  static double next = 0;
  if (!simulating) { next = 0; return; }
  double interval = session.circumference() / 10.0 / kSimSpeeds[simSpeed];  // ms
  if (next == 0 || ms - next > 1000) next = ms;
  while (next <= ms) { addPulse(uint64_t(next)); next += interval; }
}

// White flash: pulse. Green: belt moving. Amber: stopped mid-run. Blue: ready (blinking until a phone connects).
// Purple: pretending.
static void showStatus(uint64_t ms, uint64_t flashUntil) {
  uint8_t r = 0, g = 0, b = 0;
  bool connected = NimBLEDevice::getServer()->getConnectedCount() > 0;
  if (ms < flashUntil) r = g = b = 30;
  else if (simulating) { r = 18; b = 25; }
  else if (session.moving(ms)) g = 25;
  else if (session.active()) { r = 25; g = 12; }
  else if (connected || (ms / 500) % 2) b = 25;
  static uint32_t shown = 0xFFFFFFFF;
  uint32_t color = uint32_t(r) << 16 | uint32_t(g) << 8 | b;
  if (color != shown) { neopixelWrite(kLedPin, r, g, b); shown = color; }
}

// Sleeps until the belt or flywheel moves, or the button is pressed. Waking starts from `setup` again.
static void sleepNow() {
  Serial.println("Idle. Sleeping until the wheel moves or the button is pressed.");
  Serial.flush();
  goingToSleep = true;
  NimBLEDevice::stopAdvertising();
  NimBLEDevice::deinit(true);
  neopixelWrite(kLedPin, 0, 0, 0);
  delay(5);  // let the LED take the data before the pin goes quiet
  detachInterrupt(digitalPinToInterrupt(kSensorPin));

  memcpy(keptSession, &session, sizeof session);
  keptSize = sizeof session;
  keptMark = kKept;

  // A magnet can come to rest at the sensor, so wake on whichever level it isn't at now.
  bool magnetThere = digitalRead(kSensorPin) == LOW;
  rtc_gpio_pullup_en(kSensorPin);
  rtc_gpio_pulldown_dis(kSensorPin);
  esp_sleep_enable_ext1_wakeup(1ULL << kSensorPin, magnetThere ? ESP_EXT1_WAKEUP_ANY_HIGH : ESP_EXT1_WAKEUP_ALL_LOW);
  esp_sleep_enable_ext0_wakeup(kButtonPin, 0);
  esp_deep_sleep_start();
}

void setup() {
  Serial.begin(115200);
  prefs.begin("treadmill");
  // Hand the wake pins back to the ordinary GPIO system.
  rtc_gpio_deinit(kSensorPin);
  rtc_gpio_deinit(kButtonPin);
  struct timeval since;
  gettimeofday(&since, nullptr);
  uint64_t rtcMs = uint64_t(since.tv_sec) * 1000 + since.tv_usec / 1000, upMs = esp_timer_get_time() / 1000;
  clockOffsetMs = rtcMs > upMs ? rtcMs - upMs : 0;

  uint8_t stored = prefs.getUChar("profile", TREADMILE_PROFILE);
  profile = stored < kProfiles ? Profile(stored) : Profile::treadmill;
  esp_sleep_wakeup_cause_t woke = esp_sleep_get_wakeup_cause();
  if ((woke == ESP_SLEEP_WAKEUP_EXT0 || woke == ESP_SLEEP_WAKEUP_EXT1) && keptMark == kKept && keptSize == sizeof session) {
    memcpy(&session, keptSession, sizeof session);
  }
  keptMark = 0;
  session.setNextId(prefs.getUShort("next", 1));
  loadProfile();
  idleTimer.activity(nowMs());
  commands = xQueueCreate(8, sizeof(Command));
  pinMode(kSensorPin, INPUT_PULLUP);
  pinMode(kButtonPin, INPUT);
  attachInterrupt(digitalPinToInterrupt(kSensorPin), onEdge, CHANGE);
  setupBluetooth();
  Serial.printf("%s ready. %.1f mm per pulse, sleep after %u min (0 = never).\n", profileName(profile),
                session.circumference() / 10.0, idleTimer.minutes());
}

void loop() {
  static uint64_t flashUntil = 0, sentAt = 0;
  while (edgeTail != edgeHead) {
    Edge e = {edges[edgeTail].us, edges[edgeTail].low};
    edgeTail = (edgeTail + 1) % kEdges;
    if (!filter.edge(e.low, e.us)) continue;
    flashUntil = nowMs() + 40;
    Serial.printf("Pulse %lu\n", (unsigned long)++realPulses);
    if (!simulating) addPulse(e.us / 1000 + clockOffsetMs);
  }

  uint64_t ms = nowMs();
  handleButton(ms);
  simulate(ms);
  handleCommands();
  showStatus(ms, flashUntil);
  if (phoneConnected) { phoneConnected = false; idleTimer.activity(ms); }
  // Not while the button is down, which would wake it again at once.
  if (idleTimer.expired(ms) && digitalRead(kButtonPin) == HIGH) sleepNow();

  if (ms - sentAt >= 1000) {
    sentAt = ms;
    uint8_t packet[20];
    UnitState unit;
    unit.simulated = simulating; unit.profile = profile; unit.sleepChoice = idleTimer.choice();
    size_t n = encodeStatus(session, ms, unit, packet);
    statusChar->setValue(packet, n); statusChar->notify();
    if (profile == Profile::treadmill) {
      n = encodeRsc(session, ms, packet);
      rscChar->setValue(packet, n); rscChar->notify();
      n = encodeFtms(session, ms, packet);
      ftmsChar->setValue(packet, n); ftmsChar->notify();
    }
  }
  delay(1);
}
