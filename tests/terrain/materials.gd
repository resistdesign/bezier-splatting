extends Node

const Contract = preload("res://addons/bezier_splatting/contract/asset_contract.gd")
const Import = preload("res://addons/bezier_splatting/runtime/terrain_import.gd")
const Terrain = preload("res://addons/bezier_splatting/runtime/terrain_node.gd")
const Preview = preload("res://addons/bezier_splatting/preview/terrain.tscn")
const FIXTURE := "res://material-fixtures/"
const CAMERA := Vector3(7, 18, 13)

var output: String
var failures: Array[String] = []
var report: Dictionary = {}


func _ready() -> void:
	run.call_deferred()


func run() -> void:
	var args := OS.get_cmdline_user_args()
	match args[0]:
		"prepare":
			prepare()
			finish()
		"export-check":
			output = args[1]
			await export_check(args[2], args[3])
			finish()
		"verify":
			output = args[1]
			await verify()
			finish()


func prepare() -> void:
	DirAccess.make_dir_recursive_absolute(FIXTURE)
	var patches: Array[Dictionary] = []
	for z in 4:
		for x in 4:
			var origin := Vector2(-12 + x*6, -12 + z*6)
			var heights: Array[float] = []
			for v in 4:
				for u in 4:
					heights.append((origin.x+2*u)*0.15 + (origin.y+2*v)*0.08)
			patches.append({"origin":[origin.x,origin.y],"heights":heights})
	var codec := Contract.new()
	var converted := codec.from_legacy({"format":"bezier-terrain-v1","origin":[-12,-12],"worldSize":24,
		"patchSize":6,"waterLevel":0,"coefficientOrder":"row-major: z rows, x columns; 16 Bernstein control heights per patch",
		"patches":patches})
	if not converted.ok():
		failures.append(converted.message)
		return
	var document := converted.data
	var scene: Dictionary = document.scene
	scene.dependencies = [{"id":"fiber","kind":"texture","path":"fiber.png"},
		{"id":"normal","kind":"texture","path":"normal.png"},{"id":"paint","kind":"texture","path":"paint.png"}]
	scene.materials[0].merge({"baseColor":[0.75,0.76,0.58,1],"roughness":0.83,"paper":0.64,
		"baseColorTextureId":"fiber","normalTextureId":"normal","normalStrength":0.28,"repeatMeters":2.35}, true)
	scene.materials.append({"id":"mineral","name":"Blue mineral paper","baseColor":[0.16,0.47,0.70,1.0],
		"roughness":0.64,"metallic":0.04,"paper":0.42,"baseColorTextureId":"fiber",
		"textureMapping":"uv","uvRepeats":[5.0,3.0]})
	scene.materials.append({"id":"sand","name":"Shore sand","baseColor":[0.77,0.62,0.38,1.0],
		"roughness":0.98,"metallic":0.0,"paper":0.52})
	var geometry: Dictionary = scene.objects[0].geometry
	geometry["terrainMaterial"] = {"shorelineHeight":0.0,"paintTextureId":"paint","overlays":[
		{"materialId":"mineral","paintChannel":"r","elevation":[-1.5,3.0],"elevationFade":0.55,
			"slope":[0.0,0.08],"slopeFade":0.06},
		{"materialId":"sand","shoreBand":[0.18,0.85],"paintChannel":"g","opacity":0.85}]}
	var invalid := document.duplicate(true)
	invalid.scene.objects[0].geometry.terrainMaterial.overlays[0].slope = [0.8,0.1]
	check(not codec.validate(invalid).ok(), "reject reversed portable material range")
	invalid = document.duplicate(true)
	invalid.scene.materials[0].normalTextureId = "missing"
	check(not codec.validate(invalid).ok(), "reject unresolved normal dependency")
	invalid = document.duplicate(true)
	invalid.scene.objects[0].geometry.terrainMaterial.erase("paintTextureId")
	check(not codec.validate(invalid).ok(), "reject unbound portable paint channel")
	var runtime := codec.to_runtime(document)
	var authored := codec.encode(document)
	var exported := codec.encode(runtime.data)
	check(authored.ok() and runtime.ok() and exported.ok(),
		"encode both portable envelopes: %s %s %s" % [authored.path,authored.message,runtime.message])
	if not failures.is_empty():
		return
	write_text(FIXTURE + "authored.json", authored.text)
	write_text(FIXTURE + "runtime.json", exported.text)
	var decoded := codec.read_file(FIXTURE + "runtime.json")
	check(decoded.ok() and codec.encode(decoded.data).text == exported.text, "canonical material export round trip")
	make_textures()


func make_textures() -> void:
	var fiber := Image.create_empty(64, 64, false, Image.FORMAT_RGB8)
	var normal := Image.create_empty(64, 64, false, Image.FORMAT_RGB8)
	var paint := Image.create_empty(128, 128, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var a := TAU*x/64.0
			var b := TAU*y/64.0
			var k := 0.78 + 0.055*sin(4*a+sin(b))*cos(2*b) + 0.025*sin(13*a+3*b)
			fiber.set_pixel(x, y, Color(k, k*0.96, k*0.85))
			normal.set_pixel(x, y, Color(0.5+0.19*cos(4*a+sin(b)),0.5+0.15*sin(2*b),1.0))
	for y in 128:
		for x in 128:
			var uv := Vector2(x,y)/127.0
			var mineral := 1.0-smoothstep(0.18,0.31,uv.distance_to(Vector2(0.62,0.52)))
			paint.set_pixel(x,y,Color(mineral,0.75+0.25*sin(uv.x*PI),0,1))
	for name: String in ["fiber", "normal", "paint"]:
		var images := {"fiber":fiber,"normal":normal,"paint":paint}
		check(images[name].save_png(FIXTURE + name + ".png") == OK, "write " + name)


func verify() -> void:
	var authored := Import.read_file(FIXTURE + "authored.json")
	var portable := Import.read_file(FIXTURE + "runtime.json")
	if not authored.ok() or not portable.ok():
		failures.append(authored.diagnostic() + " " + portable.diagnostic())
		return
	var view := make_view(Vector2i(480,320), CAMERA)
	var terrain := build_terrain(view, authored.asset)
	var original := await capture(view, "authored-main")
	check(terrain.material_diagnostics().is_empty(), "project-relative albedo, normal and mask resolved")
	for id: String in ["fiber", "normal", "paint"]:
		var texture := load(FIXTURE + id + ".png") as Texture2D
		check(texture.get_image().has_mipmaps(), id + " ships all mip levels")
	report.counts = terrain.rendering_counts()
	report.viewport = await time_view(view)
	report.buffer_bytes = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)
	report.texture_bytes = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)
	var sun := view.get_node("Sun") as DirectionalLight3D
	sun.shadow_caster_mask = 1
	var clear := await capture(view, "authored-unshadowed")
	sun.shadow_caster_mask = 3
	report.shadow_pixels = difference(original, clear).changed
	check(report.shadow_pixels>60 and report.shadow_pixels<5000, "ordinary prop casts a localized shadow onto textured terrain")

	terrain.density = 8
	var coarse := await capture(view, "authored-coarse")
	terrain.density = 24
	terrain.projected_lod = false
	await capture(view, "authored-matched-carriers")
	report.matched_carrier_time = await time_view(view)
	report.matched_carrier_counts = terrain.rendering_counts()
	terrain.reference_triangles = true
	var triangles := await capture(view, "authored-triangles")
	report.triangle_time = await time_view(view)
	report.triangle_counts = terrain.rendering_counts()
	report.lod_agreement = difference(coarse, triangles)
	check(report.lod_agreement.mean < 0.55, "material remains stable across carrier density and patch seams")
	terrain.reference_triangles = false
	terrain.projected_lod = true

	var camera := view.get_camera_3d()
	for i in range(1, 6):
		pose(camera, CAMERA + Vector3(i*0.48, -i*0.6, -i*0.65))
		await frames(2)
	await capture(view, "authored-moved")
	pose(camera, CAMERA)
	terrain.free()

	terrain = build_terrain(view, portable.asset)
	var reopened := await capture(view, "portable-reopened")
	report.portable_agreement = difference(original, reopened)
	check(report.portable_agreement.mean < 0.05, "authored and exported portable material frames agree")
	report.color_space = await color_space_witness(view, terrain)
	check(report.color_space.mean < 0.35, "linear half mask agrees with sRGB 0.735 reference")
	terrain.terrain_material = null

	save_game_fixture(terrain)
	terrain.free()
	var packed := ResourceLoader.load(FIXTURE + "game-terrain.tscn","PackedScene",ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var native: Terrain = packed.instantiate()
	view.add_child(native)
	var scene_reopened := await capture(view, "native-reopened")
	report.scene_agreement = difference(reopened, scene_reopened)
	check(report.scene_agreement.mean < 0.05, "saved native scene reproduces material")

	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var mirror := make_view(Vector2i(400,300), CAMERA.bounce(Vector3.BACK))
	mirror.add_child(packed.instantiate())
	var reflection := await capture(mirror, "authored-mirror")
	mirror.get_child(-1).free()
	build_terrain(mirror, authored.asset)
	var mirror_authored := await capture(mirror, "")
	report.mirror_agreement = difference(reflection, mirror_authored)
	check(report.mirror_agreement.mean < 0.05, "independent mirror resolves the same portable layers")
	mirror.free()
	view.free()

	var grass := await capture_default("default-grass-sand")
	check(grass.get_pixel(240,160) != grass.get_pixel(0,0), "shared preview renders procedural grass and sand")
	report.adapter = RenderingServer.get_video_adapter_name()
	report.api = RenderingServer.get_video_adapter_api_version()
	report.driver = RenderingServer.get_current_rendering_driver_name()


func color_space_witness(view: SubViewport, terrain: Terrain) -> Dictionary:
	var height := terrain.asset.create_evaluator().query(1.0, 1.0).height
	var batches := terrain._batches
	var black := BezierSurfaceMaterial.new()
	black.albedo = Color.BLACK
	var white := BezierTerrainLayer.new()
	white.surface = BezierSurfaceMaterial.new()
	white.surface.albedo = Color.WHITE
	white.paint_channel = 1
	var data := Image.create_empty(4,4,false,Image.FORMAT_RGBA8)
	data.fill(Color(0.5,0,0,1))
	var stack := BezierTerrainMaterial.new()
	stack.base = black
	stack.overlays.assign([white])
	stack.paint_mask = ImageTexture.create_from_image(data)
	terrain.terrain_material = stack
	var blended := await capture(view, "linear-mask")
	var half := data.get_pixel(0,0).r
	black.albedo = Color(half,half,half).linear_to_srgb()
	white.opacity = 0.0
	terrain.refresh_surface_material()
	var through_reference := await capture(view, "linear-mask-reference")
	black.normal_texture = load(FIXTURE + "normal.png") as Texture2D
	terrain.refresh_surface_material()
	var normal_mapped := await capture(view, "native-normal-detail")
	report.normal_pixels = difference(through_reference, normal_mapped).changed
	check(report.normal_pixels > 1000, "optional tangent-space normal data changes shaded terrain")
	var asset_path := FIXTURE + "editable-material.tres"
	check(ResourceSaver.save(stack, asset_path) == OK, "save editable native material resource")
	var loaded := ResourceLoader.load(asset_path, "Resource", ResourceLoader.CACHE_MODE_IGNORE) as BezierTerrainMaterial
	terrain.terrain_material = loaded
	report.resource_agreement = difference(normal_mapped, await capture(view, "editable-material-reopened"))
	check(report.resource_agreement.mean < 0.05, "native stack and embedded paint map reopen")
	check(terrain._batches == batches and terrain.asset.create_evaluator().query(1.0,1.0).height == height,
		"visual edit keeps the carrier and physical evaluator")
	return difference(blended, through_reference)


func save_game_fixture(terrain: Terrain) -> void:
	# Explicit native dependencies also work with a selected-resource game export.
	var bindings: Dictionary[String,Texture2D] = {}
	for id: String in ["fiber", "normal", "paint"]:
		bindings[id] = load(FIXTURE + id + ".png") as Texture2D
	terrain.texture_bindings = bindings
	var packed := PackedScene.new()
	check(packed.pack(terrain) == OK and ResourceSaver.save(packed,FIXTURE + "game-terrain.tscn") == OK,
		"save native terrain scene with linked textures")


func export_check(reference_path: String, default_reference: String) -> void:
	var view := make_view(Vector2i(480,320), CAMERA)
	var scene := load(FIXTURE + "game-terrain.tscn") as PackedScene
	if scene == null:
		failures.append("exported terrain scene missing")
		return
	var terrain := scene.instantiate() as Terrain
	view.add_child(terrain)
	var frame := await capture(view, "exported-game")
	report.export_agreement = compare_capture(frame, reference_path)
	check(report.export_agreement.mean < 0.05 and terrain.material_diagnostics().is_empty(),
		"exported scene preserves layers and textures")
	view.free()
	var grass := await capture_default("exported-default")
	report.default_export_agreement = compare_capture(grass, default_reference)
	check(report.default_export_agreement.mean < 0.05, "exported preview preserves default grass and sand")


func compare_capture(frame: Image, path: String) -> Dictionary:
	var expected := Image.load_from_file(path)
	check(expected != null and not expected.is_empty(), "read reference capture")
	if expected == null or expected.is_empty():
		return {"mean":255}
	expected.convert(Image.FORMAT_RGB8)
	return difference(frame, expected)


func capture_default(name: String) -> Image:
	var preview := SubViewport.new()
	preview.own_world_3d = true
	preview.size = Vector2i(480,320)
	preview.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(preview)
	preview.add_child(Preview.instantiate())
	var image := await capture(preview, name)
	preview.free()
	return image


func build_terrain(view: SubViewport, asset: BezierTerrainAsset) -> Terrain:
	var terrain := Terrain.new()
	terrain.asset = asset
	terrain.adaptive_lod = true
	terrain.minimum_density = 4
	terrain.density = 24
	terrain.preserve_shadow_casters = true
	view.add_child(terrain)
	return terrain


func make_view(size: Vector2i, position: Vector3) -> SubViewport:
	var view := SubViewport.new()
	view.own_world_3d = true
	view.size = size
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0.09,0.14,0.19)
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color(0.78,0.85,1.0)
	environment.environment.ambient_light_energy = 0.5
	view.add_child(environment)
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-48,-30,0)
	sun.shadow_enabled = true
	sun.shadow_caster_mask = 3
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 44
	sun.shadow_bias = 0.12
	view.add_child(sun)
	var camera := Camera3D.new()
	camera.fov = 47.0
	camera.far = 140.0
	view.add_child(camera)
	camera.make_current()
	pose(camera, position)
	var prop := MeshInstance3D.new()
	prop.layers = 2
	var box := BoxMesh.new()
	box.size = Vector3(1.75,2.0,1.75)
	prop.mesh = box
	var prop_material := StandardMaterial3D.new()
	prop_material.albedo_color = Color(0.58,0.27,0.21)
	prop.material_override = prop_material
	prop.position = Vector3(-2,0.65,2)
	view.add_child(prop)
	RenderingServer.viewport_set_measure_render_time(view.get_viewport_rid(), true)
	return view


func pose(camera: Camera3D, position: Vector3) -> void:
	camera.position = position
	camera.look_at(Vector3.ZERO)


func capture(view: SubViewport, name: String) -> Image:
	await frames(6)
	var image := view.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	if not name.is_empty():
		check(image.save_png(output.path_join(name + ".png")) == OK, "save " + name)
	return image


func frames(count: int) -> void:
	for i in count:
		await RenderingServer.frame_post_draw


func time_view(view: SubViewport) -> Dictionary:
	await frames(8)
	var cpu: Array[float] = []
	var gpu: Array[float] = []
	var start := Time.get_ticks_usec()
	for i in 12:
		await frames(1)
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(view.get_viewport_rid()))
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(view.get_viewport_rid()))
	var elapsed := Time.get_ticks_usec()-start
	cpu.sort()
	gpu.sort()
	return {"cpu_ms":(cpu[5]+cpu[6])*0.5, "gpu_ms":(gpu[5]+gpu[6])*0.5,
		"cpu_p90_ms":cpu[10], "gpu_p90_ms":gpu[10], "post_draw_hz":12000000.0/elapsed,
		"draws":view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)}


func difference(a: Image, b: Image) -> Dictionary:
	var left := a.get_data()
	var right := b.get_data()
	if left.size() != right.size():
		return {"mean":255, "changed":-1}
	var total: int = 0
	var changed: int = 0
	for i in range(0, left.size(), 3):
		var delta := absi(int(left[i])-int(right[i])) + absi(int(left[i+1])-int(right[i+1])) + absi(int(left[i+2])-int(right[i+2]))
		total += delta
		changed += int(delta > 9)
	return {"mean":float(total)/left.size(), "changed":changed}


func write_text(path: String, content: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		failures.append("Could not write " + path)
		return
	file.store_string(content)
	file.close()


func finish() -> void:
	report.failures = failures
	if not output.is_empty():
		write_text(output.path_join("report.json"), JSON.stringify(report,"\t"))
	print(JSON.stringify(report))
	get_tree().quit(0 if failures.is_empty() else 1)


func check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
