extends Node3D
## Fixed-density scalar chart submission. One shared carrier or indexed UV grid.
const Scalar = preload("res://addons/bezier_splatting/geometry/bicubic.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const ShaderSource = preload("res://addons/bezier_splatting/rendering/terrain_surface.gdshader")
const ReflectionShader = preload("res://addons/bezier_splatting/rendering/terrain_reflection.gdshader")
const NativeScene = preload("res://addons/bezier_splatting/rendering/native_scene.gd")
const MaterialBinding = preload("res://addons/bezier_splatting/rendering/terrain_material_binding.gd")
const LightBinding = preload("res://addons/bezier_splatting/rendering/projected_light_binding.gd")

const MAX_CELLS: int = 1_048_576
var _materials: Array[ShaderMaterial] = []
var _density: int
var _count: int
var _triangles: bool
var _layered_surface: bool


func configure(grid: Grid, origin: Vector2, step: float, dimensions: Vector2i, density: int,
		color: Color, roughness: float = 0.95, metallic: float = 0.0, triangles: bool = false,
		reflected: bool = false) -> bool:
	var density_limit := 128 if triangles else 64
	if (grid == null or density < 1 or density > density_limit or dimensions.x <= 0 or dimensions.y <= 0
			or dimensions.x * dimensions.y * density * density > MAX_CELLS):
		return false
	_density = density
	_triangles = triangles
	var carrier: Mesh = _reference_grid(density) if triangles else QuadMesh.new()
	for z in dimensions.y:
		for x in dimensions.x:
			var patch := grid.patch_at(z * dimensions.x + x)
			if patch == null:
				return false
			var material := ShaderMaterial.new()
			material.shader = ReflectionShader if reflected else ShaderSource
			var h := patch.controls()
			var rows: Array[Vector4] = []
			for j in 4:
				rows.append(Vector4(h[j*4], h[j*4+1], h[j*4+2], h[j*4+3]))
			material.set_shader_parameter("heights", Projection(rows[0],rows[1],rows[2],rows[3]))
			material.set_shader_parameter("width", step)
			material.set_shader_parameter("material_patch_offset", Vector2(x * step, z * step))
			material.set_shader_parameter("resolution", density)
			material.set_shader_parameter("terrain_color", color)
			material.set_shader_parameter("roughness", roughness)
			material.set_shader_parameter("metallic", metallic)
			material.set_shader_parameter("splats", not triangles)
			_materials.append(material)
			var hull := patch.bounds()
			var margin := Scalar.tangent_error(patch.second_bounds(), 0.8/density, 0.8/density) + 0.0001
			var bounds := AABB(Vector3(0,hull[0],0),Vector3(step,hull[1]-hull[0],step)).grow(margin)
			var instance: GeometryInstance3D
			if triangles:
				var reference := MeshInstance3D.new()
				reference.mesh = carrier
				instance = reference
			else:
				instance = carrier_batch(carrier, density * density, bounds)
			instance.custom_aabb = bounds
			instance.material_override = material
			instance.position = Vector3(origin.x+x*step,0,origin.y+z*step)
			add_child(instance)
			_count += 1
	return true


static func carrier_batch(carrier: Mesh, sample_count: int, bounds: AABB) -> MultiMeshInstance3D:
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = carrier_mesh(carrier, sample_count, bounds)
	return instance


static func carrier_mesh(carrier: Mesh, sample_count: int, bounds: AABB) -> MultiMesh:
	# Geometry-specific callers provide a conservative bound and shader; the
	# submission itself only needs a carrier and number of sample IDs.
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = carrier
	batch.instance_count = sample_count
	for i in sample_count:
		batch.set_instance_transform(i, Transform3D.IDENTITY)
	batch.custom_aabb = bounds
	return batch


func diagnostics(exact: bool, cells: bool, normals: bool = false, coverage: bool = false) -> void:
	for material: ShaderMaterial in _materials:
		material.set_shader_parameter("exact_normals", exact)
		material.set_shader_parameter("cell_boundaries", cells)
		material.set_shader_parameter("normal_view", normals)
		material.set_shader_parameter("coverage_view", coverage)

func surface_options(mode: int, seam_diagnostic: int) -> void:
	for material: ShaderMaterial in _materials:
		material.set_shader_parameter("surface_mode", mode)
		material.set_shader_parameter("seam_diagnostic", seam_diagnostic)

func scene_options(layers: int, cast_shadows: bool) -> void:
	var mode := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for instance: GeometryInstance3D in get_children():
		NativeScene.apply_geometry(instance, layers, mode)

func reflection_clip(plane: Vector4) -> void:
	for material: ShaderMaterial in _materials:
		material.set_shader_parameter("reflection_clip_plane", plane)

func projected_light_options(binding: LightBinding) -> void:
	for material: ShaderMaterial in _materials:
		binding.apply_terrain(material)

func projected_light_phase(phase: float) -> void:
	for material: ShaderMaterial in _materials:
		material.set_shader_parameter("wave_time", phase)

func material_options(binding: MaterialBinding) -> void:
	if _layered_surface or binding.enabled():
		for material: ShaderMaterial in _materials:
			binding.apply(material)
	_layered_surface = binding.enabled()


func counts() -> Dictionary:
	var cells: int = _count * _density * _density
	return {"patches": _count, "coefficients": _count * 16, "splats": 0 if _triangles else cells,
		"carrier_triangles": 0 if _triangles else cells * 2,
		"reference_triangles": cells * 2 if _triangles else 0, "patch_submissions": _count}


static func quad_corners() -> PackedVector2Array:
	var corners := PackedVector2Array()
	var surface := QuadMesh.new().get_mesh_arrays()
	for index: int in surface[Mesh.ARRAY_INDEX]:
		var point: Vector3 = surface[Mesh.ARRAY_VERTEX][index]
		corners.append(Vector2(float(point.x > 0.0), float(point.y < 0.0)))
	return corners


static func _reference_grid(n: int, cell_indices: PackedVector2Array = PackedVector2Array()) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var uv := PackedVector2Array()
	var indices := PackedInt32Array()
	for j in n+1:
		for i in n+1:
			vertices.append(Vector3(float(i)/n,0,float(j)/n))
			uv.append(Vector2(float(i)/n,float(j)/n))
	for j in n:
		for i in n:
			var k: int = j*(n+1)+i
			if cell_indices.is_empty():
				indices.append_array(PackedInt32Array([k,k+1,k+n+1,k+1,k+n+2,k+n+1]))
			else:
				for corner in cell_indices:
					indices.append(k + int(corner.x) + int(corner.y) * (n+1))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	return mesh
