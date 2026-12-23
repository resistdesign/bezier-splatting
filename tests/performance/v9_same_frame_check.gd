extends SceneTree
## Compare against the merged planner loaded from a staged source file.
const Preview = preload("res://addons/bezier_splatting/preview/terrain.tscn")
const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Reference = preload("res://addons/bezier_splatting/preview/world_explorer.gd")
const Planner = preload("res://addons/bezier_splatting/rendering/world_explorer_plan.gd")
const Plan = preload("res://addons/bezier_splatting/rendering/view_plan.gd")
const Draw = preload("res://addons/bezier_splatting/rendering/ordered_terrain/draw_effect.gd")

class ResultSlot:
	extends RefCounted
	var result: Dictionary
	func evaluate(planner: Planner, inputs: Dictionary) -> void:
		result = planner.evaluate(inputs)

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var original := load("res://performance/merged_planner.gd") as GDScript
	assert(original != null)
	var scene := Preview.instantiate()
	root.add_child(scene)
	var settings: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://performance/workloads.json"))[3]
	var document: Dictionary = scene.authored_document.duplicate(true)
	var job := Job.new(Job.VERSION, settings.terrain, document.scene.objects[0].geometry.materialId)
	assert(job.advance(200) == Job.Status.COMPLETE)
	document.scene.objects[0].geometry = job.geometry()
	assert(scene.install_composition(document, "") == OK)
	var pose: Dictionary = settings.camera
	var pivot := Vector3(pose.pivot[0], pose.pivot[1], pose.pivot[2])
	Reference.camera_pose(scene.camera, pivot, pose.azimuth, pose.elevation, pose.distance, 192)
	Reference.configure(scene.terrain, scene.water, scene.projector, scene.camera, scene.world.environment, pose.distance, settings.waveSeconds)
	await process_frame
	await process_frame
	var batches: Node = scene.terrain.get("_batches")
	var geometry: RefCounted = batches.get("_plan")
	var main := Planner.new()
	var mirror := Planner.new()
	var old_main: RefCounted = original.new()
	var old_mirror: RefCounted = original.new()
	var mirror_view := SubViewport.new()
	mirror_view.size = Vector2i(1360, 898)
	mirror_view.own_world_3d = true
	root.add_child(mirror_view)
	var mirror_camera := Camera3D.new()
	mirror_view.add_child(mirror_camera)
	mirror_camera.current = true
	var serial: Array[int] = []
	var concurrent: Array[int] = []
	var waits: Array[int] = []
	var old_times: Array[int] = []
	var count := 0
	var slot := ResultSlot.new()
	var chunks: Array[Plan.Chunk] = geometry.chunks
	for repeat in 3:
		for planner: RefCounted in [main, mirror, old_main, old_mirror]:
			planner.rebuild(chunks, geometry.chart_count)
		for i in 90:
			var distance: float = pose.distance if i < 60 else 2.0 + (i - 60) * 0.5
			Reference.camera_pose(scene.camera, pivot, pose.azimuth + (i + 1) * 0.015, pose.elevation if i < 70 else 0.03, distance, 192)
			var framebuffer := Vector2(2720, 1796)
			var transform: Transform3D = batches.global_transform
			if i >= 80:
				scene.camera.fov = 62.0
				framebuffer = Vector2(1360, 898)
				transform.origin.x += 2.0
			var plane := Plane(Vector3.UP, scene.water.level)
			var clip := Vector4(plane.normal.x, plane.normal.y, plane.normal.z, -plane.d)
			var camera_pose: Transform3D = scene.camera.get_camera_transform()
			var basis := camera_pose.basis.orthonormalized()
			mirror_camera.global_transform = Transform3D(Basis(basis.x.bounce(plane.normal), -basis.y.bounce(plane.normal),
				basis.z.bounce(plane.normal)), plane.project(camera_pose.origin) * 2.0 - camera_pose.origin)
			mirror_camera.fov = scene.camera.fov
			mirror_camera.near = scene.camera.near
			mirror_camera.far = scene.camera.far
			var maximum: int = batches.maximum if i < 80 else 48
			var error: float = batches.pixel_error if i < 80 else 0.52
			var reflected_size := (framebuffer * 0.5).round()
			var main_inputs := main.capture(scene.camera, transform, framebuffer, maximum, error, true, true, Vector4.ZERO)
			var mirror_inputs := mirror.capture(mirror_camera, transform, reflected_size, maximum, error, true, true, clip, scene.camera)
			var began := Time.get_ticks_usec()
			var expected_main: Dictionary = old_main.plan(scene.camera, transform, framebuffer, maximum, error, true, true, Vector4.ZERO)
			var expected_mirror: Dictionary = old_mirror.plan(mirror_camera, transform, reflected_size, maximum, error, true, true, clip, scene.camera)
			var old_elapsed := Time.get_ticks_usec() - began
			began = Time.get_ticks_usec()
			var serial_main := main.evaluate(main_inputs)
			var serial_mirror := mirror.evaluate(mirror_inputs)
			var serial_elapsed := Time.get_ticks_usec() - began
			began = Time.get_ticks_usec()
			var task_id := WorkerThreadPool.add_task(slot.evaluate.bind(mirror, mirror_inputs))
			var parallel_main := main.evaluate(main_inputs)
			var waiting := Time.get_ticks_usec()
			var completion := WorkerThreadPool.wait_for_task_completion(task_id)
			assert(completion == OK)
			var wait_elapsed := Time.get_ticks_usec() - waiting
			var parallel_elapsed := Time.get_ticks_usec() - began
			_equal(expected_main, serial_main)
			_equal(expected_mirror, serial_mirror)
			_equal(serial_main, parallel_main)
			_equal(serial_mirror, slot.result)
			count += 2
			if repeat > 0 and i < 60:
				serial.append(serial_elapsed)
				concurrent.append(parallel_elapsed)
				waits.append(wait_elapsed)
				old_times.append(old_elapsed)
	_check_ties(old_main, main, scene.camera)
	# No pending worker survives either view or the retained geometry.
	mirror_view.free()
	scene.free()
	print(JSON.stringify({"checks":count, "serial_usec":serial, "parallel_usec":concurrent,
		"wait_usec":waits, "merged_usec":old_times}))
	quit()

func _check_ties(original: RefCounted, candidate: Planner, camera: Camera3D) -> void:
	camera.global_transform = Transform3D.IDENTITY
	var framebuffer := Vector2(2720, 1796)
	var inputs := candidate.capture(camera, Transform3D.IDENTITY, framebuffer, 64, 0.5, true, false, Vector4.ZERO)
	var chunks: Array[Plan.Chunk] = [Plan.Chunk.new(), Plan.Chunk.new()]
	var traversal: Array[int] = [3, 0, 2, 1]
	for i in traversal.size():
		var chart := Plan.Chart.new()
		chart.index = traversal[i]
		var center := Vector3(-1.0 if i % 2 == 0 else 1.0, 0.0, -10.0)
		chart.bounds = AABB(center - Vector3.ONE * 0.25, Vector3.ONE * 0.5)
		chart.midpoint_height = center.y
		var near := maxf(1.0, sqrt(center.length_squared()) - (Vector3.ONE * 0.25).length())
		# Sample on either side of a density boundary, with equal radial distance.
		chart.curvature = 256.0 * near / float(inputs.weight) * (1.0 + (i - 1.5) * 0.00000001)
		chunks[i >> 1].charts.append(chart)
	for planner: RefCounted in [original, candidate]:
		planner.rebuild(chunks, traversal.size())
	var expected: Dictionary = original.plan(camera, Transform3D.IDENTITY, framebuffer, 64, 0.5, true, false, Vector4.ZERO)
	var actual := candidate.evaluate(inputs)
	_equal(expected, actual)
	assert(actual.order == traversal)
	assert(actual.selection[traversal[0]] == 16 and actual.selection[traversal[-1]] == 20)
	# Geometry edits must replace the retained centre, radius and curvature.
	chunks[0].charts[0].bounds.position.x -= 3.0
	chunks[0].charts[0].curvature *= 2.0
	for planner: RefCounted in [original, candidate]:
		planner.rebuild(chunks, traversal.size())
	expected = original.plan(camera, Transform3D.IDENTITY, framebuffer, 64, 0.5, true, false, Vector4.ZERO)
	_equal(expected, candidate.evaluate(inputs))
	assert(expected.order != traversal)
	var empty: Array[Plan.Chunk] = []
	for planner: RefCounted in [original, candidate]:
		planner.rebuild(empty, traversal.size())
	_equal(original.plan(camera, Transform3D.IDENTITY, framebuffer, 64, 0.5, true, false, Vector4.ZERO),
		candidate.evaluate(inputs))

func _equal(expected: Dictionary, actual: Dictionary) -> void:
	assert(expected.status == actual.status)
	assert(actual.status == "active")
	assert(expected.selection == actual.selection)
	assert(expected.order == actual.order)
	assert(expected.stats.cells == actual.stats.cells)
	var old := Draw.ordered_payload(expected.order, expected.selection)
	var packet := Draw.ordered_payload(actual.order, actual.selection)
	assert(old.charts == packet.charts and old.commands == packet.commands and old.runs == packet.runs)
