extends MeshInstance3D
## Native world grid and axes. Rebuilt only on document change.
func rebuild(bounds: AABB) -> void:
	var span := maxf(maxf(bounds.size.x,bounds.size.z),1.0)
	var step := pow(10.0,floorf(log(span/12.0)/log(10.0)))
	var count := clampi(ceili(span/step),8,40)
	var center := bounds.get_center()
	var base := bounds.position.y-0.02*step
	var start := Vector3(snappedf(center.x,step),base,snappedf(center.z,step))
	var geometry := ImmediateMesh.new()
	var style := StandardMaterial3D.new()
	style.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	style.vertex_color_use_as_albedo = true
	geometry.surface_begin(Mesh.PRIMITIVE_LINES,style)
	for i in range(-count,count+1):
		var offset := float(i)*step
		_line(geometry,start+Vector3(offset,0,-count*step),start+Vector3(offset,0,count*step),Color(0.25,0.31,0.37))
		_line(geometry,start+Vector3(-count*step,0,offset),start+Vector3(count*step,0,offset),Color(0.25,0.31,0.37))
	var origin := Vector3(center.x,base,center.z)
	_line(geometry,origin,origin+Vector3(span,0,0),Color(0.9,0.32,0.27))
	_line(geometry,origin,origin+Vector3(0,span,0),Color(0.34,0.85,0.40))
	_line(geometry,origin,origin+Vector3(0,0,span),Color(0.30,0.55,0.95))
	geometry.surface_end()
	mesh = geometry
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _line(geometry: ImmediateMesh, a: Vector3, b: Vector3, color: Color) -> void:
	geometry.surface_set_color(color)
	geometry.surface_add_vertex(a)
	geometry.surface_set_color(color)
	geometry.surface_add_vertex(b)
