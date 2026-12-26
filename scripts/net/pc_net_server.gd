class_name PCNetServer
extends Node

signal client_connected(dev_name: String, ip: String)
signal client_disconnected(reason: String)
signal pending_cancelled(dev_id: String)

const PROTOCOL_PATH := "res://scripts/shared/net_protocol.gd"
const TRUST_PATH := "user://trusted_devices.json"
const DISCOVERY_PORT := 47777
const CONTROL_PORT := 47778
const TELEMETRY_PORT := 47779
const BEACON_INTERVAL := 1.0
const TIMEOUT_MS := 3000
const PENDING_TTL_MS := 30000
const DENY_COOLDOWN_MS := 10000
const MAX_PENDING := 4
const MAX_PACKET := 2048
const MAX_PER_FRAME := 64
const TEL_INTERVAL_MS := 50
# true = re-connect otomatis WAJIB membawa token lama (lebih aman).
# false = cukup pair_id, padahal pair_id terlihat di beacon LAN.
const STRICT_RECONNECT := false

var discovery_udp: PacketPeerUDP
var control_udp: PacketPeerUDP
var telemetry_udp: PacketPeerUDP

var _proto: Dictionary = {}
var _running := false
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


func _ready() -> void:
    process_mode = Node.PROCESS_MODE_ALWAYS
    if ResourceLoader.exists(PROTOCOL_PATH):
        var script: Script = load(PROTOCOL_PATH)
        if script != null:
            _proto = script.get_script_constant_map()
    _load_trusted()


func _exit_tree() -> void:
    stop_server()


func start_server() -> bool:
    stop_server()
    discovery_udp = PacketPeerUDP.new()
    control_udp = PacketPeerUDP.new()
    telemetry_udp = PacketPeerUDP.new()
    var err_c := control_udp.bind(_port("CONTROL_PORT", CONTROL_PORT), "0.0.0.0")
    var err_d := discovery_udp.bind(_port("DISCOVERY_PORT", DISCOVERY_PORT), "0.0.0.0")
    if err_c != OK or err_d != OK:
        push_error("PCNetServer: gagal bind UDP (control=%d, discovery=%d)" % [err_c, err_d])
        stop_server()
        return false
    discovery_udp.set_broadcast_enabled(true)
    _running = true
    regenerate_pair_id()
    return true


func stop_server() -> void:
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


func regenerate_pair_id() -> String:
    var bytes := Crypto.new().generate_random_bytes(4)
    var code := "%06d" % (bytes.decode_u32(0) % 1000000)
    GameState.session_pair_code = code
    _beacon_timer = 0.0
    return code


func approve_pending_device(dev_id: String, remember: bool = true) -> void:
    if not _pending.has(dev_id):
        return
    var req: Dictionary = _pending[dev_id]
    _pending.erase(dev_id)
    var token := Crypto.new().generate_random_bytes(16).hex_encode()
    if remember:
        _trusted[dev_id] = {"name": req.name, "token": token}
        _save_trusted()
    _accept(dev_id, req.name, req.ip, req.port, req.tel_port, token)


func deny_pending_device(dev_id: String) -> void:
    if not _pending.has(dev_id):
        return
    var req: Dictionary = _pending[dev_id]
    _pending.erase(dev_id)
    _denied[dev_id] = Time.get_ticks_msec() + DENY_COOLDOWN_MS
    _send(control_udp, req.ip, req.port, "PAIR_DENY", {"reason": "denied"})


func disconnect_client() -> void:
    if _client.is_empty():
        return
    _send(control_udp, _client.ip, _client.port, "UNPAIR", {})
    _end_session("manual")


func send_telemetry(telem: Dictionary) -> void:
    if not _running or not _linked:
        return
    var now := Time.get_ticks_msec()
    if now - _last_tel_ms < TEL_INTERVAL_MS:
        return
    _last_tel_ms = now
    _send(telemetry_udp, _client.ip, _client.tel_port, "TEL", telem)


func get_status() -> Dictionary:
    return {
        "connected": _linked,
        "dev_name": str(_client.get("name", "")),
        "dev_ip": str(_client.get("ip", "")),
        "pair_id": str(GameState.session_pair_code),
        "local_ips": _local_ips(),
        "ping_ms": _ping_ms,
        "rx_hz": _rx_hz,
    }


func _process(delta: float) -> void:
    if not _running:
        return
    _beacon_timer -= delta
    if _beacon_timer <= 0.0:
        _beacon_timer = BEACON_INTERVAL
        _broadcast_beacon()
    _poll(discovery_udp)
    _poll(control_udp)
    _check_timeouts()
    _rx_window += delta
    if _rx_window >= 1.0:
        _rx_hz = _rx_count / _rx_window
        _rx_count = 0
        _rx_window = 0.0


func _poll(udp: PacketPeerUDP) -> void:
    var handled := 0
    while udp != null and udp.is_bound() and udp.get_available_packet_count() > 0 and handled < MAX_PER_FRAME:
        handled += 1
        var bytes := udp.get_packet()
        var ip := udp.get_packet_ip()
        var port := udp.get_packet_port()
        if bytes.size() > MAX_PACKET:
            continue
        var msg := _decode(bytes)
        if msg.is_empty():
            continue
        match _type_of(msg):
            "DISCOVER":
                _send(udp, ip, port, "BEACON", _beacon_data())
            "PAIR_REQ":
                _on_pair_req(msg, ip, port)
            "CTRL":
                _on_ctrl(msg, ip)
            "PING":
                _on_ping(msg, ip, port)
            "UNPAIR":
                if _is_session(msg, ip):
                    _end_session("unpair")


func _on_pair_req(msg: Dictionary, ip: String, port: int) -> void:
    var dev_id := str(msg.get("dev_id", "")).strip_edges().left(64)
    if dev_id.is_empty():
        return
    var dev_name := str(msg.get("dev_name", "Android")).strip_edges().left(40)
    var tel_port := int(_num(msg.get("tel_port"), TELEMETRY_PORT))
    if tel_port < 1024 or tel_port > 65535:
        tel_port = _port("TELEMETRY_PORT", TELEMETRY_PORT)
    var code_ok := _norm(msg.get("pair_id", "")) == str(GameState.session_pair_code)
    var token := str(msg.get("token", ""))

    if not _client.is_empty() and _client.dev_id != dev_id and _linked:
        _send(control_udp, ip, port, "PAIR_DENY", {"reason": "busy"})
        return

    # Sesi yang sama mengulang permintaan (misal PAIR_OK hilang).
    if not _client.is_empty() and _client.dev_id == dev_id:
        if token == _client.token or (code_ok and ip == _client.ip):
            _accept(dev_id, dev_name, ip, port, tel_port, _client.token)
            return

    if _trusted.has(dev_id):
        var saved := str(_trusted[dev_id].get("token", ""))
        var token_ok := not saved.is_empty() and token == saved
        if token_ok or (code_ok and not STRICT_RECONNECT):
            _accept(dev_id, dev_name, ip, port, tel_port, saved)
            return

    if not code_ok:
        _send(control_udp, ip, port, "PAIR_DENY", {"reason": "bad_id"})
        return
    if Time.get_ticks_msec() < int(_denied.get(dev_id, 0)):
        _send(control_udp, ip, port, "PAIR_DENY", {"reason": "denied"})
        return

    var is_new := not _pending.has(dev_id)
    if is_new and _pending.size() >= MAX_PENDING:
        return
    _pending[dev_id] = {
        "name": dev_name, "ip": ip, "port": port, "tel_port": tel_port,
        "expires": Time.get_ticks_msec() + PENDING_TTL_MS,
    }
    _send(control_udp, ip, port, "PAIR_WAIT", {})
    if is_new:
        EventBus.pairing_request_received.emit(dev_id, dev_name, ip, tel_port)


func _accept(dev_id: String, dev_name: String, ip: String, port: int, tel_port: int, token: String) -> void:
    _client = {"dev_id": dev_id, "name": dev_name, "ip": ip, "port": port, "tel_port": tel_port, "token": token}
    _last_seq = -1
    _last_rx_ms = Time.get_ticks_msec()
    if _pending.erase(dev_id):
        pending_cancelled.emit(dev_id)
    _send(control_udp, ip, port, "PAIR_OK", {"token": token, "tel_port": tel_port})
    _set_linked()


func _is_session(msg: Dictionary, ip: String) -> bool:
    return not _client.is_empty() and ip == _client.ip and str(msg.get("token", "")) == _client.token


func _on_ctrl(msg: Dictionary, ip: String) -> void:
    if not _is_session(msg, ip):
        return
    var seq := int(_num(msg.get("seq"), -1))
    if seq <= _last_seq:
        return
    _last_seq = seq
    _last_rx_ms = Time.get_ticks_msec()
    _rx_count += 1
    if msg.has("ping_ms"):
        _ping_ms = int(_num(msg.get("ping_ms"), -1))
    _set_linked()
    EventBus.controller_input_updated.emit({
        "source": "android",
        "signal_lost": false,
        "throttle": clampf(_num(msg.get("throttle"), 0.0), -1.0, 1.0),
        "yaw": clampf(_num(msg.get("yaw"), 0.0), -1.0, 1.0),
        "pitch": clampf(_num(msg.get("pitch"), 0.0), -1.0, 1.0),
        "roll": clampf(_num(msg.get("roll"), 0.0), -1.0, 1.0),
        "arm": _num(msg.get("arm"), 0.0) != 0.0,
        "mode": msg.get("mode", 0),
        "trigger_payload": _num(msg.get("trigger_payload"), 0.0) != 0.0,
        "rth": _num(msg.get("rth"), 0.0) != 0.0,
        "cam_next": _num(msg.get("cam_next"), 0.0) != 0.0,
        "respawn": _num(msg.get("respawn"), 0.0) != 0.0,
    })


func _on_ping(msg: Dictionary, ip: String, port: int) -> void:
    if _client.is_empty() or ip != _client.ip:
        return
    var token := str(msg.get("token", ""))
    if not token.is_empty() and token != _client.token:
        return
    _last_rx_ms = Time.get_ticks_msec()
    if msg.has("ping_ms"):
        _ping_ms = int(_num(msg.get("ping_ms"), -1))
    _set_linked()
    _send(control_udp, ip, port, "PONG", {"ts": msg.get("ts", 0), "seq": msg.get("seq", 0)})


func _set_linked() -> void:
    if _linked:
        return
    _linked = true
    client_connected.emit(_client.name, _client.ip)


func _drop_link(reason: String) -> void:
    if not _linked:
        return
    _linked = false
    _rx_hz = 0.0
    _ping_ms = -1
    EventBus.controller_input_updated.emit({
        "source": "keyboard", "signal_lost": true,
        "throttle": 0.0, "yaw": 0.0, "pitch": 0.0, "roll": 0.0,
    })
    client_disconnected.emit(reason)


func _end_session(reason: String) -> void:
    _drop_link(reason)
    _client = {}
    _last_seq = -1


func _check_timeouts() -> void:
    var now := Time.get_ticks_msec()
    # Token tetap disimpan agar HP bisa lanjut setelah sinyal kembali.
    if _linked and now - _last_rx_ms > TIMEOUT_MS:
        _drop_link("timeout")
    for dev_id in _pending.keys():
        if now > int(_pending[dev_id].expires):
            _pending.erase(dev_id)
            pending_cancelled.emit(dev_id)


func _beacon_data() -> Dictionary:
    var pc_name := OS.get_environment("COMPUTERNAME")
    if pc_name.is_empty():
        pc_name = OS.get_environment("HOSTNAME")
    if pc_name.is_empty():
        pc_name = "PC-" + OS.get_name()
    var ips := _local_ips()
    return {
        "pair_id": str(GameState.session_pair_code),
        "name": pc_name,
        "ip": ips[0] if not ips.is_empty() else "",
        "ips": ips,
        "control_port": _port("CONTROL_PORT", CONTROL_PORT),
        "telemetry_port": _port("TELEMETRY_PORT", TELEMETRY_PORT),
    }


func _broadcast_beacon() -> void:
    var targets: Array[String] = ["255.255.255.255"]
    for ip in _local_ips():
        var subnet: String = ip.get_slice(".", 0) + "." + ip.get_slice(".", 1) + "." + ip.get_slice(".", 2) + ".255"
        if not targets.has(subnet):
            targets.append(subnet)
    var data := _beacon_data()
    for target in targets:
        _send(discovery_udp, target, _port("DISCOVERY_PORT", DISCOVERY_PORT), "BEACON", data)


func _local_ips() -> Array[String]:
    var result: Array[String] = []
    for ip in IP.get_local_addresses():
        if ip.contains(":") or ip.begins_with("127.") or ip.begins_with("169.254."):
            continue
        result.append(ip)
    return result


func _port(key: String, fallback: int) -> int:
    return int(_proto.get(key, fallback))


func _wire_type(type_name: String) -> Variant:
    return _proto.get("PKT_" + type_name, type_name)


func _type_of(msg: Dictionary) -> String:
    var raw := _norm(msg.get("t", ""))
    for type_name in ["DISCOVER", "PAIR_REQ", "CTRL", "PING", "UNPAIR"]:
        if raw == _norm(_wire_type(type_name)):
            return type_name
    return ""


func _norm(value: Variant) -> String:
    if value is float and value == floorf(value):
        return str(int(value))
    return str(value)


func _num(value: Variant, fallback: float) -> float:
    if value is float or value is int or value is bool:
        return float(value)
    return fallback


func _encode(type_name: String, data: Dictionary) -> PackedByteArray:
    var msg := data.duplicate()
    msg["t"] = _wire_type(type_name)
    return JSON.stringify(msg).to_utf8_buffer()


func _decode(bytes: PackedByteArray) -> Dictionary:
    var json := JSON.new()
    if json.parse(bytes.get_string_from_utf8()) != OK or not (json.data is Dictionary):
        return {}
    return json.data


func _send(udp: PacketPeerUDP, ip: String, port: int, type_name: String, data: Dictionary) -> void:
    if udp == null or ip.is_empty():
        return
    if udp.set_dest_address(ip, port) == OK:
        udp.put_packet(_encode(type_name, data))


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
