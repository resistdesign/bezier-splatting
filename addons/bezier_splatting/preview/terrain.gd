extends Node3D
## Shared native scene for the app and ordinary game.
const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Reference = preload("res://addons/bezier_splatting/preview/world_explorer.gd")
const Codec = preload("res://addons/bezier_splatting/contract/asset_contract.gd")

@onready var terrain: BezierTerrain3D = $Patches
@onready var camera: Camera3D = $Camera
@onready var sun: DirectionalLight3D = $Sun
@onready var world: WorldEnvironment = $WorldEnvironment
var water: BezierWater3D
var projector: BezierProjectedLight3D
var shadow_provider: BezierCachedShadow3D
var builtin: String = "basin"
var view_pivot := Vector3(0,0.1,0)
var _inspection: bool
var _reference_port: bool
var _reference_order_gpu: bool
var _basin: BezierTerrainAsset
var authored_document: Dictionary = {}
var authored_water: bool = true
var authored_projection: bool = true
var composition_error: String = ""

func set_preview_visible(active: bool) -> void:
	visible = active
	if projector != null:
		projector.inspect_ground = active and _inspection

func apply_quality_profile(profile: BezierQualityProfile) -> Error:
	return profile.apply(terrain, water, projector) if profile != null else ERR_INVALID_PARAMETER

func _ready() -> void:
	water = BezierWater3D.new()
	water.body_id = "preview-lake"
	water.name = "Water"
	water.terrain = terrain
	water.reflection_meshes.assign([$Prop])
	water.reflection_lights.assign([sun])
	add_child(water)
	shadow_provider = BezierCachedShadow3D.new()
	shadow_provider.name = "CachedShadow"
	shadow_provider.terrain = terrain
	shadow_provider.sun = sun
	add_child(shadow_provider)
	projector = BezierProjectedLight3D.new()
	projector.shadow_provider = shadow_provider
	projector.name = "ProjectedLight"
	projector.water = water
	projector.sun = sun
	add_child(projector)
	var args := OS.get_cmdline_user_args()
	_inspection = args.has("--inspect-light")
	_reference_order_gpu = args.has("--reference-v9-order")
	_reference_port = args.has("--reference-v9") or _reference_order_gpu
	var selection := args.find("--reference")
	var requested := args[selection+1] if selection>=0 and selection+1<args.size() else "basin"
	if open_builtin(requested) != OK:
		push_error("Could not open native preview: " + requested)
		return
	var document_arg := args.find("--scene")
	if document_arg>=0 and document_arg+1<args.size():
		var path := args[document_arg+1]
		var parsed := Codec.new().read_file(path)
		if not parsed.ok() or install_composition(parsed.data,path.get_base_dir())!=OK:
			push_error("Could not open portable scene")
			get_tree().quit(1)
			return
	var frozen := args.find("--reference-time")
	if frozen>=0 and frozen+1<args.size() and args[frozen+1].is_valid_float():
		var phase := args[frozen+1].to_float()
		if is_finite(phase):
			water.animated = false
			water.wave_time = phase
	if args.has("--smoke"):
		await get_tree().process_frame
		await get_tree().process_frame
		var reflection_ready: bool = _inspection or not water.reflection_enabled or water.reflection_stats().get("updates",0)>0
		if (terrain.rendering_counts().get("patches", 0) != (144 if builtin=="lake" else 36)
				or terrain.sample_geometry(0, 0) == null or not projector.projection_stats().get("ground_bound",false)
				or (not _inspection and water.rendering_counts().get("splats",0)<=0)
			or not reflection_ready
				or not FileAccess.file_exists("res://addons/bezier_splatting/contract/bezier-assets-v1.schema.json")):
			push_error("Terrain startup failed")
			get_tree().quit(1)
			return
		print("PASS shared terrain startup ("+builtin+")")
		get_tree().quit()
	var benchmark_index := args.find("--performance-proof")
	if get_viewport() is Window and benchmark_index>=0 and benchmark_index+1<args.size():
		var benchmark := (load("res://performance/benchmark.gd") as Script).new() as Node
		add_child(benchmark)
		benchmark.call_deferred("run",self,args[benchmark_index+1],args[benchmark_index+2] if benchmark_index+2<args.size() else "")

func open_builtin(id: String) -> Error:
	if id not in ["basin","lake","hills"]:
		return ERR_INVALID_PARAMETER
	var document: Dictionary
	if id!="hills":
		var file := "original-basin.json" if id=="basin" else "seeded-lake.json"
		var parsed := Codec.new().read_file("res://addons/bezier_splatting/preview/fixtures/"+file)
		if not parsed.ok():
			return ERR_INVALID_DATA
		document = BezierSceneComposition.reference_document(parsed.data,id)
	else:
		var options := {"preset":"hills","seed":312,"relief":1.0,"scale":1.0,"detail":0.4,"size":24,"grid":6}
		var job := Job.new(Job.VERSION,options,"grass")
		if job.advance(15) != Job.Status.COMPLETE:
			return ERR_INVALID_DATA
		var source := {"format":"bezier-document","version":1,"scene":{
			"id":"terrain-preview","revision":0,"coordinateSystem":"rh-y-up-xz","metersPerUnit":1,
			"layers":[{"id":"landscape","name":"Landscape","enabled":true}],
			"dependencies":[],
			"instances":[{"id":"terrain-placement","objectId":"hills","layerId":"landscape",
				"transform":{"basis":[1,0,0,0,1,0,0,0,1],"translation":[0,0,0]}}],
			"water":[{"id":"lake","terrainInstanceId":"terrain-placement","layerId":"landscape","materialId":"water-color","level":0.15,"waveAmplitude":1.0}],
			"materials":[{"id":"grass","name":"Grass","baseColor":[0.19,0.43,0.24,1.0],"roughness":0.95,"metallic":0.0},
				{"id":"water-color","name":"Water","baseColor":[0.12,0.36,0.40,1],"roughness":0.25,"metallic":0}],
			"objects":[{"id":"hills","name":"Hills","geometry":job.geometry()}]}}
		document = BezierSceneComposition.with_reference_settings(source,id)
	var prepared := BezierSceneComposition.prepare(document,"")
	if prepared.has("error"):
		return ERR_INVALID_DATA
	var snapshot: BezierTerrainAsset = _basin if id=="basin" and _basin!=null else prepared.asset
	prepared.asset = snapshot
	var installed := terrain.install_terrain(snapshot)
	if installed != OK:
		return installed
	if id=="basin":
		_basin = snapshot
	builtin = id
	var distance := 34.0 if id=="lake" else 37.0
	view_pivot = Vector3(0,0.1,0)
	Reference.camera_pose(camera,view_pivot,0.8,0.57,distance,12.0)
	Reference.configure(terrain,water,projector,camera,world.environment,distance,2.5 if id=="lake" else 1.25)
	var composed := BezierSceneComposition.apply(prepared,terrain,water,projector,world.environment)
	if composed!=OK:
		return composed
	_apply_reference_port()
	authored_document = document
	if OS.get_cmdline_user_args().has("--reference-shore") and id!="hills":
		view_pivot = Reference.shore_pivot(id=="lake")
		Reference.camera_pose(camera,view_pivot,-0.8,0.05,3.2,12.0)
	var prop := $Prop as MeshInstance3D
	prop.visible = id=="hills"
	if prop.visible:
		prop.position = terrain.sample_geometry(2.0,-1.0).position+Vector3.UP*0.5
	authored_water = water.visible
	authored_projection = projector.enabled
	water.visible = authored_water and not _inspection
	projector.inspect_ground = _inspection
	return OK

func install_composition(data: Dictionary, directory: String) -> Error:
	var prepared := BezierSceneComposition.prepare(data,directory)
	return install_prepared_composition(data,prepared)

func install_prepared_composition(data: Dictionary, prepared: Dictionary) -> Error:
	if prepared.has("error"):
		composition_error = prepared.error
		return ERR_INVALID_DATA
	var status := BezierSceneComposition.apply(prepared,terrain,water,projector,world.environment)
	composition_error = "" if status==OK else error_string(status)
	if status==OK:
		_apply_reference_port()
		authored_document = data.duplicate(true)
		authored_water = water.visible
		authored_projection = projector.enabled
		$Prop.hide()
	return status

func _apply_reference_port() -> void:
	if _reference_port:
		terrain.reference_port = true
		terrain.reference_order_gpu = _reference_order_gpu
		terrain.exact_normals = false
		water.reference_port = true
		if water.optical_mode == BezierWater3D.OpticalMode.RESOLVED:
			water.optical_mode = BezierWater3D.OpticalMode.GPU_RESOLVED
