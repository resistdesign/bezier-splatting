extends Node
## Real viewport/controller acceptance harness. Only entered by the explicit proof switch.
const Terrain = preload("res://addons/bezier_splatting/preview/terrain.gd")
const Navigation = preload("res://workbench/camera_navigation.gd")
const Document = preload("res://document/document.gd")
const Reference = preload("res://addons/bezier_splatting/preview/terrain.tscn")
var failures: Array[String] = []
var graphical: bool
var output: String
var report: Dictionary = {}

func run(host: Control, destination: String, legacy_capture: String = "") -> void:
	output = destination
	graphical = DisplayServer.get_name() != "headless"
	report = {"graphical":graphical,"packaged":not OS.has_feature("editor"),
		"adapter":RenderingServer.get_video_adapter_name(),"backend":RenderingServer.get_current_rendering_method()}
	await _frames(10)
	var preview := host.get("preview") as SubViewportContainer
	var view := host.get("viewport") as SubViewport
	var scene := host.get("scene") as Terrain
	var nav := host.get("nav") as Navigation
	var window := host.get_window()
	_check(preview.get_parent().name=="ViewportSlot" and view.size.x>100 and view.size.y>100,"retained native viewport mounted")
	_check(scene.terrain.is_configured() and scene.terrain.asset.patch_count()==36,"built-in landscape imports")
	await _check_compatible_assignment(scene, view)
	var snapshot := scene.terrain.asset
	var revision := scene.terrain.terrain_revision
	var baseline := nav.camera.transform
	var water := scene.get_node("Water") as BezierWater3D
	var projector := scene.get_node("ProjectedLight") as BezierProjectedLight3D
	water.animated = false
	water.wave_time = 1.25
	await _frames()
	if graphical:
		await _parity(view,scene)
		if not legacy_capture.is_empty():
			_check(view.get_texture().get_image().save_png(legacy_capture)==OK,"native viewport capture")
		window.grab_focus()
		await _frames()
		report.focused = window.has_focus()
		_capture(window,"workbench")
		_check(window.get_window_id()!=DisplayServer.INVALID_WINDOW_ID,"native desktop window")
		_check(window.has_focus(),"desktop window takes native focus")
		report.fixed = await _benchmark(view,scene,nav,false)
		report.moving = await _benchmark(view,scene,nav,true)
		var delivery := host.find_child("ViewportDelivery",true,false)
		var sample := Callable(delivery,"sample")
		RenderingServer.frame_post_draw.disconnect(sample)
		report.without_readout = await _benchmark(view,scene,nav,false)
		RenderingServer.frame_post_draw.connect(sample)
		await get_tree().create_timer(0.45).timeout
		report.readout = (host.find_child("FrameReadout",true,false) as Label).text
		_check(String(report.readout).contains("FPS") and String(report.readout).contains("ms"),"live host delivery shown")
		var prior_cap := Engine.max_fps
		Engine.max_fps = 30
		await get_tree().create_timer(0.9).timeout
		report.limited_readout = (host.find_child("FrameReadout",true,false) as Label).text
		_check(String(report.limited_readout).contains("FPS") and report.limited_readout!=report.readout,
			"frame delivery responds to a changed render limit")
		Engine.max_fps = prior_cap
		var lit := view.get_texture().get_image()
		water.wave_time = 1.9
		await _frames()
		_capture(window,"workbench-next")
		_check(lit.get_data()!=view.get_texture().get_image().get_data(),"lit output changes with wave phase")
		water.wave_time = 1.25
	elif not legacy_capture.is_empty():
		_check(false,"capture needs a graphical run")
	_press(host,"Save1")
	var middle := InputEventMouseButton.new()
	middle.button_index = MOUSE_BUTTON_MIDDLE
	middle.pressed = true
	host.call("viewport_input",middle)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(60,-30)
	host.call("viewport_input",motion)
	_check(nav.camera.transform!=baseline,"mouse orbit changes camera")
	motion.shift_pressed = true
	var previous_pivot := nav.pivot
	host.call("viewport_input",motion)
	_check(nav.pivot!=previous_pivot,"shift drag pans camera")
	window.focus_exited.emit()
	_check(host.get("dragging")==0,"focus loss clears drag")
	var pinch := InputEventMagnifyGesture.new()
	pinch.factor = 1.5
	var previous_scale := nav.scale
	host.call("viewport_input",pinch)
	_check(nav.scale<previous_scale,"trackpad magnification zooms")
	_press(host,"Recall1")
	_check(nav.camera.transform.is_equal_approx(baseline),"camera bookmark restores pose")
	_press(host,"Projection")
	_check(nav.camera.projection==Camera3D.PROJECTION_ORTHOGONAL,"orthographic switch")
	_press(host,"Projection")
	_check(nav.camera.projection==Camera3D.PROJECTION_PERSPECTIVE,"perspective switch")
	var source_bounds := nav.world_bounds
	nav.store(0)
	nav.world_bounds = AABB(Vector3(-192,-5,-192),Vector3(384,20,384))
	nav.zoom(-3.8)
	_check(nav.camera.far>260.0,"large scene stays inside the camera far plane after close navigation")
	nav.world_bounds = source_bounds
	nav.recall(0)
	nav.bookmarks.erase(0)
	_press(host,"Grid")
	_check((host.get("guides") as MeshInstance3D).visible,"native grid and axes visible")
	await _frames()
	if graphical:
		_capture(window,"grid")
	_press(host,"Grid")
	_press(host,"Seams")
	await _frames()
	_check(scene.terrain.seam_diagnostic==3,"patch diagnostics")
	if graphical:
		_capture(window,"diagnostic")
	_press(host,"Triangles")
	await _frames()
	_check(scene.terrain.reference_triangles,"native triangle comparison")
	_press(host,"Light")
	await _frames()
	_check(projector.inspect_ground and not water.visible,"sunlight inspection")
	if graphical:
		await get_tree().create_timer(0.45).timeout
		_check((host.find_child("FrameReadout",true,false) as Label).text.contains("FPS"),
			"live host delivery remains active during sunlight inspection")
		_capture(window,"sunlight")
	_press(host,"Lit")
	await _frames()
	_check(scene.terrain.asset==snapshot and scene.terrain.terrain_revision==revision,"view controls preserve authored snapshot")
	_press(host,"PreviewToggle")
	await _frames()
	_check(not preview.visible and water.reflection_texture()==null and projector.irradiance_texture()==null,"hidden viewport retires target passes")
	report.paused_readout = (host.find_child("FrameReadout",true,false) as Label).text
	_check(String(report.paused_readout).contains("paused"),"hidden viewport reports paused")
	if graphical:
		_capture(window,"paused")
	_press(host,"PreviewToggle")
	await _frames()
	_check(preview.visible and projector.projection_stats().get("ground_bound",false),"viewport restored")
	var profile := BezierQualityProfile.preset(BezierQualityProfile.Tier.INTEGRATED)
	_check(scene.apply_quality_profile(profile)==OK,"shared quality API")
	await _frames()
	_check(projector.projection_stats().get("rays",0)==1024,"shared profile changes live projector")
	var native_dialog := host.get("dialog") as FileDialog
	_check(native_dialog.use_native_dialog and native_dialog.file_mode==FileDialog.FILE_MODE_OPEN_FILE,"native file dialog configured")
	native_dialog.canceled.emit()
	_check(host.get("status")=="Open canceled","canceled open preserves document")
	host.call("open_file","res://fixtures/missing.json")
	await _import_finished(host)
	var error_status: String = host.get("status")
	_check(scene.terrain.asset==snapshot and not error_status.is_empty() and error_status!="Ready" and error_status!="Opening missing.json","failed open preserves snapshot and reports error")
	var path := "res://fixtures/shore.json"
	if not output.is_empty():
		path = output.path_join("opened-fixture.json")
		var file := FileAccess.open(path,FileAccess.WRITE)
		file.store_buffer(FileAccess.get_file_as_bytes("res://fixtures/shore.json"))
		file.close()
	var file_hash := FileAccess.get_sha256(path)
	native_dialog.file_selected.emit(path)
	await _import_finished(host)
	_check(scene.terrain.asset!=snapshot and scene.terrain.asset.patch_count()==4,"file selection imports bundled or external fixture")
	_check(not water.visible and not projector.enabled,"imported terrain uses its own material without demo water")
	var patch := scene.terrain.sample_geometry(-2,-2)
	var point := nav.camera.unproject_position(patch.position)
	host.call("pick_patch",point)
	_check(String(host.get("selected")).begins_with("Patch "),"analytical picking populates inspector")
	var world_size := nav.scale
	_press(host,"FrameSelection")
	_check(nav.scale<world_size,"frame patch moves to close view")
	_press(host,"FrameWorld")
	_check(nav.scale>0 and nav.scale>=world_size*0.99,"frame world restores large view")
	_check(FileAccess.get_sha256(path)==file_hash,"opened file bytes remain unchanged")
	await _frames(8)
	if graphical:
		_capture(window,"opened")
	var source_view_id := view.get_instance_id()
	window.size = Vector2i(Vector2(780,550)*window.content_scale_factor)
	await _frames(10)
	var logical := window.get_visible_rect().size
	report.small = {"window":[window.size.x,window.size.y],"logical":[logical.x,logical.y],
		"viewport":[view.size.x,view.size.y],"scale":window.content_scale_factor}
	_check(view.get_instance_id()==source_view_id and view.size.x>=160 and view.size.y>=120,"small resize retains usable native viewport")
	if graphical:
		_check(absf(float(view.size.x)*preview.scale.x-(preview.get_parent() as Control).size.x)<=1.0,"device-pixel viewport fills logical slot")
		_capture(window,"compact")
		_check(host.get("compact"),"compact mode follows logical width")
		_press(host,"Panels")
		await _frames()
		_check(view.get_instance_id()==source_view_id,"switching compact panels retains viewport")
	_press(host,"Preferences")
	await _frames()
	var speed := nav.sensitivity
	_press(host,"Faster")
	_check(nav.sensitivity>speed,"adjustable navigation speed")
	_press(host,"ScaleUp")
	await _frames()
	report.scaled = {"window":[window.size.x,window.size.y],"logical":[window.get_visible_rect().size.x,window.get_visible_rect().size.y],
		"viewport":[view.size.x,view.size.y],"scale":window.content_scale_factor}
	_check(view.get_instance_id()==source_view_id and view.size.x>=160,"interface-scale change preserves viewport")
	if graphical:
		_capture(window,"scaled")
	_press(host,"Preferences")
	_press(host,"BuiltIn")
	await _frames()
	_check(scene.terrain.asset==snapshot and scene.terrain.is_configured(),"restore built-in document")
	_check(view.get_instance_id()==source_view_id,"viewport identity remains stable")
	_press(host,"ReferenceLake")
	await _frames()
	_check(scene.terrain.asset.patch_count()==144 and water.visible and projector.projection_stats().get("ground_bound",false),
		"seeded lake has its native lit receiver by default")
	if graphical:
		_capture(window,"seeded-lake")
	_press(host,"Hills")
	await _frames()
	_check(scene.terrain.asset.patch_count()==36 and scene.builtin=="hills","Hills remains available")
	_press(host,"BuiltIn")
	await _frames()
	_press(host,"ToggleCaustics")
	await _commit_finished(host)
	await _frames()
	_check(host.get("document_dirty") and host.get("undo_available") and not projector.concentration,"authored effect command marks document dirty")
	_press(host,"Undo")
	await _frames()
	_check(not host.get("document_dirty") and projector.concentration,"undo restores authored effect and clean state")
	_press(host,"Redo")
	await _frames()
	_check(host.get("document_dirty") and not projector.concentration,"redo restores authored effect")
	if graphical:
		_capture(window,"document-modified")
	if not output.is_empty():
		host.set("file_action","save")
		host.call("save_selected",output.path_join("workbench.document.json"))
		await _commit_finished(host)
		_check(not host.get("document_dirty"),"workbench save establishes clean revision")
		host.set("file_action","export")
		host.call("save_selected",output.path_join("workbench.runtime.json"))
		await _commit_finished(host)
		_check(FileAccess.file_exists(output.path_join("workbench.runtime.json")),"workbench runtime export")
		host.call("open_file",output.path_join("workbench.document.json"))
		await _import_finished(host)
		_check(not projector.concentration and not host.get("document_dirty"),"workbench reopen restores effect assignment")
		if graphical:
			_capture(window,"document-reopened")
	await _generator(host,scene,view,window)
	report.failures = failures
	if not output.is_empty():
		var file := FileAccess.open(output.path_join("report.json"),FileAccess.WRITE)
		file.store_string(JSON.stringify(report,"\t"))
	print("PASS Gogo/GGX workbench, native terrain and preview toggle" if failures.is_empty() else "FAIL workbench")
	get_tree().quit(0 if failures.is_empty() else 1)

func _check_compatible_assignment(scene: Terrain, view: SubViewport) -> void:
	var mesh := scene.get_node("Prop") as MeshInstance3D
	var original := mesh.material_override
	var assignment := BezierMeshMaterialAssignment.new()
	assignment.surface = BezierSurfaceMaterial.new()
	assignment.surface.texture_mapping = 1
	assignment.receives_wet_light = false
	var path := "user://workbench-compatible-material.tres"
	if not output.is_empty():
		path = output.path_join("compatible-material.tres")
	var saved := ResourceSaver.save(assignment, path)
	var reopened := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as BezierMeshMaterialAssignment if saved == OK else null
	var receiver := reopened.assign(mesh) if reopened != null else null
	_check(receiver != null and mesh.material_override == receiver and receiver.authored_surface == reopened.surface
		and not receiver.receives_wet_light and scene.projector.shadow_provider == scene.shadow_provider,
		"workbench native preview rebinds shared compatible assignment")
	if graphical and receiver != null:
		var pose := mesh.position
		var was_visible := mesh.visible
		mesh.global_position = scene.camera.global_position - scene.camera.global_basis.z * 5.0
		mesh.show()
		await _frames()
		var pixel := Vector2i(scene.camera.unproject_position(mesh.global_position))
		var before := view.get_texture().get_image().get_pixelv(pixel)
		reopened.surface.albedo = Color(0.80, 0.14, 0.70)
		receiver.refresh_surface()
		await _frames()
		var after := view.get_texture().get_image().get_pixelv(pixel)
		var delta := Vector3(after.r - before.r, after.g - before.g, after.b - before.b).length()
		report.compatible_material_pixel_delta = delta
		_check(delta > 0.08, "the workbench viewport renders the rebound compatible material")
		_capture(view, "compatible-material-preview")
		mesh.position = pose
		mesh.visible = was_visible
		mesh.material_override = original
		await _frames()
	else:
		mesh.material_override = original

func _generator(host: Control, scene: Terrain, view: SubViewport, window: Window) -> void:
	var doc := host.get("document") as Document
	var initial: Dictionary = doc.snapshot()
	var original_asset := scene.terrain.asset
	_press(host,"Generator")
	await _frames(2)
	var water_control := host.find_child("GenWater",true,false) as SpinBox
	_check(water_control!=null,"generator controls are mounted")
	water_control.value = 0.30
	_press(host,"GenPreview")
	var frames := await _generation_finished(host)
	_check(host.get("generator_ready") and doc.snapshot()==initial and is_equal_approx(scene.water.level,0.30),
		"detached original preview changes water only in the viewport")
	var original_preview: Dictionary = host.get("generation_result")
	report.generator_original = {"frames_while_generating":frames,"metrics":original_preview.get("metrics",{}),
		"duration_usec":original_preview.get("duration_usec",0),"mount_usec":original_preview.get("mount_usec",0),
		"continuity":original_preview.get("continuity",{})}
	if graphical:
		await _frames()
		_capture(window,"generator-original-preview")
	_press(host,"GenCancel")
	await _frames(2)
	_check(scene.terrain.asset==original_asset and doc.snapshot()==initial and is_equal_approx(scene.water.level,initial.scene.water[0].level),
		"cancel restores authored terrain and water exactly")
	_press(host,"GenPreview")
	await _generation_finished(host)
	_check(host.get("generator_ready"),"original reproducible preview is available")
	var repeated: Dictionary = host.get("generation_result")
	_check(repeated.candidate.scene.objects[0].geometry==original_preview.candidate.scene.objects[0].geometry,
		"same generator settings reproduce exact geometry")
	_press(host,"GenCommit")
	var confirmation := host.get("generation_confirmation") as ConfirmationDialog
	_check(doc.snapshot()==initial,"replacement requires confirmation")
	confirmation.confirmed.emit()
	confirmation.hide()
	await _commit_finished(host)
	await _frames()
	var committed: Dictionary = doc.snapshot()
	_check(committed.scene.objects[0].geometry.generator.version=="1" and committed.scene.objects[0].geometry.generator.parameters.preset=="original",
		"confirmed original commits versioned geometry")
	_check(committed.scene.materials==initial.scene.materials and committed.scene.effects==initial.scene.effects
		and is_equal_approx(committed.scene.water[0].level,0.30),"commit preserves independent resources and publishes requested water level")
	_press(host,"Undo")
	await _frames()
	_check(doc.snapshot()==initial and is_equal_approx(scene.water.level,initial.scene.water[0].level)
		and scene.terrain.asset.metadata().materialId==initial.scene.objects[0].geometry.materialId,
		"undo restores complete authored landscape, material and water")
	_press(host,"Redo")
	await _frames()
	_check(doc.snapshot()==committed,"redo restores exact generated landscape")
	_press(host,"Generator")
	await _frames(2)
	_press(host,"GenPreset")
	_press(host,"GenGrid")
	_press(host,"GenSize")
	await _frames(2)
	var seed_control := host.find_child("GenSeed",true,false) as SpinBox
	_press(host,"GenRandom")
	await _frames(1)
	_check(host.get("generator_seed")>=0 and host.get("generator_seed")<=4294967295,"randomize produces a uint32 seed")
	seed_control.value = 250887375
	_press(host,"GenPreview")
	await _generation_finished(host)
	_check(host.get("generator_ready") and scene.terrain.asset.patch_count()==144 and doc.snapshot()==committed,
		"seeded 48-unit lake preview is detached")
	var lake: Dictionary = host.get("generation_result")
	report.generator_lake = {"metrics":lake.get("metrics",{}),"duration_usec":lake.get("duration_usec",0),
		"mount_usec":lake.get("mount_usec",0),"continuity":lake.get("continuity",{})}
	if graphical:
		await _frames()
		_capture(window,"generator-lake-preview")
	_press(host,"GenCommit")
	confirmation.confirmed.emit()
	confirmation.hide()
	await _commit_finished(host)
	await _frames()
	var lake_document: Dictionary = doc.snapshot()
	_check(lake_document.scene.objects[0].geometry.patchSize==4 and lake_document.scene.objects[0].geometry.columns==12
		and lake_document.scene.objects[0].geometry.generator.parameters.seed==250887375,"lake commit preserves exact size, seed and grid")
	_press(host,"Generator")
	await _frames(2)
	for i in 3:
		_press(host,"GenSize")
	for i in 4:
		_press(host,"GenGrid")
	await _frames(1)
	_check(host.get("generator_size")==384 and host.get("generator_grid")==96,"large supported settings reachable")
	_press(host,"GenPreview")
	await _frames(1)
	_press(host,"GenCancel")
	await _generation_finished(host)
	_check(not host.get("generator_ready") and doc.snapshot()==lake_document,"cancel during large generation leaves authored scene intact")
	_press(host,"GenPreview")
	var large_frames := await _generation_finished(host)
	_check(host.get("generator_ready") and scene.terrain.asset.patch_count()==9216 and large_frames>1,
		"large preview finishes while processing multiple UI frames")
	var large: Dictionary = host.get("generation_result")
	report.generator_large = {"frames_while_generating":large_frames,"metrics":large.get("metrics",{}),
		"duration_usec":large.get("duration_usec",0),"mount_usec":large.get("mount_usec",0),"continuity":large.get("continuity",{})}
	if graphical:
		await _frames()
		_capture(window,"generator-large-preview")
		report.generator_large["render"] = BezierQualityProfile.diagnostics(scene.terrain,scene.water,scene.projector)
		report.generator_large["host_fps"] = Engine.get_frames_per_second()
	_press(host,"GenCancel")
	_press(host,"Generator")
	await _frames()
	_check(not host.get("generator_open") and scene.terrain.asset.patch_count()==144 and doc.snapshot()==lake_document,
		"large cancel restores previous lake asset")
	if not output.is_empty():
		var path := output.path_join("generated-lake.document.json")
		host.set("file_action","save")
		host.call("save_selected",path)
		await _commit_finished(host)
		host.set("file_action","export")
		host.call("save_selected",output.path_join("generated-lake.runtime.json"))
		await _commit_finished(host)
		host.call("open_file",path)
		await _import_finished(host)
		var reopened := host.get("document") as Document
		_check(reopened.snapshot()==lake_document and not reopened.dirty(),"generated lake saves, exports and reopens exactly")
		if graphical:
			_capture(window,"generator-lake-reopened")
	_check(view.get_instance_id()==(host.get("viewport") as SubViewport).get_instance_id(),"generator retains native viewport")

func _commit_finished(host: Control) -> void:
	var deadline := Time.get_ticks_msec() + 90000
	while host.get("document_pending") and Time.get_ticks_msec() < deadline:
		await _frames(1)
	_check(not host.get("document_pending"), "detached document validation completed")

func _generation_finished(host: Control) -> int:
	var start := Time.get_ticks_msec()
	var frames := 0
	while host.get("generator_busy") and Time.get_ticks_msec()-start<90000:
		await _frames(1)
		frames+=1
	_check(not host.get("generator_busy"),"generation worker completed")
	return frames

func _benchmark(view: SubViewport, scene: Terrain, nav: Navigation, moving: bool) -> Dictionary:
	var rid := view.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid,true)
	var intervals: Array[float] = []
	var cpu: Array[float] = []
	var gpu: Array[float] = []
	var original := nav.camera.transform
	var old_yaw := nav.yaw
	var old_near := nav.camera.near
	var old_far := nav.camera.far
	await _frames(8)
	var started := Time.get_ticks_usec()
	var previous := started
	for i in 24:
		if moving:
			nav.orbit(Vector2(1.5,0))
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		intervals.append((now-previous)/1000.0)
		previous = now
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
		var elapsed := RenderingServer.viewport_get_measured_render_time_gpu(rid)
		if elapsed>0:
			gpu.append(elapsed)
	var water := scene.get_node("Water") as BezierWater3D
	var projector := scene.get_node("ProjectedLight") as BezierProjectedLight3D
	var result := BezierQualityProfile.diagnostics(scene.terrain,water,projector)
	result.merge({"fps":24000000.0/(previous-started),"frame_ms":_percentiles(intervals),
		"cpu_ms":_percentiles(cpu),"gpu_ms":_percentiles(gpu),
		"draw_calls":view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
		"primitives":view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME),
		"video_bytes":Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)})
	nav.yaw = old_yaw
	nav.camera.transform = original
	nav.camera.near = old_near
	nav.camera.far = old_far
	return result

func _percentiles(samples: Array[float]) -> Variant:
	if samples.is_empty():
		return null
	samples.sort()
	return {"p50":samples[samples.size()>>1],"p95":samples[ceili(samples.size()*0.95)-1]}

func _parity(view: SubViewport, scene: Terrain) -> void:
	var reference := SubViewport.new()
	reference.own_world_3d = true
	reference.size = view.size
	reference.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(reference)
	var other := Reference.instantiate() as Terrain
	reference.add_child(other)
	var camera := other.get_node("Camera") as Camera3D
	var source := scene.get_node("Camera") as Camera3D
	camera.transform = source.transform
	camera.projection = source.projection
	camera.size = source.size
	camera.near = source.near
	camera.far = source.far
	var water := other.get_node("Water") as BezierWater3D
	water.animated = false
	water.wave_time = 1.25
	await _frames(12)
	var a := view.get_texture().get_image()
	var b := reference.get_texture().get_image()
	var sum := 0.0
	var changed := 0
	_check(a.get_size()==b.get_size(),"reference framebuffer dimensions match")
	for y in a.get_height():
		for x in a.get_width():
			var p := a.get_pixel(x,y)
			var q := b.get_pixel(x,y)
			var error := (absf(p.r-q.r)+absf(p.g-q.g)+absf(p.b-q.b))/3.0
			sum += error
			changed += int(error>0.025)
	var mean := sum/(a.get_width()*a.get_height())
	report.parity = {"size":[a.get_width(),a.get_height()],"mean_rgb_error":mean,"changed":changed,
		"terrain":scene.terrain.rendering_counts()}
	_check(mean<0.003 and changed<maxi(10,roundi(a.get_width()*a.get_height()*0.005)),"same native reference viewport at fixed camera and phase")
	if not output.is_empty():
		a.save_png(output.path_join("embedded.png"))
		b.save_png(output.path_join("reference.png"))
	reference.free()

func _press(host: Control, name: String) -> void:
	var button := host.find_child(name,true,false) as Button
	_check(button!=null,"button "+name+" is mounted")
	if button != null:
		button.pressed.emit()

func _import_finished(host: Control) -> void:
	for i in 300:
		if not host.get("importing"):
			return
		await _frames(1)
	_check(false,"import did not complete")

func _frames(count: int = 6) -> void:
	for i in count:
		await get_tree().process_frame
		if graphical:
			await RenderingServer.frame_post_draw

func _capture(view: Viewport, name: String) -> void:
	if not output.is_empty():
		_check(view.get_texture().get_image().save_png(output.path_join(name+".png"))==OK,"capture "+name)

func _check(ok: bool, label: String) -> void:
	if not ok:
		failures.append(label)
		push_error(label)
