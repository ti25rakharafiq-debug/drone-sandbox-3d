class_name ArduinoFirmwareProfiles
extends RefCounted
## Profil firmware edukatif. Sketsa adalah PSEUDO-CODE untuk belajar di sandbox,
## bukan firmware siap flash ke drone sungguhan.

const PROFILES: Dictionary = {
	"ARDUINO_NANO_PID_BASIC": {
		"name": "Arduino Nano PID Dasar",
		"board": "arduino_nano_mpu6050",
		"loop_hz": 250,
		"modes": ["ANGLE", "ACRO"],
		"pinout": {"motor_rr": "D3", "motor_fr": "D9", "motor_rl": "D10", "motor_fl": "D11", "rx_serial": "D0", "imu_sda": "A4", "imu_scl": "A5", "imu_int": "D2", "vbat_sense": "A0", "payload": "D5"},
		"sketch": """// PSEUDO-CODE edukatif: loop 250 Hz
#include <Wire.h>
const unsigned long LOOP_US = 4000;
unsigned long lastLoop = 0;

void setup() {
  Wire.begin();
  imuInit();            // MPU6050 alamat 0x68
  gyroCalibrate(2000);  // drone harus diam
  escInit(3, 9, 10, 11);
}

void loop() {
  if (micros() - lastLoop < LOOP_US) return;
  lastLoop = micros();
  readReceiver();
  readIMU();
  float r = pid(rollSet,  gyroRoll,  ROLL);
  float p = pid(pitchSet, gyroPitch, PITCH);
  float y = pid(yawSet,   gyroYaw,   YAW);
  if (!armed || failsafe) { stopMotors(); return; }
  mixQuadX(throttle, r, p, y);
}
""",
	},
	"ESP32_WIFI_STABILIZED": {
		"name": "ESP32 WiFi Stabil",
		"board": "esp32_wifi_fc",
		"loop_hz": 500,
		"modes": ["ANGLE"],
		"pinout": {"motor_rr": "GPIO12", "motor_fr": "GPIO13", "motor_rl": "GPIO14", "motor_fl": "GPIO15", "imu_sda": "GPIO21", "imu_scl": "GPIO22", "rx_serial": "GPIO16", "payload": "GPIO17", "vbat_sense": "GPIO34"},
		"sketch": """// PSEUDO-CODE edukatif: kontrol lewat WiFi UDP
#include <WiFi.h>
#include <WiFiUdp.h>
WiFiUDP udp;
unsigned long lastPacket = 0;

void setup() {
  WiFi.softAP("DroneSandbox");
  udp.begin(4210);
  imuInit();
  motorPwmInit();
}

void loop() {
  if (readCommand(udp)) lastPacket = millis();
  if (millis() - lastPacket > 500) { landSlowly(); return; }
  stabilizeAngle(cmdRoll, cmdPitch, cmdYawRate);
  waitNextLoop(2000);  // 500 Hz
}
""",
	},
	"BETAFLIGHT_ACRO_FREESTYLE": {
		"name": "Gaya Betaflight Acro",
		"board": "stm32_f722_pro",
		"loop_hz": 8000,
		"modes": ["ACRO", "ANGLE", "HORIZON"],
		"pinout": {"motor_rr": "M1", "motor_fr": "M2", "motor_rl": "M3", "motor_fl": "M4", "rx_uart": "RX2", "vtx_uart": "TX1"},
		"sketch": """// PSEUDO-CODE edukatif: kontrol rate (acro)
void controlLoop() {
  gyro = lowpass(readGyro(), GYRO_CUTOFF);
  set  = applyRates(rcInput, maxRateDeg, expo);
  out  = pid(set - gyro, gyro);   // D dari gyro, bukan error
  mixer(throttle, out);
  airmodeClamp();
  dshotWrite(motor);
}
""",
	},
	"CINEMATIC_SMOOTH_GPS": {
		"name": "Sinematik Halus + GPS",
		"board": "smart_gps_fc_pro_oa",
		"loop_hz": 4000,
		"modes": ["POSITION_HOLD", "CINE", "RTH"],
		"pinout": {"motor_rr": "M1", "motor_fr": "M2", "motor_rl": "M3", "motor_fl": "M4", "camera": "CAM", "gimbal": "GIMBAL"},
		"sketch": """// PSEUDO-CODE edukatif: hold posisi + kembali ke rumah
void navLoop() {
  pos = fuse(gps, baro, opticalFlow, imu);
  if (signalLost || batteryLow) mode = RTH;
  if (mode == RTH) target = climbThenReturn(homePoint, 30.0);
  else target = integrateSticks(target, smooth(rcInput));
  if (obstacleAhead()) target = brake(pos);
  attitudeControl(positionPID(target, pos));
}
""",
	},
	"HEAVY_LIFT_CARGO": {
		"name": "Heavy-Lift Kargo",
		"board": "stm32_h743_beast",
		"loop_hz": 2000,
		"modes": ["ANGLE", "POSITION_HOLD", "RTH"],
		"pinout": {"motor_1": "M1", "motor_2": "M2", "motor_3": "M3", "motor_4": "M4", "motor_5": "M5", "motor_6": "M6", "payload": "AUX1", "can_high": "CAN_H", "can_low": "CAN_L"},
		"sketch": """// PSEUDO-CODE edukatif: respons lembut untuk massa besar
void controlLoop() {
  limitTilt(25);
  slewLimit(setpoint, MAX_ACCEL);
  out = pid(setpoint - gyro, gyro);
  mixHexa(throttle, out);        // 4 motor untuk quad
  if (anyMotorAtMax()) reduceYawFirst();
  if (batteryLow()) autoLand();
}
""",
	},
}


static func get_profile_ids() -> Array:
	return PROFILES.keys()


static func get_profile(profile_id: String) -> Dictionary:
	if not PROFILES.has(profile_id):
		return {}
	var profile: Dictionary = PROFILES[profile_id].duplicate(true)
	profile["id"] = profile_id
	return profile


static func get_profiles_for_board(fc_id: String) -> Array:
	var out: Array = []
	for profile_id in PROFILES:
		if PROFILES[profile_id]["board"] == fc_id:
			out.append(get_profile(profile_id))
	return out
