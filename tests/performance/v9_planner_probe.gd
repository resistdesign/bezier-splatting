extends SceneTree
## Run against both revisions with the same native camera inputs.
const Preview = preload("res://addons/bezier_splatting/preview/terrain.tscn")
const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Reference = preload("res://addons/bezier_splatting/preview/world_explorer.gd")
const Planner = preload("res://addons/bezier_splatting/rendering/world_explorer_plan.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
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
	var source: RefCounted = batches.get("_plan")
	var planner := Planner.new()
	planner.rebuild(source.chunks, source.chart_count)
	var hashes: Array[int] = []
	var timings: Array[int] = []
	var culling: Array[int] = []
	var sorting: Array[int] = []
	var previous: Array[Dictionary] = []
	for repeat in 3:
		for i in 90:
			var distance: float = pose.distance if i < 60 else 2.0 + (i - 60) * 0.5
			Reference.camera_pose(scene.camera, pivot, pose.azimuth + (i + 1) * 0.015, pose.elevation, distance, 192)
			# The final near poses also vary projection, target size and terrain transform.
			var framebuffer := Vector2(2720, 1796)
			var transform: Transform3D = batches.global_transform
			if i >= 80:
				scene.camera.fov = 62.0
				framebuffer = Vector2(1360, 898)
				transform.origin.x += 2.0
			var started := Time.get_ticks_usec()
			var result := planner.plan(scene.camera, transform, framebuffer,
				batches.maximum, batches.pixel_error, true, true, Vector4.ZERO)
			var duration := Time.get_ticks_usec() - started
			assert(result.status == "active")
			if repeat == 0:
				previous.append({"selection": result.selection, "order": result.order})
			else:
				assert(result.selection == previous[i].selection and result.order == previous[i].order)
				hashes.append(hash([result.selection, result.order]))
				timings.append(duration)
				culling.append(result.stats.cull_density_usec)
				sorting.append(result.stats.sort_usec)
		# Rebuild from unchanged geometry to exercise cache invalidation.
		planner.rebuild(source.chunks, source.chart_count)
	print(JSON.stringify({"hashes":hashes, "usecs":timings, "culling":culling, "sorting":sorting}))
	quit()
