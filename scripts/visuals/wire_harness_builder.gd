class_name WireHarnessBuilder
extends RefCounted
## Kabel 3D melengkung (Catmull-Rom). Semua kabel digabung ke satu ArrayMesh (warna per vertex).

const SIDES: int = 4
const STEPS: int = 3

func build_wires(parent: Node3D, config: Dictionary, motor_positions: Array, battery_pos: Vector3, fc_pos: Vector3, esc_pos: Vector3, payload_pos: Vector3) -> Node3D:
	var group := Node3D.new()
	group.name = "WiresGroup"
	parent.add_child(group)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var wiring: Dictionary = {}
	if config.get("wiring") is Dictionary:
		wiring = config["wiring"]
	var auto: bool = bool(wiring.get("auto_wired", wiring.get("auto", true)))

	# Kabel fase motor
	var phase: Array = ["#151515", "#d92b2b", "#f2c230"] if auto else ["#ff7a00", "#ff2fa0", "#00d5ff"]
	for motor in motor_positions:
		var m: Vector3 = motor
		var flat := Vector3(m.x, 0.0, m.z)
		var side: Vector3 = flat.normalized().cross(Vector3.UP)
		for i in 3:
			var off: Vector3 = side * (i - 1) * 0.0028
			var start: Vector3 = esc_pos + flat.normalized() * 0.018 + off
			var mid := Vector3(m.x * 0.55, 0.007, m.z * 0.55) + off
			_wire(st, [start, mid, m + off * 0.6 + Vector3(0, -0.006, 0)], 0.0011, phase[i])

	# Daya baterai -> XT60 ESC
	var power: Array = ["#d91f1f", "#101010"] if auto else ["#ff7a00", "#7b2cff"]
	var batt_tail: Vector3 = battery_pos + Vector3(0, 0, 0.042)
	var xt60: Vector3 = esc_pos + Vector3(0, 0.002, 0.038)
	for i in 2:
		var off := Vector3(-0.004 + i * 0.008, 0, 0)
		var loop: Vector3 = (batt_tail + xt60) * 0.5 + Vector3(0, 0, 0.028)
		_wire(st, [batt_tail + off, loop + off, xt60 + off], 0.0022, power[i])

	# Sinyal ESC -> FC
	var arduino: bool = PartGeometryLib.part_id(config, "fc").begins_with("arduino_")
	var signal_colors: Array = ["#e03131", "#f08c00", "#ffd43b", "#37b24d", "#1c7ed6", "#9c36b5"] if arduino else ["#7d838c", "#222222", "#7d838c", "#222222"]
	if not auto:
		signal_colors = ["#ff2fa0", "#00d5ff", "#ff2fa0", "#00d5ff"]
	for i in signal_colors.size():
		var off := Vector3((i - signal_colors.size() * 0.5) * 0.0022, 0, 0)
		var a: Vector3 = esc_pos + off + Vector3(0, 0.002, 0.017)
		var b: Vector3 = fc_pos + off + Vector3(0, 0.001, 0.017)
		_wire(st, [a, (a + b) * 0.5 + Vector3(0, 0, 0.012), b], 0.0006, signal_colors[i])

	# Kamera (depan) dan coax antena VTX (belakang)
	if PartGeometryLib.part_id(config, "camera", "cam_analog_1200tvl") not in ["cam_none", "none", ""]:
		var gimbal: bool = PartGeometryLib.part_id(config, "camera", "cam_analog_1200tvl").contains("gimbal")
		var cam_mid: Vector3 = Vector3(0.012, 0.004, -0.048) if gimbal else fc_pos + Vector3(0.016, 0.006, -0.036)
		var cam_end: Vector3 = Vector3(0.0, -0.004, -0.045) if gimbal else Vector3(0.008, 0.016, -0.058)
		_wire(st, [fc_pos + Vector3(0.008, 0, -0.017), cam_mid, cam_end], 0.0009, "#3a3f46" if auto else "#00d5ff")
	if PartGeometryLib.part_id(config, "vtx", "vtx_analog_600mw") not in ["vtx_none", "none", ""]:
		_wire(st, [fc_pos + Vector3(-0.009, 0, 0.017), Vector3(-0.018, 0.026, 0.045), Vector3(0, 0.032, 0.062)], 0.0012, "#343a40" if auto else "#ff7a00")

	# Payload / servo
	var payload: String = PartGeometryLib.part_id(config, "payload", "none")
	if payload != "none" and not payload.is_empty():
		var colors: Array = ["#6b4423", "#d92b2b", "#f08c00"] if auto else ["#ff2fa0", "#00d5ff", "#7b2cff"]
		for i in 3:
			var off := Vector3(0.022 + i * 0.0022, 0, 0)
			_wire(st, [fc_pos + off * 0.7, esc_pos + off + Vector3(0.012, -0.012, 0), payload_pos + Vector3(off.x * 0.3, 0.012, 0)], 0.0007, colors[i])

	var wires := MeshInstance3D.new()
	wires.name = "WireMesh"
	wires.mesh = st.commit()
	wires.material_override = PartGeometryLib.get_vertex_color_material(0.0, 0.85)
	group.add_child(PartGeometryLib.no_shadow(wires))

	var plug: MeshInstance3D = PartGeometryLib.make_box(Vector3(0.016, 0.008, 0.01), PartGeometryLib.get_material("#f2c230", 0.0, 0.5), xt60)
	group.add_child(PartGeometryLib.no_shadow(plug))
	return group

func _wire(st: SurfaceTool, points: Array, radius: float, color_hex: String) -> void:
	var path: Array[Vector3] = []
	for i in points.size() - 1:
		var p0: Vector3 = points[maxi(i - 1, 0)]
		var p1: Vector3 = points[i]
		var p2: Vector3 = points[i + 1]
		var p3: Vector3 = points[mini(i + 2, points.size() - 1)]
		for s in STEPS:
			path.append(p1.cubic_interpolate(p2, p0, p3, s / float(STEPS)))
	path.append(points[points.size() - 1])
	# Buang titik kembar/tidak valid agar tidak ada vertex liar
	var clean: Array[Vector3] = []
	for point in path:
		if point.is_finite() and (clean.is_empty() or clean[clean.size() - 1].distance_to(point) > 0.00005):
			clean.append(point)
	path = clean
	if path.size() < 2:
		return

	var rings: Array = []
	var normal := Vector3.ZERO
	for i in path.size():
		var tangent: Vector3 = (path[mini(i + 1, path.size() - 1)] - path[maxi(i - 1, 0)]).normalized()
		normal -= tangent * normal.dot(tangent)
		if normal.length() < 0.001:
			normal = tangent.cross(Vector3.UP if absf(tangent.y) < 0.9 else Vector3.RIGHT)
		normal = normal.normalized()
		var binormal: Vector3 = tangent.cross(normal).normalized()
		var ring: Array = []
		for k in SIDES:
			var a: float = TAU * k / float(SIDES)
			ring.append(path[i] + (normal * cos(a) + binormal * sin(a)) * radius)
		rings.append(ring)

	st.set_color(PartGeometryLib.hex_to_color(color_hex))
	for i in rings.size() - 1:
		for k in SIDES:
			var n: int = (k + 1) % SIDES
			var outward: Vector3 = (rings[i][k] + rings[i][n]) * 0.5 - path[i]
			PartGeometryLib.add_quad(st, rings[i][k], rings[i + 1][k], rings[i + 1][n], rings[i][n], outward)
