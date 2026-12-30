class_name DroneMeshBuilder
extends Node3D
## Visual drone modular untuk DronePhysicsBody dan Workbench.

const CATALOG_PATH: String = "res://scripts/data/parts_catalog.gd"
const BLUR_RPM: float = 2500.0
const Polish = preload("res://scripts/visuals/v6_11_polish.gd")

var prop_nodes: Array = []
var prop_dirs: Array = []
var low_battery: bool = false

var _groups: Dictionary = {}
var _base_pos: Dictionary = {}
var _discs: Array = []
var _leds: Array = []
var _halos: Array = []
var _config: Dictionary = {}
var _catalog: Variant = null
var _camera_mount := Transform3D(Basis(), Vector3(0, 0.02, -0.08))
var _bounding_radius: float = 0.2
var _highlight_slot: String = ""
var _overheat: bool = false
var _exploded: bool = false
var _time: float = 0.0
var _hl_mat: StandardMaterial3D = null
var _heat_mat: StandardMaterial3D = null
var _tween: Tween = null
var _wire_args: Array = []
var _destroyed: bool = false
var _flash_active: bool = false
var _flash_phase: float = 0.0
var _flash_mat: StandardMaterial3D = null
var _mesh_cache: Dictionary = {}

func build_drone(config: Dictionary, parts_catalog_ref = null) -> void:
	_clear()
	_config = config
	_catalog = parts_catalog_ref
	if _catalog == null and ResourceLoader.exists(CATALOG_PATH):
		var script: Variant = load(CATALOG_PATH)
		if script is GDScript and script.can_instantiate():
			_catalog = script.new()

	for group_name in ["FrameGroup", "MotorsGroup", "PropsGroup", "ElectronicsGroup", "BatteryGroup", "CameraGroup", "VtxGroup", "PayloadGroup", "LedsGroup", "ReceiverGroup"]:
		_add_group(group_name, self)
	_add_group("EscBoard", _groups["ElectronicsGroup"])
	_add_group("FcBoard", _groups["ElectronicsGroup"])
	_add_group("BodyShell", _groups["FrameGroup"])

	var frame_id: String = _id("frame", "freestyle_5in_cf")
	var frame: Dictionary = _spec("frame", frame_id)
	var kind: String = (frame_id + " " + str(frame.get("type", "")) + " " + str(frame.get("name", ""))).to_lower()
	var ducted: bool = kind.contains("duct") or kind.contains("whoop") or kind.contains("cine")
	var shell: bool = kind.contains("fold") or kind.contains("toy") or kind.contains("e88")

	var prop: Dictionary = _spec("propeller", _id("propeller", "prop_5x43x3_freestyle"))
	var diameter: float = float(prop.get("diameter_m", 0.127))
	var blades: int = int(prop.get("blades", 2 if shell else 3))
	var pitch: float = rad_to_deg(atan(float(prop.get("pitch_m", 0.109)) / (PI * diameter * 0.75)))

	var arm: float = float(frame.get("arm_len_m", maxf(diameter * 0.8, 0.08)))
	var positions: Array = []
	var dirs: Array = []
	var layout: Variant = config.get("motor_layout", frame.get("motor_layout", []))
	if layout is Array:
		for entry in layout:
			if entry is Dictionary:
				var p: Vector3 = _to_vec3(entry.get("pos"), Vector3.ZERO)
				p.y = -0.014 if p.y < 0.0 else 0.014
				positions.append(p)
				dirs.append(int(entry.get("dir", 1)))
	if positions.is_empty():
		var count: int = int(config.get("motor_count", 4))
		var plan: Array = _motor_plan("hex" if count == 6 else ("octo" if count == 8 else "quad"))
		for i in plan[0].size():
			var angle: float = deg_to_rad(float(plan[0][i]))
			positions.append(Vector3(sin(angle) * arm, 0.014, -cos(angle) * arm))
			dirs.append(plan[1][i])
	var coax: bool = false
	var reach: float = 0.0
	for p in positions:
		coax = coax or p.y < 0.0
		reach = maxf(reach, Vector2(p.x, p.z).length())

	_build_frame(frame, positions, diameter, ducted, shell, kind)
	_build_motors_props(positions, dirs, coax, diameter, blades, pitch, prop)
	var esc_pos := Vector3(0, 0.008, 0)
	var fc_pos := Vector3(0, 0.02, 0)
	_build_electronics(esc_pos, fc_pos)
	var battery_pos: Vector3 = _to_vec3(config.get("battery_offset"), Vector3(0, 0.048, 0))
	_build_battery(battery_pos)
	_build_camera()
	_build_vtx(shell)
	var payload_pos := Vector3(0, -0.028, 0)
	_bounding_radius = reach + diameter * 0.5
	_build_payload(payload_pos)
	_build_receiver()
	_build_leds(positions)

	_wire_args = [positions, battery_pos, fc_pos, esc_pos, payload_pos]
	_build_wire_group()
	_build_flash(positions)

	for group_name in _groups:
		_base_pos[group_name] = _groups[group_name].position
	if _exploded:
		_apply_explode(false)
	_refresh_overlays()
	set_destroyed_visual(_destroyed)

func _clear() -> void:
	if _tween != null:
		_tween.kill()
		_tween = null
	for child in get_children():
		if child.name.ends_with("Group"):
			remove_child(child)
			child.queue_free()
	_groups.clear()
	_mesh_cache.clear()
	_base_pos.clear()
	_discs.clear()
	_leds.clear()
	_halos.clear()
	prop_nodes.clear()
	prop_dirs.clear()

func _add_group(group_name: String, parent: Node) -> void:
	var node := Node3D.new()
	node.name = group_name
	parent.add_child(node)
	_groups[group_name] = node

func _put(group_name: String, node: Node3D) -> Node3D:
	_groups[group_name].add_child(node)
	return node

## Seperti _put, tetapi tanpa bayangan (pin, baut, LED, antena tipis).
func _put_small(group_name: String, mesh: MeshInstance3D) -> void:
	_put(group_name, PartGeometryLib.no_shadow(mesh))

func _id(slot: String, fallback: String) -> String:
	return PartGeometryLib.part_id(_config, slot, fallback)

func _spec(slot: String, id: String) -> Dictionary:
	if _catalog != null:
		if _catalog.has_method("get_part"):
			var result: Variant = _catalog.call("get_part", slot, id)
			if result is Dictionary:
				return result
	return {}

func _color(spec: Dictionary, fallback: String) -> String:
	return str(spec.get("color_hex", fallback))

func _mat(hex: String, metallic: float = 0.0, roughness: float = 0.6, emission: float = 0.0, transparency: float = 0.0) -> StandardMaterial3D:
	return PartGeometryLib.get_material(hex, metallic, roughness, emission, transparency)

func _to_vec3(value: Variant, fallback: Vector3) -> Vector3:
	if value is Vector3:
		return value
	if value is Array and value.size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	if value is Dictionary:
		return Vector3(float(value.get("x", fallback.x)), float(value.get("y", fallback.y)), float(value.get("z", fallback.z)))
	return fallback

# Sudut dari depan (searah jarum jam dilihat dari atas); dir 1 = CCW
func _motor_plan(layout: String) -> Array:
	if layout.contains("coax") or layout.contains("x8"):
		return [[45, 225, -45, 135, 45, 225, -45, 135], [1, 1, -1, -1, -1, -1, 1, 1]]
	if layout.contains("hex"):
		return [[90, -90, -30, 150, 30, -150], [-1, 1, -1, 1, 1, -1]]
	if layout.contains("octo"):
		return [[22.5, 67.5, 112.5, 157.5, 202.5, 247.5, 292.5, 337.5], [1, -1, 1, -1, 1, -1, 1, -1]]
	if layout.contains("tri"):
		return [[60, -60, 180], [1, -1, 1]]
	if layout.contains("plus"):
		return [[90, 270, 0, 180], [1, 1, -1, -1]]
	return [[45, 225, -45, 135], [1, 1, -1, -1]]

func _build_frame(frame: Dictionary, positions: Array, diameter: float, ducted: bool, shell: bool, kind: String) -> void:
	var carbon: StandardMaterial3D = Polish.carbon_material()
	var alu: StandardMaterial3D = _mat(_color(frame, "#3b82f6"), 0.85, 0.3)
	var scale_xz: float = clampf(float(frame.get("arm_len_m", 0.11)) / 0.11, 0.7, 2.0)
	for y in [0.0, 0.028]:
		_put("FrameGroup", PartGeometryLib.make_box(Vector3(0.05 * scale_xz, 0.004, 0.11 * scale_xz), carbon, Vector3(0, y, 0)))
	for x in [-0.021, 0.021]:
		for z in [-0.045, 0.045]:
			_put_small("FrameGroup", PartGeometryLib.make_cylinder(0.0028, 0.028, alu, Vector3(x, 0.014, z), -1.0, 8))
	for p in positions:
		var m: Vector3 = p
		if m.y < 0.0:
			continue
		var flat := Vector3(m.x, 0, m.z)
		var bar: MeshInstance3D = PartGeometryLib.make_box(Vector3(0.015, 0.006, flat.length()), carbon, flat * 0.5)
		bar.rotation.y = atan2(-m.x, -m.z)
		_put("FrameGroup", bar)
		_put("FrameGroup", PartGeometryLib.make_cylinder(0.016, 0.006, carbon, flat))
		if ducted:
			var center := Vector3(m.x, 0.033, m.z)
			var ring_r: float = diameter * 0.53
			_put("FrameGroup", PartGeometryLib.make_duct_ring(ring_r, 0.022, 0.004, _mat("#2b2f36", 0.1, 0.55), center))
			for k in 3:
				var spoke: Vector3 = Vector3.RIGHT.rotated(Vector3.UP, TAU * k / 3.0) * ring_r
				_put("FrameGroup", PartGeometryLib.make_tube_between(flat, center + spoke - Vector3(0, 0.01, 0), 0.0016, carbon))

	if shell:
		var body: StandardMaterial3D = _mat(_color(frame, "#d9dde3"), 0.15, 0.35)
		var hull: MeshInstance3D = PartGeometryLib.make_sphere(0.04, body, Vector3(0, 0.038, 0.004))
		hull.scale = Vector3(1.0, 0.75, 1.9)
		_put("BodyShell", hull)
		_put("BodyShell", PartGeometryLib.make_box(Vector3(0.02, 0.003, 0.065), _mat("#1f2937", 0.3, 0.2), Vector3(0, 0.069, 0)))

	if kind.contains("fold") or kind.contains("heavy") or kind.contains("hex") or kind.contains("octo") or kind.contains("industrial") or kind.contains("x_class") or kind.contains("10in"):
		var gear: StandardMaterial3D = _mat("#22252b", 0.3, 0.5)
		for x in [-0.04, 0.04]:
			for z in [-0.035, 0.035]:
				_put("FrameGroup", PartGeometryLib.make_tube_between(Vector3(x * 0.5, 0, z), Vector3(x * 1.4, -0.065, z), 0.003, gear))
			_put("FrameGroup", PartGeometryLib.make_tube_between(Vector3(x * 1.4, -0.065, -0.06), Vector3(x * 1.4, -0.065, 0.06), 0.004, gear))

func _build_motors_props(positions: Array, dirs: Array, coax: bool, diameter: float, blades: int, pitch: float, prop: Dictionary) -> void:
	var motor: Dictionary = _spec("motor", _id("motor", "bl_2207_1950kv"))
	var bell: StandardMaterial3D = _mat(_color(motor, "#d6336c"), 0.9, 0.25)
	var copper: StandardMaterial3D = _mat("#c46a32", 0.8, 0.35)
	var steel: StandardMaterial3D = _mat("#cfd4da", 1.0, 0.2)
	var blade_mat: StandardMaterial3D = _mat(_color(prop, "#22b8cf"), 0.1, 0.3)
	var disc_color: Color = PartGeometryLib.hex_to_color(_color(prop, "#22b8cf"))
	var r: float = clampf(diameter * 0.11, 0.007, 0.022)
	for i in positions.size():
		var m: Vector3 = positions[i]
		var up: float = -1.0 if coax and m.y < 0.0 else 1.0
		var base := Vector3(m.x, m.y - 0.014 if up > 0.0 else -0.003, m.z)
		_put("MotorsGroup", PartGeometryLib.make_cylinder(r * 0.8, 0.007, copper, base + Vector3(0, up * 0.009, 0)))
		_put("MotorsGroup", PartGeometryLib.make_cylinder(r, 0.003, bell, base + Vector3(0, up * 0.0045, 0)))
		_put("MotorsGroup", PartGeometryLib.make_cylinder(r, 0.006, bell, base + Vector3(0, up * 0.0155, 0)))
		_put_small("MotorsGroup", PartGeometryLib.make_cylinder(0.0022, 0.012, steel, base + Vector3(0, up * 0.024, 0), -1.0, 8))
		_put_small("MotorsGroup", PartGeometryLib.make_cylinder(r * 0.55, 0.0015, steel, base + Vector3(0, up * 0.0192, 0)))

		var node: Node3D = PartGeometryLib.make_propeller_mesh(diameter, blades, pitch, blade_mat, int(dirs[i]))
		node.name = "Prop%d" % i
		node.position = base + Vector3(0, up * 0.027, 0)
		var disc: MeshInstance3D = PartGeometryLib.make_blur_disc(diameter * 0.5, disc_color)
		disc.visible = false
		node.add_child(disc)
		_put("PropsGroup", node)
		prop_nodes.append(node)
		prop_dirs.append(int(dirs[i]))
		_discs.append(disc)

func _build_electronics(esc_pos: Vector3, fc_pos: Vector3) -> void:
	var chip: StandardMaterial3D = _mat("#141517", 0.3, 0.35)
	var gold: StandardMaterial3D = _mat("#d4a72c", 1.0, 0.3)
	_put("EscBoard", PartGeometryLib.make_box(Vector3(0.036, 0.003, 0.036), _mat("#14532d", 0.1, 0.5), esc_pos))
	for x in [-0.012, 0.012]:
		for z in [-0.012, 0.012]:
			_put_small("EscBoard", PartGeometryLib.make_box(Vector3(0.007, 0.003, 0.007), chip, esc_pos + Vector3(x, 0.003, z)))

	var fc_id: String = _id("fc", "stm32_f722_pro")
	if fc_id.begins_with("smart_gps_"):
		_put("FcBoard", PartGeometryLib.make_box(Vector3(0.036, 0.008, 0.038), _mat("#e5e7eb", 0.05, 0.3), fc_pos))
		_put("FcBoard", PartGeometryLib.make_cylinder(0.011, 0.004, _mat("#9ca3af", 0.2, 0.4), fc_pos + Vector3(0, 0.006, 0)))
		return
	var arduino: bool = fc_id.begins_with("arduino_")
	_put("FcBoard", PartGeometryLib.make_box(Vector3(0.033, 0.002, 0.038), _mat("#0b5ed7" if arduino else "#101113", 0.2, 0.4), fc_pos))
	_put_small("FcBoard", PartGeometryLib.make_box(Vector3(0.01, 0.0025, 0.01), chip, fc_pos + Vector3(0, 0.002, 0)))
	for x in [-0.0145, 0.0145]:
		if arduino:
			_put_small("FcBoard", PartGeometryLib.make_box(Vector3(0.0028, 0.0025, 0.032), chip, fc_pos + Vector3(x, 0.002, 0)))
		for i in 7:
			var pin := Vector3(x, 0.0045 if arduino else 0.0014, -0.0135 + i * 0.0045)
			var size := Vector3(0.001, 0.004, 0.001) if arduino else Vector3(0.003, 0.0008, 0.0025)
			_put_small("FcBoard", PartGeometryLib.make_box(size, gold, fc_pos + pin))
	if arduino:
		_put_small("FcBoard", PartGeometryLib.make_box(Vector3(0.009, 0.005, 0.008), _mat("#cfd4da", 1.0, 0.25), fc_pos + Vector3(0, 0.0035, -0.017)))

func _build_battery(pos: Vector3) -> void:
	var id: String = _id("battery", "lipo_6s_1300mah_120c")
	if id == "none":
		return
	var spec: Dictionary = _spec("battery", id)
	_groups["BatteryGroup"].position = pos
	var grow: float = clampf(float(spec.get("capacity_mah", 1500)) / 1500.0, 0.4, 3.0)
	var size := Vector3(0.035, 0.032, 0.075) * pow(grow, 0.333)
	_put("BatteryGroup", PartGeometryLib.make_box(size, _mat(_color(spec, "#2b2d42"), 0.15, 0.4)))
	_put("BatteryGroup", PartGeometryLib.make_box(Vector3(size.x * 1.01, size.y * 0.35, size.z * 0.55), _mat("#f59f00", 0.1, 0.45)))
	var velcro: StandardMaterial3D = _mat("#111111", 0.0, 0.95)
	for z in [-0.28, 0.28]:
		_put("BatteryGroup", PartGeometryLib.make_box(Vector3(size.x + 0.003, size.y + 0.003, 0.009), velcro, Vector3(0, 0, size.z * z)))

func _build_camera() -> void:
	var id: String = _id("camera", "cam_analog_1200tvl")
	var gimbal: bool = id.contains("gimbal")
	var tilt: float = 0.0 if gimbal else deg_to_rad(float(_config.get("camera_tilt_deg", 15.0)))
	var pos := Vector3(0, -0.035, -0.068) if gimbal else Vector3(0, 0.016, -0.064)
	_camera_mount = Transform3D(Basis(Vector3.RIGHT, tilt), pos + Vector3(0, 0, -0.022))
	if id in ["cam_none", "none", ""]:
		return
	var spec: Dictionary = _spec("camera", id)
	var body: StandardMaterial3D = _mat(_color(spec, "#25262b"), 0.6, 0.35)
	var head := Node3D.new()
	head.position = pos
	head.rotation.x = tilt
	_put("CameraGroup", head)
	var size := Vector3(0.032, 0.026, 0.024) if gimbal else Vector3(0.022, 0.022, 0.018)
	head.add_child(PartGeometryLib.make_box(size, body))
	var front: float = -size.z * 0.5
	var barrel: MeshInstance3D = PartGeometryLib.make_cylinder(0.009, 0.008, body, Vector3(0, 0, front - 0.004))
	barrel.rotation.x = PI * 0.5
	head.add_child(barrel)
	var lens: MeshInstance3D = PartGeometryLib.make_sphere(0.0065, _mat("#1c3f75", 0.9, 0.05), Vector3(0, 0, front - 0.008))
	lens.scale.z = 0.45
	head.add_child(PartGeometryLib.no_shadow(lens))
	if gimbal:
		var arm: StandardMaterial3D = _mat("#868e96", 0.9, 0.25)
		var top := Vector3(0, -0.004, -0.045)
		var yaw := Vector3(0, -0.012, -0.068)
		var side := Vector3(0.022, -0.012, -0.068)
		var joint := Vector3(0.022, pos.y, pos.z)
		_put("CameraGroup", PartGeometryLib.make_tube_between(top, yaw, 0.003, arm))
		_put("CameraGroup", PartGeometryLib.make_tube_between(yaw, side, 0.003, arm))
		_put("CameraGroup", PartGeometryLib.make_tube_between(side, joint, 0.003, arm))
		for p in [yaw, joint]:
			_put_small("CameraGroup", PartGeometryLib.make_sphere(0.0055, arm, p))

func _build_vtx(folding: bool) -> void:
	var id: String = _id("vtx", "vtx_analog_600mw")
	if id in ["vtx_none", "none", ""]:
		return
	var black: StandardMaterial3D = _mat("#17181b", 0.2, 0.5)
	var accent: StandardMaterial3D = _mat(_color(_spec("vtx", id), "#e8590c"), 0.0, 0.85)
	if folding:
		for x in [-0.02, 0.02]:
			_put_small("VtxGroup", PartGeometryLib.make_tube_between(Vector3(x, 0.028, 0.055), Vector3(x * 2.0, 0.065, 0.085), 0.0028, black))
		return
	var tip := Vector3(0, 0.082, 0.092)
	var base := Vector3(0, 0.032, 0.062)
	_put_small("VtxGroup", PartGeometryLib.make_tube_between(base, tip, 0.0022, black))
	var cap: MeshInstance3D = PartGeometryLib.make_sphere(0.009, accent, tip)
	cap.basis = Basis(Quaternion(Vector3.UP, (tip - base).normalized())) * Basis.from_scale(Vector3(1.0, 0.65, 1.0))
	_put_small("VtxGroup", cap)

func _build_payload(pos: Vector3) -> void:
	var id: String = _id("payload", "none")
	if id == "none" or id.is_empty():
		return
	var spec: Dictionary = _spec("payload", id)
	var dark: StandardMaterial3D = _mat("#343a40", 0.6, 0.4)
	if id.contains("bumper") or id.contains("guard"):
		var ring_mat: StandardMaterial3D = _mat(_color(spec, "#fab005"), 0.1, 0.6)
		var outer: float = _bounding_radius + 0.012
		_put("PayloadGroup", PartGeometryLib.make_torus(outer - 0.007, outer, ring_mat, Vector3(0, 0.02, 0)))
		for k in 4:
			var dir: Vector3 = Vector3.RIGHT.rotated(Vector3.UP, TAU * k / 4.0)
			_put("PayloadGroup", PartGeometryLib.make_tube_between(dir * 0.025, dir * (outer - 0.003) + Vector3(0, 0.02, 0), 0.0025, ring_mat))
		_bounding_radius = outer
		return
	_put("PayloadGroup", PartGeometryLib.make_box(Vector3(0.02, 0.014, 0.03), dark, pos + Vector3(0, 0.018, 0)))
	if id.contains("smoke"):
		for x in [-0.018, 0.018]:
			var pod: MeshInstance3D = PartGeometryLib.make_cylinder(0.011, 0.065, _mat(_color(spec, "#adb5bd"), 0.4, 0.4), pos + Vector3(x, 0, 0))
			pod.rotation.x = PI * 0.5
			_put("PayloadGroup", pod)
			_put("PayloadGroup", PartGeometryLib.make_sphere(0.008, _mat("#f76707"), pos + Vector3(x, 0, 0.033)))
	elif id.contains("warhead") or id.contains("spike") or id.contains("kinetic"):
		# Properti visual game
		var spike: bool = not id.contains("warhead")
		var olive: StandardMaterial3D = _mat(_color(spec, "#868e96" if spike else "#4b5320"), 0.5, 0.45)
		var body_r: float = 0.006 if spike else 0.017
		var tube: MeshInstance3D = PartGeometryLib.make_cylinder(body_r, 0.06, olive, pos)
		tube.rotation.x = PI * 0.5
		_put("PayloadGroup", tube)
		var nose_len: float = 0.055 if spike else 0.032
		var nose: MeshInstance3D = PartGeometryLib.make_cylinder(body_r, nose_len, _mat("#b02a37", 0.5, 0.35), pos + Vector3(0, 0, -0.03 - nose_len * 0.5), 0.0006)
		nose.rotation.x = -PI * 0.5
		_put("PayloadGroup", nose)
		for k in 4:
			var dir: Vector3 = Vector3.UP.rotated(Vector3.FORWARD, TAU * k / 4.0 + PI * 0.25)
			var fin: MeshInstance3D = PartGeometryLib.make_box(Vector3(0.0015, 0.016, 0.018), _mat("#2f9e44" if k % 2 == 0 else "#c92a2a"), pos + dir * (body_r + 0.006) + Vector3(0, 0, 0.022))
			fin.rotation.z = atan2(-dir.x, dir.y)
			_put("PayloadGroup", fin)
	else:
		_put("PayloadGroup", PartGeometryLib.make_box(Vector3(0.036, 0.024, 0.048), _mat(_color(spec, "#5c7cfa"), 0.2, 0.5), pos))

func _build_leds(positions: Array) -> void:
	for p in positions:
		var m: Vector3 = p
		if m.y < 0.0:
			continue
		var hex: String = "#dbeafe"
		if m.z > 0.001:
			hex = "#ff2b2b" if m.x < 0.0 else "#2bff5e"
		elif m.x > 0.0:
			hex = "#4dabf7"
		var mat: StandardMaterial3D = _mat(hex, 0.0, 0.3, 2.0).duplicate()
		var led: MeshInstance3D = PartGeometryLib.make_box(Vector3(0.012, 0.004, 0.006), mat, Vector3(m.x * 0.86, -0.006, m.z * 0.86))
		led.rotation.y = atan2(-m.x, -m.z)
		_put_small("LedsGroup", led)
		_leds.append(mat)
		var halo: MeshInstance3D = Polish.led_halo(led.position, PartGeometryLib.hex_to_color(hex))
		_put_small("LedsGroup", halo)
		_halos.append(halo.material_override)

## RPM motor ke-i secara aman: array kosong atau tipe tak dikenal menghasilkan 0.
func _rpm_at(motor_rpms: Array, index: int) -> float:
	if motor_rpms.is_empty():
		return 0.0
	var value: Variant = motor_rpms[index % motor_rpms.size()]
	if value is Dictionary:
		value = value.get("rpm", 0.0)
	var rpm: float = 0.0
	if value is float or value is int:
		rpm = float(value)
	elif value is String and value.is_valid_float():
		rpm = value.to_float()
	if not is_finite(rpm):
		return 0.0
	return absf(rpm)

func update_visuals(motor_rpms: Array, delta: float, armed: bool, dmg_ratio: float = 1.0, esc_temp_c: float = 25.0) -> void:
	for i in prop_nodes.size():
		if i >= prop_dirs.size() or i >= _discs.size() or not is_instance_valid(prop_nodes[i]):
			continue
		var rpm: float = _rpm_at(motor_rpms, i)
		var node: Node3D = prop_nodes[i]
		var speed: float = minf(rpm * TAU / 60.0, 95.0)
		node.rotate_y(speed * float(prop_dirs[i]) * delta)
		var blur: bool = rpm > BLUR_RPM
		_discs[i].visible = blur
		var blades: Node3D = node.get_node_or_null("Blades")
		if blades != null:
			blades.visible = not blur

	var on: bool = true
	if low_battery or dmg_ratio < 0.35:
		on = fmod(_time, 0.24) < 0.12
	elif not armed:
		on = fmod(_time, 1.2) < 0.6
	for mat in _leds:
		mat.emission_energy_multiplier = 2.2 if on else 0.05
	for halo_mat in _halos:
		halo_mat.albedo_color.a = 0.45 if on else 0.0

	var hot: bool = esc_temp_c > 90.0
	if hot != _overheat:
		_overheat = hot
		_refresh_overlays()

func _process(delta: float) -> void:
	_time += delta
	var pulse: float = 0.5 + 0.5 * sin(_time * 6.0)
	if _hl_mat != null:
		_hl_mat.albedo_color.a = 0.15 + 0.35 * pulse
	if _heat_mat != null:
		_heat_mat.albedo_color.a = 0.2 + 0.35 * pulse
	if _flash_active and _flash_mat != null:
		var lit: bool = fmod(_time + _flash_phase, 0.2) < 0.11
		_flash_mat.albedo_color = Color(1.0, 0.45, 0.05) if lit else Color(0.45, 0.02, 0.0)

func set_part_highlight(slot_name: String) -> void:
	_highlight_slot = slot_name.to_lower()
	_refresh_overlays()

func _overlay_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return mat

func _set_overlay(group_name: String, mat: Material) -> void:
	if not _groups.has(group_name):
		return
	if not _mesh_cache.has(group_name):
		_mesh_cache[group_name] = _groups[group_name].find_children("*", "MeshInstance3D", true, false)
	for mesh in _mesh_cache[group_name]:
		if is_instance_valid(mesh):
			mesh.material_overlay = mat

func _refresh_overlays() -> void:
	if _hl_mat == null:
		_hl_mat = _overlay_material(Color(0.2, 0.9, 1.0, 0.35))
		_heat_mat = _overlay_material(Color(1.0, 0.1, 0.05, 0.35))
	for group_name in _groups:
		_set_overlay(group_name, null)
	if _overheat:
		_set_overlay("EscBoard", _heat_mat)
	var slots: Dictionary = {
		"frame": "FrameGroup", "motor": "MotorsGroup", "prop": "PropsGroup", "propeller": "PropsGroup", "receiver": "ReceiverGroup",
		"esc": "EscBoard", "fc": "FcBoard", "battery": "BatteryGroup",
		"camera": "CameraGroup", "vtx": "VtxGroup", "payload": "PayloadGroup",
		"led": "LedsGroup", "wiring": "WiresGroup"
	}
	if slots.has(_highlight_slot):
		_set_overlay(slots[_highlight_slot], _hl_mat)

func _build_receiver() -> void:
	var id: String = _id("receiver", "")
	if id in ["none", ""]:
		return
	var spec: Dictionary = _spec("receiver", id)
	var pos := Vector3(0, 0.012, 0.038)
	_put("ReceiverGroup", PartGeometryLib.make_box(Vector3(0.018, 0.005, 0.012), _mat(_color(spec, "#1f6f4a"), 0.2, 0.5), pos))
	var black: StandardMaterial3D = _mat("#17181b", 0.0, 0.95)
	for x in [-1.0, 1.0]:
		_put_small("ReceiverGroup", PartGeometryLib.make_tube_between(pos + Vector3(x * 0.007, 0, 0.004), pos + Vector3(x * 0.038, 0.012, 0.035), 0.0014, black))

func _build_wire_group() -> void:
	_mesh_cache.erase("WiresGroup")
	_groups["WiresGroup"] = WireHarnessBuilder.new().build_wires(self, _config, _wire_args[0], _wire_args[1], _wire_args[2], _wire_args[3], _wire_args[4])
	_groups["WiresGroup"].visible = not _exploded

## Geser baterai tanpa membangun ulang seluruh drone.
func set_battery_offset(offset: Vector3) -> void:
	if not _groups.has("BatteryGroup") or _wire_args.is_empty():
		return
	if _tween != null:
		_tween.kill()
		_tween = null
		_apply_explode(false)
	_base_pos["BatteryGroup"] = offset
	_groups["BatteryGroup"].position = offset + Vector3(0, 0.11 if _exploded else 0.0, 0)
	_wire_args[1] = offset
	var old: Node3D = _groups["WiresGroup"]
	remove_child(old)
	old.queue_free()
	_build_wire_group()
	_base_pos["WiresGroup"] = _groups["WiresGroup"].position
	_refresh_overlays()

func get_prop_nodes() -> Array:
	return prop_nodes

func get_camera_mount_transform() -> Transform3D:
	return _camera_mount

func get_bounding_radius() -> float:
	return _bounding_radius

func toggle_exploded_view(exploded: bool) -> void:
	_exploded = exploded
	_apply_explode(true)

func _apply_explode(animate: bool) -> void:
	var offsets: Dictionary = {
		"BodyShell": 0.19, "PropsGroup": 0.15, "BatteryGroup": 0.11, "MotorsGroup": 0.06,
		"FcBoard": 0.07, "EscBoard": 0.035, "VtxGroup": 0.09, "PayloadGroup": -0.08,
		"CameraGroup": -0.035, "LedsGroup": -0.03, "ReceiverGroup": 0.08
	}
	if _groups.has("WiresGroup"):
		_groups["WiresGroup"].visible = not _exploded
	if _tween != null:
		_tween.kill()
		_tween = null
	if animate and is_inside_tree():
		_tween = create_tween().set_parallel(true)
	for group_name in offsets:
		if not _groups.has(group_name) or not _base_pos.has(group_name):
			continue
		var target: Vector3 = _base_pos[group_name]
		if _exploded:
			target.y += float(offsets[group_name])
		if _tween != null:
			_tween.tween_property(_groups[group_name], "position", target, 0.35).set_trans(Tween.TRANS_CUBIC)
		else:
			_groups[group_name].position = target

# ---------- payload siap / fuse ----------
func _build_flash(positions: Array) -> void:
	_add_group("FlashGroup", self)
	if _flash_mat == null:
		_flash_mat = StandardMaterial3D.new()
		_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_flash_mat.albedo_color = Color(1.0, 0.45, 0.05)
	_put_small("FlashGroup", PartGeometryLib.make_sphere(0.008, _flash_mat, Vector3(0, -0.012, 0.018)))
	for p in positions:
		var m: Vector3 = p
		if m.y >= 0.0:
			_put_small("FlashGroup", PartGeometryLib.make_sphere(0.0055, _flash_mat, Vector3(m.x * 0.62, -0.008, m.z * 0.62)))
	_groups["FlashGroup"].visible = _flash_active

func set_payload_armed_flash(active: bool, pulse_t: float = 0.0) -> void:
	_flash_active = active and not _destroyed
	_flash_phase = maxf(pulse_t, 0.0)
	if _groups.has("FlashGroup"):
		_groups["FlashGroup"].visible = _flash_active

# ---------- hancur & respawn ----------
## Menyembunyikan grup, bukan node ini, agar pengaturan visible dari kamera tidak tertimpa.
func set_destroyed_visual(destroyed: bool) -> void:
	_destroyed = destroyed
	if destroyed:
		_flash_active = false
	for group_name in ["FrameGroup", "MotorsGroup", "PropsGroup", "ElectronicsGroup", "BatteryGroup", "CameraGroup", "VtxGroup", "PayloadGroup", "LedsGroup", "ReceiverGroup", "WiresGroup", "FlashGroup"]:
		if not _groups.has(group_name):
			continue
		var shown: bool = not destroyed
		if group_name == "WiresGroup":
			shown = shown and not _exploded
		elif group_name == "FlashGroup":
			shown = shown and _flash_active
		_groups[group_name].visible = shown

func spawn_wreck_parts(world_parent: Node3D, origin: Vector3, blast_vel: Vector3 = Vector3.UP * 8.0) -> void:
	if world_parent == null or not is_instance_valid(world_parent) or not world_parent.is_inside_tree():
		return
	var floor_y: float = minf(origin.y, 0.0)
	var query := PhysicsRayQueryParameters3D.create(origin + Vector3.UP * 0.5, origin + Vector3.DOWN * 500.0, 1 | 4 | 8 | 16)
	var hit: Dictionary = world_parent.get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		floor_y = (hit["position"] as Vector3).y
	var cluster := WreckCluster.new()
	cluster.name = "DroneWreck"
	cluster.top_level = true
	world_parent.add_child(cluster)
	cluster.global_position = origin
	var size: float = global_transform.basis.get_scale().x if is_inside_tree() else 1.0
	var prop_color: String = _color(_spec("propeller", _id("propeller", "prop_5x43x3_freestyle")), "#22b8cf")
	cluster.launch(floor_y - origin.y, blast_vel, size, prop_color)

## Pecahan tanpa RigidBody: gravitasi, pantulan lantai, lalu bebas sendiri setelah LIFETIME.
class WreckCluster extends Node3D:
	const LIFETIME: float = 5.0
	const FADE: float = 0.6
	static var _meshes: Dictionary = {}

	var _pieces: Array = []
	var _age: float = 0.0
	var _floor: float = 0.0
	var _size: float = 1.0

	static func _box(key: String, size: Vector3) -> BoxMesh:
		if not _meshes.has(key):
			var mesh := BoxMesh.new()
			mesh.size = size
			_meshes[key] = mesh
		return _meshes[key]

	static func _blade() -> Mesh:
		if not _meshes.has("blade"):
			var temp: Node3D = PartGeometryLib.make_propeller_mesh(0.127, 2, 30.0, PartGeometryLib.get_material("#22b8cf", 0.1, 0.5))
			_meshes["blade"] = (temp.get_node("Blades") as MeshInstance3D).mesh
			temp.free()
		return _meshes["blade"]

	func launch(floor_local: float, blast_vel: Vector3, size: float, prop_color: String) -> void:
		_floor = floor_local
		_size = size
		var carbon: Material = PartGeometryLib.get_carbon_material()
		var metal: Material = PartGeometryLib.get_material("#8a9099", 0.6, 0.5)
		var blade_mat: Material = PartGeometryLib.get_material(prop_color, 0.1, 0.5)
		var pack: Material = PartGeometryLib.get_material("#2b2d42", 0.15, 0.6)
		for i in 9:
			var mesh: Mesh
			var mat: Material = carbon
			if i < 4:
				mesh = _box("arm", Vector3(0.016, 0.007, 0.095))
			elif i < 6:
				mesh = _blade()
				mat = blade_mat
			elif i == 6:
				mesh = _box("plate", Vector3(0.05, 0.005, 0.085))
			elif i == 7:
				mesh = _box("pack", Vector3(0.035, 0.03, 0.07))
				mat = pack
			else:
				mesh = _box("motor", Vector3(0.024, 0.018, 0.024))
				mat = metal
			var node := MeshInstance3D.new()
			node.mesh = mesh
			node.material_override = mat
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.scale = Vector3.ONE * size
			node.rotation = Vector3(randf(), randf(), randf()) * TAU
			# Baling-baling tampak bengkok
			if i == 4 or i == 5:
				node.scale = Vector3(size, size * 2.2, size * 0.7)
			add_child(node)
			var side := Vector3.RIGHT.rotated(Vector3.UP, TAU * i / 9.0 + randf() * 0.5)
			var vel: Vector3 = blast_vel * randf_range(0.35, 0.8) + side * randf_range(1.5, 4.5)
			var spin := Vector3(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)) * 14.0
			_pieces.append({"node": node, "vel": vel, "spin": spin, "base": node.scale})

	func _process(delta: float) -> void:
		_age += delta
		if _age >= LIFETIME:
			queue_free()
			return
		var dt: float = minf(delta, 0.05)
		var shrink: float = clampf((LIFETIME - _age) / FADE, 0.01, 1.0)
		var rest: float = _floor + 0.012 * _size
		for piece in _pieces:
			var node: MeshInstance3D = piece["node"]
			var vel: Vector3 = piece["vel"]
			var spin: Vector3 = piece["spin"]
			vel.y -= 9.81 * dt
			var pos: Vector3 = node.position + vel * dt
			if pos.y < rest:
				pos.y = rest
				vel = Vector3(vel.x * 0.65, absf(vel.y) * 0.35 if absf(vel.y) > 0.8 else 0.0, vel.z * 0.65)
				spin *= 0.55
			var rot: Vector3 = node.rotation + spin * dt
			var base: Vector3 = piece["base"]
			node.transform = Transform3D(Basis.from_euler(rot) * Basis.from_scale(base * shrink), pos)
			piece["vel"] = vel
			piece["spin"] = spin
