class_name ProceduralAudio
extends Node
## Synthesizer 100% kode, satu AudioStreamGenerator untuk semua suara.

const RATE := 22050.0
const MAX_VOICES := 8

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


func _ready() -> void:
    add_to_group("procedural_audio")
    # CI headless: jangan sentuh AudioServer sama sekali.
    if DisplayServer.get_name() == "headless":
        set_process(false)
        return
    var gen := AudioStreamGenerator.new()
    gen.mix_rate = RATE
    gen.buffer_length = 0.12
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


func start_drone_hum() -> void:
    _hum_on = true


func update_drone_hum(avg_rpm_norm: float, armed: bool) -> void:
    _rpm_target = clampf(avg_rpm_norm, 0.0, 1.0)
    _armed = armed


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
    if not first:
        play_beep("arm" if armed else "disarm")


func set_muted(muted: bool) -> void:
    _muted = muted
    if muted:
        _voices.clear()
        _hum_amp = 0.0


func play_explosion(intensity: float = 1.0) -> void:
    _add_voice("boom", 1.6, clampf(intensity, 0.1, 1.5) * 0.6, 60.0)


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
        _voices.pop_front()
    var v := Voice.new()
    v.kind = kind
    v.dur = dur
    v.amp = amp
    v.freq = freq
    v.delay = delay
    _voices.append(v)


func _process(_delta: float) -> void:
    if _playback == null:
        return
    var frames := _playback.get_frames_available()
    if frames <= 0:
        return
    var buf := PackedVector2Array()
    buf.resize(frames)
    var silent := _muted or AudioServer.is_bus_mute(0)
    var idle := _voices.is_empty() and _hum_amp < 0.001 and not (_hum_on and _armed)
    if silent or idle:
        buf.fill(Vector2.ZERO)
        _voices.clear()
        _hum_amp = 0.0
        _playback.push_buffer(buf)
        return
    var dt := 1.0 / RATE
    for i in frames:
        var s := _hum_sample(dt)
        for v in _voices:
            s += _voice_sample(v, dt)
        s = clampf(s, -0.95, 0.95)
        buf[i] = Vector2(s, s)
    _playback.push_buffer(buf)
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
    var saw := (_p1 * 2.0 - 1.0) * 0.45 + (_p2 * 2.0 - 1.0) * 0.35
    var harm := (_p3 * 2.0 - 1.0) * (0.08 + _rpm * 0.2)
    return (saw + harm + _noise_lp * (0.15 + _rpm * 0.3)) * _hum_amp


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
            var cutoff := 0.02 + 0.45 * exp(-t * 6.0)
            v.lp += (randf_range(-1.0, 1.0) - v.lp) * cutoff
            v.phase = fmod(v.phase + lerpf(28.0, v.freq, exp(-t * 3.0)) * dt, 1.0)
            return (v.lp * 1.6 * exp(-t * 3.5) + sin(v.phase * TAU) * exp(-t * 2.2)) * v.amp * k
        "ping":
            var w := TAU * v.freq * t
            var tone := sin(w) * 0.6 + sin(w * 1.51) * 0.3 + sin(w * 2.29) * 0.2
            return tone * exp(-t * 14.0) * v.amp
        _:
            v.phase = fmod(v.phase + v.freq * dt, 1.0)
            var edge := minf(1.0, minf(t, v.dur - t) * 300.0)
            return (v.amp if v.phase < 0.5 else -v.amp) * maxf(0.0, edge)
