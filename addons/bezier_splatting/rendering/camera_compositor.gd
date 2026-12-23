class_name BezierCameraCompositor
extends Compositor
## Keep independent addon passes on a camera without overwriting another pass.
var _original: Compositor

static func attach(camera: Camera3D, effect: CompositorEffect) -> void:
	var attached := camera.compositor as BezierCameraCompositor
	if attached == null:
		attached = BezierCameraCompositor.new()
		attached._original = camera.compositor
		if attached._original != null:
			attached.compositor_effects = attached._original.compositor_effects
		camera.compositor = attached
	var effects := attached.compositor_effects
	effects.append(effect)
	attached.compositor_effects = effects

static func detach(camera: Camera3D, effect: CompositorEffect) -> void:
	if not is_instance_valid(camera):
		return
	var attached := camera.compositor as BezierCameraCompositor
	if attached == null:
		return
	var effects := attached.compositor_effects
	effects.erase(effect)
	if effects == ([] if attached._original == null else attached._original.compositor_effects):
		camera.compositor = attached._original
	else:
		attached.compositor_effects = effects
