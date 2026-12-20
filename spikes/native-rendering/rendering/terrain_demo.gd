extends Node3D
## The same packed native scene is used by the workbench and independent viewports.

const PATCH_WIDTH: float = 5.0
const RESOLUTION: int = 40
const PATCH_ROWS: Array[Vector4] = [
	Vector4(-0.85, -0.65, 0.35, 0.70), Vector4(-0.62, -0.35, 0.65, 1.02),
	Vector4(-0.92, -0.28, 0.43, 0.85), Vector4(-0.72, -0.48, 0.24, 0.64),
]
const TERRAIN_SHADER: Shader = preload("res://rendering/heightfield.gdshader")
const WATER_SHADER: Shader = preload("res://rendering/water_probe.gdshader")
const SUN_ROTATION: Vector3 = Vector3(-56.0, -34.0, 0.0)
const CAMERA_LOCATION: Vector3 = Vector3(0.05, 5.0, 7.5)

@onready var camera: Camera3D = $Camera
@onready var light: DirectionalLight3D = $Sun
@onready var splats: MultiMeshInstance3D = $Splats
@onready var triangles: MeshInstance3D = $Triangles
@onready var crossing: MeshInstance3D = $CrossingMesh
@onready var water: MeshInstance3D = $WaterProbe


func _ready() -> void:
	camera.look_at(Vector3.ZERO)
	light.rotation_degrees = SUN_ROTATION
	var carrier := QuadMesh.new()
	carrier.size = Vector2.ONE
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = carrier
	batch.instance_count = RESOLUTION * RESOLUTION
	for index in batch.instance_count:
		batch.set_instance_transform(index, Transform3D.IDENTITY)
	# The shader moves every carrier. The base unit quad does not bound the batch.
	batch.custom_aabb = AABB(Vector3(-2.5, -1.5, -2.5), Vector3(5.0, 3.0, 5.0))
	splats.multimesh = batch
	splats.material_override = _terrain_material(true)
	triangles.mesh = _triangle_grid()
	triangles.custom_aabb = batch.custom_aabb
	triangles.material_override = _terrain_material(false)
	var water_material := ShaderMaterial.new()
	water_material.shader = WATER_SHADER
	water.material_override = water_material


func show_triangles(enabled: bool) -> void:
	triangles.visible = enabled
	splats.visible = not enabled


func aim_at(angle: float) -> void:
	camera.position = CAMERA_LOCATION.rotated(Vector3.UP, angle)
	camera.look_at(Vector3.ZERO)


func _terrain_material(use_splats: bool) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = TERRAIN_SHADER
	material.set_shader_parameter("splats", use_splats)
	material.set_shader_parameter("width", PATCH_WIDTH)
	material.set_shader_parameter("resolution", RESOLUTION)
	for row in PATCH_ROWS.size():
		material.set_shader_parameter("z%d" % row, PATCH_ROWS[row])
	return material


func _triangle_grid() -> ArrayMesh:
	# Store a flat grid only. The same spatial shader evaluates the actual height.
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	var stride: int = RESOLUTION + 1
	for z in stride:
		for x in stride:
			vertices.append(Vector3(
				(float(x) / RESOLUTION - 0.5) * PATCH_WIDTH, 0.0,
				(float(z) / RESOLUTION - 0.5) * PATCH_WIDTH
			))
	for z in RESOLUTION:
		for x in RESOLUTION:
			var i: int = z * stride + x
			indices.append_array(PackedInt32Array([i, i + 1, i + stride, i + 1, i + stride + 1, i + stride]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
