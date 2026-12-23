extends SceneTree
const Preview = preload("res://addons/bezier_splatting/preview/terrain.tscn")
const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Reference = preload("res://addons/bezier_splatting/preview/world_explorer.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var scene := Preview.instantiate()
	root.add_child(scene)
	var settings: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://performance/workloads.json"))[3]
	assert(settings.name == "large-world")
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
	var planner: RefCounted = batches.get("_plan")
	var hashes: Array[int] = []
	var usecs: Array[int] = []
	for repeat in 5:
		for i in 60:
			Reference.camera_pose(scene.camera, pivot, pose.azimuth + (i+1)*0.015, pose.elevation, pose.distance, 192)
			var started := Time.get_ticks_usec()
			var result: Dictionary = planner.plan(scene.camera, batches.global_transform, Vector2(2720,1796),
				batches.minimum,batches.maximum,batches.pixel_error,true,true,true,batches.budget,true)
			var duration := Time.get_ticks_usec() - started
			if repeat > 0:
				hashes.append(hash(result.selection))
				usecs.append(duration)
	print(JSON.stringify({"hashes": hashes, "usecs": usecs}))
	quit()
