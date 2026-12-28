class_name ProceduralAudio
extends Node
## Synthesizer 100% kode, satu AudioStreamGenerator untuk semua suara.

const RATE := 22050.0
const MAX_VOICES := 8
const BOOM_COOLDOWN_MS := 90
const MAX_BOOMS := 2
# kind: [durasi, amplitudo, frekuensi awal sub-bass]
const BLASTS := {
    "small": [0.9, 0.38, 95.0],
    "medium": [1.6, 0.55, 80.0],
    "large": [2.2, 0.7, 70.0],
    "drone": [2.0, 0.68, 105.0],
}

class Voice:
    var kind: String
    var t: float = 0.0
    var dur: float = 0.2
    var delay: float = 0.0
    var amp: float = 0.3
    var freq: float = 1000.0
    var phase: float = 0.0
    var lp: float = 0.0

var _player: AudioStreamPlayer
var _playback: AudioStreamGeneratorPlayback
var _voices: Array[Voice] = []
var _muted: bool = false
var _hum_on: bool = false
var _armed: bool = false
var _armed_override: int = -1
var _rpm_target: float = 0.0
var _rpm: float = 0.0
var _hum_amp: float = 0.0
var _p1: float = 0.0
var _p2: float = 0.0
var _p3: float = 0.0
var _noise_lp: float = 0.0
var _hum_lp: float = 0.0
var _hum_lp2: float = 0.0
var _p4: float = 0.0
var _last_boom_ms: int = -10000
var _buf: PackedVector2Array = PackedVector2Array()


func _ready() -> void:
    add_to_group("procedural_audio")
    # CI headless: jangan sentuh AudioServer sama sekali.
    if DisplayServer.get_name() == "headless":
        set_process(false)
        return
    var gen := AudioStreamGenerator.new()
    gen.mix_rate = RATE
    gen.buffer_length = 0.15
    _player = AudioStreamPlayer.new()
    _player.stream = gen
    add_child(_player)
    _player.play()
    _playback = _player.get_stream_playback() as AudioStreamGeneratorPlayback


func _exit_tree() -> void:
    _voices.clear()
    _playback = null
    if _player != null and is_instance_valid(_player):
        _player.stop()


func _wake() -> void:
    if _playback != null:
        set_process(true)


func start_drone_hum() -> void:
    _hum_on = true
    _wake()


func update_drone_hum(avg_rpm_norm: float, armed: bool) -> void:
    _rpm_target = clampf(avg_rpm_norm, 0.0, 1.0)
    _armed = armed
    if armed:
        _wake()


# Dipanggil FlightWorldMain tiap physics frame.
func update_motor_sound(motor: float, _speed: float = 0.0) -> void:
    _hum_on = true
    var armed := motor > 0.001
    if _armed_override != -1:
        armed = _armed_override == 1
    update_drone_hum(motor if armed else 0.0, armed)


# Dipanggil FlightHUD dengan status ARM asli.
func set_armed(armed: bool) -> void:
    var next_state := 1 if armed else 0
    if next_state == _armed_override:
        return
    var first := _armed_override == -1
    _armed_override = next_state
    _armed = armed
    if armed:
        _wake()
    # Disarm akibat ledakan tidak perlu bip yang menimpa suara ledakan.
    if not first and (armed or Time.get_ticks_msec() - _last_boom_ms > 1500):
        play_beep("arm" if armed else "disarm")


func set_muted(muted: bool) -> void:
    _muted = muted
    if muted:
        _voices.clear()
        _hum_amp = 0.0


func play_explosion(kind: String = "medium") -> void:
    var now := Time.get_ticks_msec()
    if now - _last_boom_ms < BOOM_COOLDOWN_MS:
        return
    _last_boom_ms = now
    var booms: Array[Voice] = []
    for v in _voices:
        if v.kind == "boom":
            booms.append(v)
    if booms.size() >= MAX_BOOMS:
        _voices.erase(booms[0])
    var spec: Array = BLASTS.get(kind, BLASTS["medium"])
    _add_voice("boom", spec[0], spec[1], spec[2])


func play_payload_fuse() -> void:
    _add_voice("fuse", 0.14, 0.2, 1700.0)


func play_impact(strength: float = 0.5) -> void:
    _add_voice("ping", 0.35, clampf(strength, 0.05, 1.0) * 0.35, randf_range(1500.0, 2100.0))


func play_beep(kind: String = "arm") -> void:
    var seq: Array = []
    match kind:
        "arm":
            seq = [[2300.0, 0.0, 0.08], [2700.0, 0.12, 0.12]]
        "disarm":
            seq = [[2700.0, 0.0, 0.08], [2000.0, 0.12, 0.12]]
        "low_battery", "low":
            seq = [[3100.0, 0.0, 0.12], [3100.0, 0.22, 0.12], [3100.0, 0.44, 0.12]]
        "pairing", "connected", "pairing_connected":
            seq = [[1500.0, 0.0, 0.08], [2000.0, 0.1, 0.08], [2600.0, 0.2, 0.16]]
        "warning", "lock":
            seq = [[1200.0, 0.0, 0.07], [1200.0, 0.11, 0.07]]
        _:
            seq = [[2200.0, 0.0, 0.1]]
    for n in seq:
        _add_voice("beep", n[2], 0.14, n[0], n[1])


func _add_voice(kind: String, dur: float, amp: float, freq: float, delay: float = 0.0) -> void:
    if _muted or _playback == null:
        return
    if _voices.size() >= MAX_VOICES:
        var drop := 0
        for i in _voices.size():
            if _voices[i].kind != "boom":
                drop = i
                break
        _voices.remove_at(drop)
    var v := Voice.new()
    v.kind = kind
    v.dur = dur
    v.amp = amp
    v.freq = freq
    v.delay = delay
    _voices.append(v)
    _wake()


func _process(_delta: float) -> void:
    if _playback == null:
        return
    var frames := _playback.get_frames_available()
    if frames <= 0:
        return
    if _buf.size() != frames:
        _buf.resize(frames)
    var silent := _muted or AudioServer.is_bus_mute(0)
    var idle := _voices.is_empty() and _hum_amp < 0.001 and not (_hum_on and _armed)
    if silent or idle:
        _buf.fill(Vector2.ZERO)
        _voices.clear()
        _hum_amp = 0.0
        _playback.push_buffer(_buf)
        set_process(false)
        return
    var dt := 1.0 / RATE
    for i in frames:
        var s := _hum_sample(dt)
        for v in _voices:
            s += _voice_sample(v, dt)
        # Soft clamp: linear sampai 0.6, lalu melengkung halus menuju 0.95.
        if absf(s) > 0.6:
            var x := (absf(s) - 0.6) / 0.35
            s = signf(s) * (0.6 + 0.35 * x / (1.0 + x))
        _buf[i] = Vector2(s, s)
    _playback.push_buffer(_buf)
    for i in range(_voices.size() - 1, -1, -1):
        if _voices[i].t >= _voices[i].dur:
            _voices.remove_at(i)


func _hum_sample(dt: float) -> float:
    _rpm += (_rpm_target - _rpm) * 0.0015
    var want := 0.07 + _rpm * 0.13 if (_hum_on and _armed) else 0.0
    _hum_amp += (want - _hum_amp) * 0.002
    if _hum_amp < 0.001:
        return 0.0
    var f := 90.0 + _rpm * 330.0
    _p1 = fmod(_p1 + f * dt, 1.0)
    _p2 = fmod(_p2 + f * 1.013 * dt, 1.0)
    _p3 = fmod(_p3 + f * 2.99 * dt, 1.0)
    _noise_lp += (randf_range(-1.0, 1.0) - _noise_lp) * 0.35
    # 0 di bawah ~65% throttle, 1 di 100%: meredam desis dan menambah badan.
    var high := smoothstep(0.65, 1.0, _rpm)
    _p4 = fmod(_p4 + f * 0.5 * dt, 1.0)
    var saw := (_p1 * 2.0 - 1.0) * 0.45 + (_p2 * 2.0 - 1.0) * 0.35
    var harm := (_p3 * 2.0 - 1.0) * (0.08 + _rpm * 0.1) * (1.0 - 0.6 * high)
    var warm := sin(_p4 * TAU) * 0.22 * high
    var raw := saw + harm + _noise_lp * (0.15 + _rpm * 0.18) * (1.0 - 0.35 * high)
    # Low-pass dua tahap: tahap kedua hanya terasa di throttle tinggi.
    _hum_lp += (raw - _hum_lp) * lerpf(0.9, 0.45, _rpm * _rpm)
    _hum_lp2 += (_hum_lp - _hum_lp2) * lerpf(1.0, 0.5, high)
    return (_hum_lp2 * (1.0 + 0.12 * high) + warm) * _hum_amp


func _voice_sample(v: Voice, dt: float) -> float:
    if v.delay > 0.0:
        v.delay -= dt
        return 0.0
    if v.t >= v.dur:
        return 0.0
    var t := v.t
    v.t += dt
    var k := 1.0 - t / v.dur
    match v.kind:
        "boom":
            # Rumble noise yang makin gelap + sub-bass turun + serpihan acak di ekor.
            var cutoff := 0.03 + 0.4 * exp(-t * 6.0)
            v.lp += (randf_range(-1.0, 1.0) - v.lp) * cutoff
            v.phase = fmod(v.phase + lerpf(28.0, v.freq, exp(-t * 4.0)) * dt, 1.0)
            var rumble := v.lp * 1.6 * exp(-t * 2.8)
            var sub_bass := sin(v.phase * TAU) * exp(-t * 2.0)
            var debris := 0.0
            if t > 0.18 and randf() < 0.012 * k:
                debris = randf_range(-0.55, 0.55)
            var attack := minf(1.0, t * 250.0)
            return (rumble + sub_bass + debris) * v.amp * k * attack
        "fuse":
            var progress := t / v.dur
            v.phase = fmod(v.phase + v.freq * (1.0 + progress * 1.2) * dt, 1.0)
            var envelope := minf(1.0, minf(t, v.dur - t) * 200.0)
            return sin(v.phase * TAU) * v.amp * maxf(envelope, 0.0)
        "ping":
            var w := TAU * v.freq * t
            var tone := sin(w) * 0.6 + sin(w * 1.51) * 0.3 + sin(w * 2.29) * 0.2
            return tone * exp(-t * 14.0) * v.amp
        _:
            v.phase = fmod(v.phase + v.freq * dt, 1.0)
            var edge := minf(1.0, minf(t, v.dur - t) * 300.0)
            return (v.amp if v.phase < 0.5 else -v.amp) * maxf(0.0, edge)
