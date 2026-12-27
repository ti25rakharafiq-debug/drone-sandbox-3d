class_name PartGeometryLib
extends RefCounted
## Helper material PBR (cached) dan mesh prosedural.

const CYLINDER_SEGMENTS: int = 10
const SPHERE_SEGMENTS: int = 10
const SPHERE_RINGS: int = 6
const TORUS_RINGS: int = 16
const TORUS_RING_SEGMENTS: int = 6
const DUCT_SEGMENTS: int = 18

static var _mat_cache: Dictionary = {}
static var _carbon_tex: ImageTexture = null

static func hex_to_color(hex: String, fallback: Color = Color.GRAY) -> Color:
	if hex.is_empty() or not Color.html_is_valid(hex):
		return fallback
	return Color.html(hex)

## Ambil id part dari config (mendukung beberapa bentuk).
static func part_id(config: Dictionary, slot: String, fallback: String = "") -> String:
	var source: Dictionary = config
	if config.get("parts") is Dictionary:
		source = config["parts"]
	var key: String = slot
	if not source.has(key):
		if key == "prop":
			key = "propeller"
		elif key == "propeller":
			key = "prop"
	var value: Variant = source.get(key, source.get(key + "_id", fallback))
	if value is Dictionary:
		value = value.get("id", fallback)
	if value == null:
		return fallback
	return str(value)

static func get_material(color_hex: String, metallic: float = 0.0, roughness: float = 0.6, emission: float = 0.0, transparency: float = 0.0) -> StandardMaterial3D:
	var key: String = "%s|%.2f|%.2f|%.2f|%.2f" % [color_hex, metallic, roughness, emission, transparency]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var mat := StandardMaterial3D.new()
	var color: Color = hex_to_color(color_hex)
	color.a = clampf(1.0 - transparency, 0.0, 1.0)
	mat.albedo_color = color
	mat.metallic = metallic
	mat.roughness = roughness
	if emission > 0.0:
		mat.emission_enabled = true
		mat.emission = Color(color.r, color.g, color.b)
		mat.emission_energy_multiplier = emission
	if transparency > 0.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat_cache[key] = mat
	return mat

## Satu material untuk mesh gabungan yang warnanya disimpan per vertex.
static func get_vertex_color_material(metallic: float = 0.0, roughness: float = 0.45) -> StandardMaterial3D:
	var key: String = "vcol|%.2f|%.2f" % [metallic, roughness]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.metallic = metallic
	mat.roughness = roughness
	_mat_cache[key] = mat
	return mat

static func get_carbon_material() -> StandardMaterial3D:
	if _mat_cache.has("carbon"):
		return _mat_cache["carbon"]
	if _carbon_tex == null:
		var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
		for x in 64:
			for y in 64:
				var cell: int = ((x >> 3) + (y >> 3)) % 4
				var shade: float = 0.07 if cell < 2 else 0.15
				if ((x if cell < 2 else y) >> 1) % 2 == 0:
					shade += 0.025
				img.set_pixel(x, y, Color(shade, shade, shade * 1.1))
		img.generate_mipmaps()
		_carbon_tex = ImageTexture.create_from_image(img)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _carbon_tex
	mat.metallic = 0.35
	mat.roughness = 0.38
	# UV bawaan mesh. BoxMesh membagi UV 3x2 per sisi, jadi skala 6x4 = 2x2 tile per sisi.
	mat.uv1_scale = Vector3(6.0, 4.0, 1.0)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_mat_cache["carbon"] = mat
	return mat

## Matikan bayangan untuk detail kecil.
static func no_shadow(mi: MeshInstance3D) -> MeshInstance3D:
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi

## Cakram blur datar tanpa sisi tebal: tidak menjadi garis terang saat dilihat menyamping.
static func make_blur_disc(radius: float, color: Color) -> MeshInstance3D:
	var key: String = "blur|%s" % color.to_html(false)
	if not _mat_cache.has(key):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(color.r, color.g, color.b, 0.13)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mat_cache[key] = mat
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 24:
		var d0 := Vector3.RIGHT.rotated(Vector3.UP, TAU * i / 24.0) * radius
		var d1 := Vector3.RIGHT.rotated(Vector3.UP, TAU * (i + 1) / 24.0) * radius
		_add_tri(st, Vector3.ZERO, d0, d1, Vector3.UP)
	return no_shadow(_instance(st.commit(), _mat_cache[key], Vector3.ZERO))

static func _instance(mesh: Mesh, mat: Material, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	return mi

static func make_box(size: Vector3, mat: Material, pos: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _instance(mesh, mat, pos)

static func make_cylinder(radius: float, height: float, mat: Material, pos: Vector3 = Vector3.ZERO, top_radius: float = -1.0, segments: int = CYLINDER_SEGMENTS) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = radius
	mesh.top_radius = radius if top_radius < 0.0 else top_radius
	mesh.height = height
	mesh.radial_segments = segments
	mesh.rings = 1
	return _instance(mesh, mat, pos)

static func make_sphere(radius: float, mat: Material, pos: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = SPHERE_SEGMENTS
	mesh.rings = SPHERE_RINGS
	return _instance(mesh, mat, pos)

static func make_torus(inner_radius: float, outer_radius: float, mat: Material, pos: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := TorusMesh.new()
	mesh.inner_radius = inner_radius
	mesh.outer_radius = outer_radius
	mesh.rings = TORUS_RINGS
	mesh.ring_segments = TORUS_RING_SEGMENTS
	return _instance(mesh, mat, pos)

## Quad dengan winding otomatis menghadap `outward` (front face Godot = CW).
static func add_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, outward: Vector3) -> void:
	_add_tri(st, a, b, c, outward)
	_add_tri(st, a, c, d, outward)

static func _add_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, outward: Vector3) -> void:
	var n: Vector3 = (a - c).cross(a - b)
	if n.length_squared() < 1e-18:
		return
	if n.dot(outward) < 0.0:
		var swap: Vector3 = b
		b = c
		c = swap
		n = -n
	st.set_normal(n.normalized())
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)

static func make_duct_ring(radius: float, height: float, thickness: float, mat: Material, pos: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var up := Vector3.UP * (height * 0.5)
	for i in DUCT_SEGMENTS:
		var d0 := Vector3.RIGHT.rotated(Vector3.UP, TAU * i / float(DUCT_SEGMENTS))
		var d1 := Vector3.RIGHT.rotated(Vector3.UP, TAU * (i + 1) / float(DUCT_SEGMENTS))
		var mid: Vector3 = (d0 + d1).normalized()
		var i0: Vector3 = d0 * radius
		var i1: Vector3 = d1 * radius
		var o0: Vector3 = d0 * (radius + thickness)
		var o1: Vector3 = d1 * (radius + thickness)
		add_quad(st, o0 - up, o1 - up, o1 + up, o0 + up, mid)
		add_quad(st, i0 - up, i1 - up, i1 + up, i0 + up, -mid)
		add_quad(st, i0 + up, i1 + up, o1 + up, o0 + up, Vector3.UP)
		add_quad(st, i0 - up, i1 - up, o1 - up, o0 - up, Vector3.DOWN)
	return _instance(st.commit(), mat, pos)

static func make_tube_between(a: Vector3, b: Vector3, radius: float, mat: Material) -> MeshInstance3D:
	var delta: Vector3 = b - a
	var length: float = maxf(delta.length(), 0.0001)
	var y_axis: Vector3 = delta / length if delta.length() > 0.0001 else Vector3.UP
	var helper: Vector3 = Vector3.FORWARD if absf(y_axis.dot(Vector3.FORWARD)) < 0.99 else Vector3.RIGHT
	var x_axis: Vector3 = y_axis.cross(helper).normalized()
	var mi: MeshInstance3D = make_cylinder(radius, length, mat, Vector3.ZERO, -1.0, 8)
	mi.transform = Transform3D(Basis(x_axis, y_axis, x_axis.cross(y_axis)), (a + b) * 0.5)
	return mi

## Propeller airfoil ber-pitch. spin_dir: 1 = CCW (dilihat dari atas), -1 = CW.
## Anak bernama "Blades" bisa disembunyikan saat mode blur.
static func make_propeller_mesh(diameter_m: float, blades: int, pitch_deg: float, mat: Material, spin_dir: int = 1) -> Node3D:
	var root := Node3D.new()
	var radius: float = diameter_m * 0.5
	var hub_r: float = radius * 0.1
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var us: Array = [-0.5, -0.3, 0.0, 0.3, 0.5]
	var thick: Array = [0.0, 0.085, 0.075, 0.04, 0.0]
	var count: int = maxi(blades, 2)
	for blade in count:
		var angle: float = TAU * blade / float(count)
		var prev_top: Array = []
		var prev_bot: Array = []
		for s in 9:
			var t: float = s / 8.0
			var r: float = lerpf(hub_r * 0.8, radius, t)
			var chord: float = radius * (0.11 + 0.14 * sin(PI * clampf(t * 0.85 + 0.08, 0.0, 1.0)))
			if s == 8:
				chord *= 0.45
			var beta: float = minf(atan(tan(deg_to_rad(pitch_deg)) * radius * 0.75 / r), deg_to_rad(40.0))
			var top: Array = []
			var bot: Array = []
			for k in us.size():
				var u: float = us[k]
				var half: float = chord * float(thick[k]) * 0.5
				var camber: float = chord * 0.05 * (1.0 - 4.0 * u * u)
				var y: float = -u * chord * sin(beta) + camber
				var z: float = u * chord * cos(beta) * spin_dir
				top.append(Vector3(r, y + half, z).rotated(Vector3.UP, angle))
				bot.append(Vector3(r, y - half, z).rotated(Vector3.UP, angle))
			if s > 0:
				for k in us.size() - 1:
					add_quad(st, prev_top[k], top[k], top[k + 1], prev_top[k + 1], Vector3.UP)
					add_quad(st, prev_bot[k], bot[k], bot[k + 1], prev_bot[k + 1], Vector3.DOWN)
			prev_top = top
			prev_bot = bot
	var blade_mi: MeshInstance3D = _instance(st.commit(), mat, Vector3.ZERO)
	blade_mi.name = "Blades"
	root.add_child(blade_mi)
	var metal: StandardMaterial3D = get_material("#c8ccd4", 0.9, 0.25)
	root.add_child(make_cylinder(hub_r, radius * 0.1, mat))
	root.add_child(no_shadow(make_cylinder(hub_r * 0.65, radius * 0.06, metal, Vector3(0, radius * 0.08, 0), -1.0, 6)))
	root.add_child(no_shadow(make_cylinder(hub_r * 0.45, radius * 0.09, metal, Vector3(0, radius * 0.15, 0), 0.0005, 8)))
	return root
