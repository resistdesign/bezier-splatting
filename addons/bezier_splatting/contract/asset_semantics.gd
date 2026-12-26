extends RefCounted
## Cross-field rules shared by editor and game. Runs after structural validation.

const MAX_COORDINATE: float = 1e6
const Heightfield = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const DOMAIN_EPSILON: float = 1e-10
const REGULARITY_MARGIN: float = 1e-12
const SIDES: Array[String] = ["u0", "u1", "v0", "v1"]
const EDGE_CONTROLS: Dictionary = {
	"u0": [0, 4, 8, 12], "u1": [3, 7, 11, 15], "v0": [0, 1, 2, 3], "v1": [12, 13, 14, 15],
}
const UV_BOUNDARY_SIGN: Dictionary = {"u0": -1, "u1": 1, "v0": 1, "v1": -1}
const WINDOWS_DEVICES: Array[String] = [
	"con", "prn", "aux", "nul", "com0", "com1", "com2", "com3", "com4", "com5",
	"com6", "com7", "com8", "com9", "lpt0", "lpt1", "lpt2", "lpt3", "lpt4",
	"lpt5", "lpt6", "lpt7", "lpt8", "lpt9",
]

var path: String
var message: String


func check(asset: Dictionary) -> bool:
	path = ""
	message = ""
	if asset["format"] == "bezier-terrain-v1":
		return _legacy(asset)
	return _scene(asset)


func _legacy(asset: Dictionary) -> bool:
	var world_size: float = asset["worldSize"]
	var step: float = asset["patchSize"]
	var grid: int = _axis_count(world_size, step, 96)
	if grid == 0:
		return _reject("/patchSize", "worldSize / patchSize must describe an integer grid of 1–96 patches per axis.")
	if not _domain(asset["origin"], world_size, world_size, "/origin"):
		return false
	var patches: Array = asset["patches"]
	if patches.size() != grid * grid:
		return _reject("/patches", "Expected %d patches for the validated square domain." % (grid * grid))
	var origin: Array = asset["origin"]
	for i in patches.size():
		@warning_ignore("integer_division")
		var z: int = i / grid
		var actual: Array = patches[i]["origin"]
		if not _close(actual[0], origin[0] + (i % grid) * step, step) or not _close(actual[1], origin[1] + z * step, step):
			return _reject("/patches/%d/origin" % i, "Expected the patch origin in z-major, x-minor grid order.")
	var settings: Dictionary = asset.get("settings", {})
	if settings.has("grid") and settings["grid"] != grid:
		return _reject("/settings/grid", "Generator metadata disagrees with the validated grid.")
	if settings.has("size") and settings["size"] != world_size:
		return _reject("/settings/size", "Generator metadata disagrees with worldSize.")
	if asset.has("collision"):
		var collision: Dictionary = asset["collision"]
		if collision["origin"] != origin:
			return _reject("/collision/origin", "Collision origin must equal terrain origin.")
		var intervals: int = _axis_count(world_size, collision["spacing"], 512)
		if intervals == 0:
			return _reject("/collision/spacing", "Spacing must evenly divide worldSize into 1–512 intervals.")
		var count: int = intervals + 1
		var rows: Array = collision["heightRows"]
		if rows.size() != count:
			return _reject("/collision/heightRows", "Expected %d endpoint-inclusive collision rows." % count)
		for z in rows.size():
			if rows[z].size() != count:
				return _reject("/collision/heightRows/%d" % z, "Expected %d x-axis collision samples." % count)
	return true


func _scene(asset: Dictionary) -> bool:
	var scene: Dictionary = asset["scene"]
	var ids: Dictionary = {scene["id"]: true}
	var tables: Dictionary = {}
	for collection: String in ["dependencies", "layers", "materials", "objects", "instances", "water", "derived", "lights", "effects"]:
		var table: Dictionary = {}
		var rows: Array = scene.get(collection, [])
		for i in rows.size():
			var record: Dictionary = rows[i]
			if not _register(ids, record["id"], "/scene/%s/%d/id" % [collection, i]):
				return false
			table[record["id"]] = record
		tables[collection] = table
	if not _dependencies(scene["dependencies"]):
		return false
	for light: Dictionary in scene.get("lights", []):
		if Vector3(light.direction[0],light.direction[1],light.direction[2]).length_squared() < 0.000001:
			return _reject("/scene/lights", "Directional light requires a nonzero direction.")
	for effect: Dictionary in scene.get("effects", []):
		if not _reference(tables["lights"],effect.lightId,"/scene/effects/lightId","light"):
			return false
	var materials: Array = scene["materials"]
	for i in materials.size():
		if materials[i].has("terrainMaterial") and not _terrain_material(materials[i].terrainMaterial,tables,"/scene/materials/%d/terrainMaterial"%i):
			return false
		for field: String in ["baseColorTextureId", "normalTextureId"]:
			if materials[i].has(field) and not _dependency_kind(tables, materials[i][field], "texture",
					"/scene/materials/%d/%s" % [i, field]):
				return false
	var objects: Array = scene["objects"]
	var hulls: Dictionary = {}
	for i in objects.size():
		var geometry: Dictionary = objects[i]["geometry"]
		var at: String = "/scene/objects/%d/geometry" % i
		if geometry["kind"] == "heightfield":
			if not _heightfield(geometry, tables["materials"], at):
				return false
			if geometry.has("terrainMaterial") and not _terrain_material(geometry.terrainMaterial, tables, at + "/terrainMaterial"):
				return false
		elif not _xyz_geometry(geometry, tables["materials"], at):
			return false
		hulls[objects[i]["id"]] = control_hull(geometry)
	var instances: Array = scene["instances"]
	for i in instances.size():
		var instance: Dictionary = instances[i]
		var at: String = "/scene/instances/%d" % i
		if not _reference(tables["objects"], instance["objectId"], at + "/objectId", "object"):
			return false
		if not _reference(tables["layers"], instance["layerId"], at + "/layerId", "layer"):
			return false
		if instance.has("materialOverrideId") and not _reference(tables["materials"],instance.materialOverrideId,at+"/materialOverrideId","material"):
			return false
		if not _basis(instance["transform"]["basis"], at + "/transform/basis"):
			return false
		if not _world_bounds(hulls[instance["objectId"]], instance["transform"], at + "/transform"):
			return false
	var water: Array = scene["water"]
	var wet_instances: Dictionary = {}
	for i in water.size():
		var item: Dictionary = water[i]
		var at: String = "/scene/water/%d" % i
		if not _reference(tables["layers"], item["layerId"], at + "/layerId", "layer"):
			return false
		if not _reference(tables["materials"], item["materialId"], at + "/materialId", "material"):
			return false
		if item.has("effectId") and not _reference(tables["effects"],item.effectId,at+"/effectId","effect"):
			return false
		if not _reference(tables["instances"], item["terrainInstanceId"], at + "/terrainInstanceId", "instance"):
			return false
		if not _register(wet_instances, item["terrainInstanceId"], at + "/terrainInstanceId"):
			return false
		var terrain_id: String = tables["instances"][item["terrainInstanceId"]]["objectId"]
		if tables["objects"][terrain_id]["geometry"]["kind"] != "heightfield":
			return _reject(at + "/terrainInstanceId", "Water requires a scalar heightfield instance.")
	var artifacts: Array = scene.get("derived", [])
	for i in artifacts.size():
		var item: Dictionary = artifacts[i]
		var at: String = "/scene/derived/%d" % i
		if not _reference(tables["objects"], item["objectId"], at + "/objectId", "object"):
			return false
		if tables["objects"][item["objectId"]]["geometry"]["kind"] != "heightfield":
			return _reject(at + "/objectId", "This derived artifact requires a scalar heightfield object.")
		if not _dependency_kind(tables, item["dependencyId"], item["kind"], at + "/dependencyId"):
			return false
		if item["sourceRevision"] > scene["revision"]:
			return _reject(at + "/sourceRevision", "Derived artifact comes from a future scene revision.")
	if asset.has("editor"):
		return _reference(tables["layers"], asset["editor"]["activeLayerId"], "/editor/activeLayerId", "layer")
	return true


func _dependencies(dependencies: Array) -> bool:
	var paths: Dictionary = {}
	for i in dependencies.size():
		var item: Dictionary = dependencies[i]
		var value: String = item["path"]
		var at: String = "/scene/dependencies/%d/path" % i
		for segment: String in value.split("/"):
			if segment.ends_with(".") or segment.get_slice(".", 0) in WINDOWS_DEVICES:
				return _reject(at, "Use portable path segments without reserved device names or trailing dots.")
		var allowed: Array = ["png", "webp"] if item["kind"] == "texture" else ["json"]
		if not value.get_extension() in allowed:
			return _reject(at, "File extension does not match dependency kind " + item["kind"] + ".")
		if paths.has(value):
			return _reject(at, "Dependency path is already registered.")
		paths[value] = true
	return true


func _terrain_material(stack: Dictionary, tables: Dictionary, at: String) -> bool:
	if stack.has("paintTextureId") and not _dependency_kind(tables, stack.paintTextureId, "texture", at + "/paintTextureId"):
		return false
	for i in stack.overlays.size():
		var layer: Dictionary = stack.overlays[i]
		var layer_path := at + "/overlays/%d" % i
		if not _reference(tables.materials, layer.materialId, layer_path + "/materialId", "material"):
			return false
		for field: String in ["elevation", "slope", "shoreBand"]:
			if layer.has(field) and layer[field][0] > layer[field][1]:
				return _reject(layer_path + "/" + field, "Range endpoints must be ordered.")
		if layer.has("shoreBand") and layer.shoreBand[1] > 0 and layer.shoreBand[0] == layer.shoreBand[1]:
			return _reject(layer_path + "/shoreBand", "The enabled shoreline band needs a nonzero fade.")
		if layer.has("paintChannel") and not stack.has("paintTextureId"):
			return _reject(layer_path + "/paintChannel", "A paint channel requires a paint texture dependency.")
	return true


func _heightfield(geometry: Dictionary, materials: Dictionary, at: String) -> bool:
	var step: float = geometry["patchSize"]
	if not _domain(geometry["origin"], geometry["columns"] * step, geometry["rows"] * step, at + "/origin"):
		return false
	if not _reference(materials, geometry["materialId"], at + "/materialId", "material"):
		return false
	var patches: Array = geometry["patches"]
	var count: int = int(geometry["columns"]) * int(geometry["rows"])
	if patches.size() != count:
		return _reject(at + "/patches", "Expected %d patches for columns × rows." % count)
	var seen: Dictionary = {}
	for i in patches.size():
		if not _register(seen, patches[i]["id"], at + "/patches/%d/id" % i):
			return false
	var continuity: String = geometry.get("continuity","unconstrained")
	if continuity!="unconstrained":
		var grid := Heightfield.create(geometry)
		var errors: Dictionary = grid.seam_errors()
		if errors.c0>1e-9 or (continuity=="c1" and errors.c1>1e-6):
			return _reject(at+"/continuity","Shared terrain edge constraints are violated.")
	return true


func _xyz_geometry(geometry: Dictionary, materials: Dictionary, at: String) -> bool:
	var ids: Dictionary = {}
	var controls: Dictionary = {}
	for i in geometry["controls"].size():
		var control: Dictionary = geometry["controls"][i]
		if not _register(ids, control["id"], at + "/controls/%d/id" % i):
			return false
		controls[control["id"]] = control["position"]
	var patches: Dictionary = {}
	var uses: Dictionary = {}
	for i in geometry["patches"].size():
		var patch: Dictionary = geometry["patches"][i]
		var patch_path: String = at + "/patches/%d" % i
		if not _register(ids, patch["id"], patch_path + "/id") or not _reference(materials, patch["materialId"], patch_path + "/materialId", "material"):
			return false
		var local: Dictionary = {}
		var net: Array = []
		for j in 16:
			var control_id: String = patch["controls"][j]
			var point_path: String = patch_path + "/controls/%d" % j
			if not _register(local, control_id, point_path) or not _reference(controls, control_id, point_path, "control"):
				return false
			if not uses.has(control_id):
				uses[control_id] = []
			uses[control_id].append(patch["id"])
			net.append(controls[control_id])
		if not _regular(net):
			return _reject(patch_path + "/controls", "Patch cannot certify regularity. Split the chart or remove degenerate control directions.")
		patches[patch["id"]] = patch
	if uses.size() != controls.size():
		return _reject(at + "/controls", "Remove unused controls from provisional topology.")
	return _topology(geometry, patches, uses, ids, at)


func _topology(geometry: Dictionary, patches: Dictionary, uses: Dictionary, ids: Dictionary, at: String) -> bool:
	var side_owners: Dictionary = {}
	var links: Dictionary = {}
	var boundary_count: int = 0
	for i in geometry["edges"].size():
		var edge: Dictionary = geometry["edges"][i]
		var edge_path: String = at + "/edges/%d" % i
		if not _register(ids, edge["id"], edge_path + "/id"):
			return false
		var sides: Array = edge["sides"]
		var first: Dictionary = sides[0]
		if first["reversed"]:
			return _reject(edge_path + "/sides/0/reversed", "The first side defines the canonical edge direction.")
		if (sides.size() == 1) != (edge["continuity"] == "boundary"):
			return _reject(edge_path + "/continuity", "Use boundary for one side and smooth or crease for two sides.")
		for j in sides.size():
			var side: Dictionary = sides[j]
			var side_path: String = edge_path + "/sides/%d" % j
			if not _reference(patches, side["patchId"], side_path + "/patchId", "patch"):
				return false
			var key: String = side["patchId"] + ":" + side["side"]
			if not _register(side_owners, key, side_path + "/side"):
				return false
		if sides.size() == 1:
			boundary_count += 1
			continue
		var second: Dictionary = sides[1]
		if first["patchId"] == second["patchId"]:
			return _reject(edge_path + "/sides/1/patchId", "Periodic and self-joined patches are provisional unsupported topology.")
		var a: Dictionary = patches[first["patchId"]]
		var b: Dictionary = patches[second["patchId"]]
		var controls_a: Array[String] = _edge_controls(a, first)
		var controls_b: Array[String] = _edge_controls(b, second)
		if controls_a != controls_b:
			return _reject(edge_path + "/sides/1/reversed", "Joined sides must reference the same four ordered control IDs after reversal.")
		if _boundary_direction(a, first) == _boundary_direction(b, second):
			return _reject(edge_path + "/sides", "Joined sides must have opposite oriented boundary traversal.")
		for control_id: String in controls_a:
			if not links.has(control_id):
				links[control_id] = []
			links[control_id].append([first["patchId"], second["patchId"]])
	if side_owners.size() != 4 * patches.size():
		return _reject(at + "/edges", "Each patch must own exactly one entry for each of u0, u1, v0 and v1.")
	if (geometry["classification"] == "closed") != (boundary_count == 0):
		return _reject(at + "/classification", "An open object has boundary sides. A closed object has none.")
	for control_id: String in uses:
		var incident: Array = uses[control_id]
		if incident.size() > 1 and not _connected(incident, links.get(control_id, [])):
			return _reject(at + "/controls", "Control " + control_id + " belongs to disconnected patch fans.")
	return true


func _edge_controls(patch: Dictionary, side: Dictionary) -> Array[String]:
	var result: Array[String] = []
	for index: int in EDGE_CONTROLS[side["side"]]:
		result.append(patch["controls"][index])
	if side["reversed"]:
		result.reverse()
	return result


func _boundary_direction(patch: Dictionary, side: Dictionary) -> int:
	return UV_BOUNDARY_SIGN[side["side"]] * (-1 if side["reversed"] else 1) * (1 if patch["orientation"] == "uv" else -1)


func _connected(incident: Array, links: Array) -> bool:
	var neighbors: Dictionary = {}
	for patch: String in incident:
		neighbors[patch] = []
	for pair: Array in links:
		neighbors[pair[0]].append(pair[1])
		neighbors[pair[1]].append(pair[0])
	var pending: Array = [incident[0]]
	var seen: Dictionary = {incident[0]: true}
	while not pending.is_empty():
		var patch: String = pending.pop_back()
		for neighbor: String in neighbors[patch]:
			if not seen.has(neighbor):
				seen[neighbor] = true
				pending.append(neighbor)
	return seen.size() == incident.size()


func _regular(net: Array) -> bool:
	# All derivative-pair cross products must point strictly into the same hemisphere.
	# Derivatives are positive-weight combinations of these control differences.
	var u: Array[PackedFloat64Array] = []
	var v: Array[PackedFloat64Array] = []
	for j in 4:
		for i in 4:
			var index: int = j * 4 + i
			if i < 3:
				u.append(_unit_difference(net[index], net[index + 1]))
			if j < 3:
				v.append(_unit_difference(net[index], net[index + 4]))
	var reference: PackedFloat64Array = _cross(u[0], v[0])
	for a: PackedFloat64Array in u:
		for b: PackedFloat64Array in v:
			var cross: PackedFloat64Array = _cross(a, b)
			if reference[0] * cross[0] + reference[1] * cross[1] + reference[2] * cross[2] <= REGULARITY_MARGIN:
				return false
	return true


func _unit_difference(a: Array, b: Array) -> PackedFloat64Array:
	var x: float = b[0] - a[0]
	var y: float = b[1] - a[1]
	var z: float = b[2] - a[2]
	var scale: float = maxf(absf(x), maxf(absf(y), absf(z)))
	if scale == 0.0:
		return PackedFloat64Array([0.0, 0.0, 0.0])
	# Scale first to avoid overflow or underflow in squared length.
	x /= scale
	y /= scale
	z /= scale
	var length: float = sqrt(x * x + y * y + z * z)
	return PackedFloat64Array([x / length, y / length, z / length])


func _cross(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([
		a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0],
	])


func _basis(values: Array, at: String) -> bool:
	var scale: float = 0.0
	for value: float in values:
		scale = maxf(scale, absf(value))
	if scale == 0.0:
		return _reject(at, "World transform basis must be invertible.")
	var m := PackedFloat64Array()
	for value: float in values:
		m.append(value / scale)
	var determinant: float = m[0] * (m[4] * m[8] - m[5] * m[7]) - m[1] * (m[3] * m[8] - m[5] * m[6]) + m[2] * (m[3] * m[7] - m[4] * m[6])
	if absf(determinant) <= REGULARITY_MARGIN:
		return _reject(at, "World transform basis must be invertible at the supported conditioning threshold.")
	return true


func _axis_count(size: float, step: float, limit: int) -> int:
	var ratio: float = size / step
	if not is_finite(ratio) or ratio < 1.0 - DOMAIN_EPSILON or ratio > limit + DOMAIN_EPSILON:
		return 0
	var count: int = roundi(ratio)
	return count if _close(ratio, count, 1.0) else 0


static func control_hull(geometry: Dictionary) -> Array[PackedFloat64Array]:
	var low := PackedFloat64Array([INF, INF, INF])
	var high := PackedFloat64Array([-INF, -INF, -INF])
	if geometry["kind"] == "heightfield":
		var origin: Array = geometry["origin"]
		low[0] = origin[0]
		low[2] = origin[1]
		high[0] = origin[0] + geometry["columns"] * geometry["patchSize"]
		high[2] = origin[1] + geometry["rows"] * geometry["patchSize"]
		for patch: Dictionary in geometry["patches"]:
			for height: float in patch["heights"]:
				low[1] = minf(low[1], height)
				high[1] = maxf(high[1], height)
	else:
		for control: Dictionary in geometry["controls"]:
			for axis in 3:
				low[axis] = minf(low[axis], control["position"][axis])
				high[axis] = maxf(high[axis], control["position"][axis])
	return [low, high]

## The input records are already schema-checked. Only an edited control hull can change.
func validate_heightfield_placements(geometry: Dictionary, object_id: String, instances: Array) -> bool:
	var hull := control_hull(geometry)
	for i in instances.size():
		var instance: Dictionary = instances[i]
		if instance.objectId == object_id and not _world_bounds(hull, instance.transform, "/scene/instances/%d/transform" % i):
			return false
	return true


func _world_bounds(hull: Array[PackedFloat64Array], transform: Dictionary, at: String) -> bool:
	var basis: Array = transform["basis"]
	for corner in 8:
		for axis in 3:
			var p: float = transform["translation"][axis]
			for local_axis in 3:
				p += basis[axis * 3 + local_axis] * hull[(corner >> local_axis) & 1][local_axis]
			if absf(p) > MAX_COORDINATE:
				return _reject(at, "Transformed control hull must fit within ±1,000,000 scene units.")
	return true


func _domain(origin: Array, width: float, depth: float, at: String) -> bool:
	var end_x: float = origin[0] + width
	var end_z: float = origin[1] + depth
	if end_x <= origin[0] or end_z <= origin[1] or end_x > MAX_COORDINATE or end_z > MAX_COORDINATE:
		return _reject(at, "Terrain domain must have finite increasing bounds within ±1,000,000 units.")
	return true


func _close(a: float, b: float, scale: float) -> bool:
	return absf(a - b) <= DOMAIN_EPSILON * scale


func _register(table: Dictionary, id: String, at: String) -> bool:
	if table.has(id):
		return _reject(at, "Duplicate ID or patch-side assignment: " + id)
	table[id] = true
	return true


func _reference(table: Dictionary, id: String, at: String, target: String) -> bool:
	if not table.has(id):
		return _reject(at, "Unknown %s ID: %s" % [target, id])
	return true


func _dependency_kind(tables: Dictionary, id: String, kind: String, at: String) -> bool:
	var dependencies: Dictionary = tables["dependencies"]
	if not _reference(dependencies, id, at, "dependency"):
		return false
	if dependencies[id]["kind"] != kind:
		return _reject(at, "Expected a dependency of kind " + kind + ".")
	return true


func _reject(at: String, reason: String) -> bool:
	path = at
	message = reason
	return false
