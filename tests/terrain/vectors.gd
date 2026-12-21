extends RefCounted

const Source = preload("res://verify.glsl")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
var result: Dictionary
var input := PackedFloat32Array()
var expected := PackedFloat64Array()

func start(grid: Grid, count: int, width: float) -> void:
	for i in count:
		var patch := grid.patch_at(i)
		for uv: Vector2 in [Vector2.ZERO,Vector2.ONE,Vector2(0,0.37),Vector2(0.71,1),Vector2(0.28,0.63)]:
			var center := Vector2(0.3,0.6)
			var jet := patch.evaluate(uv.x,uv.y)
			var at_center := patch.evaluate(center.x,center.y)
			var normal := Vector3(-jet.du/width,1,-jet.dv/width).normalized()
			var tangent: float = at_center.value + at_center.du*(uv.x-center.x)+at_center.dv*(uv.y-center.y)
			if uv.x==0 or uv.x==1 or uv.y==0 or uv.y==1:
				tangent=jet.value
			input.append_array(PackedFloat32Array(Array(patch.controls())))
			input.append_array(PackedFloat32Array([uv.x,uv.y,center.x,center.y,width]))
			expected.append_array(PackedFloat64Array([uv.x*width,jet.value,uv.y*width,
				normal.x,normal.y,normal.z,uv.x*width,tangent,uv.y*width]))
	RenderingServer.call_on_render_thread(_dispatch)

func _dispatch() -> void:
	var rd := RenderingServer.get_rendering_device()
	var shader := rd.shader_create_from_spirv(Source.get_spirv())
	if not shader.is_valid():
		_publish.call_deferred({"pass":false,"error":Source.get_spirv().compile_error_compute})
		return
	var pipeline := rd.compute_pipeline_create(shader)
	var source := rd.storage_buffer_create(input.size()*4,input.to_byte_array())
	var target := rd.storage_buffer_create(expected.size()*4)
	var a:=RDUniform.new()
	a.uniform_type=RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	a.binding=0
	a.add_id(source)
	var b:=RDUniform.new()
	b.uniform_type=RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	b.binding=1
	b.add_id(target)
	var uniforms:=rd.uniform_set_create([a,b],shader,0)
	var dispatch:=rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(dispatch,pipeline)
	rd.compute_list_bind_uniform_set(dispatch,uniforms,0)
	rd.compute_list_dispatch(dispatch,input.size()/21,1,1)
	rd.compute_list_end()
	rd.buffer_get_data_async(target,_read.bind([uniforms,pipeline,source,target,shader]))

func _read(bytes: PackedByteArray, handles: Array) -> void:
	var rd:=RenderingServer.get_rendering_device()
	var values:=bytes.to_float32_array()
	var error: float=0
	var valid: bool=values.size()==expected.size()
	for i in mini(values.size(),expected.size()):
		valid=valid and is_finite(values[i])
		error=maxf(error,absf(values[i]-expected[i]))
	for handle: RID in handles:
		rd.free_rid(handle)
	_publish.call_deferred({"samples":expected.size()/9,"max_absolute_error":error,"pass":valid and error<0.00002})

func _publish(value: Dictionary) -> void:
	result=value
