class_name AndroidNetClient
extends Node

signal hosts_updated(hosts: Array)
signal state_changed(state: String, detail: String)
signal telemetry_received(telem: Dictionary)
signal ping_updated(ms: int)

const DISCOVERY_PORT := 47777
const CONTROL_PORT := 47778
const TELEMETRY_PORT := 47779
const PREFS := "user://controller_prefs.json"

var discovered_hosts: Dictionary = {}
var state := "DISCONNECTED"
var prefs: Dictionary = {"last_ip": "", "last_pair_id": "", "device_id": ""}
var control_provider: Callable
var device_name := "Android"
var _beacon := PacketPeerUDP.new()
var _tx := PacketPeerUDP.new()
var _telem := PacketPeerUDP.new()
var _ip := ""
var _port := CONTROL_PORT
var _pair := ""
var _seq := 0
var _disc_t := 0.0
var _ctrl_t := 0.0
var _ping_t := 0.0
var _pair_t := 0.0
var _wait := 0.0
var _silence := 0.0

func _ready() -> void:
	if FileAccess.file_exists(PREFS):
		var d = JSON.parse_string(FileAccess.get_file_as_string(PREFS))
		if d is Dictionary:
			prefs.merge(d, true)
	if str(prefs.device_id) == "":
		prefs.device_id = Crypto.new().generate_random_bytes(8).hex_encode()
		_save()
	var e1 := _beacon.bind(DISCOVERY_PORT)
	var e2 := _telem.bind(TELEMETRY_PORT)
	_tx.bind(0)
	_tx.set_broadcast_enabled(true)
	if e1 != OK or e2 != OK:
		_set_state.call_deferred("ERROR", "Port UDP dipakai aplikasi lain")

func _save() -> void:
	var f := FileAccess.open(PREFS, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(prefs))

# --- ADAPTER PROTOKOL: samakan dengan NetProtocol / TelemetryPacket (Akun 2) ---
func _encode(d: Dictionary) -> PackedByteArray:
	return JSON.stringify(d).to_utf8_buffer()

func _decode(b: PackedByteArray) -> Dictionary:
	var j := JSON.new()
	if j.parse(b.get_string_from_utf8()) == OK and j.data is Dictionary:
		return j.data
	return {}
# -------------------------------------------------------------------------------

func _send(type: String, extra: Dictionary = {}, ip: String = "", port: int = 0) -> void:
	var d := {"type": type, "pair_id": _pair, "device_id": prefs.device_id, "device_name": device_name}
	d.merge(extra, true)
	_tx.set_dest_address(ip if ip != "" else _ip, port if port > 0 else _port)
	_tx.put_packet(_encode(d))

func scan() -> void:
	_send("DISCOVER", {}, "255.255.255.255", DISCOVERY_PORT)
	if str(prefs.last_ip) != "":
		_send("DISCOVER", {}, str(prefs.last_ip), DISCOVERY_PORT)

func connect_to(ip: String, pair_id: String, port: int = CONTROL_PORT) -> void:
	if pair_id.length() != 6 or not pair_id.is_valid_int():
		_set_state("ERROR", "ID PC harus 6 digit")
		return
	if ip == "" and discovered_hosts.has(pair_id):
		ip = discovered_hosts[pair_id].ip
		port = discovered_hosts[pair_id].port_ctrl
	if not ip.is_valid_ip_address():
		_set_state("ERROR", "IP laptop belum ditemukan, isi manual")
		return
	_ip = ip
	_port = port
	_pair = pair_id
	_wait = 0.0
	_pair_t = 0.0
	_set_state("PAIRING_WAITING", "Menunggu klik Percayai di Laptop...")

func drop(detail: String = "Terputus") -> void:
	if state == "CONNECTED" or state == "PAIRING_WAITING":
		_send("BYE")
	_set_state("DISCONNECTED", detail)

func send_action(action: String) -> void:
	if state != "CONNECTED":
		return
	_seq += 1
	var id := _seq
	for i in 3: # ulang untuk UDP loss; PC cukup dedup lewat action_id
		_send("ACTION", {"action": action, "action_id": id})

func _set_state(s: String, detail: String) -> void:
	state = s
	state_changed.emit(s, detail)

func _physics_process(delta: float) -> void:
	for peer in [_beacon, _tx, _telem]:
		while peer.get_available_packet_count() > 0:
			var bytes: PackedByteArray = peer.get_packet()
			_handle(_decode(bytes), peer.get_packet_ip())
	_disc_t -= delta
	if _disc_t <= 0.0:
		_disc_t = 1.5
		if state != "CONNECTED":
			scan()
		var now := Time.get_ticks_msec()
		for k in discovered_hosts.keys():
			if now - int(discovered_hosts[k].last_seen) > 6000:
				discovered_hosts.erase(k)
		hosts_updated.emit(discovered_hosts.values())
	if state == "PAIRING_WAITING":
		_wait += delta
		_pair_t -= delta
		if _pair_t <= 0.0:
			_pair_t = 1.5
			_send("PAIR_REQ")
		if _wait > 30.0:
			_set_state("ERROR", "Waktu pairing habis")
	elif state == "CONNECTED":
		_silence += delta
		_ctrl_t += delta
		_ping_t -= delta
		if _ctrl_t >= 0.019 and control_provider.is_valid():
			_ctrl_t = 0.0
			_seq += 1
			var c: Dictionary = control_provider.call()
			c["seq"] = _seq
			_send("CTRL", c)
		if _ping_t <= 0.0:
			_ping_t = 1.0
			_send("PING", {"t": Time.get_ticks_msec()})
		if _silence > 4.0:
			drop("Koneksi ke PC hilang")

func _handle(d: Dictionary, from: String) -> void:
	var type := str(d.get("type", ""))
	var pid := str(d.get("pair_id", ""))
	if type == "BEACON" and pid != "":
		discovered_hosts[pid] = {"pair_id": pid, "host": str(d.get("host", "PC")), "ip": from,
			"port_ctrl": int(d.get("port_ctrl", CONTROL_PORT)), "last_seen": Time.get_ticks_msec()}
		hosts_updated.emit(discovered_hosts.values())
		return
	if from != _ip:
		return
	if type == "PAIR_ACCEPT" and state == "PAIRING_WAITING":
		_silence = 0.0
		prefs.last_ip = _ip
		prefs.last_pair_id = _pair
		_save()
		_set_state("CONNECTED", "Terhubung ke " + _ip)
	elif type == "PAIR_DENY":
		_set_state("DENIED", "Ditolak oleh PC")
	elif state == "CONNECTED":
		if type == "BYE":
			_set_state("DISCONNECTED", "PC memutus koneksi")
		elif type == "PONG":
			_silence = 0.0
			ping_updated.emit(Time.get_ticks_msec() - int(d.get("t", 0)))
		elif type == "TEL":
			_silence = 0.0
			telemetry_received.emit(d)
