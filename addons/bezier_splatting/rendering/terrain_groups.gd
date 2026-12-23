extends RefCounted
## Native indexed carrier instances. A batch covers one spatial chunk, density
## and shadow mode. A chunk's coefficients are shared by all its batches.

const Plan = preload("res://addons/bezier_splatting/rendering/view_plan.gd")
const Batches = preload("res://addons/bezier_splatting/rendering/patch_batches.gd")
const NativeScene = preload("res://addons/bezier_splatting/rendering/native_scene.gd")
const CHUNK_SIZE: int = 6
const SLOTS: int = CHUNK_SIZE * CHUNK_SIZE
const COEFFICIENT_BYTES: int = SLOTS * 16 * 4
const INSTANCE_FLOATS: int = 16

class Patch:
	var origin: Vector3
	var material_offset: Vector2
	var matrix: Projection
	var hull: AABB
	var second: PackedFloat64Array
	var controls: PackedFloat64Array
	var power: PackedFloat64Array
	var neighbors: Vector4i = Vector4i(-1, -1, -1, -1)
	var chart: Plan.Chart
	var chunk: int
	var slot: int
	var instance_row: PackedFloat32Array
	var joined_edges: Vector4i

class Group:
	var instance: MultiMeshInstance3D
	var members: Array
	var mixed_edges: int

var patches: Array[Patch] = []
var tangent_carriers: bool
var chunk_members: Array[PackedInt32Array] = []
var groups: Dictionary[Vector3i, Group] = {}
var _atlases: Dictionary[int, ImageTexture] = {}
var _dirty_atlases: Dictionary[int, bool] = {}
var _dirty_bounds: Dictionary[int, bool] = {}
var _dirty_seams: Dictionary[int, bool] = {}
var _selection: PackedInt32Array
var _meshes: Dictionary[int, ArrayMesh] = {}
var _corner_layout: PackedVector2Array
var _mesh_bytes: int
var _last_scene_options := Vector2i(-1, -1)
var _stable_stats: Dictionary


static func edge_densities(patch: Patch, density: int, wanted: Dictionary) -> Vector4i:
	var edges := Vector4i.ZERO
	for side in 4:
		var neighbor: int = wanted.get(patch.neighbors[side], density)
		if neighbor != density:
			edges[side] = mini(neighbor, density)
	return edges


func invalidate(chunk: int) -> void:
	_dirty_atlases[chunk] = true
	_dirty_bounds[chunk] = true
	_dirty_seams[chunk] = true


func invalidate_seams(chunk: int) -> void:
	_dirty_seams[chunk] = true


func clear_groups() -> void:
	if groups.is_empty() and _atlases.is_empty():
		return
	for group in groups.values():
		group.instance.free()
	groups.clear()
	_selection = PackedInt32Array()
	_atlases.clear()
	_meshes.clear()
	_mesh_bytes = 0
	_dirty_atlases.clear()
	_dirty_bounds.clear()
	_dirty_seams.clear()
	_stable_stats.clear()


func sync(owner: Node3D, selection: PackedInt32Array, shadow_count: int, layers: int,
		cast_shadows: bool, make_material: Callable, ordered: Array[int] = []) -> Dictionary:
	var scene_options := Vector2i(layers, int(cast_shadows))
	if not _stable_stats.is_empty() and _last_scene_options == scene_options \
			and _dirty_seams.is_empty() and selection == _selection:
		return _stable_stats.duplicate()
	var dirty := _dirty_seams.duplicate()
	var edge_checks: Dictionary[int, bool] = {}
	for chunk: int in _dirty_seams:
		for index: int in chunk_members[chunk]:
			edge_checks[index] = true
	if _selection.is_empty():
		for chunk in chunk_members.size():
			dirty[chunk] = true
			for index: int in chunk_members[chunk]:
				if selection[index] != 0:
					edge_checks[index] = true
	elif selection != _selection:
		for index in selection.size():
			var old := _selection[index]
			var next := selection[index]
			if next == old:
				continue
			var patch := patches[index]
			dirty[patch.chunk] = true
			# Moving to/from the shadow-only pass does not change the seam lattice.
			if absi(next) != absi(old):
				edge_checks[index] = true
				for side in 4:
					var neighbor := patch.neighbors[side]
					if neighbor >= 0:
						edge_checks[neighbor] = true
	var changed_rows: Dictionary[int, bool] = {}
	for index: int in edge_checks:
		if selection[index] != 0 and _update_instance_row(index, selection):
			changed_rows[index] = true
			dirty[patches[index].chunk] = true
	_selection = selection
	# Rebin only chunks with changed membership, coefficients or connected edges.
	var bins: Dictionary[Vector3i, Array] = {}
	if not ordered.is_empty():
		for index: int in ordered:
			var chunk := patches[index].chunk
			if not dirty.has(chunk):
				continue
			var key := Vector3i(chunk, selection[index], 0)
			if not bins.has(key):
				bins[key] = []
			bins[key].append(index)
	else:
		for chunk: int in dirty:
			for index: int in chunk_members[chunk]:
				var selected := selection[index]
				if selected == 0:
					continue
				var key := Vector3i(chunk, absi(selected), int(selected < 0))
				if not bins.has(key):
					bins[key] = []
				bins[key].append(index)
	var removed := 0
	for key: Vector3i in groups.keys():
		if dirty.has(key.x) and not bins.has(key):
			groups[key].instance.free()
			groups.erase(key)
			removed += 1
	var created := 0
	var updated := 0
	var repacked := 0
	var instance_bytes := 0
	var allocation_bytes := 0
	var atlas_bytes := 0
	var mesh_before := _mesh_bytes
	for key: Vector3i in bins:
		if not _atlases.has(key.x) or _dirty_atlases.has(key.x):
			upload_atlas(key.x)
			atlas_bytes += COEFFICIENT_BYTES
		var members: Array = bins[key]
		if not groups.has(key):
			groups[key] = _create(owner, key, make_material)
			created += 1
		var group := groups[key]
		var batch := group.instance.multimesh
		var membership_changed := group.members != members
		var buffer_changed := membership_changed
		if not buffer_changed:
			for index: int in members:
				if changed_rows.has(index):
					buffer_changed = true
					break
		if buffer_changed:
			repacked += 1
			if batch.instance_count < members.size():
				batch.instance_count = nearest_po2(members.size())
				allocation_bytes += batch.instance_count * INSTANCE_FLOATS * 4
			var buffer := PackedFloat32Array()
			group.mixed_edges = 0
			for index: int in members:
				var patch := patches[index]
				buffer.append_array(patch.instance_row)
				group.mixed_edges += int(patch.joined_edges.y > 0) + int(patch.joined_edges.w > 0)
			buffer.resize(batch.instance_count * INSTANCE_FLOATS)
			batch.buffer = buffer
			batch.visible_instance_count = members.size()
			instance_bytes += buffer.size() * 4
			group.members = members
			updated += 1
		if membership_changed or _dirty_bounds.has(key.x):
			var hull := _bounds(members)
			batch.custom_aabb = hull
			group.instance.custom_aabb = hull
	_dirty_bounds.clear()
	_dirty_seams.clear()
	var resident := 0
	var edge_count := 0
	for key in groups:
		var group := groups[key]
		if scene_options != _last_scene_options or bins.has(key):
			var mode := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if cast_shadows:
				mode = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if key.z else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			NativeScene.apply_geometry(group.instance, layers, mode)
		edge_count += group.mixed_edges
		resident += group.instance.multimesh.instance_count * INSTANCE_FLOATS * 4
	var stats := {"grouped":true, "batch_submissions":groups.size(), "created_batches":created,
		"removed_batches":removed, "updated_batches":updated, "repacked_batches":repacked, "mixed_density_edges":edge_count,
		"shadow_only_patches":shadow_count, "instance_upload_bytes":instance_bytes,
		"instance_allocation_bytes":allocation_bytes, "coefficient_upload_bytes":atlas_bytes,
		"carrier_creation_bytes":_mesh_bytes-mesh_before, "carrier_payload_bytes":_mesh_bytes,
		"instance_payload_bytes":resident, "coefficient_payload_bytes":_atlases.size()*COEFFICIENT_BYTES}
	_last_scene_options = scene_options
	_stable_stats = stats.duplicate()
	for key in ["created_batches", "removed_batches", "updated_batches", "repacked_batches", "instance_upload_bytes",
			"instance_allocation_bytes", "coefficient_upload_bytes", "carrier_creation_bytes"]:
		_stable_stats[key] = 0
	return stats

func _update_instance_row(index: int, selection: PackedInt32Array) -> bool:
	var patch := patches[index]
	var resolution := absi(selection[index])
	var density := Vector4i.ZERO
	for side in (0 if tangent_carriers else 4):
		var neighbor := patch.neighbors[side]
		if neighbor >= 0:
			var selected := absi(selection[neighbor])
			if selected != 0 and selected != resolution:
				density[side] = mini(selected, resolution)
	if not patch.instance_row.is_empty() and patch.joined_edges == density:
		return false
	if patch.instance_row.is_empty():
		var p := patch.origin
		patch.instance_row = PackedFloat32Array([1,0,0,p.x, 0,1,0,p.y, 0,0,1,p.z, 0,0,0,0])
	for side in 4:
		patch.instance_row[12+side] = ((index >> (side*4)) & 15)*64 + density[side]
	patch.joined_edges = density
	return true


func _create(owner: Node3D, key: Vector3i, make_material: Callable) -> Group:
	var group := Group.new()
	var instance := MultiMeshInstance3D.new()
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_custom_data = true
	batch.mesh = _carrier(key.y)
	instance.multimesh = batch
	instance.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	instance.material_override = make_material.call(key.y, _atlases[key.x])
	owner.add_child(instance)
	group.instance = instance
	return group


func _carrier(density: int) -> ArrayMesh:
	if _corner_layout.is_empty():
		# Reuse the exact native quad's winding and diagonal.
		_corner_layout = Batches.quad_corners()
	if not _meshes.has(density):
		if tangent_carriers:
			var vertices := PackedVector3Array()
			var uvs := PackedVector2Array()
			var indices := PackedInt32Array()
			for y in density:
				for x in density:
					var first := vertices.size()
					for corner: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN, Vector2.ONE]:
						vertices.append(Vector3((x + 0.5) / density, 0, (y + 0.5) / density))
						uvs.append(corner * 2.0 - Vector2.ONE)
					indices.append_array([first, first+1, first+2, first+2, first+1, first+3])
			var arrays: Array = []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = vertices
			arrays[Mesh.ARRAY_TEX_UV] = uvs
			arrays[Mesh.ARRAY_INDEX] = indices
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			_meshes[density] = mesh
			_mesh_bytes += vertices.size() * 20 + indices.size() * 4
		else:
			_meshes[density] = Batches._reference_grid(density, _corner_layout)
			_mesh_bytes += (density+1)*(density+1)*20 + density*density*24
	return _meshes[density]


func upload_atlas(chunk: int) -> void:
	var data := PackedFloat32Array()
	data.resize(SLOTS * 16)
	for index: int in chunk_members[chunk]:
		var patch := patches[index]
		var coefficients := patch.power if tangent_carriers else patch.controls
		for i in 16:
			data[patch.slot*16+i] = coefficients[i]
	var image := Image.create_from_data(4, SLOTS, false, Image.FORMAT_RGBAF, data.to_byte_array())
	if _atlases.has(chunk):
		_atlases[chunk].update(image)
	else:
		_atlases[chunk] = ImageTexture.create_from_image(image)
	_dirty_atlases.erase(chunk)


func _bounds(members: Array) -> AABB:
	var bounds: AABB
	var first := true
	for index: int in members:
		var patch := patches[index]
		var hull := patch.hull
		hull.position += patch.origin
		if tangent_carriers:
			var margin := patch.chart.curvature * 0.01
			hull.position.y -= margin
			hull.size.y += margin * 2.0
		bounds = hull if first else bounds.merge(hull)
		first = false
	return bounds.grow(0.0001)
