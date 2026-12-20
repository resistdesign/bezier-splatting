extends SceneTree
const Scalar = preload("res://addons/bezier_splatting/geometry/bicubic.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const XYZ = preload("res://addons/bezier_splatting/geometry/vector_patch.gd")
const Contract = preload("res://addons/bezier_splatting/contract/asset_contract.gd")

var failures: Array[String] = []
var max_cpu: float = 0.0
var max_gpu: float = 0.0
var max_conversion: float = 0.0
var max_power_conversion: float = 0.0
var max_gpu_scaled: float = 0.0
var report: Dictionary = {}
var inputs := PackedFloat32Array()
var expected := PackedFloat64Array()
var gpu_scales := PackedFloat64Array()
var output: String

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, description: String) -> void:
	if not condition:
		failures.append(description)

func compare(actual: float,want: float,label: String,tolerance: float = 1e-9) -> void:
	var delta: float = absf(actual-want)
	max_cpu = maxf(max_cpu,delta)
	check(is_finite(actual) and delta <= tolerance,label + " error " + str(delta))

func jet_values(j: Scalar.Jet) -> Array[float]:
	return [j.value,j.du,j.dv,j.duu,j.duv,j.dvv]

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	output = args[2]
	var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var codec := Contract.new()
	for record: Dictionary in fixture["vectors"]:
		var channels: Array[Scalar] = []
		var points: Array = record["controls"]
		var xyz: XYZ = XYZ.create(points,record["orientation"])
		for axis in 3:
			var control := PackedFloat64Array()
			for point: Array in points:
				control.append(point[axis])
			var patch: Scalar = Scalar.create(control)
			channels.append(patch)
			for value: float in control:
				inputs.append(value)
				max_conversion = maxf(max_conversion,absf(value-inputs[-1]))
		for patch: Scalar in channels:
			for value: float in patch.power():
				inputs.append(value)
				max_power_conversion = maxf(max_power_conversion,absf(value-inputs[-1]))
		var uv: Array = record["uv"]
		inputs.append_array(PackedFloat32Array([uv[0],uv[1],1.0 if record["orientation"] == "uv" else -1.0,0.0]))
		var s := xyz.evaluate(uv[0],uv[1])
		var h := xyz.evaluate(uv[0],uv[1],true)
		var fields: Array[String] = ["position","du","dv","duu","duv","dvv"]
		for axis in 3:
			var scalar := channels[axis].evaluate(uv[0],uv[1])
			var power := channels[axis].evaluate(uv[0],uv[1],true)
			var second := channels[axis].second_bounds()
			var end := channels[axis].evaluate(0.5,0.5)
			var delta_u: float = 0.5-uv[0]
			var delta_v: float = 0.5-uv[1]
			var residual: float = absf(end.value-scalar.value-scalar.du*delta_u-scalar.dv*delta_v)
			check(residual<=Scalar.tangent_error(second,delta_u,delta_v)+1e-9,"Taylor error bound")
			var b := channels[axis].bounds()
			check(scalar.value >= b[0]-1e-9 and scalar.value <= b[1]+1e-9,"hull")
			check(absf(scalar.duu)<=second[0]+1e-9 and absf(scalar.duv)<=second[1]+1e-9 and absf(scalar.dvv)<=second[2]+1e-9,"derivative bounds")
			for k in 6:
				var want: float = record["expected"][axis][k]
				compare(scalar.get(["value","du","dv","duu","duv","dvv"][k]),want,record["name"])
				compare(jet_values(power)[k],want,"Horner "+record["name"])
				compare(s.get(fields[k])[axis],want,"XYZ "+record["name"])
				compare(h.get(fields[k])[axis],want,"XYZ Horner "+record["name"])
				expected.append(want)
				gpu_scales.append(maxf(1.0,absf(want)))
			for want: float in record["expected"][axis]:
				expected.append(want)
				gpu_scales.append(maxf(1.0,absf(want)))
		var normal: Array = record["normal"]
		check(s.normal.size()==normal.size(),"normal degeneracy "+record["name"])
		for i in 3:
			var want: float = normal[i] if normal.size()==3 else 0.0
			if s.normal.size()==3:
				compare(s.normal[i],want,"normal "+record["name"])
			expected.append(want)
			gpu_scales.append(1.0)
		check(xyz.evaluate(-0.001,0.5)==null and xyz.evaluate(0.5,1.001)==null,"outside chart")
	var frozen: Dictionary = fixture["goldens"]
	var totals: Dictionary = {}
	for name: String in frozen:
		var imported := codec.read_file(args[1].path_join(name+".json"))
		if not imported.ok():
			check(false,"legacy import "+name)
			continue
		var migrated := codec.from_legacy(imported.data)
		if not migrated.ok():
			check(false,"legacy migration "+name)
			continue
		var grid: Grid = Grid.create(migrated.data["scene"]["objects"][0]["geometry"])
		var seams := grid.seam_errors()
		check(seams.c0<=1e-6 and seams.c1<=1e-5,"all terrain seams "+name)
		var n: int = roundi(imported.data.worldSize/imported.data.patchSize)
		check(seams.edges==2*n*(n-1),"edge count "+name)
		for probe: Dictionary in frozen[name]["samples"]:
			var sample := grid.query(probe.x,probe.z)
			var horner := grid.query(probe.x,probe.z,true)
			compare(horner.height,sample.height,"terrain Horner "+name)
			compare(horner.dx,sample.dx,"terrain Horner slope "+name)
			compare(horner.dzz,sample.dzz,"terrain Horner Hessian "+name)
			compare(sample.height,probe.height,name)
			for i in 3:
				compare(sample.normal[i],probe.normal[i],name+" normal")
		var collision: Dictionary = imported.data.collision
		var max_collision: float = 0.0
		for j in collision.heightRows.size():
			for i in collision.heightRows[j].size():
				var x: float = collision.origin[0]+i*collision.spacing
				var z: float = collision.origin[1]+j*collision.spacing
				var sample := grid.query(x,z)
				max_collision=maxf(max_collision,absf(sample.height-collision.heightRows[j][i]))
		check(max_collision<=1e-9,"collision "+name)
		var b := grid.bounds()
		check(grid.query(b[0]-0.001,b[2])==null and grid.query(b[3]+0.001,b[5])==null,"outside terrain")
		check(grid.query(b[3],b[5]).index==n*n-1,"upper boundary")
		check(grid.query(b[0]+imported.data.patchSize,b[2]).index==1,"interior seam ownership")
		totals[name]={"seams":seams,"collision_error":max_collision}
	report["terrains"]=totals
	_check_special(fixture)
	report["cpu_max_error"]=max_cpu
	report["float32_control_max_error"]=max_conversion
	report["float32_power_max_error"]=max_power_conversion
	report["vectors"]=fixture["vectors"].size()
	if args.size()>3 and args[3]=="gpu":
		RenderingServer.call_on_render_thread(_gpu)
		return
	_finish()

func _check_special(fixture: Dictionary) -> void:
	var p: XYZ = XYZ.create(fixture["vectors"][0]["controls"])
	var s := p.evaluate(0.4,0.6)
	var normal := p.transformed_normal(s,PackedFloat64Array([-2,0,0,0,3,0,0,0,4]))
	check(normal.size()==3,"transformed normal")
	if normal.size()==3:
		compare(normal[2],-1.0,"mirrored winding")
	var left: XYZ = XYZ.create(fixture["seam"][0])
	var right: XYZ = XYZ.create(fixture["seam"][1],"vu")
	var seam := left.edge_errors("u1",right,"u0",true)
	check(seam.c0<=1e-9 and seam.c1<=1e-9,"reversed XYZ C1")
	check(left.edge_errors("u1",right,"u0",false).c0>0.1,"wrong reversal")
	check(left.edge_errors("u1",right,"u0",true,2.0,1.0).c1>0.1,"unequal transverse scale")
	check(left.edge_errors("u1",right,"u0",true,2.0,2.0).c1<=1e-9,"equal physical transverse scale")
	var grid: Grid = Grid.create({"kind":"heightfield","origin":[2,3],"patchSize":2,"columns":2,"rows":1,
		"patches":[{"id":"a","heights":fixture["ramp"]},{"id":"b","heights":fixture["ramp"]}]})
	var sample := grid.query(2.5,3.5)
	compare(sample.dx,1.5,"world dx")
	compare(sample.dz,3.0,"world dz")
	check(grid.neighbor(0,"u1")==1 and grid.neighbor(0,"v1")==-1,"rectangular topology")
	check(grid.seam_errors().c0>0.0,"broken terrain seam")
	compare(sample.dxx,0.0,"world dxx")
	compare(sample.dxz,0.0,"world dxz")
	compare(sample.dzz,0.0,"world dzz")
	check(sample.normal[1]>0.0,"upward normal")
	check(grid.query(NAN,3.0)==null,"nonfinite location")

func _gpu() -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		failures.append("RenderingDevice unavailable")
		_finish.call_deferred()
		return
	var file := load("res://verify.glsl") as RDShaderFile
	var shader := rd.shader_create_from_spirv(file.get_spirv())
	var pipeline := rd.compute_pipeline_create(shader)
	var input := rd.storage_buffer_create(inputs.size()*4,inputs.to_byte_array())
	var result := rd.storage_buffer_create(expected.size()*4)
	var a := RDUniform.new()
	a.uniform_type=RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	a.binding=0
	a.add_id(input)
	var b := RDUniform.new()
	b.uniform_type=RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	b.binding=1
	b.add_id(result)
	var uniforms := rd.uniform_set_create([a,b],shader,0)
	var list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list,pipeline)
	rd.compute_list_bind_uniform_set(list,uniforms,0)
	rd.compute_list_dispatch(list,inputs.size()/100,1,1)
	rd.compute_list_end()
	var status := rd.buffer_get_data_async(result,_gpu_result.bind([uniforms,pipeline,input,result,shader]))
	if status != OK:
		failures.append("GPU readback scheduling failed")
		_finish.call_deferred()

func _gpu_result(bytes: PackedByteArray,rids: Array) -> void:
	var rd := RenderingServer.get_rendering_device()
	var values := bytes.to_float32_array()
	check(values.size()==expected.size(),"GPU result size")
	for i in mini(values.size(),expected.size()):
		var error: float = absf(values[i]-expected[i])
		max_gpu=maxf(max_gpu,error)
		max_gpu_scaled=maxf(max_gpu_scaled,error/gpu_scales[i])
		check(is_finite(values[i]) and error<=0.0002*gpu_scales[i],"GPU sample %d delta %s"%[i,error])
	for rid: RID in rids:
		rd.free_rid(rid)
	report["gpu_max_error"]=max_gpu
	report["gpu_max_scaled_error"]=max_gpu_scaled
	report["gpu_adapter"]=rd.get_device_name()
	_finish.call_deferred()

func _finish() -> void:
	report["failures"]=failures
	var f := FileAccess.open(output,FileAccess.WRITE)
	f.store_string(JSON.stringify(report,"\t",true,true)+"\n")
	f.close()
	for failure: String in failures:
		push_error(failure)
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
