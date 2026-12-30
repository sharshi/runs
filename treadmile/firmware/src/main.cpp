// Treadmile, a treadmill speed and distance sensor: M5Stack ATOM Lite + KY-003 Hall sensor on G22.
// Wiring and flashing: ../../../docs/MONDAY.md. Bluetooth packets: ../../PROTOCOL.md.
#include <Arduino.h>
#include <NimBLEDevice.h>
#include <Preferences.h>
#include <esp_timer.h>
#include "TreadmillCore.h"

using namespace treadmill;

constexpr int kSensorPin = 22, kButtonPin = 39, kLedPin = 27;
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

static uint64_t nowMs() { return esp_timer_get_time() / 1000; }

class ControlCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* c) override {
    NimBLEAttValue v = c->getValue();
    Command command = parseCommand(v.data(), v.size());
    if (command.kind != CommandKind::none) xQueueSend(commands, &command, 0);
  }
};

class ServerCallbacks : public NimBLEServerCallbacks {
  // Keep advertising, so a second device can listen too.
  void onConnect(NimBLEServer*) override { NimBLEDevice::startAdvertising(); }
  void onDisconnect(NimBLEServer*) override { NimBLEDevice::startAdvertising(); }
};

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

  NimBLEAdvertisementData ad, more;
  ad.setFlags(0x06);
  ad.setCompleteServices16({NimBLEUUID((uint16_t)0x1814), NimBLEUUID((uint16_t)0x1826)});
  ad.setServiceData(NimBLEUUID((uint16_t)0x1826), std::string("\x01\x01\x00", 3));  // available; a treadmill
  ad.setName("Treadmile");
  more.setCompleteServices(NimBLEUUID(SERVICE_UUID));
  NimBLEAdvertising* advertising = NimBLEDevice::getAdvertising();
  advertising->setAdvertisementData(ad);
  advertising->setScanResponseData(more);
  advertising->start();
}

static void addPulse(uint64_t ms) {
  uint16_t before = session.nextId();
  session.pulse(ms);
  if (session.nextId() != before) prefs.putUShort("next", session.nextId());
}

static void handleCommands() {
  Command c;
  while (xQueueReceive(commands, &c, 0)) {
    switch (c.kind) {
      case CommandKind::circumference:
        session.setCircumference(c.value);
        prefs.putUShort("travel", session.circumference());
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
  static bool done = false;
  bool down = digitalRead(kButtonPin) == LOW;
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

void setup() {
  Serial.begin(115200);
  prefs.begin("treadmill");
  session.setCircumference(prefs.getUShort("travel", kDefaultCircumference));
  session.setNextId(prefs.getUShort("next", 1));
  commands = xQueueCreate(8, sizeof(Command));
  pinMode(kSensorPin, INPUT_PULLUP);
  pinMode(kButtonPin, INPUT);
  attachInterrupt(digitalPinToInterrupt(kSensorPin), onEdge, CHANGE);
  setupBluetooth();
  Serial.printf("Treadmile ready. %.1f mm per pulse.\n", session.circumference() / 10.0);
}

void loop() {
  static uint64_t flashUntil = 0, sentAt = 0;
  while (edgeTail != edgeHead) {
    Edge e = {edges[edgeTail].us, edges[edgeTail].low};
    edgeTail = (edgeTail + 1) % kEdges;
    if (!filter.edge(e.low, e.us)) continue;
    flashUntil = nowMs() + 40;
    Serial.printf("Pulse %lu\n", (unsigned long)++realPulses);
    if (!simulating) addPulse(e.us / 1000);
  }

  uint64_t ms = nowMs();
  handleButton(ms);
  simulate(ms);
  handleCommands();
  showStatus(ms, flashUntil);

  if (ms - sentAt >= 1000) {
    sentAt = ms;
    uint8_t packet[20];
    size_t n = encodeStatus(session, ms, simulating, packet);
    statusChar->setValue(packet, n); statusChar->notify();
    n = encodeRsc(session, ms, packet);
    rscChar->setValue(packet, n); rscChar->notify();
    n = encodeFtms(session, ms, packet);
    ftmsChar->setValue(packet, n); ftmsChar->notify();
  }
  delay(1);
}
