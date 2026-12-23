extends CompositorEffect
## Record the source chart sequence against the native opaque color and depth.
const LightSpace = preload("res://addons/bezier_splatting/rendering/v9_light/projected_pass.gd")
const Source = preload("res://addons/bezier_splatting/rendering/v9_light/state.gdshaderinc")
const Coefficients = preload("res://addons/bezier_splatting/rendering/v9_light/coefficients.gdshaderinc")
const Power = preload("res://addons/bezier_splatting/rendering/terrain_power.gdshaderinc")
const Tangent = preload("res://addons/bezier_splatting/rendering/v9_light/tangent.gdshaderinc")
const Visibility = preload("res://addons/bezier_splatting/rendering/v9_light/visibility.gdshaderinc")
const Wave = preload("res://addons/bezier_splatting/rendering/water_wave_kernel.gdshaderinc")
const View = preload("res://addons/bezier_splatting/rendering/ordered_terrain/view.gdshaderinc")
const Splats = preload("res://addons/bezier_splatting/rendering/ordered_terrain/splats.gdshaderinc")
const Shading = preload("res://addons/bezier_splatting/rendering/ordered_terrain/shading.gdshaderinc")
const UNIFORM_BYTES := 144

var _mutex := Mutex.new()
var _published: Dictionary = {}
var _stats: Dictionary = {"status": "pending"}
var _rd: RenderingDevice
var _shader: RID
var _view: RID
var _charts: RID
var _commands: RID
var _command_capacity := 0
var _command_bytes: PackedByteArray
var _indirect := false
var _submission_reason := "direct requested"
var _sampler: RID
var _grain_sampler: RID
var _chart_bytes: PackedByteArray
var _capacity := 0
var _framebuffer: RID
var _color: RID
var _depth: RID
var _pipelines: Dictionary[int, RID] = {}
var _index_buffers: Dictionary[int, RID] = {}
var _index_arrays: Dictionary[int, RID] = {}
var _attempted := false
var _profile := OS.get_cmdline_user_args().has("--performance-v9-order")
var _replay := OS.get_cmdline_user_args().has("--performance-v9-replay")
var _tag := "BezierTerrain/%d/" % get_instance_id()

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_OPAQUE

## Batches are runs of consecutive equal densities in the original order.
static func ordered_payload(charts: Array[int], densities: PackedInt32Array) -> Dictionary:
	var runs: Array[Vector3i] = []
	var packed := PackedInt32Array()
	packed.resize(charts.size())
	var commands := PackedInt32Array()
	for i in charts.size():
		var chart := charts[i]
		var density := densities[chart]
		packed[i] = chart | (density << 24)
		if runs.is_empty() or runs[-1].x != density:
			runs.append(Vector3i(density, i, 1))
		else:
			runs[-1].z += 1
	commands.resize(runs.size() * 5)
	for i in runs.size():
		var run := runs[i]
		var base := i * 5
		commands[base] = run.x * run.x * 6
		commands[base + 1] = run.z
		commands[base + 4] = run.y
	return {"charts":packed.to_byte_array(), "commands":commands.to_byte_array(), "runs":runs}

func publish(state: Dictionary) -> void:
	_mutex.lock()
	_published = state
	_mutex.unlock()

func stats() -> Dictionary:
	_mutex.lock()
	var result := _stats.duplicate()
	_mutex.unlock()
	return result

func release() -> void:
	enabled = false
	RenderingServer.call_on_render_thread(_release)

func _release() -> void:
	if _rd == null:
		return
	if _rd.framebuffer_is_valid(_framebuffer):
		_rd.free_rid(_framebuffer)
	for pipeline: RID in _pipelines.values():
		if _rd.render_pipeline_is_valid(pipeline):
			_rd.free_rid(pipeline)
	for rid: RID in _index_buffers.values():
		_rd.free_rid(rid)
	for rid: RID in [_view, _charts, _commands, _sampler, _grain_sampler, _shader]:
		if rid.is_valid():
			_rd.free_rid(rid)

func _report(stats_value: Dictionary) -> void:
	_mutex.lock()
	_stats = stats_value
	_mutex.unlock()

func _initialize(mirrored: bool) -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	# Pinned public RD API does not expose indirect-first-instance capability.
	# Select the verified Radeon/Vulkan configuration; other devices retain
	# the direct path until independently validated.
	var args := OS.get_cmdline_user_args()
	var force_direct := args.has("--performance-v9-direct") or args.has("--reference-v9-direct")
	_indirect = not force_direct and OS.get_name() == "macOS" and _rd.get_device_name() == "AMD Radeon Pro 5300M" \
		and RenderingServer.get_current_rendering_driver_name() == "vulkan" \
		and RenderingServer.get_video_adapter_api_version() == "1.2.334"
	_submission_reason = "verified Radeon Vulkan" if _indirect else "unverified indirect capabilities"
	if force_direct:
		_submission_reason = "direct requested"
	var source := RDShaderSource.new()
	source.source_vertex = "#version 450\n" + Source.code + Coefficients.code + View.code + Power.code + Tangent.code + Splats.code
	var fragment_header := "#version 450\n" + ("#define MIRRORED_SPLATS\n" if mirrored else "")
	source.source_fragment = fragment_header + Source.code + View.code + Wave.code + Visibility.code + Shading.code
	var compiled := _rd.shader_compile_spirv_from_source(source)
	for stage: int in [RenderingDevice.SHADER_STAGE_VERTEX, RenderingDevice.SHADER_STAGE_FRAGMENT]:
		var error := compiled.get_stage_compile_error(stage)
		if not error.is_empty():
			push_error(error)
			return
	_shader = _rd.shader_create_from_spirv(compiled)
	_view = _rd.uniform_buffer_create(UNIFORM_BYTES)
	var sampler := RDSamplerState.new()
	sampler.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sampler.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler = _rd.sampler_create(sampler)
	sampler.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	sampler.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT
	sampler.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_grain_sampler = _rd.sampler_create(sampler)

func _render_callback(_stage: int, data: RenderData) -> void:
	_mutex.lock()
	var state := _published
	_mutex.unlock()
	if state.is_empty():
		return
	var started := Time.get_ticks_usec()
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null or buffers.get_view_count() != 1 or buffers.get_msaa_3d() != Viewport.MSAA_DISABLED:
		_report({"status": "single-sample scene attachments required"})
		return
	if not _attempted:
		_initialize(state.clip != Vector4.ZERO)
		_attempted = true
	if not _shader.is_valid():
		_report({"status": "opaque pipeline compilation failed"})
		return
	var pipeline := _pipeline(buffers)
	var light: LightSpace = state.light
	var inputs := light.render_inputs()
	var grain := RenderingServer.texture_get_rd_texture(state.grain)
	if not pipeline.is_valid() or inputs.is_empty() or not grain.is_valid():
		_report({"status": "opaque inputs unavailable"})
		return
	if not state.draw:
		_report({"status": "ready"})
		return
	if state.charts.is_empty():
		_report({"status": "active", "draws": 0, "cells": 0})
		return
	var upload := 0
	if _chart_bytes != state.charts:
		_chart_bytes = state.charts
		upload = _chart_bytes.size()
		if upload > _capacity:
			if _charts.is_valid():
				_rd.free_rid(_charts)
			_capacity = nearest_po2(upload)
			_charts = _rd.storage_buffer_create(_capacity)
		_rd.buffer_update(_charts, 0, upload, _chart_bytes)
	var command_upload := 0
	if _indirect and _command_bytes != state.commands:
		_command_bytes = state.commands
		command_upload = _command_bytes.size()
		if command_upload > _command_capacity:
			if _commands.is_valid():
				_rd.free_rid(_commands)
			_command_capacity = nearest_po2(command_upload)
			_commands = _rd.storage_buffer_create(_command_capacity, [], RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
		if not _commands.is_valid() or _rd.buffer_update(_commands, 0, command_upload, _command_bytes) != OK:
			_indirect = false
			_submission_reason = "indirect buffer unavailable"
	var uniform_values := _frame_uniforms(data.get_render_scene_data(), state, inputs)
	_rd.buffer_update(_view, 0, uniform_values.size(), uniform_values)
	var bindings := UniformSetCacheRD.get_cache(_shader, 0, [
		_uniform(0, inputs.uniform, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER),
		_uniform(1, inputs.power, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER),
		_uniform(2, _charts, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER),
		_sample(3, inputs.shadow, inputs.nearest),
		_uniform(4, _view, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER),
		_sample(5, inputs.projected, inputs.nearest if inputs.projected == inputs.shadow else _sampler), _sample(6, grain, _grain_sampler),
		_sample(7, inputs.moving, inputs.nearest)])
	if not bindings.is_valid():
		_report({"status": "opaque uniforms unavailable"})
		return
	if _indirect:
		if not _index_arrays.has(64):
			_create_indices(64)
	else:
		for run: Vector3i in state.runs:
			if not _index_arrays.has(run.x):
				_create_indices(run.x)
	var gpu_ms := _previous_gpu_ms()
	if _profile:
		_rd.capture_timestamp(_tag + "begin")
	var order: Array[Vector2i] = []
	var list := _rd.draw_list_begin(_framebuffer)
	_rd.draw_list_bind_render_pipeline(list, pipeline)
	_rd.draw_list_bind_uniform_set(list, bindings, 0)
	if _indirect:
		_rd.draw_list_bind_index_array(list, _index_arrays[64])
		_rd.draw_list_set_push_constant(list, PackedInt32Array([0, 0, 0, 0]).to_byte_array(), 16)
		_rd.draw_list_draw_indirect(list, true, _commands, 0, state.runs.size(), 20)
	else:
		for run: Vector3i in state.runs:
			_rd.draw_list_bind_index_array(list, _index_arrays[run.x])
			_rd.draw_list_set_push_constant(list, PackedInt32Array([run.y, run.x, 0, 0]).to_byte_array(), 16)
			_rd.draw_list_draw(list, true, run.z)
	if _replay:
		for draw_index: int in state.runs.size():
			var run: Vector3i = state.runs[draw_index]
			if _indirect:
				var offset := draw_index * 20
				run = Vector3i(roundi(sqrt(_command_bytes.decode_u32(offset) / 6.0)),
					_command_bytes.decode_u32(offset + 16), _command_bytes.decode_u32(offset + 4))
			for i in range(run.y, run.y + run.z):
				var packed := _chart_bytes.decode_s32(i * 4)
				order.append(Vector2i(packed & 0xffffff, run.x))
	_rd.draw_list_end()
	if _profile:
		_rd.capture_timestamp(_tag + "end")
	_report({"status": "active", "draws": state.runs.size(), "cells": state.cells,
		"upload_bytes": upload + command_upload, "chart_upload_bytes": upload, "command_upload_bytes": command_upload,
		"submission": "indexed-indirect" if _indirect else "ordered-direct", "submission_reason": _submission_reason,
		"issued_calls": 1 if _indirect else state.runs.size(), "cpu_usec": Time.get_ticks_usec() - started, "gpu_ms": gpu_ms,
		"shadow_resource": inputs.shadow.get_id(), "shadow_updates": inputs.updates,
		"order": order})

func _pipeline(buffers: RenderSceneBuffersRD) -> RID:
	var color := buffers.get_color_layer(0)
	var depth := buffers.get_depth_layer(0)
	if color != _color or depth != _depth or not _rd.framebuffer_is_valid(_framebuffer):
		if _rd.framebuffer_is_valid(_framebuffer):
			_rd.free_rid(_framebuffer)
		_color = color
		_depth = depth
		if not _rd.texture_is_valid(color) or not _rd.texture_is_valid(depth):
			return RID()
		_framebuffer = _rd.framebuffer_create([color, depth])
	if not _rd.framebuffer_is_valid(_framebuffer):
		return RID()
	var format := _rd.framebuffer_get_format(_framebuffer)
	if not _pipelines.has(format):
		var depth_state := RDPipelineDepthStencilState.new()
		depth_state.enable_depth_test = true
		depth_state.enable_depth_write = true
		depth_state.depth_compare_operator = RenderingDevice.COMPARE_OP_GREATER_OR_EQUAL
		var blend := RDPipelineColorBlendState.new()
		blend.attachments.append(RDPipelineColorBlendStateAttachment.new())
		_pipelines[format] = _rd.render_pipeline_create(_shader, format, -1,
			RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
			RDPipelineMultisampleState.new(), depth_state, blend)
	return _pipelines[format]

func _frame_uniforms(scene: RenderSceneData, state: Dictionary, inputs: Dictionary) -> PackedByteArray:
	var transform: Transform3D = state.transform
	var camera := scene.get_cam_transform()
	var projection := scene.get_view_projection(0)
	projection.x.x *= state.aspect_correction.x
	projection.y.y *= state.aspect_correction.y
	var local_to_clip := projection * Projection(camera.affine_inverse() * transform)
	var eye := transform.affine_inverse() * camera.origin
	var clip: Vector4 = state.clip
	var clip_normal := Vector3(clip.x, clip.y, clip.z)
	var local_normal := transform.basis.transposed() * clip_normal
	var values := PackedFloat32Array()
	for column: Vector4 in [local_to_clip.x, local_to_clip.y, local_to_clip.z, local_to_clip.w]:
		values.append_array([column.x, column.y, column.z, column.w])
	values.append_array([eye.x, eye.y, eye.z, 0.0,
		local_normal.x, local_normal.y, local_normal.z, clip_normal.dot(transform.origin) + clip.w])
	var style: PackedFloat32Array = inputs.style
	values.append_array(style)
	if clip != Vector4.ZERO:
		values[24] = 0.0 # The source mirror does not receive projected water light.
	return values.to_byte_array()

func _create_indices(density: int) -> void:
	var indices := PackedInt32Array()
	indices.resize(density * density * 6)
	for cell in density * density:
		var first := cell * 4
		var base := cell * 6
		indices[base] = first
		indices[base + 1] = first + 1
		indices[base + 2] = first + 2
		indices[base + 3] = first + 2
		indices[base + 4] = first + 1
		indices[base + 5] = first + 3
	var buffer := _rd.index_buffer_create(indices.size(), RenderingDevice.INDEX_BUFFER_FORMAT_UINT32, indices.to_byte_array())
	_index_buffers[density] = buffer
	_index_arrays[density] = _rd.index_array_create(buffer, 0, indices.size())

func _uniform(binding: int, rid: RID, type: RenderingDevice.UniformType) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.binding = binding
	uniform.uniform_type = type
	uniform.add_id(rid)
	return uniform

func _sample(binding: int, texture: RID, sampler: RID) -> RDUniform:
	var uniform := _uniform(binding, sampler, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE)
	uniform.add_id(texture)
	return uniform

func _previous_gpu_ms() -> float:
	if not _profile:
		return 0.0
	var begin := 0
	var end := 0
	for i in _rd.get_captured_timestamps_count():
		var label := _rd.get_captured_timestamp_name(i)
		if label == _tag + "begin":
			begin = _rd.get_captured_timestamp_gpu_time(i)
		elif label == _tag + "end":
			end = _rd.get_captured_timestamp_gpu_time(i)
	return (end - begin) / 1000000.0 if begin > 0 and end > begin else 0.0
