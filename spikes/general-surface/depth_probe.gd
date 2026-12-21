extends CompositorEffect
## One-shot full opaque depth capture, outside timing windows.
const Source = preload("res://depth.glsl")
var result: PackedFloat32Array
var scheduled: bool = false
var shader: RID
var pipeline: RID
var sampler: RID
var buffer: RID

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT
	access_resolved_depth = true

func _render_callback(callback: int, data: RenderData) -> void:
	if scheduled or callback != EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT:
		return
	scheduled = true
	var rd := RenderingServer.get_rendering_device()
	var scene := data.get_render_scene_buffers() as RenderSceneBuffersRD
	var size := scene.get_internal_size()
	shader = rd.shader_create_from_spirv(Source.get_spirv())
	pipeline = rd.compute_pipeline_create(shader)
	sampler = rd.sampler_create(RDSamplerState.new())
	buffer = rd.storage_buffer_create(size.x * size.y * 4)
	var depth := RDUniform.new()
	depth.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	depth.binding = 0
	depth.add_id(sampler)
	depth.add_id(scene.get_depth_layer(0))
	var target := RDUniform.new()
	target.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	target.binding = 1
	target.add_id(buffer)
	var uniforms := UniformSetCacheRD.get_cache(shader, 0, [depth, target])
	var dispatch := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(dispatch, pipeline)
	rd.compute_list_bind_uniform_set(dispatch, uniforms, 0)
	rd.compute_list_dispatch(dispatch, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)
	rd.compute_list_end()
	rd.buffer_get_data_async(buffer, _read)

func _read(bytes: PackedByteArray) -> void:
	_publish.call_deferred(bytes.to_float32_array())

func _publish(values: PackedFloat32Array) -> void:
	result = values

func release() -> void:
	RenderingServer.call_on_render_thread(_free_resources)

func _free_resources() -> void:
	var rd := RenderingServer.get_rendering_device()
	for rid: RID in [pipeline, buffer, sampler, shader]:
		if rid.is_valid():
			rd.free_rid(rid)
