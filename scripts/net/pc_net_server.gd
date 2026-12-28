class_name PCNetServer
extends Node
## Server UDP PC. Hanya SATU instance yang memegang socket (primary);
## instance lain otomatis meneruskan panggilan ke primary agar port tidak bentrok.

signal client_connected(dev_name: String, ip: String)
signal client_disconnected(reason: String)
signal pending_cancelled(dev_id: String)
signal pairing_requested(dev_id: String, dev_name: String, ip: String, id_match: bool)
signal status_changed(text: String)
signal control_received(input: Dictionary)

const TRUST_PATH := "user://trusted_devices.json"
const BEACON_INTERVAL := 1.0
const TIMEOUT_MS := 3000
const PENDING_TTL_MS := 30000
const DENY_COOLDOWN_MS := 10000
const MAX_PENDING := 4
const MAX_PER_FRAME := 64
const TEL_INTERVAL_MS := 90
const RELAYED_SIGNALS: Array[String] = [
    "client_connected", "client_disconnected", "pending_cancelled",
    "pairing_requested", "status_changed", "control_received",
]

static var primary: PCNetServer = null
## Langsung terima jika Pairing ID cocok.
static var auto_accept := true

var discovery_udp: PacketPeerUDP
var control_udp: PacketPeerUDP
var telemetry_udp: PacketPeerUDP

var _delegate: PCNetServer = null
var _running := false
var _status := "Server belum jalan"
var _trusted: Dictionary = {}
var _pending: Dictionary = {}
var _denied: Dictionary = {}
var _client: Dictionary = {}
var _linked := false
var _beacon_timer := 0.0
var _last_rx_ms := 0
var _last_seq := -1
var _last_tel_ms := 0
var _rx_count := 0
var _rx_hz := 0.0
var _rx_window := 0.0
var _ping_ms := -1
var _seen: Dictionary = {}
var _last_input: Dictionary = {}
var _last_input_ms: int = 0
var _last_proc_ms: int = 0
var _last_pump_ms: int = 0
var _json := JSON.new()
var _ips: Variant = null
var _ips_ms := 0


## Pindai interface jaringan mahal di Windows: simpan 10 detik.
func _lan_ips() -> Variant:
    var now := Time.get_ticks_msec()
    if _ips == null or now - _ips_ms >= 10000:
        _ips = NetProtocol.get_best_lan_ips()
        _ips_ms = now
    return _ips


## Terima 0/1/2 atau String; selalu kembalikan nama mode huruf besar.
static func normalize_mode(value: Variant) -> String:
    var text := ""
    if value is int or value is float:
        text = str(int(value))
    elif value is String or value is StringName:
        text = String(value).strip_edges().to_upper()
    match text:
        "", "0":
            return "ANGLE"
        "1":
            return "HORIZON"
        "2":
            return "ACRO"
    return text


func _ready() -> void:
    process_mode = Node.PROCESS_MODE_ALWAYS
    add_to_group("pc_net_server")
    _load_trusted()


func _exit_tree() -> void:
    stop_server()


func start_server() -> bool:
    if is_instance_valid(primary) and primary != self and primary._running:
        _attach(primary)
        return true
    stop_server()
    discovery_udp = PacketPeerUDP.new()
    control_udp = PacketPeerUDP.new()
    telemetry_udp = PacketPeerUDP.new()
    var err_d := discovery_udp.bind(NetProtocol.DISCOVERY_PORT, "0.0.0.0")
    var err_c := control_udp.bind(NetProtocol.CONTROL_PORT, "0.0.0.0")
    discovery_udp.set_broadcast_enabled(true)
    _running = err_d == OK or err_c == OK
    _set_status("Port %d: %s | Port %d: %s" % [
        NetProtocol.DISCOVERY_PORT, _bind_text(err_d),
        NetProtocol.CONTROL_PORT, _bind_text(err_c)])
    if not _running:
        push_error("PCNetServer: " + _status)
        return false
    primary = self
    # Jangan ganti kode yang sudah tampil di layar.
    if str(GameState.session_pair_code).length() != NetProtocol.PAIR_ID_LEN:
        regenerate_pair_id()
    _beacon_timer = 0.0
    _last_proc_ms = 0
    return true


func stop_server() -> void:
    if _delegate != null:
        _detach()
        return
    if _running and not _client.is_empty():
        _send(control_udp, _client.ip, _client.port, "UNPAIR", {})
    _end_session("server_stop")
    for dev_id in _pending.keys():
        pending_cancelled.emit(dev_id)
    _pending.clear()
    for udp in [discovery_udp, control_udp, telemetry_udp]:
        if udp != null:
            udp.close()
    _running = false
    if primary == self:
        primary = null


func is_running() -> bool:
    if _delegate != null:
        return is_instance_valid(_delegate) and _delegate.is_running()
    return _running


## Instance yang memegang data sesi: delegate, lalu primary, lalu diri sendiri.
func _source() -> PCNetServer:
    if is_instance_valid(_delegate):
        return _delegate
    if is_instance_valid(primary):
        return primary
    return self


func is_client_connected() -> bool:
    return _source()._linked


func get_client_name() -> String:
    var src := _source()
    if not src._linked:
        return ""
    return str(src._client.get("name", ""))


func get_pairing_id() -> String:
    return str(GameState.session_pair_code)


func get_latest_input() -> Dictionary:
    return _source()._last_input.duplicate()


## -1 jika belum ada paket CTRL pada sesi ini.
func get_last_input_age_ms() -> int:
    var src := _source()
    if src._last_input.is_empty():
        return -1
    return Time.get_ticks_msec() - src._last_input_ms


func regenerate_pair_id() -> String:
    var code := NetProtocol.generate_pair_id()
    GameState.session_pair_code = code
    _beacon_timer = 0.0
    return code


func approve_pending_device(dev_id: String, remember: bool = true) -> void:
    if _delegate != null:
        _delegate.approve_pending_device(dev_id, remember)
        return
    if not _pending.has(dev_id):
        return
    var req: Dictionary = _pending[dev_id]
    _pending.erase(dev_id)
    _accept(dev_id, req.name, req.ip, req.port, req.tel_port, NetProtocol.generate_token(), remember)


func deny_pending_device(dev_id: String) -> void:
    if _delegate != null:
        _delegate.deny_pending_device(dev_id)
        return
    if not _pending.has(dev_id):
        return
    var req: Dictionary = _pending[dev_id]
    _pending.erase(dev_id)
    _denied[dev_id] = Time.get_ticks_msec() + DENY_COOLDOWN_MS
    _reply(control_udp, req.ip, req.port, req.tel_port, "PAIR_DENY", {"reason": "denied"})


func disconnect_client() -> void:
    if _delegate != null:
        _delegate.disconnect_client()
        return
    if _client.is_empty():
        return
    _send(control_udp, _client.ip, _client.port, "UNPAIR", {})
    _end_session("manual")


func send_telemetry(telem: Dictionary) -> void:
    if _delegate != null:
        _delegate.send_telemetry(telem)
        return
    if not _running or not _linked:
        return
    var now := Time.get_ticks_msec()
    if now - _last_tel_ms < TEL_INTERVAL_MS:
        return
    _last_tel_ms = now
    _send(telemetry_udp, _client.ip, _client.tel_port, "TEL", telem)
    if _client.tel_port != NetProtocol.TELEMETRY_PORT:
        _send(telemetry_udp, _client.ip, NetProtocol.TELEMETRY_PORT, "TEL", telem)


func get_status() -> Dictionary:
    if _delegate != null:
        return _delegate.get_status()
    return {
        "connected": _linked,
        "dev_name": str(_client.get("name", "")),
        "dev_ip": str(_client.get("ip", "")),
        "pair_id": str(GameState.session_pair_code),
        "local_ips": Array(_lan_ips()),
        "ping_ms": _ping_ms,
        "rx_hz": _rx_hz,
        "server": _status,
    }


func _attach(target: PCNetServer) -> void:
    _detach()
    _delegate = target
    for sig: String in RELAYED_SIGNALS:
        target.connect(sig, Callable(self, "_relay_" + sig))


func _detach() -> void:
    if is_instance_valid(_delegate):
        for sig: String in RELAYED_SIGNALS:
            var relay := Callable(self, "_relay_" + sig)
            if _delegate.is_connected(sig, relay):
                _delegate.disconnect(sig, relay)
    _delegate = null


func _relay_client_connected(n: String, ip: String) -> void:
    client_connected.emit(n, ip)


func _relay_client_disconnected(r: String) -> void:
    client_disconnected.emit(r)


func _relay_pending_cancelled(d: String) -> void:
    pending_cancelled.emit(d)


func _relay_pairing_requested(d: String, n: String, ip: String, m: bool) -> void:
    pairing_requested.emit(d, n, ip, m)


func _relay_status_changed(t: String) -> void:
    status_changed.emit(t)


func _relay_control_received(input: Dictionary) -> void:
    control_received.emit(input)


func _process(delta: float) -> void:
    if not _running:
        return
    _beacon_timer -= delta
    if _beacon_timer <= 0.0:
        _beacon_timer = BEACON_INTERVAL
        _broadcast_beacon()
    var now := Time.get_ticks_msec()
    var stalled := _last_proc_ms > 0 and now - _last_proc_ms > 1000
    _last_proc_ms = now
    # Setelah macet, PAIR_REQ tetap dilayani; CTRL lama dilebur di _poll.
    if stalled and _linked:
        _last_rx_ms = now
    _poll(discovery_udp)
    _poll(control_udp)
    _check_timeouts()
    _rx_window += delta
    if _rx_window >= 1.0:
        _rx_hz = _rx_count / _rx_window
        _rx_count = 0
        _rx_window = 0.0


## PAIR_OK ulang tidak dihitung sebagai tanda hidup; hanya CTRL/PING yang dihitung.
func _net_resend_ok(ip: String, port: int, tel_port: int) -> void:
    _client["ip"] = ip
    _client["port"] = port
    _client["tel_port"] = tel_port
    _last_seq = -1
    _reply(control_udp, ip, port, tel_port, "PAIR_OK",
        {"token": _client.token, "tk": _client.token, "tel_port": tel_port})


func _net_drain_stale(udp: PacketPeerUDP, answer_ping: bool) -> void:
    var seen := 0
    var last_ctrl: Dictionary = {}
    var last_ip := ""
    while udp.is_bound() and udp.get_available_packet_count() > 0 and seen < 2048:
        seen += 1
        var msg := _decode(udp.get_packet())
        var ip := udp.get_packet_ip()
        var port := udp.get_packet_port()
        if msg.is_empty() or not _is_session(msg, ip):
            continue
        var type := str(msg.get("t", ""))
        if answer_ping and type == "PING":
            _reply(udp, ip, port, _client.tel_port, "PONG",
                {"ts": msg.get("ts", 0), "seq": msg.get("seq", 0)})
        elif type == "UNPAIR":
            _end_session("unpair")
            last_ctrl = {}
        elif answer_ping and type == "CTRL":
            last_ctrl = msg
            last_ip = ip
    if not last_ctrl.is_empty():
        _on_ctrl(last_ctrl, last_ip)


## Dipanggil di sela pembangunan dunia (thread yang sama).
func net_pump_loading() -> void:
    if not _running or not _linked or _client.is_empty():
        return
    var now := Time.get_ticks_msec()
    if now - _last_pump_ms < 200:
        return
    _last_pump_ms = now
    _last_proc_ms = now
    _last_rx_ms = now
    _net_drain_stale(discovery_udp, true)
    _net_drain_stale(control_udp, true)


func _poll(udp: PacketPeerUDP) -> void:
    var handled := 0
    var last_ctrl: Dictionary = {}
    var last_ip := ""
    var edges: Dictionary = {}
    while udp.is_bound() and udp.get_available_packet_count() > 0 and handled < MAX_PER_FRAME * 8:
        handled += 1
        var bytes := udp.get_packet()
        var ip := udp.get_packet_ip()
        var port := udp.get_packet_port()
        var msg := _decode(bytes)
        if msg.is_empty():
            continue
        var type := str(msg.get("t", ""))
        if type in ["DISCOVER", "PAIR_REQ"] and not _seen.has(type + ip):
            _seen[type + ip] = true
            _set_status("%s masuk dari %s:%d" % [type, ip, port])
        match type:
            "DISCOVER":
                _reply(udp, ip, port, NetProtocol.DISCOVERY_PORT, "BEACON", _beacon_data())
            "PAIR_REQ":
                _on_pair_req(msg, ip, port)
            "CTRL":
                if _is_session(msg, ip):
                    last_ctrl = msg
                    last_ip = ip
                    for key in ["trg", "trigger_payload", "rsp", "respawn", "cam", "cam_next"]:
                        if _num(msg.get(key), 0.0) != 0.0:
                            edges[key] = true
            "PING":
                _on_ping(msg, ip, port)
            "UNPAIR":
                if _is_session(msg, ip):
                    _end_session("unpair")
                    last_ctrl = {}
    # PING sudah dibalas di atas; hanya CTRL terbaru yang diproses.
    if not last_ctrl.is_empty():
        last_ctrl.merge(edges, true)
        _on_ctrl(last_ctrl, last_ip)


func _on_pair_req(msg: Dictionary, ip: String, port: int) -> void:
    var dev_id := str(msg.get("dev_id", "")).strip_edges().left(64)
    if dev_id.is_empty():
        dev_id = "ip-" + ip
    var dev_name := str(msg.get("dev_name", "Android")).strip_edges().left(40)
    var tel_port := int(_num(msg.get("tel_port"), NetProtocol.TELEMETRY_PORT))
    if tel_port < 1024 or tel_port > 65535:
        tel_port = NetProtocol.TELEMETRY_PORT
    var raw_code: Variant = msg.get("pair_id", "")
    var code := "%06d" % int(raw_code) if raw_code is float else str(raw_code).strip_edges()
    var code_ok := code == str(GameState.session_pair_code)
    var token := _token_of(msg)

    if _linked and not _client.is_empty() and _client.dev_id != dev_id:
        _reply(control_udp, ip, port, tel_port, "PAIR_DENY", {"reason": "busy"})
        return

    # Permintaan ulang dari sesi yang sama (PAIR_OK hilang).
    if not _client.is_empty() and _client.dev_id == dev_id:
        if token == _client.token or (code_ok and ip == _client.ip):
            _net_resend_ok(ip, port, tel_port)
            return

    var saved := str(_trusted.get(dev_id, {}).get("token", ""))
    if not saved.is_empty() and (token == saved or code_ok):
        _accept(dev_id, dev_name, ip, port, tel_port, saved, false)
        return

    if Time.get_ticks_msec() < int(_denied.get(dev_id, 0)):
        _reply(control_udp, ip, port, tel_port, "PAIR_DENY", {"reason": "denied"})
        return

    var is_new := not _pending.has(dev_id)
    if code_ok and auto_accept:
        pairing_requested.emit(dev_id, dev_name, ip, true)
        _accept(dev_id, dev_name, ip, port, tel_port, NetProtocol.generate_token(), true)
        return

    if is_new and _pending.size() >= MAX_PENDING:
        return
    _pending[dev_id] = {
        "name": dev_name, "ip": ip, "port": port, "tel_port": tel_port,
        "match": code_ok, "expires": Time.get_ticks_msec() + PENDING_TTL_MS,
    }
    _reply(control_udp, ip, port, tel_port, "PAIR_WAIT", {"msg": "Menunggu persetujuan di PC"})
    if is_new:
        pairing_requested.emit(dev_id, dev_name, ip, code_ok)
        EventBus.pairing_request_received.emit(dev_id, dev_name, ip, tel_port)
        EventBus.pairing_requested.emit({"device_id": dev_id, "device_name": dev_name, "ip": ip, "port": tel_port})


## Untuk UI yang muncul setelah permintaan masuk.
func get_pending() -> Dictionary:
    if _delegate != null:
        return _delegate.get_pending()
    return {} if _pending.is_empty() else _pending.duplicate()


func _accept(dev_id: String, dev_name: String, ip: String, port: int, tel_port: int, token: String, remember: bool) -> void:
    if remember:
        _trusted[dev_id] = {"name": dev_name, "token": token}
        _save_trusted()
    _client = {"dev_id": dev_id, "name": dev_name, "ip": ip, "port": port, "tel_port": tel_port, "token": token}
    _last_seq = -1
    _last_rx_ms = Time.get_ticks_msec()
    if _pending.erase(dev_id):
        pending_cancelled.emit(dev_id)
    _reply(control_udp, ip, port, tel_port, "PAIR_OK", {"token": token, "tk": token, "tel_port": tel_port})
    _set_linked()


## Terima dua format token: "tk" (NetProtocol) dan "token" (lama).
func _token_of(msg: Dictionary) -> String:
    return str(msg.get("tk", msg.get("token", "")))


func _is_session(msg: Dictionary, ip: String) -> bool:
    return not _client.is_empty() and ip == _client.ip and _token_of(msg) == _client.token


func _on_ctrl(msg: Dictionary, ip: String) -> void:
    if not _is_session(msg, ip):
        return
    var seq := int(_num(msg.get("seq"), -1))
    # Loncatan mundur besar = aplikasi HP restart, bukan paket telat.
    if seq <= _last_seq and _last_seq - seq < 100:
        return
    _last_seq = seq
    var now := Time.get_ticks_msec()
    _last_rx_ms = now
    _rx_count += 1
    if msg.has("ping_ms"):
        _ping_ms = int(_num(msg.get("ping_ms"), -1))
    _set_linked()
    var short := msg.has("th")
    var mode_str := normalize_mode(msg.get("md", msg.get("mode", 0)))
    var arm_bool := _num(msg.get("arm"), 0.0) != 0.0
    var ctrl := {
        "source": "android",
        "signal_lost": false,
        "throttle": clampf(_num(msg.get("th" if short else "throttle"), 0.0), 0.0, 1.0),
        "yaw": clampf(_num(msg.get("yw" if short else "yaw"), 0.0), -1.0, 1.0),
        "pitch": clampf(_num(msg.get("pt" if short else "pitch"), 0.0), -1.0, 1.0),
        "roll": clampf(_num(msg.get("rl" if short else "roll"), 0.0), -1.0, 1.0),
        "arm": arm_bool,
        "armed": arm_bool,
        "mode": mode_str,
        "flight_mode": mode_str,
        "trigger_payload": _num(msg.get("trg", msg.get("trigger_payload")), 0.0) != 0.0,
        "rth": _num(msg.get("rth"), 0.0) != 0.0,
        "cam_next": _num(msg.get("cam", msg.get("cam_next")), 0.0) != 0.0,
        "respawn": _num(msg.get("rsp", msg.get("respawn")), 0.0) != 0.0,
        "timestamp_ms": now,
    }
    _last_input = ctrl
    _last_input_ms = now
    _publish_input(ctrl)


func _publish_input(ctrl: Dictionary) -> void:
    var copy := ctrl.duplicate()
    EventBus.controller_input_updated.emit(copy)
    control_received.emit(copy)


func _on_ping(msg: Dictionary, ip: String, port: int) -> void:
    if _client.is_empty() or ip != _client.ip:
        return
    var token := _token_of(msg)
    if not token.is_empty() and token != _client.token:
        return
    _last_rx_ms = Time.get_ticks_msec()
    if msg.has("ping_ms"):
        _ping_ms = int(_num(msg.get("ping_ms"), -1))
    _set_linked()
    _reply(control_udp, ip, port, _client.tel_port, "PONG", {"ts": msg.get("ts", 0), "seq": msg.get("seq", 0)})


func _update_game_state(connected: bool) -> void:
    if "android_connected" in GameState:
        GameState.set("android_connected", connected)
    if "android_device_name" in GameState:
        GameState.set("android_device_name", str(_client.get("name", "")) if connected else "")
    if "android_ip" in GameState:
        GameState.set("android_ip", str(_client.get("ip", "")) if connected else "")


func _set_linked() -> void:
    if _linked:
        return
    _linked = true
    _update_game_state(true)
    _set_status("Terhubung: %s (%s)" % [_client.name, _client.ip])
    client_connected.emit(_client.name, _client.ip)
    EventBus.pairing_status_changed.emit(true, _client.name, _client.ip)
    EventBus.android_connection_changed.emit(true, _client.name, str(GameState.session_pair_code))


func _drop_link(reason: String) -> void:
    _last_input = {}
    _last_input_ms = 0
    if not _linked:
        return
    _linked = false
    _rx_hz = 0.0
    _ping_ms = -1
    _update_game_state(false)
    _set_status("Terputus (%s)" % reason)
    _publish_input({
        "source": "keyboard", "signal_lost": true,
        "throttle": 0.0, "yaw": 0.0, "pitch": 0.0, "roll": 0.0,
        "arm": false, "armed": false, "mode": "ANGLE", "flight_mode": "ANGLE",
        "trigger_payload": false, "rth": false, "cam_next": false, "respawn": false,
        "timestamp_ms": Time.get_ticks_msec(),
    })
    client_disconnected.emit(reason)
    EventBus.pairing_status_changed.emit(false, str(_client.get("name", "")), str(_client.get("ip", "")))
    EventBus.android_connection_changed.emit(false, str(_client.get("name", "")), str(GameState.session_pair_code))


func _end_session(reason: String) -> void:
    _drop_link(reason)
    _client = {}
    _last_seq = -1


func _check_timeouts() -> void:
    var now := Time.get_ticks_msec()
    if _linked and now - _last_rx_ms > TIMEOUT_MS:
        _drop_link("timeout")
    for dev_id in _pending.keys():
        if now > int(_pending[dev_id].expires):
            _pending.erase(dev_id)
            pending_cancelled.emit(dev_id)


func _beacon_data() -> Dictionary:
    var pc_name := OS.get_environment("COMPUTERNAME")
    if pc_name.is_empty():
        pc_name = "PC-" + OS.get_name()
    var ips := Array(_lan_ips())
    return {
        "pair_id": str(GameState.session_pair_code),
        "name": pc_name,
        "host": pc_name,
        "ip": ips[0] if not ips.is_empty() else "",
        "ips": ips,
        "control_port": NetProtocol.CONTROL_PORT,
        "telemetry_port": NetProtocol.TELEMETRY_PORT,
    }


func _broadcast_beacon() -> void:
    var data := _beacon_data()
    for target in NetProtocol.get_broadcast_addresses(_lan_ips()):
        _send(discovery_udp, target, NetProtocol.DISCOVERY_PORT, "BEACON", data)


## Balas ke port asal, plus port dengar HP sebagai cadangan.
func _reply(udp: PacketPeerUDP, ip: String, port: int, fallback_port: int, type: String, data: Dictionary) -> void:
    _send(udp, ip, port, type, data)
    if fallback_port != port:
        _send(udp, ip, fallback_port, type, data)


func _send(udp: PacketPeerUDP, ip: String, port: int, type: String, data: Dictionary) -> void:
    if udp == null or ip.is_empty():
        return
    var msg := data.duplicate()
    msg["t"] = type
    if udp.set_dest_address(ip, port) == OK:
        # encode_packet menambahkan "m" (MAGIC) dan "v".
        udp.put_packet(NetProtocol.encode_packet(msg))


func _decode(bytes: PackedByteArray) -> Dictionary:
    if bytes.size() > NetProtocol.MAX_PACKET_BYTES:
        return {}
    if _json.parse(bytes.get_string_from_utf8()) != OK or not (_json.data is Dictionary):
        return {}
    var msg: Dictionary = _json.data
    # Tolak magic asing; paket tanpa "m" (klien lama) masih diterima.
    if msg.has("m") and str(msg["m"]) != NetProtocol.MAGIC:
        return {}
    return msg


func _num(value: Variant, fallback: float) -> float:
    if value is float or value is int or value is bool:
        return float(value)
    return fallback


func _bind_text(err: int) -> String:
    if err == OK:
        return "OK"
    return "GAGAL/BUSY (%s)" % error_string(err)


func _set_status(text: String) -> void:
    _status = text
    print("[PCNetServer] ", text)
    status_changed.emit(text)


func _load_trusted() -> void:
    _trusted = {}
    if FileAccess.file_exists(TRUST_PATH):
        var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(TRUST_PATH))
        if parsed is Dictionary:
            for dev_id in parsed:
                if parsed[dev_id] is Dictionary:
                    _trusted[dev_id] = parsed[dev_id]
    GameState.set("trusted_devices", _trusted)


func _save_trusted() -> void:
    var file := FileAccess.open(TRUST_PATH, FileAccess.WRITE)
    if file == null:
        push_warning("PCNetServer: gagal menyimpan trusted devices")
        return
    file.store_string(JSON.stringify(_trusted, "  "))
    file.close()
    GameState.set("trusted_devices", _trusted)
