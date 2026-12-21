extends Node3D
## One plan per viewport camera. Native geometry handles final per-pass culling.
const Plan = preload("res://addons/bezier_splatting/rendering/view_plan.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const Scalar = preload("res://addons/bezier_splatting/geometry/bicubic.gd")
const Batches = preload("res://addons/bezier_splatting/rendering/patch_batches.gd")
const Source = preload("res://addons/bezier_splatting/rendering/terrain_surface.gdshader")
const NativeScene = preload("res://addons/bezier_splatting/rendering/native_scene.gd")
const MaterialBinding = preload("res://addons/bezier_splatting/rendering/terrain_material_binding.gd")
const CHUNK_SIZE: int = 6

class PatchRecord:
	var origin: Vector3
	var material_offset: Vector2
	var matrix: Projection
	var hull: AABB
	var second: PackedFloat64Array
	var neighbors: Vector4i = Vector4i(-1, -1, -1, -1)

var minimum: int=4
var maximum: int=32
var pixel_error: float=0.35
var adaptive: bool=true
var cull: bool=true
var shadow_casters: bool=false
var render_layers: int = 1
var cast_shadows: bool = true
var budget: int=Plan.MAX_CELLS
var _plan:=Plan.new()
var _records: Array[PatchRecord]=[]
var _active: Dictionary={}
var _resolutions: Dictionary={}
var _edge_densities: Dictionary = {}
var _quad:=QuadMesh.new()
var _meshes: Dictionary = {}
var _step: float
var _color: Color
var _roughness: float
var _metallic: float
var _exact: bool=true
var _cells: bool
var _normal_view: bool
var _coverage: bool
var _surface_mode: int
var _seam_diagnostic: int
var _material_binding: MaterialBinding
var _last_view: Array=[]
var _stats: Dictionary={}

func configure(grid: Grid,origin: Vector2,step: float,dimensions: Vector2i,color: Color,
		roughness: float,metallic: float) -> bool:
	if grid==null or dimensions.x<1 or dimensions.y<1 or step<=0:
		return false
	_step=step
	_color=color
	_roughness=roughness
	_metallic=metallic
	for z in dimensions.y:
		for x in dimensions.x:
			var patch:=grid.patch_at(z*dimensions.x+x)
			if patch==null:
				return false
			var record:=PatchRecord.new()
			record.origin=Vector3(origin.x+x*step,0,origin.y+z*step)
			record.material_offset = Vector2(x * step, z * step)
			var h:=patch.controls()
			record.matrix=Projection(Vector4(h[0],h[1],h[2],h[3]),Vector4(h[4],h[5],h[6],h[7]),
				Vector4(h[8],h[9],h[10],h[11]),Vector4(h[12],h[13],h[14],h[15]))
			var range_y:=patch.bounds()
			record.hull=AABB(Vector3(0,range_y[0],0),Vector3(step,range_y[1]-range_y[0],step))
			record.second=patch.second_bounds()
			_records.append(record)
	# Coordinate only represented continuous edges. Preserve authored discontinuities.
	for index in _records.size():
		_link_edge(grid, index, 1, 0, "u1", "u0")
		_link_edge(grid, index, 3, 2, "v1", "v0")
	for z in range(0,dimensions.y,CHUNK_SIZE):
		for x in range(0,dimensions.x,CHUNK_SIZE):
			var chunk:=Plan.Chunk.new()
			for j in range(z,mini(z+CHUNK_SIZE,dimensions.y)):
				for i in range(x,mini(x+CHUNK_SIZE,dimensions.x)):
					var index: int=j*dimensions.x+i
					var record:=_records[index]
					var chart:=Plan.Chart.new()
					chart.index=index
					chart.error=Scalar.tangent_error(record.second,0.8,0.8)
					# The view planner expands the exact hull by the worst permitted Taylor remainder.
					chart.bounds=record.hull
					chart.bounds.position+=record.origin
					chunk.charts.append(chart)
			_plan.chunks.append(chunk)
	_plan.chart_count=_records.size()
	return true

func _link_edge(grid: Grid, index: int, side: int, opposite: int, edge: String, other_edge: String) -> void:
	var neighbor := grid.neighbor(index, edge)
	if neighbor >= 0 and grid.patch_at(index).edge(edge) == grid.patch_at(neighbor).edge(other_edge):
		_records[index].neighbors[side] = neighbor
		_records[neighbor].neighbors[opposite] = index

func _process(_delta: float) -> void:
	var camera:=get_viewport().get_camera_3d()
	if camera==null:
		return
	var size:=get_viewport().get_visible_rect().size*get_viewport().scaling_3d_scale
	var signature: Array=[camera.get_instance_id(),camera.global_transform,camera.projection,camera.fov,camera.size,
		camera.near,camera.far,camera.keep_aspect,camera.frustum_offset,camera.h_offset,camera.v_offset,
		global_transform,size,minimum,maximum,pixel_error,adaptive,cull,shadow_casters,cast_shadows,render_layers,budget]
	if signature==_last_view:
		return
	_last_view=signature
	update_view(camera,size)

func update_view(camera: Camera3D,size: Vector2) -> void:
	var start:=Time.get_ticks_usec()
	var plan:=_plan.plan(camera,global_transform,size,clampi(minimum,1,64),clampi(maximum,minimum,64),
		maxf(pixel_error,0.01),adaptive,cull,cast_shadows and shadow_casters,budget)
	var planned_usec:=Time.get_ticks_usec()-start
	var wanted: Dictionary={}
	var created: int=0
	var resized: int=0
	var coordinated_edges: int = 0
	var shadow_only: int = 0
	for candidate: Plan.Candidate in plan.candidates:
		wanted[candidate.chart.index]=candidate.resolution
	for index: int in _active.keys():
		if not wanted.has(index):
			_active[index].free()
			_active.erase(index)
			_resolutions.erase(index)
			_edge_densities.erase(index)
	for candidate: Plan.Candidate in plan.candidates:
		var index:=candidate.chart.index
		if not _active.has(index):
			_active[index]=_create(index,candidate.resolution)
			_resolutions[index]=candidate.resolution
			created+=1
		elif _resolutions[index]!=candidate.resolution:
			_resize(_active[index],index,candidate.resolution)
			_resolutions[index]=candidate.resolution
			resized+=1
		var instance: MultiMeshInstance3D=_active[index]
		var edge_density := Vector4i.ZERO
		for side in 4:
			var neighbor: int = _records[index].neighbors[side]
			var other: int = wanted.get(neighbor, candidate.resolution)
			if other != candidate.resolution:
				edge_density[side] = mini(other, candidate.resolution)
				coordinated_edges += int(side == 1 or side == 3)
		if _edge_densities.get(index, Vector4i.ZERO) != edge_density:
			instance.material_override.set_shader_parameter("edge_density", edge_density)
			_edge_densities[index] = edge_density
		var shadow_mode := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if cast_shadows:
			shadow_mode = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			if not candidate.camera_visible:
				shadow_mode = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
				shadow_only += 1
		NativeScene.apply_geometry(instance, render_layers, shadow_mode)
	_stats=plan.stats
	_stats.merge({"planning_usec":planned_usec,"update_usec":Time.get_ticks_usec()-start,
		"created_batches":created,"resized_batches":resized,"splats":_stats.cells,
		"carrier_triangles":_stats.cells*2,"coefficients":_records.size()*16,
		"patch_submissions":_stats.submitted_patches,"mixed_density_edges":coordinated_edges,
		"shadow_only_patches":shadow_only})

func scene_options(layers: int, enabled: bool) -> void:
	render_layers = layers
	cast_shadows = enabled

func _create(index: int,n: int) -> MultiMeshInstance3D:
	var material:=ShaderMaterial.new()
	material.shader=Source
	material.set_shader_parameter("heights",_records[index].matrix)
	material.set_shader_parameter("width",_step)
	material.set_shader_parameter("material_patch_offset", _records[index].material_offset)
	material.set_shader_parameter("terrain_color",_color)
	material.set_shader_parameter("roughness",_roughness)
	material.set_shader_parameter("metallic",_metallic)
	material.set_shader_parameter("surface_mode", _surface_mode)
	material.set_shader_parameter("seam_diagnostic", _seam_diagnostic)
	var instance:=MultiMeshInstance3D.new()
	instance.multimesh=_carrier(n)
	instance.position=_records[index].origin
	instance.material_override=material
	instance.custom_aabb=_bounds(index,n)
	material.set_shader_parameter("resolution",n)
	_apply_diagnostics(material)
	if _material_binding != null:
		_material_binding.apply(material)
	add_child(instance)
	return instance

func _resize(instance: MultiMeshInstance3D,index: int,n: int) -> void:
	instance.multimesh=_carrier(n)
	instance.custom_aabb=_bounds(index,n)
	instance.material_override.set_shader_parameter("resolution",n)

func _carrier(n: int) -> MultiMesh:
	# Identical carrier IDs and transforms can be shared across charts at this density.
	# Each instance overrides the shared mesh AABB with its own displaced hull.
	if not _meshes.has(n):
		_meshes[n]=Batches.carrier_mesh(_quad,n*n,AABB(Vector3(-1,-1,-1),Vector3(2,2,2)))
	return _meshes[n]


func _bounds(index: int,n: int) -> AABB:
	var record:=_records[index]
	return record.hull.grow(Scalar.tangent_error(record.second,0.8/n,0.8/n)+0.0001)

func diagnostics(exact: bool,cells: bool,normals: bool=false,coverage: bool=false) -> void:
	_exact=exact
	_cells=cells
	_normal_view=normals
	_coverage=coverage
	for instance: MultiMeshInstance3D in _active.values():
		_apply_diagnostics(instance.material_override)

func _apply_diagnostics(material: ShaderMaterial) -> void:
	material.set_shader_parameter("exact_normals",_exact)
	material.set_shader_parameter("cell_boundaries",_cells)
	material.set_shader_parameter("normal_view",_normal_view)
	material.set_shader_parameter("coverage_view",_coverage)

func surface_options(mode: int, seam_diagnostic: int) -> void:
	_surface_mode = mode
	_seam_diagnostic = seam_diagnostic
	for instance: MultiMeshInstance3D in _active.values():
		instance.material_override.set_shader_parameter("surface_mode", mode)
		instance.material_override.set_shader_parameter("seam_diagnostic", seam_diagnostic)

func material_options(binding: MaterialBinding) -> void:
	if _material_binding != null or binding.enabled():
		for instance: MultiMeshInstance3D in _active.values():
			binding.apply(instance.material_override)
	_material_binding = binding if binding.enabled() else null

func counts() -> Dictionary:
	return _stats.duplicate()
