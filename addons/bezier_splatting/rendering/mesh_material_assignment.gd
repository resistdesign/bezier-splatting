class_name BezierMeshMaterialAssignment
extends Resource
## Save this authored assignment (and its shared surface), then instantiate
## one transient material for each ordinary mesh that opts into the service.
@export var surface: BezierSurfaceMaterial
@export var receives_cached_shadow := true
@export var receives_wet_light := true

func create_material() -> BezierWetReceiverMaterial:
	var result := BezierWetReceiverMaterial.from_surface(surface)
	if result != null:
		result.receives_cached_shadow = receives_cached_shadow
		result.receives_wet_light = receives_wet_light
	return result

func assign(mesh: MeshInstance3D) -> BezierWetReceiverMaterial:
	if not is_instance_valid(mesh):
		return null
	var result := create_material()
	if result != null:
		mesh.material_override = result
		result.receiver_mesh = weakref(mesh)
	return result
