extends Node3D
## Bounded foundation scene shared by the example and modeler.

const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const Scalar = preload("res://addons/bezier_splatting/geometry/bicubic.gd")
const TerrainShader = preload("res://addons/bezier_splatting/preview/terrain.gdshader")
const RESOLUTION: int = 16

var patch_count: int
var terrain: Grid


func _ready() -> void:
	var options := {"preset": "hills", "seed": 312, "relief": 1.0, "scale": 1.0,
		"detail": 0.4, "size": 24, "grid": 6}
	var job := Job.new(Job.VERSION, options, "grass")
	if job.advance(15) != Job.Status.COMPLETE:
		push_error("Example terrain generation failed: " + job.error_message())
		return
	var geometry := job.geometry()
	terrain = Grid.create(geometry)
	if terrain == null:
		push_error("Example terrain could not create its evaluator")
		return
	var quad := QuadMesh.new()
	var width: float = geometry.patchSize
	var columns: int = geometry.columns
	for z in int(geometry.rows):
		for x in columns:
			_add_patch(quad, terrain.patch_at(z * columns + x), width,
				Vector3(geometry.origin[0] + x * width, 0.0, geometry.origin[1] + z * width))
	$Camera.look_at(Vector3.ZERO)
	$Sun.rotation_degrees = Vector3(-55.0, -35.0, 0.0)
	if "--smoke" in OS.get_cmdline_user_args():
		_smoke.call_deferred()


func _add_patch(quad: QuadMesh, patch: Scalar, width: float, origin: Vector3) -> void:
	var material := ShaderMaterial.new()
	material.shader = TerrainShader
	var heights := patch.controls()
	var rows: Array[Vector4] = []
	for j in 4:
		rows.append(Vector4(heights[4*j], heights[4*j+1], heights[4*j+2], heights[4*j+3]))
	material.set_shader_parameter("heights", Projection(rows[0], rows[1], rows[2], rows[3]))
	material.set_shader_parameter("width", width)
	material.set_shader_parameter("resolution", RESOLUTION)
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.mesh = quad
	mesh.instance_count = RESOLUTION * RESOLUTION
	for i in mesh.instance_count:
		mesh.set_instance_transform(i, Transform3D.IDENTITY)
	var heights_bound := patch.bounds()
	var offset: float = 0.53 / RESOLUTION
	var margin: float = Scalar.tangent_error(patch.second_bounds(), offset, offset) + 0.0001
	mesh.custom_aabb = AABB(Vector3(0.0, heights_bound[0], 0.0),
		Vector3(width, heights_bound[1] - heights_bound[0], width)).grow(margin)
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = mesh
	instance.material_override = material
	instance.position = origin
	$Patches.add_child(instance)
	patch_count += 1


func _smoke() -> void:
	# This confirms actual SceneTree startup and uses the same scene in both hosts.
	await get_tree().process_frame
	var sample := terrain.query(0.0, 0.0)
	if not FileAccess.file_exists("res://addons/bezier_splatting/contract/bezier-assets-v1.schema.json"):
		push_error("The portable asset schema is missing")
		get_tree().quit(1)
		return
	if patch_count != 36 or sample == null or not is_finite(sample.height):
		push_error("Terrain scene failed its startup check")
		get_tree().quit(1)
		return
	print("PASS shared terrain startup (36 native patch batches)")
	get_tree().quit()
