extends CompositorEffect
## A camera-local, single-sample water pass. The callback borrows scene attachments
## and records work on the global device. Only the callback owns the GPU state.

const State = preload("res://addons/bezier_splatting/rendering/direct_water/state.gdshaderinc")
const Depth = preload("res://addons/bezier_splatting/rendering/direct_water/depth.gdshaderinc")
const Resolve = preload("res://addons/bezier_splatting/rendering/direct_water/resolve.gdshaderinc")
const ResolveMain = preload("res://addons/bezier_splatting/rendering/direct_water/resolve_main.gdshaderinc")
const ResolveV9 = preload("res://addons/bezier_splatting/rendering/direct_water/resolve_v9_optics.gdshaderinc")
const WaveKernel = preload("res://addons/bezier_splatting/rendering/water_wave_kernel.gdshaderinc")
const OpticsKernel = preload("res://addons/bezier_splatting/rendering/water_optical_kernel.gdshaderinc")
const Seam = preload("res://addons/bezier_splatting/rendering/carrier_seam.gdshaderinc")
const Wave = preload("res://addons/bezier_splatting/runtime/water_wave.gd")
const Batches = preload("res://addons/bezier_splatting/rendering/patch_batches.gd")
const FULLSCREEN = """
void main() {
	gl_Position = vec4(vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2) * 2.0 - 1.0, 0.0, 1.0);
}
"""
const SNAPSHOT = """
layout(set = 0, binding = 0) uniform sampler2D scene_color;
layout(set = 0, binding = 1) uniform sampler2D scene_depth;
layout(location = 0) out vec4 opaque_color;
layout(location = 1) out float opaque_depth;
void main() {
	ivec2 pixel = ivec2(gl_FragCoord.xy);
	opaque_color = texelFetch(scene_color, pixel, 0);
	opaque_depth = texelFetch(scene_depth, pixel, 0).r;
}
"""

var _mutex := Mutex.new()
var _state: Dictionary
var _stats: Dictionary = {"status": "pending"}
var _corners := Batches.quad_corners()
var _device: RenderingDevice
var _owned: Array[RID] = []
var _targets: Array[RID] = []
var _sampler: RID
var _linear_sampler: RID
var _state_buffer: RID
var _chart_buffer: RID
var _charts: PackedInt32Array
var _indices: Dictionary[int, RID]
var _shaders: Array[RID] = []
var _pipelines: Array[RID] = []
var _scene_framebuffer: RID
var _scene_color: RID
var _scene_depth: RID
var _size: Vector2i
var _attempted: bool
var _profile: bool
var _timestamp_label := "BezierWater/%d/" % get_instance_id()

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT
	_profile = OS.get_cmdline_user_args().has("--performance-gpu-water")

func publish(state: Dictionary) -> void:
	_mutex.lock()
	_state = state
	_mutex.unlock()

func stats() -> Dictionary:
	_mutex.lock()
	var result := _stats.duplicate()
	_mutex.unlock()
	return result

func release() -> void:
	enabled = false
	RenderingServer.call_on_render_thread(_release_resources)

func _release_resources() -> void:
	if _device == null:
		return
	_release_targets()
	for rid: RID in _owned:
		if rid.is_valid():
			_device.free_rid(rid)
	_owned.clear()

func _release_targets() -> void:
	# Attachment replacement invalidates the framebuffer and its dependent sets.
	# The scene framebuffer is borrowed only through the current attachment RIDs.
	if _scene_framebuffer.is_valid() and _device.framebuffer_is_valid(_scene_framebuffer):
		_device.free_rid(_scene_framebuffer)
	_scene_framebuffer = RID()
	for pipeline: RID in _pipelines:
		if _device.render_pipeline_is_valid(pipeline):
			_device.free_rid(pipeline)
	_pipelines.clear()
	# Free textures, which also free their dependent framebuffers and uniform sets.
	for i in 3:
		if i < _targets.size() and _device.texture_is_valid(_targets[i]):
			_device.free_rid(_targets[i])
	_targets.clear()

func _render_callback(_callback: int, data: RenderData) -> void:
	_mutex.lock()
	var state := _state
	_mutex.unlock()
	if state.is_empty() or state.charts.is_empty():
		return
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null or buffers.get_view_count() != 1 or buffers.get_msaa_3d() != Viewport.MSAA_DISABLED:
		_report({"status": "single-sample scene buffers required"})
		return
	var start := Time.get_ticks_usec()
	if not _attempted:
		_attempted = true
		_device = RenderingServer.get_rendering_device()
		_initialize()
	if not _initialized():
		_report({"status": "shader initialization failed"})
		return
	if not _prepare_targets(buffers):
		_report({"status": "scene attachments unavailable"})
		return
	var scene := data.get_render_scene_data()
	var bytes := _frame_uniforms(scene, state)
	_device.buffer_update(_state_buffer, 0, bytes.size(), bytes)
	var upload := 0
	if _charts != state.charts:
		_charts = state.charts
		var packed := _charts.to_byte_array()
		upload = packed.size()
		_device.buffer_update(_chart_buffer, 0, upload, packed)
	var reflection: RID = RenderingServer.texture_get_rd_texture(state.reflection_texture, true) if state.reflection_texture.is_valid() else RID()
	var snapshot_set := UniformSetCacheRD.get_cache(_shaders[0], 0, [
		_sample(0, _scene_color), _sample(1, _scene_depth)])
	var depth_set := UniformSetCacheRD.get_cache(_shaders[1], 0, [
		_buffer(0, _state_buffer), _buffer(1, _chart_buffer, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER)])
	var resolve_set := UniformSetCacheRD.get_cache(_shaders[2], 0, [
		_buffer(0, _state_buffer), _sample(1, _targets[2]), _sample(2, _targets[1]),
		_sample(3, _targets[0], state.get("tangent_water", false)),
		_sample(4, reflection if reflection.is_valid() else _targets[0], true)])
	if not snapshot_set.is_valid() or not depth_set.is_valid() or not resolve_set.is_valid():
		_report({"status": "scene inputs could not be bound"})
		return
	var timings := _timestamps()
	_stamp("snapshot")
	_fullscreen(0, _targets[3], snapshot_set)
	_stamp("depth")
	var tangent: bool = state.get("tangent_water", false)
	for draw: Vector3i in state.draws:
		if not _indices.has(-draw.x if tangent else draw.x):
			_create_indices(draw.x, tangent)
	var list := _device.draw_list_begin(_targets[4], RenderingDevice.DRAW_CLEAR_DEPTH,
		PackedColorArray(), 0.0)
	_device.draw_list_bind_render_pipeline(list, _pipelines[1])
	_device.draw_list_bind_uniform_set(list, depth_set, 0)
	for draw: Vector3i in state.draws:
		_device.draw_list_bind_index_array(list, _indices[-draw.x if tangent else draw.x])
		_device.draw_list_set_push_constant(list, PackedInt32Array([draw.y, draw.x, int(tangent), 0]).to_byte_array(), 16)
		_device.draw_list_draw(list, true, draw.z)
	_device.draw_list_end()
	_stamp("resolve")
	_fullscreen(2, _scene_framebuffer, resolve_set)
	_stamp("end")
	_report({"status": "active", "snapshot_draws": 1, "depth_draws": state.draws.size(),
		"resolve_draws": 1, "upload_bytes": upload, "uniform_bytes": bytes.size(),
		"private_attachment_pixels": 3 * _size.x * _size.y,
		"cpu_usec": Time.get_ticks_usec() - start, "gpu_ms": timings})

func _report(result: Dictionary) -> void:
	_mutex.lock()
	_stats = result
	_mutex.unlock()

func _stamp(stage: String) -> void:
	if _profile:
		_device.capture_timestamp(_timestamp_label + stage)

func _timestamps() -> Dictionary:
	var stamps := {}
	if _profile:
		for i in _device.get_captured_timestamps_count():
			var label := _device.get_captured_timestamp_name(i)
			if label.begins_with(_timestamp_label):
				stamps[label.trim_prefix(_timestamp_label)] = _device.get_captured_timestamp_gpu_time(i)
	if not stamps.has("end") or not stamps.has("snapshot") or not stamps.has("depth") or not stamps.has("resolve"):
		return {}
	# The pinned RenderingServer converts these device GPU ticks from nanoseconds.
	return {"snapshot": (stamps.depth - stamps.snapshot) / 1000000.0,
		"depth": (stamps.resolve - stamps.depth) / 1000000.0,
		"resolve": (stamps.end - stamps.resolve) / 1000000.0}

func _initialize() -> void:
	var nearest := RDSamplerState.new()
	_sampler = _own(_device.sampler_create(nearest))
	var linear := RDSamplerState.new()
	linear.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	linear.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	linear.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	linear.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_linear_sampler = _own(_device.sampler_create(linear))
	_state_buffer = _own(_device.uniform_buffer_create((7 * 16 + 12 * 4) * 4))
	_chart_buffer = _own(_device.storage_buffer_create(4096 * 16))
	_shaders.append(_shader(FULLSCREEN, SNAPSHOT))
	_shaders.append(_shader(State.code + WaveKernel.code + Seam.code + Depth.code, "void main() {}"))
	_shaders.append(_shader(FULLSCREEN, State.code + Resolve.code + WaveKernel.code + OpticsKernel.code + ResolveV9.code + ResolveMain.code))

func _initialized() -> bool:
	if (_shaders.size() != 3 or not _sampler.is_valid() or not _linear_sampler.is_valid()
			or not _state_buffer.is_valid() or not _chart_buffer.is_valid()):
		return false
	for shader: RID in _shaders:
		if not shader.is_valid():
			return false
	return true

func _shader(vertex: String, fragment: String) -> RID:
	var source := RDShaderSource.new()
	source.source_vertex = "#version 450\n" + vertex
	source.source_fragment = "#version 450\n" + fragment
	var spirv := _device.shader_compile_spirv_from_source(source)
	for stage: int in [RenderingDevice.SHADER_STAGE_VERTEX, RenderingDevice.SHADER_STAGE_FRAGMENT]:
		var error := spirv.get_stage_compile_error(stage)
		if not error.is_empty():
			push_error(error)
			return RID()
	return _own(_device.shader_create_from_spirv(spirv))

func _prepare_targets(buffers: RenderSceneBuffersRD) -> bool:
	var color := buffers.get_color_layer(0)
	var depth := buffers.get_depth_layer(0)
	var size := buffers.get_internal_size()
	if color == _scene_color and depth == _scene_depth and size == _size:
		return _targets_ready()
	_release_targets()
	_scene_color = color
	_scene_depth = depth
	_size = size
	if not _device.texture_is_valid(color) or not _device.texture_is_valid(depth) or size.x < 1 or size.y < 1:
		return false
	var color_format := _device.texture_get_format(color).format
	_targets = [_texture(color_format, RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT),
		_texture(RenderingDevice.DATA_FORMAT_R32_SFLOAT, RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT),
		_texture(RenderingDevice.DATA_FORMAT_D32_SFLOAT, RenderingDevice.TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT)]
	if not _targets[0].is_valid() or not _targets[1].is_valid() or not _targets[2].is_valid():
		return false
	_targets.append(_device.framebuffer_create([_targets[0], _targets[1]]))
	_targets.append(_device.framebuffer_create([_targets[2]]))
	_scene_framebuffer = _device.framebuffer_create([color, depth])
	if not _targets[3].is_valid() or not _targets[4].is_valid() or not _scene_framebuffer.is_valid():
		return false
	_pipelines = [_pipeline(_shaders[0], _targets[3], 2, false),
		_pipeline(_shaders[1], _targets[4], 0, true), _pipeline(_shaders[2], _scene_framebuffer, 1, true)]
	return _targets_ready()

func _targets_ready() -> bool:
	return _pipelines.size() == 3 and _pipelines[0].is_valid() and _pipelines[1].is_valid() and _pipelines[2].is_valid()

func _texture(format: RenderingDevice.DataFormat, attachment: int) -> RID:
	var descriptor := RDTextureFormat.new()
	descriptor.width = _size.x
	descriptor.height = _size.y
	descriptor.format = format
	descriptor.usage_bits = attachment | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	return _device.texture_create(descriptor, RDTextureView.new())

func _pipeline(shader: RID, framebuffer: RID, targets: int, depth: bool) -> RID:
	var blend := RDPipelineColorBlendState.new()
	var attachments: Array[RDPipelineColorBlendStateAttachment] = []
	for i in targets:
		attachments.append(RDPipelineColorBlendStateAttachment.new())
	blend.attachments = attachments
	var stencil := RDPipelineDepthStencilState.new()
	stencil.enable_depth_test = depth
	stencil.enable_depth_write = depth
	stencil.depth_compare_operator = RenderingDevice.COMPARE_OP_GREATER_OR_EQUAL
	return _device.render_pipeline_create(shader, _device.framebuffer_get_format(framebuffer), -1,
		RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
		RDPipelineMultisampleState.new(), stencil, blend)

func _fullscreen(pass_index: int, framebuffer: RID, uniforms: RID) -> void:
	var list := _device.draw_list_begin(framebuffer)
	_device.draw_list_bind_render_pipeline(list, _pipelines[pass_index])
	_device.draw_list_bind_uniform_set(list, uniforms, 0)
	_device.draw_list_draw(list, false, 1, 3)
	_device.draw_list_end()

func _create_indices(n: int, tangent: bool) -> void:
	var values := PackedInt32Array()
	if tangent:
		for index in n * n:
			var first := index * 4
			values.append_array([first, first+1, first+2, first+2, first+1, first+3])
	else:
		for y in n:
			for x in n:
				for corner: Vector2 in _corners:
					values.append((y + int(corner.y)) * (n + 1) + x + int(corner.x))
	var buffer := _own(_device.index_buffer_create(values.size(), RenderingDevice.INDEX_BUFFER_FORMAT_UINT32, values.to_byte_array()))
	_indices[-n if tangent else n] = _device.index_array_create(buffer, 0, values.size())

func _own(rid: RID) -> RID:
	_owned.append(rid)
	return rid

func _sample(binding: int, texture: RID, linear: bool = false) -> RDUniform:
	var uniform := _buffer(binding, _linear_sampler if linear else _sampler, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE)
	uniform.add_id(texture)
	return uniform

func _buffer(binding: int, rid: RID, type: RenderingDevice.UniformType = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.binding = binding
	uniform.uniform_type = type
	uniform.add_id(rid)
	return uniform

func _frame_uniforms(scene: RenderSceneData, state: Dictionary) -> PackedByteArray:
	# RenderSceneDataRD supplies the already corrected reverse-Z projection.
	var projection := scene.get_view_projection(0)
	var camera := scene.get_cam_transform()
	var transform: Transform3D = state.transform
	var local_to_view := camera.affine_inverse() * transform
	var normal := local_to_view.basis.inverse().transposed()
	var matrices: Array[Projection] = [projection.inverse(), Projection(camera),
		projection * Projection(local_to_view), Projection(transform.affine_inverse()),
		Projection(transform), state.reflection_projection, Projection(Transform3D(normal, Vector3.ZERO))]
	var values := PackedFloat32Array()
	for matrix: Projection in matrices:
		for column: Vector4 in [matrix.x, matrix.y, matrix.z, matrix.w]:
			values.append_array([column.x, column.y, column.z, column.w])
	for wave: Vector4 in Wave.SPECTRUM:
		values.append_array([wave.x, wave.y, wave.z, wave.w])
	values.append_array(state.parameters)
	return values.to_byte_array()
