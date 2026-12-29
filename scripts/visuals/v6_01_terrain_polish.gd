extends RefCounted
# Untuk integrasi: memastikan material terrain memakai ground_detail. Idempotent.

const TerrainScript := preload("res://scripts/world/terrain_chunk_builder.gd")


static func apply(world_root: Node, terrain: Variant = null, world_seed: int = 20261226) -> void:
	if world_root == null or not is_instance_valid(world_root):
		return
	var holder: Node = world_root.find_child("Terrain", true, false)
	if holder == null:
		return
	for body: Node in holder.get_children():
		for part: Node in body.get_children():
			var visual: MeshInstance3D = part as MeshInstance3D
			if visual == null or visual.mesh == null:
				continue
			var mat: ShaderMaterial = visual.mesh.surface_get_material(0) as ShaderMaterial
			if mat == null:
				continue
			mat.set_shader_parameter("ground_detail", TerrainScript.ground_texture())
			return
