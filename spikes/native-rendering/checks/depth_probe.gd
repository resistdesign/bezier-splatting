extends CompositorEffect
## One depth/color compute readback per effect. Engine scene textures are borrowed.

const SAMPLE_SHADER: RDShaderFile = preload("res://checks/sample_opaque.glsl")
const SAMPLE_COUNT: int = 64
const RESULT_BYTES: int = SAMPLE_COUNT * 8

var result: Dictionary = {}
var _scheduled: bool = false
var _shader: RID
var _pipeline: RID
var _sampler: RID
var _buffer: RID


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT
	access_resolved_color = true
	access_resolved_depth = true


func _render_callback(callback: int, data: RenderData) -> void:
	if _scheduled or callback != EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT:
		return
	_scheduled = true
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	var rd: RenderingDevice = RenderingServer.get_rendering_device()
	if rd == null or buffers == null or buffers.get_view_count() == 0:
		_publish.call_deferred({"error": "No RenderingDevice scene buffers"})
		return
	var color: RID = buffers.get_color_layer(0)
	var depth: RID = buffers.get_depth_layer(0)
	if not color.is_valid() or not depth.is_valid():
		_publish.call_deferred({"error": "Missing resolved opaque color or depth"})
		return
	_shader = rd.shader_create_from_spirv(SAMPLE_SHADER.get_spirv())
	if not _shader.is_valid():
		_publish.call_deferred({"error": "Could not create compute shader"})
		return
	_pipeline = rd.compute_pipeline_create(_shader)
	_sampler = rd.sampler_create(RDSamplerState.new())
	_buffer = rd.storage_buffer_create(RESULT_BYTES)
	if not _pipeline.is_valid() or not _sampler.is_valid() or not _buffer.is_valid():
		_publish.call_deferred({"error": "Could not allocate compute probe resources"})
		return
	var uniforms: Array[RDUniform] = [
		_sampled_texture(0, color), _sampled_texture(1, depth),
	]
	var output := RDUniform.new()
	output.binding = 2
	output.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	output.add_id(_buffer)
	uniforms.append(output)
	# The cache's lifetime follows the RIDs, including viewport buffer replacement.
	var uniform_set: RID = UniformSetCacheRD.get_cache(_shader, 0, uniforms)
	if not uniform_set.is_valid():
		_publish.call_deferred({"error": "Could not bind resolved scene buffers"})
		return
	var dispatch: int = rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(dispatch, _pipeline)
	rd.compute_list_bind_uniform_set(dispatch, uniform_set, 0)
	rd.compute_list_dispatch(dispatch, 1, 1, 1)
	rd.compute_list_end()
	var size: Vector2i = buffers.get_internal_size()
	var views: int = buffers.get_view_count()
	var status: Error = rd.buffer_get_data_async(_buffer, _read_samples.bind(size, views))
	if status != OK:
		_publish.call_deferred({"error": "Could not queue asynchronous readback", "status": status})


func _sampled_texture(binding: int, texture: RID) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.binding = binding
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	uniform.add_id(_sampler)
	uniform.add_id(texture)
	return uniform


func _read_samples(bytes: PackedByteArray, size: Vector2i, views: int) -> void:
	if bytes.size() != RESULT_BYTES:
		_publish.call_deferred({"error": "Unexpected readback size"})
		return
	var geometry: int = 0
	var minimum: float = 1.0
	var maximum: float = 0.0
	var mean_luminance: float = 0.0
	for i in SAMPLE_COUNT:
		var depth: float = bytes.decode_float(i * 8)
		var luminance: float = bytes.decode_float(i * 8 + 4)
		if not is_finite(depth) or depth < 0.0 or depth > 1.0 or not is_finite(luminance):
			_publish.call_deferred({"error": "Invalid depth or color sample"})
			return
		if depth > 0.00001:
			geometry += 1
		minimum = minf(minimum, depth)
		maximum = maxf(maximum, depth)
		mean_luminance += luminance / SAMPLE_COUNT
	_publish.call_deferred({
		"size": [size.x, size.y], "view_count": views, "sampled_view": 0,
		"samples": SAMPLE_COUNT, "geometry_samples": geometry,
		"depth_range": [minimum, maximum], "mean_opaque_luminance": mean_luminance,
	})


func _publish(data: Dictionary) -> void:
	result = data


func release() -> void:
	RenderingServer.call_on_render_thread(_release_on_render_thread)


func _release_on_render_thread() -> void:
	var rd: RenderingDevice = RenderingServer.get_rendering_device()
	if rd == null:
		return
	for rid: RID in [_pipeline, _buffer, _sampler, _shader]:
		if rid.is_valid():
			rd.free_rid(rid)
