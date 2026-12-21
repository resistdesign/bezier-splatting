extends Node3D
## Bounded foundation scene shared by the example and modeler.
const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const Batches = preload("res://addons/bezier_splatting/rendering/patch_batches.gd")
const MaterialBinding = preload("res://addons/bezier_splatting/rendering/terrain_material_binding.gd")

var patch_count: int
var terrain: Grid

func _ready() -> void:
	var options := {"preset":"hills","seed":312,"relief":1.0,"scale":1.0,"detail":0.4,"size":24,"grid":6}
	var job := Job.new(Job.VERSION,options,"grass")
	if job.advance(15) != Job.Status.COMPLETE:
		push_error("Preview generation failed")
		return
	var geometry := job.geometry()
	terrain = Grid.create(geometry)
	var batches := Batches.new()
	if not batches.configure(terrain,Vector2(-12,-12),4,Vector2i(6,6),16,Color(0.19,0.43,0.24)):
		batches.free()
		push_error("Preview submission failed")
		return
	$Patches.add_child(batches)
	var material := MaterialBinding.new()
	material.prepare({}, {}, BezierTerrainMaterial.grass_and_sand(0.25), false, 1.0, Vector2(24,24),
		Color(0.19,0.43,0.24), 0.95, 0.0)
	batches.material_options(material)
	batches.scene_options(1, true)
	patch_count = batches.counts().patches
	$Camera.look_at(Vector3.ZERO)
	$Sun.rotation_degrees = Vector3(-55,-35,0)
	var sample := terrain.query(2.0, -1.0)
	$Prop.position = Vector3(2.0, sample.height + 0.5, -1.0)
	if "--smoke" in OS.get_cmdline_user_args():
		await get_tree().process_frame
		if patch_count != 36 or terrain.query(0,0) == null or not FileAccess.file_exists("res://addons/bezier_splatting/contract/bezier-assets-v1.schema.json"):
			push_error("Terrain startup failed")
			get_tree().quit(1)
			return
		print("PASS shared terrain startup (36 native patch batches)")
		get_tree().quit()
