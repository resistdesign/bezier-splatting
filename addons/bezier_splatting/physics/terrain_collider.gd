extends Node3D
## Owns static proxies. Draft shapes are built before changing any body, and
## all replacements enter Godot together in a deferred, non-query callback.

const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const Queries = preload("res://addons/bezier_splatting/geometry/terrain_queries.gd")
const CHUNK_PATCHES: int = 4
const MAX_TRIANGLES: int = 524_288
const MAX_SUBDIVISIONS: int = 64

class Chunk:
	var body: StaticBody3D
	var collider: CollisionShape3D
	var controls: Array[PackedFloat64Array]

var _chunks: Dictionary[Vector2i, Chunk] = {}
var _grid: Grid
var _transform: Transform3D
var _spacing: float
var _layer: int
var _mask: int
var _queued: bool
var _active_transform: Transform3D
var _active_extent: Vector2
var _active_dimensions: Vector2i
var _active_step: float
var _active_subdivisions: Vector2i
var _revision: int
var _stats: Dictionary = {"status":"disabled", "chunks":0, "revision":0}


func request(grid: Grid, transform: Transform3D, spacing: float, layer: int, mask: int) -> void:
	_grid = grid
	_transform = transform
	_spacing = spacing
	_layer = layer
	_mask = mask
	if not _queued:
		_queued = true
		_publish.call_deferred()


func stats() -> Dictionary:
	return _stats.duplicate()


func _publish() -> void:
	_queued = false
	if not is_inside_tree():
		return
	if _grid == null:
		if not _chunks.is_empty():
			_revision += 1
			for chunk: Chunk in _chunks.values():
				chunk.body.free()
			_chunks.clear()
		_stats = {"status":"disabled", "chunks":0, "revision":_revision}
		return
	if not Queries.transform_supported(_transform):
		_fail("unsupported_transform")
		return
	var dimensions := _grid.dimensions()
	var bounds := _grid.bounds()
	var step := _grid.patch_size()
	var extent := Vector2(bounds[0], bounds[2])
	var x_step := step * _transform.basis.x.length()
	var z_step := step * _transform.basis.z.length()
	if (not is_finite(_spacing) or _spacing <= 0 or x_step > _spacing * MAX_SUBDIVISIONS
			or z_step > _spacing * MAX_SUBDIVISIONS):
		_fail("spacing_subdivision_limit")
		return
	var divisions := Vector2i(maxi(1, ceili(x_step / _spacing)), maxi(1, ceili(z_step / _spacing)))
	var triangles := dimensions.x * dimensions.y * divisions.x * divisions.y * 2
	if triangles > MAX_TRIANGLES:
		_fail("triangle_budget_exceeded")
		return
	var start := Time.get_ticks_usec()
	var all_dirty := (_active_transform.basis != _transform.basis or _active_dimensions != dimensions
		or _active_step != step or _active_extent != extent or _active_subdivisions != divisions)
	var controls: Dictionary[Vector2i, Array] = {}
	var shapes: Dictionary[Vector2i, ConcavePolygonShape3D] = {}
	for z in range(0, dimensions.y, CHUNK_PATCHES):
		for x in range(0, dimensions.x, CHUNK_PATCHES):
			var key := Vector2i(x, z)
			var end := (key + Vector2i(CHUNK_PATCHES, CHUNK_PATCHES)).min(dimensions)
			var snapshot := _chunk_controls(key, end, dimensions.x)
			controls[key] = snapshot
			if all_dirty or not _chunks.has(key) or snapshot != _chunks[key].controls:
				var faces := _faces(key, end, dimensions.x, divisions, extent, step)
				if faces.is_empty():
					_fail("nonfinite_collision_vertices")
					return
				var shape := ConcavePolygonShape3D.new()
				shape.set_faces(faces)
				shapes[key] = shape
	var removed := 0
	for key: Vector2i in _chunks.keys():
		if not controls.has(key):
			_chunks[key].body.free()
			_chunks.erase(key)
			removed += 1
	var changed := not shapes.is_empty() or removed > 0
	for key: Vector2i in shapes:
		if not _chunks.has(key):
			_chunks[key] = _new_chunk(key)
		var chunk := _chunks[key]
		chunk.controls.assign(controls[key])
		chunk.collider.shape = shapes[key]
	for chunk: Chunk in _chunks.values():
		if chunk.body.position != _transform.origin:
			chunk.body.position = _transform.origin
			changed = true
		if chunk.body.collision_layer != _layer or chunk.body.collision_mask != _mask:
			chunk.body.collision_layer = _layer
			chunk.body.collision_mask = _mask
			changed = true
	_revision += int(changed)
	_active_transform = _transform
	_active_dimensions = dimensions
	_active_extent = extent
	_active_step = step
	_active_subdivisions = divisions
	_stats = {"status":"ready", "revision":_revision, "chunks":_chunks.size(), "triangles":triangles,
		"face_vertex_bytes":triangles*36,
		"rebuilt_chunks":shapes.size(), "removed_chunks":removed, "update_usec":Time.get_ticks_usec()-start,
		"subdivisions":divisions, "world_spacing":Vector2(x_step/divisions.x, z_step/divisions.y)}


func _fail(code: String) -> void:
	# Retain the last coherent native revision when a requested rebuild fails.
	_stats["status"] = code
	_stats["rebuilt_chunks"] = 0


func _new_chunk(key: Vector2i) -> Chunk:
	var chunk := Chunk.new()
	chunk.body = StaticBody3D.new()
	chunk.body.name = "TerrainCollision_%d_%d" % [key.x, key.y]
	chunk.body.top_level = true
	chunk.body.position = _transform.origin
	chunk.body.collision_layer = _layer
	chunk.body.collision_mask = _mask
	chunk.collider = CollisionShape3D.new()
	chunk.body.add_child(chunk.collider)
	add_child(chunk.body)
	return chunk


func _chunk_controls(from: Vector2i, end: Vector2i, width: int) -> Array[PackedFloat64Array]:
	var result: Array[PackedFloat64Array] = []
	for z in range(from.y, end.y):
		for x in range(from.x, end.x):
			result.append(_grid.patch_at(z * width + x).controls())
	return result


func _faces(from: Vector2i, end: Vector2i, width: int, divisions: Vector2i,
		origin: Vector2, step: float) -> PackedVector3Array:
	var result := PackedVector3Array()
	var cursor := 0
	var row := divisions.x + 1
	var flipped := _transform.basis.determinant() < 0
	result.resize((end.x-from.x) * (end.y-from.y) * divisions.x * divisions.y * 6)
	for z in range(from.y, end.y):
		for x in range(from.x, end.x):
			var patch := _grid.patch_at(z * width + x)
			var vertices := PackedVector3Array()
			vertices.resize(row * (divisions.y + 1))
			for j in divisions.y + 1:
				var v := float(j) / divisions.y
				for i in row:
					var u := float(i) / divisions.x
					var vertex := _transform.basis * Vector3(origin.x + (x+u)*step, patch.height(u, v),
						origin.y + (z+v)*step)
					if not vertex.is_finite():
						return PackedVector3Array()
					vertices[j * row + i] = vertex
			for j in divisions.y:
				for i in divisions.x:
					var a := j * row + i
					var b := a + 1
					var c := a + row
					var d := c + 1
					result[cursor] = vertices[a]
					result[cursor+1] = vertices[c if flipped else b]
					result[cursor+2] = vertices[b if flipped else c]
					result[cursor+3] = vertices[b]
					result[cursor+4] = vertices[c if flipped else d]
					result[cursor+5] = vertices[d if flipped else c]
					cursor += 6
	return result
