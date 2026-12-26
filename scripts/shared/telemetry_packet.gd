class_name TelemetryPacket
extends RefCounted
## Builder/parser paket telemetri (t = "TEL").

const MSG_MAX_BYTES: int = 64


static func make_default() -> Dictionary:
    return {
        "bat_v": 0.0,
        "bat_pct": 100.0,
        "bat_a": 0.0,
        "alt": 0.0,
        "spd": 0.0,
        "hdg": 0.0,
        "pit": 0.0,
        "rol": 0.0,
        "arm": false,
        "mode": "ANGLE",
        "dmg": 0,
        "sig": 100,
        "payload": 0,
        "pos_x": 0.0,
        "pos_y": 0.0,
        "pos_z": 0.0,
        "msg": "",
        "ping_ms": 0,
    }


static func _num(value: Variant, lo: float, hi: float, fallback: float = 0.0) -> float:
    return snappedf(NetProtocol.read_float(value, fallback, lo, hi), 0.01)


# Buang karakter kontrol dan batasi ukuran UTF-8 agar paket tetap < 512 byte.
static func _clean_msg(value: Variant) -> String:
    var text: String = NetProtocol.read_string(value, "", MSG_MAX_BYTES)
    var out: String = ""
    var used: int = 0
    for i: int in text.length():
        var code: int = text.unicode_at(i)
        if code < 32 or code == 127:
            continue
        var piece: String = String.chr(code)
        used += piece.to_utf8_buffer().size()
        if used > MSG_MAX_BYTES:
            break
        out += piece
    return out


static func sanitize(raw: Dictionary) -> Dictionary:
    var heading: float = NetProtocol.read_float(raw.get("hdg"), 0.0, -100000.0, 100000.0)
    return {
        "bat_v": _num(raw.get("bat_v"), 0.0, 60.0),
        "bat_pct": _num(raw.get("bat_pct"), 0.0, 100.0, 100.0),
        "bat_a": _num(raw.get("bat_a"), 0.0, 500.0),
        "alt": _num(raw.get("alt"), -1000.0, 10000.0),
        "spd": _num(raw.get("spd"), 0.0, 500.0),
        "hdg": snappedf(wrapf(heading, 0.0, 360.0), 0.01),
        "pit": _num(raw.get("pit"), -180.0, 180.0),
        "rol": _num(raw.get("rol"), -180.0, 180.0),
        "arm": NetProtocol.read_bool(raw.get("arm")),
        "mode": NetProtocol.read_mode(raw.get("mode")),
        "dmg": NetProtocol.read_int(raw.get("dmg"), 0, 0, 100),
        "sig": NetProtocol.read_int(raw.get("sig"), 100, 0, 100),
        "payload": NetProtocol.read_int(raw.get("payload"), 0, 0, 999),
        "pos_x": _num(raw.get("pos_x"), -100000.0, 100000.0),
        "pos_y": _num(raw.get("pos_y"), -100000.0, 100000.0),
        "pos_z": _num(raw.get("pos_z"), -100000.0, 100000.0),
        "msg": _clean_msg(raw.get("msg")),
        "ping_ms": NetProtocol.read_int(raw.get("ping_ms"), 0, 0, 60000),
    }


static func to_net_dict(t: Dictionary) -> Dictionary:
    var pkt: Dictionary = sanitize(t)
    pkt["t"] = NetProtocol.PKT_TEL
    pkt["m"] = NetProtocol.MAGIC
    pkt["v"] = NetProtocol.PROTOCOL_VER
    return pkt


static func from_net_dict(pkt: Dictionary) -> Dictionary:
    if NetProtocol.read_string(pkt.get("t"), "", 16) != NetProtocol.PKT_TEL:
        return {}
    return sanitize(pkt)


static func format_hud_summary(t: Dictionary) -> String:
    var d: Dictionary = sanitize(t)
    var armed: String = "ARMED" if d["arm"] else "DISARMED"
    var text: String = "%s | %s | BAT %.1fV %d%% %.1fA" % [
        d["mode"], armed, d["bat_v"], roundi(d["bat_pct"]), d["bat_a"],
    ]
    text += " | ALT %.1fm | SPD %.1fm/s | HDG %03d" % [d["alt"], d["spd"], int(d["hdg"])]
    text += " | DMG %d%% | SIG %d%% | PL %d | %dms" % [d["dmg"], d["sig"], d["payload"], d["ping_ms"]]
    var msg: String = d["msg"]
    if not msg.is_empty():
        text += " | " + msg
    return text
