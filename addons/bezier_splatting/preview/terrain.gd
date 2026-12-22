extends Node3D
## Bounded foundation scene shared by the example and modeler.
const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")

@onready var terrain: BezierTerrain3D = $Patches
var _inspection: bool

func set_preview_visible(active: bool) -> void:
	visible = active
	var projector := get_node_or_null("ProjectedLight") as BezierProjectedLight3D
	if projector != null:
		projector.inspect_ground = active and _inspection

func apply_quality_profile(profile: BezierQualityProfile) -> Error:
	var water := get_node_or_null("Water") as BezierWater3D
	var projector := get_node_or_null("ProjectedLight") as BezierProjectedLight3D
	return profile.apply(terrain, water, projector) if profile != null else ERR_INVALID_PARAMETER

func _ready() -> void:
	var options := {"preset":"hills","seed":312,"relief":1.0,"scale":1.0,"detail":0.4,"size":24,"grid":6}
	var job := Job.new(Job.VERSION,options,"grass")
	if job.advance(15) != Job.Status.COMPLETE:
		push_error("Preview generation failed")
		return
	var source := {"format": "bezier-runtime", "version": 1, "scene": {
		"id": "terrain-preview", "revision": 0, "coordinateSystem": "rh-y-up-xz", "metersPerUnit": 1,
		"layers": [{"id": "landscape", "name": "Landscape", "enabled": true}],
		"dependencies": [], "instances": [], "water": [],
		"materials": [{"id": "grass", "name": "Grass", "baseColor": [0.19, 0.43, 0.24, 1.0],
			"roughness": 0.95, "metallic": 0.0}],
		"objects": [{"id": "hills", "name": "Hills", "geometry": job.geometry()}],
	}}
	var imported := BezierTerrainImport.from_data(source)
	if not imported.ok():
		push_error(imported.diagnostic())
		return
	terrain.apply_quality(BezierTerrain3D.Quality.FIXED)
	terrain.terrain_material = BezierTerrainMaterial.grass_and_sand(0.25)
	if terrain.install_terrain(imported.asset) != OK:
		push_error("Preview submission failed")
		return
	var water := BezierWater3D.new()
	water.body_id = "preview-lake"
	water.name = "Water"
	water.extent = Rect2(-12, -12, 24, 24)
	water.grid = Vector2i(12, 12)
	water.terrain = terrain
	water.reflection_enabled = true
	water.reflection_meshes.assign([$Prop])
	water.reflection_lights.assign([$Sun])
	add_child(water)
	var projector := BezierProjectedLight3D.new()
	projector.name = "ProjectedLight"
	projector.water = water
	projector.sun = $Sun
	projector.filter_receivers = true
	add_child(projector)
	var inspect := "--inspect-light" in OS.get_cmdline_user_args()
	_inspection = inspect
	projector.inspect_ground = inspect
	var profile := BezierQualityProfile.preset(BezierQualityProfile.recommended_tier())
	if apply_quality_profile(profile) != OK:
		push_error("Preview quality application failed")
		return
	if inspect:
		water.hide()
	$Camera.look_at(Vector3.ZERO)
	$Sun.rotation_degrees = Vector3(-55,-35,0)
	var sample := terrain.sample_geometry(2.0, -1.0)
	$Prop.position = sample.position + Vector3.UP * 0.5
	if "--smoke" in OS.get_cmdline_user_args():
		await get_tree().process_frame
		await get_tree().process_frame
		var pass_ready: bool = projector.projection_stats().get("ground_bound", false) \
			and (inspect or not profile.reflection or water.reflection_stats().get("updates", 0) > 0)
		if (terrain.rendering_counts().get("patches", 0) != 36 or terrain.sample_geometry(0, 0) == null
				or (not inspect and water.rendering_counts().get("splats", 0) <= 0)
				or not pass_ready
				or not FileAccess.file_exists("res://addons/bezier_splatting/contract/bezier-assets-v1.schema.json")):
			push_error("Terrain startup failed")
			get_tree().quit(1)
			return
		print("PASS shared terrain startup (36 native patch batches)")
		get_tree().quit()
