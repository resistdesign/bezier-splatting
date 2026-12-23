extends RefCounted
## Explicit rigid opaque mesh participation. Retain vertex payloads across
## motion and replace them only when the mesh resource changes.
const MAX_MESHES := 128
const MAX_VERTICES := 300_000

var _geometry: Dictionary[Mesh, Dictionary] = {}
var _serial := 0

func collect(meshes: Array[MeshInstance3D], sun: DirectionalLight3D, to_source: Transform3D) -> Dictionary:
	var casters: Array[Dictionary] = []
	var visited: Dictionary[MeshInstance3D, bool] = {}
	var used: Dictionary[Mesh, bool] = {}
	var vertices := 0
	for node: MeshInstance3D in meshes:
		if not is_instance_valid(node) or not node.is_visible_in_tree() or node.mesh == null \
				or node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF \
				or (node.layers & sun.light_cull_mask & sun.shadow_caster_mask) == 0 \
				or node.get_world_3d() != sun.get_world_3d() or visited.has(node):
			continue
		visited[node] = true
		if casters.size() == MAX_MESHES:
			return {"status": "registered shadow caster count limit"}
		if not _rigid_opaque(node):
			return {"status": "registered caster requires rigid opaque triangle geometry"}
		var mesh := node.mesh
		used[mesh] = true
		if not _geometry.has(mesh):
			var points := mesh.get_faces()
			if points.is_empty() or points.size() > MAX_VERTICES:
				return {"status": "registered shadow caster triangle limit or empty mesh"}
			var payload := PackedFloat32Array()
			payload.resize(points.size() * 4)
			for index in points.size():
				var p := points[index]
				var base := index * 4
				payload[base] = p.x
				payload[base + 1] = p.y
				payload[base + 2] = p.z
				payload[base + 3] = 1.0
			_serial += 1
			_geometry[mesh] = {"id": _serial, "bytes": payload.to_byte_array(), "vertices": points.size()}
			mesh.changed.connect(_forget.bind(mesh), CONNECT_ONE_SHOT)
		var entry := _geometry[mesh].duplicate()
		vertices += entry.vertices
		if vertices > MAX_VERTICES:
			return {"status": "registered shadow caster triangle limit"}
		entry["transform"] = to_source * node.global_transform
		casters.append(entry)
	for mesh: Mesh in _geometry.keys():
		if not used.has(mesh):
			mesh.changed.disconnect(_forget.bind(mesh))
			_forget(mesh)
	return {"status": "active", "casters": casters}

func _forget(mesh: Mesh) -> void:
	_geometry.erase(mesh)

static func _rigid_opaque(node: MeshInstance3D) -> bool:
	if node.skin != null or node.material_overlay != null or (node.mesh is ArrayMesh and node.mesh.get_blend_shape_count() != 0):
		return false
	for surface in node.mesh.get_surface_count():
		var material := node.get_active_material(surface)
		if material is BezierWetReceiverMaterial:
			material = material.dry_material
		if material != null and (not material is StandardMaterial3D or
				material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or material.grow):
			return false
	return true
