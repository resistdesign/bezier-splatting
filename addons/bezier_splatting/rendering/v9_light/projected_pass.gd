extends RefCounted
## One global-device owner for the static height/shadow inputs, ray payload
## and the irradiance attachment. Every GPU call runs on the render thread.
const Scalar = preload("res://addons/bezier_splatting/geometry/bicubic.gd")
const Wave = preload("res://addons/bezier_splatting/runtime/water_wave.gd")
const Power = preload("res://addons/bezier_splatting/rendering/terrain_power.gdshaderinc")
const Tangent = preload("res://addons/bezier_splatting/rendering/v9_light/tangent.gdshaderinc")
const MeshDepth = preload("res://addons/bezier_splatting/rendering/v9_light/mesh_depth.gdshaderinc")
const WaveKernel = preload("res://addons/bezier_splatting/rendering/water_wave_kernel.gdshaderinc")
const State = preload("res://addons/bezier_splatting/rendering/v9_light/state.gdshaderinc")
const Coefficients = preload("res://addons/bezier_splatting/rendering/v9_light/coefficients.gdshaderinc")
const HeightShader = preload("res://addons/bezier_splatting/rendering/v9_light/height.gdshaderinc")
const ShadowShader = preload("res://addons/bezier_splatting/rendering/v9_light/shadow.gdshaderinc")
const Trajectory = preload("res://addons/bezier_splatting/rendering/v9_light/trajectory.gdshaderinc")
const Deposit = preload("res://addons/bezier_splatting/rendering/v9_light/deposit.gdshaderinc")
const Kernel = preload("res://addons/bezier_splatting/rendering/v9_light/kernel.gdshaderinc")
const PARAMETERS_BYTES := 224

var texture := Texture2DRD.new()
var static_shadow_texture := Texture2DRD.new()
var _device: RenderingDevice
var _owned: Array[RID] = []
var _common: RID
var _height: RID
var _shadow: RID
var _map: RID
var _shadow_framebuffer: RID
var _moving_shadow: RID
var _moving_framebuffer: RID
var _moving_shader: RID
var _moving_pipeline: RID
var _moving_buffers: Dictionary[int, RID] = {}
var _moving_key: Array = []
var _moving_updates := 0
var _moving_active := false
var _light_projection: Projection
var _shadow_bias_scale := 1.0
var _surface_style := PackedFloat32Array([0, 0, 0, 0, 0.40, 0.15, 0.09, 0.85, 0.78, 0.78, 0.78, 1])
var _map_framebuffer: RID
var _controls: RID
var _power: RID
var _chart_order: RID
var _payload: RID
var _linear: RID
var _nearest: RID
var _height_shader: RID
var _shadow_shader: RID
var _trajectory_shader: RID
var _deposit_shader: RID
var _height_pipeline: RID
var _shadow_pipeline: RID
var _trajectory_pipeline: RID
var _deposit_pipeline: RID
var _index_arrays: Dictionary[int, RID]
var _shadow_key: Array = []
var _shadow_updates := 0
var _height_ready := false
var _static_draws := 0
var _dynamic_draws := 0
var _ready := false
var _geometry: Dictionary
var _state_mutex := Mutex.new()
var _stats := {"status":"pending"}
var _shadow_binding: Dictionary = {}
var _profile := OS.get_cmdline_user_args().has("--performance-v9-port")
var _stamp_prefix := "BezierV9Light/%d/" % get_instance_id()

static func geometry(asset: BezierTerrainAsset, maximum: int) -> Dictionary:
	var bounds := asset.bounds_in_source_units()
	var dimensions := asset.grid_dimensions()
	var width := bounds[3] - bounds[0]
	var shadow_side := 768 if width <= 24.0 else (1536 if width <= 96.0 else 2048)
	var controls := PackedFloat32Array()
	var power := PackedFloat32Array()
	var bins: Dictionary[int, PackedInt32Array] = {}
	var cells := 0
	for index in dimensions.x * dimensions.y:
		var coefficients := asset.patch_heights(index)
		var patch := Scalar.create(coefficients)
		for coefficient: float in coefficients:
			controls.append(coefficient)
		for coefficient: float in patch.power():
			power.append(coefficient)
		var curvature := Scalar.tangent_error(patch.second_bounds(), 1.0, 1.0)
		var density := maxi(maximum, 24) if width <= 24.0 else clampi(
			ceili(sqrt(curvature * shadow_side / (2.0 * width)) * 0.5) * 4, 8, maximum)
		var bin: PackedInt32Array = bins.get(density, PackedInt32Array())
		bin.append(index)
		bins[density] = bin
		cells += density * density
	var charts := PackedInt32Array()
	var draws: Array[Vector3i] = []
	for density: int in bins:
		var bin: PackedInt32Array = bins[density]
		draws.append(Vector3i(density, charts.size(), bin.size()))
		charts.append_array(bin)
	return {"bounds":bounds, "width":width, "columns":dimensions.x, "height_side":mini(2048, roundi(256.0*width/24.0)),
		"shadow_side":shadow_side, "step":asset.patch_size_in_source_units(), "cells":cells,
		"controls":controls.to_byte_array(), "power":power.to_byte_array(), "charts":charts.to_byte_array(), "draws":draws}

func prepare(source: Dictionary) -> void:
	RenderingServer.call_on_render_thread(_prepare.bind(source))

func schedule(sun: Vector3, region: Rect2, wave: Vector3, shadows: bool,
		appearance: PackedFloat32Array, casters: Array,
		project: bool, static_casts: bool, resolution: int, ray_side: int) -> void:
	RenderingServer.call_on_render_thread(_render.bind(sun, region, wave, shadows, appearance, casters, project, static_casts, resolution, ray_side))

## Only compositor render callbacks may borrow these RIDs.
func render_inputs() -> Dictionary:
	if not _ready or _shadow_updates == 0:
		return {}
	return {"uniform": _common, "power": _power, "shadow": _shadow, "projected": _map if _map.is_valid() else _shadow,
		"moving": _moving_shadow if _moving_active else _shadow,
		"nearest": _nearest, "style": _surface_style, "updates": _shadow_updates}

func stats() -> Dictionary:
	_state_mutex.lock()
	var result := _stats.duplicate()
	_state_mutex.unlock()
	return result

func shadow_binding() -> Dictionary:
	_state_mutex.lock()
	var result := _shadow_binding.duplicate()
	_state_mutex.unlock()
	return result

func release() -> void:
	RenderingServer.call_on_render_thread(_release)

func _release() -> void:
	if _device == null:
		return
	static_shadow_texture.texture_rd_rid = RID()
	_release_projection_target()
	for rid: RID in _moving_buffers.values():
		_device.free_rid(rid)
	_moving_buffers.clear()
	for i in range(_owned.size()-1, -1, -1):
		if _owned[i].is_valid():
			_device.free_rid(_owned[i])
	_owned.clear()
	_ready = false

func _prepare(source: Dictionary) -> void:
	_device = RenderingServer.get_rendering_device()
	if _device == null or source.cells > 16_777_216:
		_report({"status":"unsupported device or shadow cell limit"})
		return
	_geometry = source
	_geometry["resolution"] = 32
	_geometry["rays"] = 8
	_common = _own(_device.uniform_buffer_create(PARAMETERS_BYTES))
	_controls = _own(_device.storage_buffer_create(source.controls.size(), source.controls))
	_power = _own(_device.storage_buffer_create(source.power.size(), source.power))
	_chart_order = _own(_device.storage_buffer_create(source.charts.size(), source.charts))
	var sampling := RDSamplerState.new()
	sampling.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sampling.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_nearest = _own(_device.sampler_create(sampling))
	_shadow = _make_texture(source.shadow_side, RenderingDevice.DATA_FORMAT_D32_SFLOAT,
		RenderingDevice.TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT)
	_shadow_framebuffer = _device.framebuffer_create([_shadow])
	_shadow_shader = _shader(State.code + Coefficients.code + Power.code + Tangent.code + ShadowShader.code, "void main() {}")
	_moving_shader = _shader(State.code + MeshDepth.code, "void main() {}")
	if not _shadow_shader.is_valid() or not _moving_shader.is_valid():
		_report({"status":"v9 shadow shader compilation failed"})
		return
	_shadow_pipeline = _pipeline(_shadow_shader, _shadow_framebuffer, true)
	_ready = _shadow_pipeline.is_valid()
	if not _ready:
		_report({"status":"v9 light pipeline creation failed"})

func _render(sun: Vector3, region: Rect2, wave: Vector3, shadows: bool,
		appearance: PackedFloat32Array, casters: Array, project: bool, static_casts: bool, resolution: int, ray_side: int) -> void:
	if not _ready:
		return
	if project and not _prepare_projection(resolution, ray_side):
		_report({"status":"v9 projection pipeline creation failed"})
		return
	var started := Time.get_ticks_usec()
	if not appearance.is_empty():
		_surface_style = appearance
	if not casters.is_empty() and not _moving_shadow.is_valid():
		_moving_shadow = _make_texture(_geometry.shadow_side, RenderingDevice.DATA_FORMAT_D32_SFLOAT,
			RenderingDevice.TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT)
		_moving_framebuffer = _device.framebuffer_create([_moving_shadow])
		_moving_pipeline = _pipeline(_moving_shader, _moving_framebuffer, true)
	if not casters.is_empty() and not _moving_pipeline.is_valid():
		_report({"status":"moving shadow pipeline creation failed"})
		return
	_moving_active = not casters.is_empty()
	var encoded := _parameters(sun, region, wave, shadows)
	_device.buffer_update(_common, 0, encoded.size(), encoded)
	if project and not _height_ready:
		_height_ready = true
		_dispatch(_height_pipeline, _uniform_set(_height_shader, [_uniform(0,_common),
			_uniform(1,_controls,RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER),
			_uniform(2,_height,RenderingDevice.UNIFORM_TYPE_IMAGE)]), ceili(_geometry.height_side / 8.0))
	var shadow_key: Array = [sun, static_casts]
	if shadow_key != _shadow_key:
		_shadow_key = shadow_key
		if static_casts:
			_draw_shadow()
		else:
			_device.draw_list_begin(_shadow_framebuffer, RenderingDevice.DRAW_CLEAR_DEPTH, [], 1.0)
			_device.draw_list_end()
		_shadow_updates += 1
		static_shadow_texture.texture_rd_rid = _shadow
		_state_mutex.lock()
		_shadow_binding = {"texture": static_shadow_texture, "projection": _light_projection, "bias": _shadow_bias_scale}
		_state_mutex.unlock()
	var moving_key: Array = [sun]
	for caster: Dictionary in casters:
		moving_key.append_array([caster.id, caster.transform])
	if _moving_pipeline.is_valid() and moving_key != _moving_key:
		_draw_moving(casters)
		_moving_key = moving_key
		_moving_updates += 1
	if not project:
		_report({"status":"active", "trajectories":0, "deposit_draws":0,
			"shadow_updates":_shadow_updates, "shadow_cells":_geometry.cells,
			"shadow_resource":_shadow.get_id(),
			"moving_shadow_updates":_moving_updates, "moving_casters":casters.size(),
			"height_resolution":_geometry.height_side if _height_ready else 0,
			"static_draws":_static_draws, "dynamic_draws":_dynamic_draws})
		return
	var count: int = _geometry.rays
	var timings := _previous_timings()
	_stamp("trace")
	_dispatch(_trajectory_pipeline, _uniform_set(_trajectory_shader, [_uniform(0,_common),
		_sample(1,_height,_linear), _sample(2,_shadow,_nearest),
		_uniform(3,_payload,RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER),
		_sample(4,_moving_shadow if _moving_active else _shadow,_nearest)]), ceili(count / 8.0))
	_stamp("deposit")
	var list := _device.draw_list_begin(_map_framebuffer, RenderingDevice.DRAW_CLEAR_COLOR_0, [Color(0,0,0,0)])
	_device.draw_list_bind_render_pipeline(list, _deposit_pipeline)
	_device.draw_list_bind_uniform_set(list, _uniform_set(_deposit_shader, [
		_uniform(0,_common),_uniform(1,_payload,RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER)]), 0)
	_device.draw_list_draw(list, false, count*count, 6)
	_device.draw_list_end()
	_stamp("end")
	if not texture.texture_rd_rid.is_valid():
		texture.texture_rd_rid = _map
	_report({"status":"active", "trajectories":count*count, "deposit_draws":1,
		"shadow_updates":_shadow_updates, "shadow_cells":_geometry.cells,
		"shadow_resource":_shadow.get_id(),
		"moving_shadow_updates":_moving_updates, "moving_casters":casters.size(),
		"height_resolution":_geometry.height_side, "cpu_submit_usec":Time.get_ticks_usec()-started,
		"gpu_ms":timings, "static_draws":_static_draws, "dynamic_draws":_dynamic_draws})

func _prepare_projection(resolution: int, rays: int) -> bool:
	if _map.is_valid() and resolution == _geometry.resolution and rays == _geometry.rays:
		return _deposit_pipeline.is_valid() and _height_pipeline.is_valid() and _trajectory_pipeline.is_valid()
	if not _height_shader.is_valid():
		_height_shader = _shader("", "", State.code + Coefficients.code + HeightShader.code)
		_trajectory_shader = _shader("", "", State.code + WaveKernel.code + Trajectory.code)
		_deposit_shader = _shader(State.code + Deposit.code, Kernel.code)
		if not _height_shader.is_valid() or not _trajectory_shader.is_valid() or not _deposit_shader.is_valid():
			return false
		var sampler := RDSamplerState.new()
		sampler.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		sampler.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		sampler.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		sampler.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		_linear = _own(_device.sampler_create(sampler))
		_height = _make_texture(_geometry.height_side, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM,
			RenderingDevice.TEXTURE_USAGE_STORAGE_BIT)
		_height_pipeline = _own(_device.compute_pipeline_create(_height_shader))
		_trajectory_pipeline = _own(_device.compute_pipeline_create(_trajectory_shader))
	_release_projection_target()
	_geometry["resolution"] = resolution
	_geometry["rays"] = rays
	_payload = _device.storage_buffer_create(rays*rays*16)
	_map = _make_texture(resolution, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM,
		RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT)
	_owned.erase(_map)
	_map_framebuffer = _device.framebuffer_create([_map])
	_deposit_pipeline = _pipeline(_deposit_shader, _map_framebuffer, false)
	_owned.erase(_deposit_pipeline)
	return _deposit_pipeline.is_valid() and _height_pipeline.is_valid() and _trajectory_pipeline.is_valid()

func _release_projection_target() -> void:
	texture.texture_rd_rid = RID()
	for rid: RID in [_deposit_pipeline, _map, _payload]:
		if rid.is_valid():
			_device.free_rid(rid)
	_map = RID()
	_payload = RID()
	_deposit_pipeline = RID()

func _draw_moving(casters: Array) -> void:
	var retained: Dictionary[int, bool] = {}
	for caster: Dictionary in casters:
		var id: int = caster.id
		retained[id] = true
		if not _moving_buffers.has(id):
			_moving_buffers[id] = _device.storage_buffer_create(caster.bytes.size(), caster.bytes)
	for id: int in _moving_buffers.keys():
		if not retained.has(id):
			_device.free_rid(_moving_buffers[id])
			_moving_buffers.erase(id)
	var list := _device.draw_list_begin(_moving_framebuffer, RenderingDevice.DRAW_CLEAR_DEPTH, [], 1.0)
	_device.draw_list_bind_render_pipeline(list, _moving_pipeline)
	for caster: Dictionary in casters:
		var uniforms := _uniform_set(_moving_shader, [_uniform(0, _common),
			_uniform(1, _moving_buffers[caster.id], RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER)])
		if not uniforms.is_valid():
			continue
		_device.draw_list_bind_uniform_set(list, uniforms, 0)
		var matrix := Projection(caster.transform as Transform3D)
		var values := PackedFloat32Array()
		for column: Vector4 in [matrix.x, matrix.y, matrix.z, matrix.w]:
			values.append_array([column.x, column.y, column.z, column.w])
		_device.draw_list_set_push_constant(list, values.to_byte_array(), 64)
		_device.draw_list_draw(list, false, 1, caster.vertices)
		_dynamic_draws += 1
	_device.draw_list_end()

func _stamp(label: String) -> void:
	if _profile:
		_device.capture_timestamp(_stamp_prefix + label)

func _previous_timings() -> Dictionary:
	var values := {}
	if _profile:
		for i in _device.get_captured_timestamps_count():
			var label := _device.get_captured_timestamp_name(i)
			if label.begins_with(_stamp_prefix):
				values[label.trim_prefix(_stamp_prefix)] = _device.get_captured_timestamp_gpu_time(i)
	if not values.has("trace") or not values.has("deposit") or not values.has("end"):
		return {}
	return {"trajectory":(values.deposit-values.trace)/1000000.0,
		"deposition":(values.end-values.deposit)/1000000.0}

func _draw_shadow() -> void:
	for draw: Vector3i in _geometry.draws:
		if _index_arrays.has(draw.x):
			continue
		var values := PackedInt32Array()
		for i in draw.x*draw.x:
			var first := i*4
			values.append_array([first,first+1,first+2,first+2,first+1,first+3])
		var buffer := _own(_device.index_buffer_create(values.size(), RenderingDevice.INDEX_BUFFER_FORMAT_UINT32, values.to_byte_array()))
		_index_arrays[draw.x] = _device.index_array_create(buffer,0,values.size())
	var list := _device.draw_list_begin(_shadow_framebuffer, RenderingDevice.DRAW_CLEAR_DEPTH, [], 1.0)
	_device.draw_list_bind_render_pipeline(list, _shadow_pipeline)
	_device.draw_list_bind_uniform_set(list, _uniform_set(_shadow_shader, [_uniform(0,_common),
		_uniform(1,_power,RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER),
		_uniform(2,_chart_order,RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER)]), 0)
	for draw: Vector3i in _geometry.draws:
		_device.draw_list_bind_index_array(list, _index_arrays[draw.x])
		_device.draw_list_set_push_constant(list, PackedInt32Array([draw.y,draw.x,0,0]).to_byte_array(), 16)
		_device.draw_list_draw(list, true, draw.z)
		_static_draws += 1
	_device.draw_list_end()

func _parameters(sun: Vector3, region: Rect2, wave: Vector3, shadows: bool) -> PackedByteArray:
	var bounds: PackedFloat64Array = _geometry.bounds
	var width: float = _geometry.width
	var low := bounds[1] - 0.05
	var high := bounds[4] + 0.05
	var center := Vector3(bounds[0]+width/2.0,0,bounds[2]+width/2.0)
	var extent := maxf(20.0, Vector3(width/2.0,width/2.0,maxf(absf(low),absf(high))).length() + 2.0)
	var depth := maxf(32.0, extent + 12.0)
	var up := Vector3.FORWARD if absf(sun.y) > 0.999 else Vector3.UP
	var view := Transform3D(Basis.looking_at(-sun, up), center + sun * depth)
	var projection := Projection.create_orthogonal(-extent,extent,-extent,extent,1.0,2.0*depth+1.0)
	var correction := Projection(Vector4(1,0,0,0),Vector4(0,-1,0,0),Vector4(0,0,0.5,0),Vector4(0,0,0.5,1))
	var matrix := correction * projection * Projection(view.affine_inverse())
	_light_projection = matrix
	_shadow_bias_scale = 64.0 / (2.0 * depth)
	var values := PackedFloat32Array()
	for column: Vector4 in [matrix.x,matrix.y,matrix.z,matrix.w]:
		values.append_array([column.x,column.y,column.z,column.w])
	for spectrum: Vector4 in Wave.SPECTRUM:
		values.append_array([spectrum.x,spectrum.y,spectrum.z,spectrum.w])
	var spacing: float = float(_geometry.resolution) / float(_geometry.rays)
	var diameter := maxf(3.5, 2.8 * spacing)
	var energy := 0.20 * spacing * spacing / (PI * diameter * diameter / 12.0)
	values.append_array([bounds[0],bounds[2],width,_geometry.step,
		wave.x,wave.y,wave.z,_geometry.rays,low,high,0.0025*_shadow_bias_scale,float(shadows),
		sun.x,sun.y,sun.z,_geometry.columns,region.get_center().x,region.get_center().y,region.size.x*0.5,diameter,
		energy,_geometry.resolution,float(_moving_active),0.0])
	return values.to_byte_array()

func _shader(vertex: String, fragment: String, compute: String = "") -> RID:
	var source := RDShaderSource.new()
	if compute.is_empty():
		source.source_vertex = "#version 450\n" + vertex
		source.source_fragment = "#version 450\n" + fragment
	else:
		source.source_compute = "#version 450\n" + compute
	var spirv := _device.shader_compile_spirv_from_source(source)
	for stage: int in [RenderingDevice.SHADER_STAGE_VERTEX, RenderingDevice.SHADER_STAGE_FRAGMENT, RenderingDevice.SHADER_STAGE_COMPUTE]:
		var error := spirv.get_stage_compile_error(stage)
		if not error.is_empty():
			push_error(error)
			return RID()
	return _own(_device.shader_create_from_spirv(spirv))

func _pipeline(shader: RID, framebuffer: RID, depth: bool) -> RID:
	var blend := RDPipelineColorBlendState.new()
	var stencil := RDPipelineDepthStencilState.new()
	stencil.enable_depth_test = depth
	stencil.enable_depth_write = depth
	stencil.depth_compare_operator = RenderingDevice.COMPARE_OP_LESS_OR_EQUAL
	if not depth:
		var attachment := RDPipelineColorBlendStateAttachment.new()
		attachment.enable_blend = true
		attachment.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
		attachment.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
		blend.attachments = [attachment]
	return _own(_device.render_pipeline_create(shader, _device.framebuffer_get_format(framebuffer), -1,
		RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
		RDPipelineMultisampleState.new(), stencil, blend))

func _make_texture(side: int, format: RenderingDevice.DataFormat, flags: int) -> RID:
	var descriptor := RDTextureFormat.new()
	descriptor.width = side
	descriptor.height = side
	descriptor.format = format
	descriptor.usage_bits = flags | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	return _own(_device.texture_create(descriptor, RDTextureView.new()))

func _own(rid: RID) -> RID:
	_owned.append(rid)
	return rid

func _uniform(binding: int, rid: RID, type: RenderingDevice.UniformType = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.binding = binding
	uniform.uniform_type = type
	uniform.add_id(rid)
	return uniform

func _sample(binding: int, texture_rid: RID, sampler: RID) -> RDUniform:
	var uniform := _uniform(binding, sampler, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE)
	uniform.add_id(texture_rid)
	return uniform

func _uniform_set(shader: RID, uniforms: Array[RDUniform]) -> RID:
	return UniformSetCacheRD.get_cache(shader, 0, uniforms)

func _dispatch(pipeline: RID, uniforms: RID, groups: int) -> void:
	var list := _device.compute_list_begin()
	_device.compute_list_bind_compute_pipeline(list, pipeline)
	_device.compute_list_bind_uniform_set(list, uniforms, 0)
	_device.compute_list_dispatch(list, groups, groups, 1)
	_device.compute_list_end()

func _report(result: Dictionary) -> void:
	_state_mutex.lock()
	_stats = result
	_state_mutex.unlock()
