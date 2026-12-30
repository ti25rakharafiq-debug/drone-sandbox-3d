extends RefCounted
## V6.10: blob AO, wake, dan lampu navigasi. Semua resource dibuat 1x (static cache).

const BLOB_NAME: String = "V6_10_Blobs"
const WAKE_SHADER: String = """shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled;
uniform sampler2D foam : repeat_enable, filter_linear_mipmap;
void fragment() {
	vec4 t = texture(foam, vec2(UV.x * 2.0 - TIME * 0.9, UV.y));
	ALBEDO = vec3(0.92, 0.96, 1.0);
	ALPHA = t.a * COLOR.a;
}
"""

static var _blob_mesh: PlaneMesh
static var _wake_mesh: ArrayMesh
static var _lamp_cache: Dictionary = {}

static func apply(world_root: Node, terrain: Variant = null, world_seed: int = 20261226) -> void:
	if world_root == null:
		return
	var list: Array = world_root.find_children("*", "Node3D", true, false)
	list.append(world_root)
	for n: Node in list:
		if n.has_method("v6_10_refresh"):
			n.call("v6_10_refresh")

static func _texture(foam: bool) -> ImageTexture:
	var img: Image = Image.create(256, 256, false, Image.FORMAT_RGBA8)
	for y in 256:
		for x in 256:
			var u: float = float(x) / 255.0
			var v: float = float(y) / 255.0
			if foam:
				var streak: float = 0.55 + 0.45 * sin(TAU * (u * 5.0 + 0.3 * sin(v * TAU * 2.0)))
				img.set_pixel(x, y, Color(1.0, 1.0, 1.0, streak * sin(v * PI)))
			else:
				var d: float = Vector2(u - 0.5, v - 0.5).length() * 2.0
				img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.5 * (1.0 - smoothstep(0.3, 1.0, d))))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

## Satu MultiMesh per manager = 1 draw call untuk semua bayangan kontak.
static func blobs(holder: Node3D, amount: int) -> MultiMeshInstance3D:
	var old: Node = holder.get_node_or_null(BLOB_NAME)
	if old != null:
		holder.remove_child(old)
		old.queue_free()
	if _blob_mesh == null:
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_texture = _texture(false)
		mat.render_priority = -1
		_blob_mesh = PlaneMesh.new()
		_blob_mesh.size = Vector2.ONE
		_blob_mesh.material = mat
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _blob_mesh
	mm.instance_count = amount
	var out: MultiMeshInstance3D = MultiMeshInstance3D.new()
	out.name = BLOB_NAME
	out.multimesh = mm
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(out)
	for i in amount:
		put(out, i, Vector3.ZERO, Vector2.ZERO, 0.0)
	return out

static func put(target: MultiMeshInstance3D, i: int, at: Vector3, size_xz: Vector2, yaw: float) -> void:
	if target == null or i >= target.multimesh.instance_count:
		return
	var b: Basis = Basis.from_scale(Vector3.ZERO)
	if size_xz != Vector2.ZERO:
		b = Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(size_xz.x, 1.0, size_xz.y))
	target.multimesh.set_instance_transform(i, Transform3D(b, at))

## Wake bentuk V (2 quad) dengan UV-scroll. Haluan kapal menghadap +X.
static func wake(stern_x: float, factor: float, view: float) -> MeshInstance3D:
	if _wake_mesh == null:
		var verts: PackedVector3Array = PackedVector3Array()
		var uvs: PackedVector2Array = PackedVector2Array()
		var cols: PackedColorArray = PackedColorArray()
		for side: float in [-1.0, 1.0]:
			var p: Array = [Vector3(0.0, 0.0, side * 0.3), Vector3(0.0, 0.0, side * 0.7), Vector3(-9.0, 0.0, side * 3.4), Vector3(-9.0, 0.0, side * 1.8)]
			var uv: Array = [Vector2(0, 0), Vector2(0, 1), Vector2(1, 1), Vector2(1, 0)]
			for k: int in [0, 1, 2, 0, 2, 3]:
				verts.append(p[k])
				uvs.append(uv[k])
				cols.append(Color(1.0, 1.0, 1.0, 0.0 if k > 1 else 0.8))
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_COLOR] = cols
		_wake_mesh = ArrayMesh.new()
		_wake_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var shader: Shader = Shader.new()
		shader.code = WAKE_SHADER
		var mat: ShaderMaterial = ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_parameter("foam", _texture(true))
		_wake_mesh.surface_set_material(0, mat)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = "V6_10_Wake"
	mi.mesh = _wake_mesh
	mi.position = Vector3(stern_x, 0.12, 0.0)
	mi.scale = Vector3.ONE * factor
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = view
	return mi

## Lampu navigasi: merah kiri (-Z), hijau kanan (+Z), putih hangat di buritan.
static func lamps(half: Vector3) -> MeshInstance3D:
	if not _lamp_cache.has(half):
		var big: bool = half.x > 10.0
		var d: float = 0.45 if big else 0.14
		var y: float = half.y * 1.1
		var spots: Array = [
			[Vector3(half.x * 0.4, y, -half.z), Color(1.0, 0.12, 0.08)],
			[Vector3(half.x * 0.4, y, half.z), Color(0.1, 1.0, 0.3)],
			[Vector3(-half.x * 0.7, 10.9 if big else y + 0.25, 0.0), Color(1.0, 0.86, 0.55)],
		]
		var box: BoxMesh = BoxMesh.new()
		box.size = Vector3.ONE * d
		var src: Array = box.get_mesh_arrays()
		var sv: PackedVector3Array = src[Mesh.ARRAY_VERTEX]
		var si: PackedInt32Array = src[Mesh.ARRAY_INDEX]
		var verts: PackedVector3Array = PackedVector3Array()
		var cols: PackedColorArray = PackedColorArray()
		for spot: Array in spots:
			var at: Vector3 = spot[0]
			var tint: Color = spot[1]
			for k: int in si:
				verts.append(sv[k] + at)
				cols.append(tint)
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_COLOR] = cols
		var mesh: ArrayMesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.vertex_color_use_as_albedo = true
		mesh.surface_set_material(0, mat)
		_lamp_cache[half] = mesh
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = "V6_10_Lamps"
	mi.mesh = _lamp_cache[half]
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 160.0
	return mi
