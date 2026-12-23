extends RefCounted
## Camera state is transient, independent of terrain authored data.
var camera: Camera3D
var pivot := Vector3.ZERO
var distance := 36.0
var yaw := 0.7
var pitch := 0.6
var sensitivity := 1.0
var scale := 1.0
var world_bounds: AABB
var bookmarks: Dictionary[int, Dictionary] = {}

func attach(value: Camera3D, target: Vector3 = Vector3.ZERO) -> void:
	camera = value
	pivot = target
	var offset := camera.position-pivot
	distance = offset.length()
	yaw = atan2(offset.x,offset.z)
	pitch = asin(offset.y/distance)
	scale = camera.size
	_publish_focus()

func frame(bounds: AABB) -> void:
	pivot = bounds.get_center()
	var radius := maxf(bounds.size.length()*0.5,0.1)
	scale = radius*2.4
	distance = radius*2.8
	_update()

func orbit(delta: Vector2) -> void:
	yaw -= delta.x*0.006*sensitivity
	pitch = clampf(pitch+delta.y*0.006*sensitivity,-1.48,1.48)
	_update()

func pan(delta: Vector2, pixels: float) -> void:
	var span := scale if camera.projection == Camera3D.PROJECTION_ORTHOGONAL else 2.0*distance*tan(deg_to_rad(camera.fov)*0.5)
	pivot += (-camera.basis.x*delta.x+camera.basis.y*delta.y)*span/maxf(pixels,1.0)*sensitivity
	_update()

func zoom(amount: float) -> void:
	var factor := exp(clampf(amount*sensitivity,-4.0,4.0))
	distance = clampf(distance*factor,0.05,2000000.0)
	scale = clampf(scale*factor,0.05,2000000.0)
	_update()

func toggle_projection() -> void:
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		distance = scale/(2.0*tan(deg_to_rad(camera.fov)*0.5))
		camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	else:
		scale = 2.0*distance*tan(deg_to_rad(camera.fov)*0.5)
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_update()

func store(index: int) -> void:
	bookmarks[index] = {"pivot":pivot,"distance":distance,"yaw":yaw,"pitch":pitch,
		"scale":scale,"projection":camera.projection}

func recall(index: int) -> bool:
	if not bookmarks.has(index):
		return false
	var entry := bookmarks[index]
	pivot = entry.pivot
	distance = entry.distance
	yaw = entry.yaw
	pitch = entry.pitch
	scale = entry.scale
	camera.projection = entry.projection
	_update()
	return true

func _update() -> void:
	camera.position = pivot+Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))*distance
	camera.look_at(pivot)
	_publish_focus()
	camera.size = scale
	camera.near = clampf(distance*0.001,0.01,100.0)
	# Zoom changes the orbit radius, not the available scene extent.
	var eye_to_bounds := camera.position.distance_to(world_bounds.get_center()) + world_bounds.size.length()*0.5
	camera.far = maxf(100.0,maxf(distance*8.0,eye_to_bounds+1.0))

func _publish_focus() -> void:
	var parent := camera.get_parent_node_3d()
	BezierProjectedLight3D.set_view_focus(camera, parent.to_global(pivot) if parent != null else pivot, distance)
