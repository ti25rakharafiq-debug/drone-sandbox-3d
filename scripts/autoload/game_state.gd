extends Node
## Autoload "GameState": state global yang dibagi antar modul.
## Lihat docs/SHARED_CONTRACT.md.

const MODE_WORKBENCH: String = "workbench"
const MODE_FLIGHT: String = "flight"
const MODE_ANDROID: String = "android_controller"
const VALID_MODES: Array[String] = [MODE_WORKBENCH, MODE_FLIGHT, MODE_ANDROID]
const SPAWN_ZONES: Array[String] = ["city", "forest", "military", "lake", "desert"]

const DISCOVERY_PORT: int = 47777
const CONTROL_PORT: int = 47778
const TELEMETRY_PORT: int = 47779
const MAGIC: String = "DRNSBX1"
const PROTOCOL_VER: int = 1

const TRUSTED_DEVICES_PATH: String = "user://trusted_devices.json"
const ZONE_ALIASES: Dictionary = {
	"kota": "city",
	"hutan": "forest",
	"militer": "military",
	"danau": "lake",
	"gurun": "desert",
}
const PC_NET_SERVER_PATH: String = "res://scripts/net/pc_net_server.gd"
const DRONE_SPECS_PATH: String = "res://scripts/shared/drone_specs.gd"

var active_mode: String = MODE_WORKBENCH
var active_drone_config: Dictionary = {}
var drone_config: Dictionary:
	get:
		return active_drone_config
	set(value):
		active_drone_config = _sanitize(value)
var selected_spawn_zone: String = "city"
var active_zone: String:
	get:
		return selected_spawn_zone
	set(value):
		selected_spawn_zone = normalize_zone(value, selected_spawn_zone)
var score: int = 0
var kills: int = 0
var force_android_ui: bool = false
var is_armed: bool = false
var session_pair_code: String = ""
## device_id -> {"device_name": String, "ip": String, "trusted_at": int}
var trusted_devices: Dictionary = {}
var last_control_input: Dictionary = {
	"throttle": 0.0,
	"yaw": 0.0,
	"pitch": 0.0,
	"roll": 0.0,
	"arm": false,
	"mode": "ANGLE",
	"trigger_payload": false,
	"cam_next": false,
	"respawn": false,
	"rth": false,
	"source": "keyboard",
}
var last_telemetry: Dictionary = {}
var sandbox_stats: Dictionary = {
	"kills_tank": 0,
	"kills_vehicle": 0,
	"kills_building": 0,
	"kills_npc": 0,
	"crashes": 0,
}
var world_seed: int = 0
var android_connected: bool = false
var android_device_name: String = ""
var android_ip: String = ""
var auto_accept_pairing: bool = true


func _ready() -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	world_seed = int(rng.randi() & 0x7FFFFFFF)
	generate_pair_code()
	_load_trusted_devices()
	EventBus.mode_changed.connect(_on_mode_changed)
	EventBus.mode_change_requested.connect(set_mode)
	EventBus.drone_config_changed.connect(_on_drone_config_changed)
	EventBus.flight_spawn_requested.connect(_on_flight_spawn_requested)
	EventBus.controller_input_updated.connect(_on_controller_input_updated)
	EventBus.telemetry_updated.connect(_on_telemetry_updated)
	EventBus.android_connection_changed.connect(_on_android_connection_changed)
	EventBus.pairing_status_changed.connect(_on_pairing_status_changed)


func set_mode(new_mode: String) -> void:
	if new_mode == "android":
		new_mode = MODE_ANDROID
	if not VALID_MODES.has(new_mode):
		push_warning("GameState.set_mode: mode tidak dikenal '%s'" % new_mode)
		return
	if new_mode != MODE_ANDROID:
		force_android_ui = false
	if new_mode == active_mode:
		return
	active_mode = new_mode
	EventBus.mode_changed.emit(new_mode)


func set_drone_config(config: Dictionary) -> void:
	active_drone_config = _sanitize(config)
	EventBus.drone_config_changed.emit(active_drone_config.duplicate(true))


func get_drone_config() -> Dictionary:
	return active_drone_config.duplicate(true)


## Menerima ID resmi maupun alias lama; nilai tak dikenal mempertahankan fallback.
func normalize_zone(zone: String, fallback: String = "city") -> String:
	var key: String = zone.strip_edges().to_lower()
	key = str(ZONE_ALIASES.get(key, key))
	return key if SPAWN_ZONES.has(key) else fallback


func get_default_drone_config() -> Dictionary:
	if not ResourceLoader.exists(DRONE_SPECS_PATH):
		return {}
	var specs: GDScript = load(DRONE_SPECS_PATH) as GDScript
	if specs == null:
		return {}
	var methods: Dictionary = {}
	for info: Dictionary in specs.get_script_method_list():
		methods[info["name"]] = info
	for method: String in ["get_default_config", "default_config", "get_default_drone_config", "make_default_config"]:
		if not methods.has(method):
			continue
		var info: Dictionary = methods[method]
		var required: int = info["args"].size() - info["default_args"].size()
		if required == 0 and int(info["flags"]) & METHOD_FLAG_STATIC:
			var result: Variant = specs.call(method)
			if result is Dictionary:
				return result.duplicate(true)
	if methods.has("sanitize_config"):
		var clean: Variant = specs.call("sanitize_config", {})
		if clean is Dictionary:
			return clean.duplicate(true)
	return {}


func set_auto_accept_pairing(enabled: bool) -> void:
	auto_accept_pairing = enabled
	if not ResourceLoader.exists(PC_NET_SERVER_PATH):
		return
	var server: GDScript = load(PC_NET_SERVER_PATH) as GDScript
	if server != null and server.can_instantiate():
		server.set("auto_accept", enabled)


func _on_android_connection_changed(connected: bool, label: String, _pair_code: String) -> void:
	android_connected = connected
	if not connected:
		android_device_name = ""
		android_ip = ""
	elif not label.is_empty():
		android_device_name = label


func _on_pairing_status_changed(connected: bool, device_name: String, ip: String) -> void:
	android_connected = connected
	android_device_name = device_name if connected else ""
	android_ip = ip if connected else ""


## entity_type: "tank", "vehicle"/"car"/"motorcycle", "building",
## "npc"/"animal"/"wildlife"/"fish", atau "crash".
func record_kill(entity_type: String, points: int = 0, _pos: Vector3 = Vector3.ZERO, _source_type: String = "") -> void:
	var key: String = ""
	match entity_type.to_lower():
		"tank":
			key = "kills_tank"
		"vehicle", "car", "motorcycle":
			key = "kills_vehicle"
		"building":
			key = "kills_building"
		"npc", "animal", "wildlife", "fish":
			key = "kills_npc"
		"crash":
			key = "crashes"
		_:
			push_warning("GameState.record_kill: tipe tidak dikenal '%s'" % entity_type)
			return
	sandbox_stats[key] = int(sandbox_stats.get(key, 0)) + 1
	if key != "crashes":
		kills += 1
		score += points


func reset_session() -> void:
	reset_stats()
	score = 0
	kills = 0
	is_armed = false


## Hanya config berskema DroneSpecs ("parts") yang disanitasi; skema datar Workbench dibiarkan.
func _sanitize(config: Dictionary) -> Dictionary:
	var raw: Dictionary = config.duplicate(true)
	if not raw.get("parts") is Dictionary:
		return raw
	var offset: Variant = raw.get("battery_offset")
	if offset is Vector3:
		raw["battery_offset"] = [offset.x, offset.y, offset.z]
	var clean: Dictionary = DroneSpecs.sanitize_config(raw)
	clean.merge(raw)
	for k: String in ["parts", "wiring", "tuning"]:
		if raw.get(k) is Dictionary:
			clean[k].merge(raw[k])
	return clean


func reset_stats() -> void:
	for key: String in sandbox_stats.keys():
		sandbox_stats[key] = 0


## Membuat ID pairing 6 digit acak (kriptografis), contoh "048213".
func generate_pair_code() -> String:
	var bytes: PackedByteArray = Crypto.new().generate_random_bytes(4)
	var value: int = (bytes.decode_u32(0) & 0x7FFFFFFF) % 1000000
	session_pair_code = "%06d" % value
	return session_pair_code


func is_device_trusted(device_id: String) -> bool:
	return trusted_devices.has(device_id)


func add_trusted_device(device_id: String, device_name: String, ip: String) -> void:
	if device_id.is_empty():
		return
	trusted_devices[device_id] = {
		"device_name": device_name,
		"ip": ip,
		"trusted_at": int(Time.get_unix_time_from_system()),
	}
	_save_trusted_devices()


func remove_trusted_device(device_id: String) -> void:
	if trusted_devices.erase(device_id):
		_save_trusted_devices()


func _load_trusted_devices() -> void:
	if not FileAccess.file_exists(TRUSTED_DEVICES_PATH):
		return
	var text: String = FileAccess.get_file_as_string(TRUSTED_DEVICES_PATH)
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		trusted_devices = parsed
	else:
		push_warning("GameState: daftar perangkat tepercaya rusak, diabaikan.")


func _save_trusted_devices() -> void:
	var file: FileAccess = FileAccess.open(TRUSTED_DEVICES_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("GameState: gagal menyimpan perangkat tepercaya (%s)" % error_string(FileAccess.get_open_error()))
		return
	file.store_string(JSON.stringify(trusted_devices, "\t"))
	file.close()


func _on_mode_changed(new_mode: String) -> void:
	if VALID_MODES.has(new_mode):
		active_mode = new_mode


func _on_drone_config_changed(config: Dictionary) -> void:
	active_drone_config = _sanitize(config)


func _on_flight_spawn_requested(config: Dictionary, spawn_zone: String) -> void:
	active_drone_config = _sanitize(config)
	if not spawn_zone.is_empty():
		active_zone = spawn_zone


func _on_controller_input_updated(input: Dictionary) -> void:
	for key: String in last_control_input.keys():
		if input.has(key):
			last_control_input[key] = input[key]


func _on_telemetry_updated(telem: Dictionary) -> void:
	last_telemetry = telem.duplicate(false)
