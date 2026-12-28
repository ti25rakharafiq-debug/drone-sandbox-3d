class_name AndroidNetClient
extends Node
## Klien UDP Android. Paket dikirim dengan DUA set kunci (server PC saat ini + NetProtocol).

signal hosts_updated(hosts: Array)
signal state_changed(state: String, detail: String)
signal telemetry_received(telem: Dictionary)
signal ping_updated(ms: int)
signal log_line(text: String)

const MAGIC := "DRNSBX1"
const PROTOCOL_VER := 1
const DISCOVERY_PORT := 47777
const CONTROL_PORT := 47778
const TELEMETRY_PORT := 47779
const MAX_PACKET := 2048
const PREFS := "user://android_last_conn.cfg"
const PAIR_TIMEOUT := 20.0
const PAIR_TIMEOUT_AFTER_WAIT := 30.0
const CTRL_INTERVAL := 0.025 # 40 Hz
const SWEEP_PER_FRAME := 8
const HOST_TTL_MS := 15000
const SOFT_SILENCE := 4.0
const HARD_SILENCE := 15.0
const PONG_MAX_AGE_MS := 5000

var discovered_hosts: Dictionary = {} # ip -> info
var state := "DISCONNECTED"
var last_ip := ""
var last_pair_id := ""
var device_id := ""
var device_name := "Android"
var control_provider: Callable

var _tokens: Dictionary = {}
var _beacon := PacketPeerUDP.new()
var _tx := PacketPeerUDP.new()
var _telem := PacketPeerUDP.new()
var _tel_port := TELEMETRY_PORT
var _ip := ""
var _port := CONTROL_PORT
var _pair := ""
var _token := ""
var _seq := 0
var _ping := -1
var _req_count := 0
var _disc_t := 0.0
var _ctrl_t := 0.0
var _ping_t := 0.0
var _pair_t := 0.0
var _wait := 0.0
var _silence := 0.0
var _got_wait := false
var _sweep: PackedStringArray = PackedStringArray()
var _sweep_i := 0
var _ctrl_logged := 0
var _prev_trg := false
var _prev_rsp := false
var bind_report := ""
var _link_epoch_ms := 0
var _resync_t := 0.0
var _json := JSON.new()


func _ready() -> void:
	_load_prefs()
	var e1 := _beacon.bind(DISCOVERY_PORT, "0.0.0.0")
	if e1 == OK:
		_beacon.set_broadcast_enabled(true)
	var e2 := _tx.bind(0, "0.0.0.0")
	if e2 == OK:
		_tx.set_broadcast_enabled(true)
	var e3 := ERR_UNAVAILABLE
	for p in range(TELEMETRY_PORT, TELEMETRY_PORT + 20):
		e3 = _telem.bind(p, "0.0.0.0")
		if e3 == OK:
			_tel_port = p
			break
	bind_report = "Bind beacon %d: %s | tx: %s | telemetry %d: %s" % [
		DISCOVERY_PORT, _ok(e1), _ok(e2), _tel_port, _ok(e3)]


func _exit_tree() -> void:
	drop("Keluar")
	_beacon.close()
	_tx.close()
	_telem.close()


func _ok(e: Error) -> String:
	return "OK" if e == OK else "BUSY/ERR %d" % e


func _log(text: String) -> void:
	log_line.emit(text)


# ---------- Preferensi ----------

func _load_prefs() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PREFS) == OK:
		last_ip = str(cfg.get_value("last", "ip", ""))
		last_pair_id = str(cfg.get_value("last", "pair_id", ""))
		device_id = str(cfg.get_value("device", "id", ""))
		var saved: Variant = cfg.get_value("device", "tokens", {})
		if saved is Dictionary:
			_tokens = saved
	if device_id.is_empty():
		device_id = Crypto.new().generate_random_bytes(8).hex_encode()
		_save_prefs()


func _save_prefs() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("last", "ip", last_ip)
	cfg.set_value("last", "pair_id", last_pair_id)
	cfg.set_value("device", "id", device_id)
	cfg.set_value("device", "tokens", _tokens)
	cfg.save(PREFS)


# ---------- Info jaringan ----------

func get_interfaces() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for itf: Dictionary in IP.get_local_interfaces():
		var iname := str(itf.get("name", "")).to_lower()
		for a: Variant in itf.get("addresses", []):
			var ip := str(a)
			if ip.contains(":") or ip.begins_with("127.") or ip.begins_with("169.254.") or ip.begins_with("0."):
				continue
			var kind := "LAN"
			if iname.begins_with("ap") or iname.begins_with("swlan") or iname.begins_with("softap") or iname == "wlan1" or ip == "192.168.43.1":
				kind = "Hotspot"
			elif iname.begins_with("wlan") or iname.contains("wi-fi"):
				kind = "Wi-Fi"
			elif iname.begins_with("rmnet") or iname.begins_with("ccmni"):
				kind = "Seluler"
			elif iname.begins_with("tun") or iname.begins_with("ppp"):
				kind = "VPN"
			out.append({"name": iname, "ip": ip, "kind": kind})
	return out


func _lan_prefixes() -> PackedStringArray:
	var out := PackedStringArray()
	for itf in get_interfaces():
		if itf.kind == "Seluler" or itf.kind == "VPN":
			continue
		var p: PackedStringArray = str(itf.ip).split(".")
		var prefix := "%s.%s.%s." % [p[0], p[1], p[2]]
		if not out.has(prefix):
			out.append(prefix)
	return out


# ---------- Kirim ----------

func _send(type: String, extra: Dictionary, ip: String, port: int) -> Error:
	if ip.is_empty() or port <= 0:
		return ERR_INVALID_PARAMETER
	var d := {"m": MAGIC, "v": PROTOCOL_VER, "t": type}
	d.merge(extra, true)
	var e := _tx.set_dest_address(ip, port)
	if e != OK:
		return e
	return _tx.put_packet(JSON.stringify(d).to_utf8_buffer())


func _send_session(type: String, extra: Dictionary = {}) -> Error:
	var d := {"token": _token, "tk": _token}
	d.merge(extra, true)
	return _send(type, d, _ip, _port)


func discover() -> void:
	_send("DISCOVER", {}, "255.255.255.255", DISCOVERY_PORT)
	for prefix in _lan_prefixes():
		_send("DISCOVER", {}, prefix + "255", DISCOVERY_PORT)
	if last_ip.is_valid_ip_address():
		_send("DISCOVER", {}, last_ip, DISCOVERY_PORT)
	for ip: String in discovered_hosts:
		_send("DISCOVER", {}, ip, DISCOVERY_PORT)
	if OS.get_name() != "Android":
		_send("DISCOVER", {}, "127.0.0.1", DISCOVERY_PORT)


func scan() -> void:
	discover()
	_sweep = PackedStringArray()
	for prefix in _lan_prefixes():
		for i in range(1, 255):
			_sweep.append(prefix + str(i))
	_sweep_i = 0
	if _sweep.is_empty():
		_log("Tidak ada IP LAN. Nyalakan Wi-Fi atau Hotspot.")
	else:
		_log("Tx DISCOVER broadcast + sweep %d IP" % _sweep.size())


func connect_to(ip: String, pair_id: String) -> void:
	if pair_id.length() != 6 or not pair_id.is_valid_int():
		_set_state("ERROR", "ID PC harus 6 digit")
		return
	if ip.is_empty():
		for h: Dictionary in discovered_hosts.values():
			if h.pair_id == pair_id:
				ip = h.ip
	if not ip.is_valid_ip_address():
		_set_state("ERROR", "IP laptop belum ditemukan, isi manual")
		return
	_ip = ip
	_port = CONTROL_PORT
	_pair = pair_id
	_token = str(_tokens.get(ip, ""))
	last_ip = ip
	last_pair_id = pair_id
	_save_prefs()
	_start_pairing("Mengirim permintaan ke " + ip + "...")


func _start_pairing(detail: String) -> void:
	_wait = 0.0
	_pair_t = 0.0
	_req_count = 0
	_got_wait = false
	_ping = -1
	_silence = 0.0
	_resync_t = 0.0
	_set_state("PAIRING_WAITING", detail)


func _send_pair_req() -> void:
	_req_count += 1
	var d := {
		"pair_id": _pair,
		"dev_id": device_id,
		"dev_name": device_name,
		"tel_port": _tel_port,
		"token": _token,
	}
	var e2 := _send("PAIR_REQ", d, _ip, CONTROL_PORT)
	var e1: Error = OK
	if _req_count % 2 == 1:
		e1 = _send("PAIR_REQ", d, _ip, DISCOVERY_PORT)
	if _req_count <= 2 or _req_count % 5 == 0:
		_log("Tx PAIR_REQ #%d -> %s (47777 %s, 47778 %s)" % [_req_count, _ip, _ok(e1), _ok(e2)])


func drop(detail: String = "Terputus") -> void:
	if state == "CONNECTED":
		_send_ctrl(true)
	if state == "CONNECTED" or state == "PAIRING_WAITING":
		for i in 3:
			_send_session("UNPAIR")
		_log("Tx UNPAIR: " + detail)
	_set_state("DISCONNECTED", detail)


func _set_state(s: String, detail: String) -> void:
	state = s
	state_changed.emit(s, detail)


func _send_ctrl(neutral: bool = false) -> void:
	var c: Dictionary = {}
	if not neutral and control_provider.is_valid():
		c = control_provider.call()
	var th := float(c.get("throttle", 0.0))
	var yw := float(c.get("yaw", 0.0))
	var pt := float(c.get("pitch", 0.0))
	var rl := float(c.get("roll", 0.0))
	var mode := str(c.get("mode", "ANGLE"))
	var trg := bool(c.get("trigger_payload", false))
	var cam := bool(c.get("cam_next", false))
	var rsp := bool(c.get("respawn", false))
	_seq += 1
	var e := _send_session("CTRL", {
		"seq": _seq, "ping_ms": _ping,
		"throttle": th, "th": th, "yaw": yw, "yw": yw,
		"pitch": pt, "pt": pt, "roll": rl, "rl": rl,
		"arm": bool(c.get("arm", false)), "rth": bool(c.get("rth", false)),
		"mode": mode, "md": mode,
		"trigger_payload": trg, "trg": trg,
		"cam_next": cam, "cam": cam,
		"respawn": rsp, "rsp": rsp,
	})
	# Catat sekali per tekan agar mudah dilacak di log HP.
	if trg and not _prev_trg:
		_log("Tx PAYLOAD seq=%d (%s)" % [_seq, _ok(e)])
	if rsp and not _prev_rsp:
		_log("Tx RESPAWN seq=%d (%s)" % [_seq, _ok(e)])
	_prev_trg = trg
	_prev_rsp = rsp
	_ctrl_logged += 1
	if _ctrl_logged % 200 == 0:
		_log("Tx CTRL seq=%d (%s) ping=%dms" % [_seq, _ok(e), _ping])


# ---------- Loop & terima ----------

func _physics_process(delta: float) -> void:
	_drain(_beacon)
	_drain(_tx)
	_drain(_telem)
	for i in SWEEP_PER_FRAME:
		if _sweep_i >= _sweep.size():
			break
		_send("DISCOVER", {}, _sweep[_sweep_i], DISCOVERY_PORT)
		_sweep_i += 1
		if _sweep_i == _sweep.size():
			_log("Sweep selesai. Laptop ditemukan: %d" % discovered_hosts.size())
	_disc_t -= delta
	if _disc_t <= 0.0:
		_disc_t = 2.0
		if state != "CONNECTED":
			discover()
		var now := Time.get_ticks_msec()
		for k: String in discovered_hosts.keys():
			if now - int(discovered_hosts[k].last_seen) > HOST_TTL_MS:
				discovered_hosts.erase(k)
		hosts_updated.emit(discovered_hosts.values())
	if state == "PAIRING_WAITING":
		_wait += delta
		_pair_t -= delta
		var limit := PAIR_TIMEOUT_AFTER_WAIT if _got_wait else PAIR_TIMEOUT
		if _wait >= limit:
			_log("TIMEOUT setelah %d PAIR_REQ" % _req_count)
			if not _got_wait:
				_log("Tidak ada balasan: cek server PC aktif, firewall UDP 47777/47778, AP isolation, VPN.")
			_set_state("ERROR", "Laptop belum klik Percayai" if _got_wait else "Tidak ada balasan dari laptop")
		elif _pair_t <= 0.0:
			_send_pair_req()
			_pair_t = minf(pow(1.6, _req_count - 1), 4.0)
	elif state == "CONNECTED":
		_silence += delta
		_ctrl_t += delta
		_ping_t -= delta
		if _ctrl_t >= CTRL_INTERVAL:
			_ctrl_t = fmod(_ctrl_t, CTRL_INTERVAL)
			_send_ctrl()
		if _ping_t <= 0.0:
			_ping_t = 1.0
			_send_session("PING", {"ts": Time.get_ticks_msec()})
		if _silence > HARD_SILENCE:
			_log("Tidak ada PONG/TEL 15 detik, kembali ke pairing")
			_start_pairing("Menyambung ulang...")
		elif _silence > SOFT_SILENCE:
			_resync_t -= delta
			if _resync_t <= 0.0:
				_resync_t = 3.0
				_log("PONG/TEL tertunda, mencoba memulihkan sesi")
				_send_pair_req()
		else:
			_resync_t = 0.0


func _drain(peer: PacketPeerUDP) -> void:
	var n := 0
	while peer.is_bound() and peer.get_available_packet_count() > 0 and n < 64:
		n += 1
		var bytes := peer.get_packet()
		var from := peer.get_packet_ip()
		var port := peer.get_packet_port()
		if bytes.size() > MAX_PACKET:
			continue
		if _json.parse(bytes.get_string_from_utf8()) != OK or not (_json.data is Dictionary):
			continue
		var d: Dictionary = _json.data
		if d.has("m") and str(d.m) != MAGIC:
			continue
		_handle(d, from, port, peer == _tx)


func _handle(d: Dictionary, from: String, port: int, direct: bool) -> void:
	var type := str(d.get("t", ""))
	if type == "BEACON":
		if not discovered_hosts.has(from):
			_log("Rx BEACON dari %s" % from)
		discovered_hosts[from] = {
			"ip": from,
			"pair_id": str(d.get("pair_id", "")),
			"host": str(d.get("name", d.get("host", "PC"))),
			"last_seen": Time.get_ticks_msec(),
		}
		hosts_updated.emit(discovered_hosts.values())
		return
	if state == "PAIRING_WAITING" and direct:
		match type:
			"PAIR_WAIT":
				if not _got_wait:
					_got_wait = true
					_log("Rx PAIR_WAIT dari %s: klik PERCAYAI di laptop" % from)
					_set_state("PAIRING_WAITING", "Permintaan sampai. Klik PERCAYAI di laptop.")
			"PAIR_OK":
				_ip = from
				_port = port
				_token = str(d.get("token", d.get("tk", "")))
				_tokens[_ip] = _token
				last_ip = _ip
				_save_prefs()
				_silence = 0.0
				_ctrl_t = 0.0
				_ping_t = 0.0
				_log("Rx PAIR_OK dari %s:%d" % [from, port])
				_link_epoch_ms = Time.get_ticks_msec()
				_ping = -1
				_req_count = 0
				_resync_t = 0.0
				_set_state("CONNECTED", "Terhubung ke " + _ip)
			"PAIR_DENY":
				var reason := str(d.get("reason", "denied"))
				_log("Rx PAIR_DENY: " + reason)
				var text := "Ditolak oleh laptop"
				if reason == "bad_id":
					text = "ID PC salah/sudah berubah"
				elif reason == "busy":
					text = "Laptop sedang dipakai HP lain"
				_set_state("DENIED", text)
		return
	if state != "CONNECTED" or from != _ip:
		return
	match type:
		"PAIR_OK":
			if direct and _silence > SOFT_SILENCE:
				_token = str(d.get("token", d.get("tk", "")))
				_port = port
				_tokens[_ip] = _token
				_save_prefs()
				_silence = 0.0
				_log("Sesi dipulihkan tanpa keluar dari HUD")
		"PAIR_DENY":
			if direct and _silence > SOFT_SILENCE:
				_set_state("DENIED", "Laptop menolak sambungan ulang")
		"PONG":
			var ts := int(float(d.get("ts", 0)))
			if ts < _link_epoch_ms:
				return
			_silence = 0.0
			var age := maxi(Time.get_ticks_msec() - ts, 0)
			if age <= PONG_MAX_AGE_MS:
				_ping = age
				ping_updated.emit(_ping)
		"TEL":
			_silence = 0.0
			telemetry_received.emit(d)
		"UNPAIR":
			_log("Rx UNPAIR dari laptop")
			_set_state("DISCONNECTED", "Laptop memutus koneksi")
