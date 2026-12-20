extends Node
## Real viewport capture and draw/readback assertions for the bounded native spike.

const TerrainDemo = preload("res://rendering/terrain_demo.gd")
const TERRAIN: PackedScene = preload("res://rendering/terrain.tscn")
const DepthProbe = preload("res://checks/depth_probe.gd")
const FRAME_COUNT: int = 12
const EXPECTED_SIZE := Vector2i(640, 480)

var _failures: Array[String] = []
var _output: String
var _msaa: Viewport.MSAA = Viewport.MSAA_DISABLED
var _expected_renderer: StringName
@onready var _viewport: SubViewport = $"../Preview/Viewport"
@onready var _demo: TerrainDemo = _viewport.get_node("TerrainDemo")


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--evidence="):
			_output = arg.trim_prefix("--evidence=")
		if arg == "--msaa=4":
			_msaa = Viewport.MSAA_4X
		if arg.begins_with("--expect="):
			_expected_renderer = arg.trim_prefix("--expect=")
	if not _output.is_empty():
		_output = ProjectSettings.globalize_path(_output)
		_run.call_deferred()


func _run() -> void:
	if not _output.is_absolute_path() or DirAccess.make_dir_recursive_absolute(_output) != OK:
		push_error("Evidence requires an absolute, writable output directory")
		get_tree().quit(2)
		return
	var method: StringName = RenderingServer.get_current_rendering_method()
	var rd: RenderingDevice = RenderingServer.get_rendering_device()
	_check(_expected_renderer.is_empty() or method == _expected_renderer, "Requested renderer fell back")
	_check(DisplayServer.get_name() != "headless", "A graphics display is required")
	if not _failures.is_empty():
		get_tree().quit(1)
		return

	_viewport.msaa_3d = _msaa
	RenderingServer.viewport_set_measure_render_time(_viewport.get_viewport_rid(), true)
	var static_splats: Dictionary = await _measure(false)
	var combined: Image = await _capture(_viewport, "splats")
	_check(combined.get_size() == EXPECTED_SIZE, "Unexpected framebuffer dimensions")
	var root_image: Image = await _capture(get_viewport(), "workbench")
	_check(root_image.get_height() > combined.get_height(), "Workbench header absent from the root viewport")
	_check(combined.get_width() > 0 and not combined.is_empty(), "No rendered viewport image")

	_demo.crossing.hide()
	var terrain_only: Image = await _capture(_viewport, "terrain-only")
	_demo.crossing.show()
	_demo.splats.hide()
	var mesh_only: Image = await _capture(_viewport, "mesh-only")
	_demo.splats.show()
	var occlusion: Dictionary = _compare_occlusion(combined, terrain_only, mesh_only)
	_check(occlusion.terrain_over_mesh > 400, "Terrain did not visibly occlude the standard mesh")
	_check(occlusion.mesh_over_terrain > 400, "Standard mesh did not visibly occlude the terrain")

	_demo.light.shadow_enabled = false
	var no_shadows: Image = await _capture(_viewport, "no-shadows")
	var shadow_delta: Dictionary = _image_delta(combined, no_shadows)
	_check(shadow_delta.changed_pixels > 100, "Shared native shadow map had no measurable effect")
	_demo.light.shadow_enabled = true
	_demo.crossing.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mesh_no_cast: Image = await _capture(_viewport, "mesh-no-cast")
	_demo.crossing.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_demo.splats.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var terrain_no_cast: Image = await _capture(_viewport, "terrain-no-cast")
	_demo.splats.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var mesh_shadow: Dictionary = _image_delta(combined, mesh_no_cast)
	var terrain_shadow: Dictionary = _image_delta(combined, terrain_no_cast)
	_check(mesh_shadow.changed_pixels > 100, "The crossing mesh did not cast a native shadow")
	_check(terrain_shadow.changed_pixels > 100, "The splats did not cast a native shadow")
	_demo.light.light_energy = 0.0
	var ambient: Image = await _capture(_viewport, "ambient")
	var light_delta: Dictionary = _image_delta(combined, ambient)
	_check(light_delta.changed_pixels > 1000, "The native light did not illuminate the scene")
	_demo.light.light_energy = 1.0

	_demo.water.show()
	var water: Image = await _capture(_viewport, "transparent-depth")
	var material := _demo.water.material_override as ShaderMaterial
	material.set_shader_parameter("validate_depth", true)
	var water_depth: Image = await _capture(_viewport, "transparent-depth-mask")
	material.set_shader_parameter("validate_depth", false)
	_demo.water.hide()
	var water_delta: Dictionary = _image_delta(combined, water)
	_check(water_delta.changed_pixels > 100, "The transparent depth-sampling material had no visible effect")
	water_delta["valid_reconstructed_depth_pixels"] = _depth_mask_pixels(water_depth)
	var material_depth_valid: bool = water_delta.valid_reconstructed_depth_pixels > 100
	water_delta["status"] = "supported" if material_depth_valid else "no usable resolved depth"
	if method != &"mobile" or _msaa == Viewport.MSAA_DISABLED:
		_check(material_depth_valid, "Material did not read valid opaque depth behind it")
	var moving_splats: Dictionary = await _measure(true)

	# Drive the actual Gogo action on the same demo instance used above.
	var control := get_parent().get_node_or_null("Toolbar/Actions/Representation")
	_check(control != null and control.has_signal("pressed"), "The compiled GGX control did not mount")
	if control != null:
		control.emit_signal("pressed")
	var workbench_switched: bool = _demo.triangles.visible and not _demo.splats.visible
	_check(workbench_switched, "The GGX button did not switch the shared scene")
	var static_triangles: Dictionary = await _measure(false)
	var triangle_image: Image = await _capture(_viewport, "triangles")
	var comparison: Dictionary = _image_delta(combined, triangle_image)
	var moving_triangles: Dictionary = await _measure(true)
	if control != null:
		control.emit_signal("pressed")

	var second := SubViewport.new()
	second.own_world_3d = true
	second.size = Vector2i(320, 240)
	second.msaa_3d = _msaa
	second.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var second_demo: TerrainDemo = TERRAIN.instantiate() as TerrainDemo
	second.add_child(second_demo)
	add_child(second)
	second_demo.aim_at(0.58)
	var second_image: Image = await _capture(second, "second-viewport")
	_check(second_image.get_size() == second.size, "Independent viewport did not render at its own size")

	var compute: Dictionary = {"status": "unsupported", "reason": "Compatibility has no CompositorEffect or RenderingDevice"}
	if method == &"mobile" and _msaa != Viewport.MSAA_DISABLED:
		compute = {"status": "unsupported", "reason": "Godot 4.7 Mobile does not resolve MSAA depth for compositor callbacks"}
	elif rd != null:
		compute = await _check_compositor(second_demo, second)
	second.queue_free()
	await _wait_frames(2)

	var report: Dictionary = {
		"engine": Engine.get_version_info().string, "engine_commit": Engine.get_version_info().hash,
		"renderer": method, "driver": RenderingServer.get_current_rendering_driver_name(),
		"adapter": RenderingServer.get_video_adapter_name(), "vendor": RenderingServer.get_video_adapter_vendor(),
		"api": RenderingServer.get_video_adapter_api_version(), "os": OS.get_version(),
		"framebuffer": [combined.get_width(), combined.get_height()],
		"root_framebuffer": [root_image.get_width(), root_image.get_height()],
		"msaa": 4 if _msaa == Viewport.MSAA_4X else 1, "views_per_viewport": 1,
		"secondary_size": [second_image.get_width(), second_image.get_height()],
		"occlusion": occlusion, "shadows": shadow_delta, "lighting": light_delta,
		"mesh_cast_shadow": mesh_shadow, "terrain_cast_shadow": terrain_shadow,
		"transparent_depth": water_delta, "triangle_rgb_delta": comparison,
		"compositor": compute, "splats": {"static": static_splats, "moving": moving_splats},
		"triangles": {"static": static_triangles, "moving": moving_triangles},
		"carriers": TerrainDemo.RESOLUTION ** 2, "terrain_triangles_per_pass": 2 * TerrainDemo.RESOLUTION ** 2,
		"texture_memory_bytes_global": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED),
		"buffer_memory_bytes_global": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED),
		"ggx_button_switched_representation": workbench_switched, "failures": _failures,
	}
	if rd != null:
		report.limits = {
			"texture_2d": rd.limit_get(RenderingDevice.LIMIT_MAX_TEXTURE_SIZE_2D),
			"compute_invocations": rd.limit_get(RenderingDevice.LIMIT_MAX_COMPUTE_WORKGROUP_INVOCATIONS),
			"storage_buffers_per_set": rd.limit_get(RenderingDevice.LIMIT_MAX_STORAGE_BUFFERS_PER_UNIFORM_SET),
		}
	var file := FileAccess.open(_output.path_join("report.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(report, "\t") + "\n")
		file.close()
	else:
		_check(false, "Could not write native report")
	print("SPIKE_RESULT ", JSON.stringify(report))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check_compositor(second_demo: TerrainDemo, second: SubViewport) -> Dictionary:
	var primary := DepthProbe.new()
	var secondary := DepthProbe.new()
	var primary_stack := Compositor.new()
	var secondary_stack := Compositor.new()
	primary_stack.compositor_effects = [primary]
	secondary_stack.compositor_effects = [secondary]
	_demo.camera.compositor = primary_stack
	second_demo.camera.compositor = secondary_stack
	for i in 24:
		await RenderingServer.frame_post_draw
		if not primary.result.is_empty() and not secondary.result.is_empty():
			break
	for probe: DepthProbe in [primary, secondary]:
		_check(probe.result.get("geometry_samples", 0) > 8, "Compute probe did not read opaque geometry")
		_check(probe.result.get("view_count", 0) == 1, "Unexpected view count in compositor")
	_check(primary.result.get("size") == [EXPECTED_SIZE.x, EXPECTED_SIZE.y], "Wrong primary compositor buffer")
	_check(secondary.result.get("size") == [second.size.x, second.size.y], "Wrong secondary compositor buffer")
	_demo.camera.compositor = null
	second_demo.camera.compositor = null
	await _wait_frames(2)
	primary.release()
	secondary.release()
	await _wait_frames(2)
	return {"primary": primary.result, "secondary": secondary.result}


func _measure(moving: bool) -> Dictionary:
	_demo.aim_at(0.0)
	await _wait_frames(12)
	var cpu: Array[float] = []
	var gpu: Array[float] = []
	var frame_ms: Array[float] = []
	var id: RID = _viewport.get_viewport_rid()
	for i in FRAME_COUNT:
		if moving:
			_demo.aim_at((i + 1) * 0.0125)
		var start: int = Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		frame_ms.append(float(Time.get_ticks_usec() - start) / 1000.0)
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(id))
		var gpu_ms: float = RenderingServer.viewport_get_measured_render_time_gpu(id)
		if gpu_ms > 0.0:
			gpu.append(gpu_ms)
	var draws: int = 0
	var primitives: int = 0
	for pass_type: Viewport.RenderInfoType in [Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_TYPE_SHADOW]:
		draws += _viewport.get_render_info(pass_type, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
		primitives += _viewport.get_render_info(pass_type, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME)
	_demo.aim_at(0.0)
	return {
		"measured_frames": FRAME_COUNT, "warmup_frames": 12, "cpu_ms": _percentiles(cpu),
		"gpu_ms": _percentiles(gpu), "gpu_samples": gpu.size(), "frame_wait_ms": _percentiles(frame_ms),
		"draws_visible_plus_shadow": draws, "primitives_visible_plus_shadow": primitives,
	}


func _percentiles(values: Array[float]) -> Variant:
	if values.is_empty():
		return null
	values.sort()
	var middle: int = values.size() >> 1
	var median: float = (values[middle] + values[(values.size() - 1) >> 1]) / 2.0
	return {"median": median, "p90": values[ceili(values.size() * 0.9) - 1]}


func _wait_frames(count: int) -> void:
	for i in count:
		await RenderingServer.frame_post_draw


func _capture(viewport: Viewport, name: String) -> Image:
	await _wait_frames(3)
	var image: Image = viewport.get_texture().get_image()
	_check(image != null and not image.is_empty(), "Viewport capture returned no image")
	if image == null or image.is_empty():
		return Image.create_empty(1, 1, false, Image.FORMAT_RGB8)
	image.convert(Image.FORMAT_RGB8)
	_check(image.save_png(_output.path_join(name + ".png")) == OK, "Could not save " + name)
	return image


func _compare_occlusion(full: Image, terrain: Image, mesh: Image) -> Dictionary:
	var terrain_wins: int = 0
	var mesh_wins: int = 0
	if full.get_size() != terrain.get_size() or full.get_size() != mesh.get_size():
		return {"terrain_over_mesh": 0, "mesh_over_terrain": 0}
	var a: PackedByteArray = full.get_data()
	var b: PackedByteArray = terrain.get_data()
	var c: PackedByteArray = mesh.get_data()
	# Only count projected pixels covered by both candidates in their isolated captures.
	for i in range(0, a.size(), 3):
		if int(b[i + 1]) - int(b[i]) < 18 or int(c[i]) - int(c[i + 1]) < 32:
			continue
		if int(a[i + 1]) - int(a[i]) >= 18:
			terrain_wins += 1
		elif int(a[i]) - int(a[i + 1]) >= 32:
			mesh_wins += 1
	return {"terrain_over_mesh": terrain_wins, "mesh_over_terrain": mesh_wins}


func _image_delta(first: Image, second: Image) -> Dictionary:
	if first.get_size() != second.get_size():
		_check(false, "Pixel comparison dimensions differ")
		return {"changed_pixels": 0}
	var left: PackedByteArray = first.get_data()
	var right: PackedByteArray = second.get_data()
	var total: int = 0
	var changed: int = 0
	for i in range(0, left.size(), 3):
		var r: int = absi(int(left[i]) - int(right[i]))
		var g: int = absi(int(left[i + 1]) - int(right[i + 1]))
		var b: int = absi(int(left[i + 2]) - int(right[i + 2]))
		total += r + g + b
		if maxi(r, maxi(g, b)) > 12:
			changed += 1
	return {"mean_rgb_255": float(total) / left.size(), "changed_pixels": changed}


func _depth_mask_pixels(image: Image) -> int:
	var count: int = 0
	var pixels: PackedByteArray = image.get_data()
	for i in range(0, pixels.size(), 3):
		if pixels[i] > 170 and pixels[i + 1] < 75 and pixels[i + 2] > 170:
			count += 1
	return count


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
		push_error(message)
