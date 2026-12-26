class_name MotorMixer
extends RefCounted

var motor_count: int = 0
var throttle_mix: Array = []
var roll_mix: Array = []
var pitch_mix: Array = []
var yaw_mix: Array = []
var warnings: Array = []

static func parse_motor(entry: Variant) -> Dictionary:
    var pos: Vector3 = Vector3.ZERO
    var spin: float = 1.0
    var raw: Variant = entry
    if entry is Dictionary:
        var d: Dictionary = entry
        spin = float(d.get("dir", d.get("spin", 1)))
        raw = d.get("pos", d.get("position", [d.get("x", 0.0), d.get("y", 0.0), d.get("z", 0.0)]))
    if raw is Vector3:
        pos = raw
    elif raw is Array and raw.size() >= 3:
        pos = Vector3(float(raw[0]), float(raw[1]), float(raw[2]))
        if raw.size() >= 4:
            spin = float(raw[3])
    return {"pos": pos, "dir": 1.0 if spin >= 0.0 else -1.0}

func build_matrix(motor_layout: Array, prop_direction_reversed: bool = false) -> void:
    warnings = []
    motor_count = motor_layout.size()
    throttle_mix = _zeros(motor_count)
    roll_mix = _zeros(motor_count)
    pitch_mix = _zeros(motor_count)
    yaw_mix = _zeros(motor_count)
    if motor_count == 0:
        warnings.append("motor_layout kosong")
        return

    var motors: Array = []
    var radius: float = 0.001
    for entry: Variant in motor_layout:
        var m: Dictionary = parse_motor(entry)
        var p: Vector3 = m["pos"]
        radius = maxf(radius, Vector2(p.x, p.z).length())
        motors.append(m)

    # Baris efektivitas: thrust, roll kanan, pitch turun, yaw kanan
    var rows: Array = [[], [], [], []]
    var yaw_sign: float = 1.0 if prop_direction_reversed else -1.0
    for m: Dictionary in motors:
        var p: Vector3 = m["pos"]
        rows[0].append(1.0)
        rows[1].append(-p.x / radius)
        rows[2].append(p.z / radius)
        rows[3].append(yaw_sign * float(m["dir"]))

    # Hanya pakai sumbu yang independen (frame aneh bisa kehilangan otoritas)
    var active: Array = []
    var basis: Array = []
    var labels: Array = ["thrust", "roll", "pitch", "yaw"]
    for axis: int in 4:
        var v: Array = rows[axis].duplicate()
        for b: Array in basis:
            var proj: float = _dot(v, b)
            for i: int in motor_count:
                v[i] -= proj * float(b[i])
        var length: float = sqrt(_dot(v, v))
        if length > 0.05:
            for i: int in motor_count:
                v[i] /= length
            basis.append(v)
            active.append(axis)
        else:
            warnings.append("Tidak ada otoritas independen untuk " + str(labels[axis]))

    # Pseudo-inverse: M = A^T (A A^T)^-1
    var n: int = active.size()
    var gram: Array = []
    for r: int in n:
        var line: Array = []
        for c: int in n:
            line.append(_dot(rows[active[r]], rows[active[c]]))
        gram.append(line)
    var inv: Array = _invert(gram)
    var columns: Array = [throttle_mix, roll_mix, pitch_mix, yaw_mix]
    for c: int in n:
        var col: Array = columns[active[c]]
        for i: int in motor_count:
            var total: float = 0.0
            for r: int in n:
                total += float(rows[active[r]][i]) * float(inv[r][c])
            col[i] = total

    for i: int in motor_count:
        if float(throttle_mix[i]) < -0.001:
            warnings.append("Frame tidak seimbang: motor %d tidak bisa dibantu throttle" % (i + 1))
        throttle_mix[i] = maxf(float(throttle_mix[i]), 0.0)
    _normalize(throttle_mix)
    _normalize(roll_mix)
    _normalize(pitch_mix)
    _normalize(yaw_mix)

func mix(throttle: float, roll_out: float, pitch_out: float, yaw_out: float) -> Array:
    var out: Array = _zeros(motor_count)
    if motor_count == 0:
        return out
    var rp: Array = _zeros(motor_count)
    var yw: Array = _zeros(motor_count)
    for i: int in motor_count:
        rp[i] = roll_out * float(roll_mix[i]) + pitch_out * float(pitch_mix[i])
        yw[i] = yaw_out * float(yaw_mix[i])

    # Saturasi: korbankan yaw dulu, baru skala roll/pitch
    var rp_range: float = float(rp.max()) - float(rp.min())
    var yaw_range: float = float(yw.max()) - float(yw.min())
    var rp_scale: float = 1.0 / maxf(rp_range, 1.0)
    var yaw_scale: float = 1.0
    if yaw_range > 0.0:
        yaw_scale = clampf((1.0 - rp_range * rp_scale) / yaw_range, 0.0, 1.0)

    for i: int in motor_count:
        out[i] = clampf(throttle, 0.0, 1.0) * float(throttle_mix[i]) + float(rp[i]) * rp_scale + float(yw[i]) * yaw_scale

    # Airmode: geser sepanjang kolom throttle agar torsi tidak berubah
    var low: float = -INF
    var high: float = INF
    for i: int in motor_count:
        var t: float = float(throttle_mix[i])
        if t > 0.01:
            low = maxf(low, -float(out[i]) / t)
            high = minf(high, (1.0 - float(out[i])) / t)
    var shift: float = 0.0
    if low <= high:
        shift = clampf(0.0, low, high)
    elif is_finite(low) and is_finite(high):
        shift = (low + high) * 0.5
    for i: int in motor_count:
        out[i] = clampf(float(out[i]) + shift * float(throttle_mix[i]), 0.0, 1.0)
    return out

func _zeros(n: int) -> Array:
    var a: Array = []
    a.resize(n)
    a.fill(0.0)
    return a

func _dot(a: Array, b: Array) -> float:
    var total: float = 0.0
    for i: int in a.size():
        total += float(a[i]) * float(b[i])
    return total

func _normalize(a: Array) -> void:
    var peak: float = 0.0
    for v: float in a:
        peak = maxf(peak, absf(v))
    if peak < 0.000001:
        return
    for i: int in a.size():
        a[i] = float(a[i]) / peak

func _invert(source: Array) -> Array:
    var n: int = source.size()
    var a: Array = []
    for r: int in n:
        var line: Array = source[r].duplicate()
        for c: int in n:
            line.append(1.0 if r == c else 0.0)
        a.append(line)
    for c: int in n:
        var pivot: int = c
        for r: int in range(c + 1, n):
            if absf(float(a[r][c])) > absf(float(a[pivot][c])):
                pivot = r
        var swap: Array = a[c]
        a[c] = a[pivot]
        a[pivot] = swap
        var div: float = float(a[c][c])
        if absf(div) < 0.000000001:
            continue
        for k: int in 2 * n:
            a[c][k] = float(a[c][k]) / div
        for r: int in n:
            if r == c:
                continue
            var factor: float = float(a[r][c])
            for k: int in 2 * n:
                a[r][k] = float(a[r][k]) - factor * float(a[c][k])
    var result: Array = []
    for r: int in n:
        result.append(a[r].slice(n))
    return result
