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
	var neighbors: Vector4i = Vector4i(-1, -1, -1, -1)
	var chart: Plan.Chart
	var chunk: int
	var slot: int

class Group:
	var instance: MultiMeshInstance3D
	var payload: PackedInt32Array
	var mixed_edges: int

var patches: Array[Patch] = []
var chunk_members: Array[PackedInt32Array] = []
var groups: Dictionary[Vector3i, Group] = {}
var _atlases: Dictionary[int, ImageTexture] = {}
var _dirty_atlases: Dictionary[int, bool] = {}
var _dirty_bounds: Dictionary[int, bool] = {}
var _dirty_seams: Dictionary[int, bool] = {}
var _selection: Dictionary[int, int] = {}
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
	_selection.clear()
	_atlases.clear()
	_meshes.clear()
	_mesh_bytes = 0
	_dirty_atlases.clear()
	_dirty_bounds.clear()
	_dirty_seams.clear()
	_stable_stats.clear()


func sync(owner: Node3D, candidates: Array[Plan.Candidate], wanted: Dictionary, layers: int,
		cast_shadows: bool, make_material: Callable) -> Dictionary:
	var scene_options := Vector2i(layers, int(cast_shadows))
	if not _stable_stats.is_empty() and candidates.size() == _selection.size() and _last_scene_options == scene_options \
			and _dirty_bounds.is_empty() and _dirty_seams.is_empty():
		var unchanged := true
		for candidate in candidates:
			if _selection.get(candidate.chart.index, 0) != candidate.resolution * 2 + int(cast_shadows and not candidate.camera_visible):
				unchanged = false
				break
		if unchanged:
			return _stable_stats.duplicate()
	var selection: Dictionary[int, int] = {}
	var dirty := _dirty_seams.duplicate()
	var shadow_count := 0
	for candidate in candidates:
		var index := candidate.chart.index
		var shadow_only := cast_shadows and not candidate.camera_visible
		var signature := candidate.resolution * 2 + int(shadow_only)
		selection[index] = signature
		if _selection.get(index,0) != signature:
			_touch_neighbors(index, dirty)
		shadow_count += int(shadow_only)
	for index: int in _selection:
		if not selection.has(index):
			_touch_neighbors(index, dirty)
	_selection = selection
	# Rebin only chunks with changed membership, coefficients or connected edges.
	var bins: Dictionary[Vector3i, Array] = {}
	for candidate in candidates:
		var index := candidate.chart.index
		var chunk := patches[index].chunk
		if not dirty.has(chunk):
			continue
		var key := Vector3i(chunk, candidate.resolution, int(cast_shadows and not candidate.camera_visible))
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
		repacked += 1
		var payload := _pack(group, members, wanted, key.y)
		var different := group.payload != payload
		if different:
			if batch.instance_count < members.size():
				batch.instance_count = nearest_po2(members.size())
				allocation_bytes += batch.instance_count * INSTANCE_FLOATS * 4
			var buffer := _buffer(payload, batch.instance_count)
			batch.buffer = buffer
			batch.visible_instance_count = members.size()
			instance_bytes += buffer.size() * 4
			group.payload = payload
			updated += 1
		if different or _dirty_bounds.has(key.x):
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

func _touch_neighbors(index: int, dirty: Dictionary) -> void:
	var patch := patches[index]
	dirty[patch.chunk] = true
	for neighbor in 4:
		var linked: int = patch.neighbors[neighbor]
		if linked >= 0:
			dirty[patches[linked].chunk] = true


func _pack(group: Group, members: Array, wanted: Dictionary, resolution: int) -> PackedInt32Array:
	members.sort()
	var payload := PackedInt32Array()
	payload.resize(members.size()*5)
	var cursor := 0
	group.mixed_edges = 0
	for index: int in members:
		var density := edge_densities(patches[index], resolution, wanted)
		payload[cursor] = index
		for side in 4:
			payload[cursor+side+1] = density[side]
		group.mixed_edges += int(density.y > 0) + int(density.w > 0)
		cursor += 5
	return payload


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
		_meshes[density] = Batches._reference_grid(density, _corner_layout)
		_mesh_bytes += (density+1)*(density+1)*20 + density*density*24
	return _meshes[density]


func _buffer(payload: PackedInt32Array, capacity: int) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	result.resize(capacity*INSTANCE_FLOATS)
	var column := 0
	for cursor in range(0, payload.size(), 5):
		var index := payload[cursor]
		var patch := patches[index]
		result[column] = 1.0
		result[column+5] = 1.0
		result[column+10] = 1.0
		result[column+3] = patch.origin.x
		result[column+7] = patch.origin.y
		result[column+11] = patch.origin.z
		for side in 4:
			result[column+12+side] = ((index >> (side*4)) & 15)*64 + payload[cursor+side+1]
		column += INSTANCE_FLOATS
	return result


func upload_atlas(chunk: int) -> void:
	var data := PackedFloat32Array()
	data.resize(SLOTS * 16)
	for index: int in chunk_members[chunk]:
		var patch := patches[index]
		for i in 16:
			data[patch.slot*16+i] = patch.controls[i]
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
		bounds = hull if first else bounds.merge(hull)
		first = false
	return bounds.grow(0.0001)
