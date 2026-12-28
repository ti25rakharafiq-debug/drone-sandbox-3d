class_name NetProtocol
extends RefCounted
## Protokol UDP JSON bersama (PC <-> Android).
## Envelope: "m" = MAGIC, "v" = PROTOCOL_VER, "t" = tipe paket.

const MAGIC: String = "DRNSBX1"
const PROTOCOL_VER: int = 1
const DISCOVERY_PORT: int = 47777
const CONTROL_PORT: int = 47778
const TELEMETRY_PORT: int = 47779
const HEARTBEAT_TIMEOUT_SEC: float = 3.0
const PAIR_ID_LEN: int = 6
const MAX_PACKET_BYTES: int = 2048

const PKT_BEACON: String = "BEACON"
const PKT_DISCOVER: String = "DISCOVER"
const PKT_PAIR_REQ: String = "PAIR_REQ"
const PKT_PAIR_WAIT: String = "PAIR_WAIT"
const PKT_PAIR_OK: String = "PAIR_OK"
const PKT_PAIR_DENY: String = "PAIR_DENY"
const PKT_CTRL: String = "CTRL"
const PKT_TEL: String = "TEL"
const PKT_PING: String = "PING"
const PKT_PONG: String = "PONG"
const PKT_UNPAIR: String = "UNPAIR"

const PACKET_TYPES: Array[String] = [
    PKT_BEACON, PKT_DISCOVER, PKT_PAIR_REQ, PKT_PAIR_WAIT, PKT_PAIR_OK,
    PKT_PAIR_DENY, PKT_CTRL, PKT_TEL, PKT_PING, PKT_PONG, PKT_UNPAIR,
]
const FLIGHT_MODES: Array[String] = ["ANGLE", "HORIZON", "ACRO"]


static func encode_packet(payload: Dictionary) -> PackedByteArray:
    var out: Dictionary = payload.duplicate(false)
    out["m"] = MAGIC
    out["v"] = PROTOCOL_VER
    return JSON.stringify(out, "", false).to_utf8_buffer()


static func decode_packet(raw: PackedByteArray) -> Dictionary:
    var size: int = raw.size()
    if size < 2 or size > MAX_PACKET_BYTES:
        return {}
    # Hanya objek JSON: harus diawali "{" dan diakhiri "}".
    if raw[0] != 123 or raw[size - 1] != 125:
        return {}
    var json: JSON = JSON.new()
    if json.parse(raw.get_string_from_utf8()) != OK:
        return {}
    var data: Dictionary = read_dict(json.data)
    if read_string(data.get("m"), "", 16) != MAGIC:
        return {}
    if not is_equal_approx(read_float(data.get("v"), -1.0, -1.0, 1000.0), float(PROTOCOL_VER)):
        return {}
    if not PACKET_TYPES.has(read_string(data.get("t"), "", 16)):
        return {}
    return data


# ---------- Pembaca nilai aman ----------

static func read_float(value: Variant, fallback: float, lo: float, hi: float) -> float:
    var kind: int = typeof(value)
    if kind != TYPE_FLOAT and kind != TYPE_INT:
        return fallback
    var number: float = float(value)
    if not is_finite(number):
        return fallback
    return clampf(number, lo, hi)


static func read_int(value: Variant, fallback: int, lo: int, hi: int) -> int:
    return roundi(read_float(value, float(fallback), float(lo), float(hi)))


static func read_bool(value: Variant, fallback: bool = false) -> bool:
    if value is bool:
        return value
    if value is int or value is float:
        return not is_zero_approx(float(value))
    return fallback


static func read_string(value: Variant, fallback: String, max_len: int) -> String:
    if value is String or value is StringName:
        return String(value).left(max_len)
    return fallback


static func read_dict(value: Variant) -> Dictionary:
    if value is Dictionary:
        return value
    return {}


static func read_array(value: Variant) -> Array:
    if value is Array:
        return value
    return []


static func read_mode(value: Variant, fallback: String = "ANGLE") -> String:
    var mode: String = read_string(value, fallback, 8).to_upper()
    if FLIGHT_MODES.has(mode):
        return mode
    return fallback


# ---------- Builder ----------

static func _base(type: String) -> Dictionary:
    return {"m": MAGIC, "v": PROTOCOL_VER, "t": type}


static func make_beacon(pair_id: String, host: String, ip: String) -> Dictionary:
    var pkt: Dictionary = _base(PKT_BEACON)
    pkt["pair_id"] = pair_id.left(PAIR_ID_LEN)
    pkt["host"] = host.left(32)
    pkt["ip"] = ip.left(45)
    return pkt


static func make_discover() -> Dictionary:
    return _base(PKT_DISCOVER)


static func make_pair_req(pair_id: String, dev_id: String, dev_name: String, tel_port: int) -> Dictionary:
    var pkt: Dictionary = _base(PKT_PAIR_REQ)
    pkt["pair_id"] = pair_id.left(PAIR_ID_LEN)
    pkt["dev_id"] = dev_id.left(48)
    pkt["dev_name"] = dev_name.left(32)
    pkt["tel_port"] = clampi(tel_port, 1, 65535)
    return pkt


static func make_pair_wait(msg: String) -> Dictionary:
    var pkt: Dictionary = _base(PKT_PAIR_WAIT)
    pkt["msg"] = msg.left(96)
    return pkt


static func make_pair_ok(token: String, host: String) -> Dictionary:
    var pkt: Dictionary = _base(PKT_PAIR_OK)
    pkt["tk"] = token.left(16)
    pkt["host"] = host.left(32)
    return pkt


static func make_pair_deny(reason: String) -> Dictionary:
    var pkt: Dictionary = _base(PKT_PAIR_DENY)
    pkt["reason"] = reason.left(96)
    return pkt


static func make_ctrl(token: String, seq: int, input: Dictionary) -> Dictionary:
    var pkt: Dictionary = _base(PKT_CTRL)
    pkt["tk"] = token.left(16)
    pkt["seq"] = clampi(seq, 0, 2147483647)
    pkt["th"] = snappedf(read_float(input.get("throttle"), 0.0, 0.0, 1.0), 0.001)
    pkt["yw"] = snappedf(read_float(input.get("yaw"), 0.0, -1.0, 1.0), 0.001)
    pkt["pt"] = snappedf(read_float(input.get("pitch"), 0.0, -1.0, 1.0), 0.001)
    pkt["rl"] = snappedf(read_float(input.get("roll"), 0.0, -1.0, 1.0), 0.001)
    pkt["arm"] = read_bool(input.get("arm"))
    pkt["md"] = read_mode(input.get("mode"))
    pkt["trg"] = read_bool(input.get("trigger_payload"))
    pkt["cam"] = read_bool(input.get("cam_next"))
    pkt["rsp"] = read_bool(input.get("respawn"))
    pkt["rth"] = read_bool(input.get("rth"))
    return pkt


## Selalu mengembalikan schema last_control_input. Paket non-CTRL menghasilkan
## input netral (disarm), jadi pemanggil wajib cek "t" dan token lebih dulu.
static func parse_ctrl_to_input(pkt: Dictionary) -> Dictionary:
    var src: Dictionary = {}
    if read_string(pkt.get("t"), "", 16) == PKT_CTRL:
        src = pkt
    return {
        "throttle": read_float(src.get("th"), 0.0, 0.0, 1.0),
        "yaw": read_float(src.get("yw"), 0.0, -1.0, 1.0),
        "pitch": read_float(src.get("pt"), 0.0, -1.0, 1.0),
        "roll": read_float(src.get("rl"), 0.0, -1.0, 1.0),
        "arm": read_bool(src.get("arm")),
        "mode": read_mode(src.get("md")),
        "trigger_payload": read_bool(src.get("trg")),
        "cam_next": read_bool(src.get("cam")),
        "respawn": read_bool(src.get("rsp")),
        "rth": read_bool(src.get("rth")),
        "source": "android",
    }


static func make_ping(ts_ms: int) -> Dictionary:
    var pkt: Dictionary = _base(PKT_PING)
    pkt["ts"] = maxi(ts_ms, 0)
    return pkt


static func make_pong(ts_ms: int) -> Dictionary:
    var pkt: Dictionary = _base(PKT_PONG)
    pkt["ts"] = maxi(ts_ms, 0)
    return pkt


static func make_unpair(token: String) -> Dictionary:
    var pkt: Dictionary = _base(PKT_UNPAIR)
    pkt["tk"] = token.left(16)
    return pkt


# ---------- ID & token ----------

static func _random_bytes(count: int) -> PackedByteArray:
    var crypto: Crypto = Crypto.new()
    if crypto != null:
        var bytes: PackedByteArray = crypto.generate_random_bytes(count)
        if bytes.size() == count:
            return bytes
    var rng: RandomNumberGenerator = RandomNumberGenerator.new()
    rng.randomize()
    var fallback: PackedByteArray = PackedByteArray()
    for i: int in count:
        fallback.append(rng.randi_range(0, 255))
    return fallback


static func generate_token() -> String:
    return _random_bytes(8).hex_encode()


static func generate_pair_id() -> String:
    var number: int = _random_bytes(4).decode_u32(0) % 1000000
    return str(number).pad_zeros(PAIR_ID_LEN)


# ---------- Jaringan ----------

static func _ip_rank(ip: String) -> int:
    if ip.begins_with("192.168."):
        return 0
    if ip.begins_with("10."):
        return 1
    if ip.begins_with("172."):
        var second: int = ip.get_slice(".", 1).to_int()
        if second >= 16 and second <= 31:
            return 2
    return 3


static func get_local_ipv4_candidates() -> PackedStringArray:
    var found: PackedStringArray = PackedStringArray()
    var addresses: PackedStringArray = IP.get_local_addresses()
    for rank: int in 4:
        for ip: String in addresses:
            if ip.contains(":") or not ip.is_valid_ip_address():
                continue
            if ip.begins_with("127.") or ip.begins_with("169.254.") or ip.begins_with("0."):
                continue
            if _ip_rank(ip) == rank and not found.has(ip):
                found.append(ip)
    return found


static func get_broadcast_addresses(ips: PackedStringArray) -> PackedStringArray:
    var out: PackedStringArray = PackedStringArray(["255.255.255.255"])
    for ip: String in ips:
        var parts: PackedStringArray = ip.split(".")
        if parts.size() != 4 or _ip_rank(ip) > 2:
            continue
        var broadcast: String = "%s.%s.%s.255" % [parts[0], parts[1], parts[2]]
        if not out.has(broadcast):
            out.append(broadcast)
    return out


## IP LAN privat, yang paling mungkin dipakai Wi-Fi di urutan pertama.
## 192.168.56.x (VirtualBox) dan 172.x (WSL/Hyper-V) ditaruh di belakang.
static func get_best_lan_ips() -> PackedStringArray:
    var first: PackedStringArray = PackedStringArray()
    var last: PackedStringArray = PackedStringArray()
    for ip: String in get_local_ipv4_candidates():
        var rank: int = _ip_rank(ip)
        if rank > 2:
            continue
        if rank == 2 or ip.begins_with("192.168.56."):
            last.append(ip)
        else:
            first.append(ip)
    first.append_array(last)
    return first
