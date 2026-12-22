extends RefCounted
## Private worker for generation, validation and CPU terrain snapshot preparation.
const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Replacement = preload("res://addons/bezier_splatting/generation/landscape_replacement.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
var _worker: Thread
var _mutex := Mutex.new()
var _cancelled := false
var _progress: Dictionary = {}

func start(source: Dictionary, options: Dictionary, water_level: float, revision: int) -> Error:
	if _worker!=null:
		return ERR_BUSY
	_cancelled = false
	_progress = {"completed_rows":0,"total_rows":1,"stage":"Generating"}
	_worker = Thread.new()
	var status := _worker.start(_run.bind(source.duplicate(true),options.duplicate(true),water_level,revision))
	if status!=OK:
		_worker = null
	return status

func progress() -> Dictionary:
	_mutex.lock()
	var value := _progress.duplicate()
	_mutex.unlock()
	return value

func cancel() -> void:
	_mutex.lock()
	_cancelled = true
	_mutex.unlock()

func poll() -> Dictionary:
	if _worker==null or _worker.is_alive():
		return {}
	var result: Dictionary = _worker.wait_to_finish()
	_worker = null
	return {"cancelled":true} if _is_cancelled() else result

func shutdown() -> void:
	cancel()
	if _worker!=null:
		_worker.wait_to_finish()
		_worker = null

func _is_cancelled() -> bool:
	_mutex.lock()
	var value := _cancelled
	_mutex.unlock()
	return value

func _publish(value: Dictionary) -> void:
	_mutex.lock()
	_progress = value
	_mutex.unlock()

func _run(source: Dictionary, options: Dictionary, water_level: float, revision: int) -> Dictionary:
	var started := Time.get_ticks_usec()
	if source.is_empty() or source.scene.objects.size()!=1 or source.scene.objects[0].geometry.kind!="heightfield":
		return {"error":"Generation requires one scalar terrain object."}
	var object: Dictionary = source.scene.objects[0]
	var job := Job.new(Job.VERSION,options,object.geometry.materialId)
	while job.status()==Job.Status.RUNNING:
		if _is_cancelled():
			job.cancel()
			return {"cancelled":true}
		job.advance(1)
		var metrics := job.metrics()
		metrics["stage"] = "Generating"
		_publish(metrics)
	if job.status()!=Job.Status.COMPLETE:
		return {"error":job.error_message()}
	var progress_value := job.metrics()
	progress_value["stage"] = "Validating and preparing preview"
	_publish(progress_value)
	var result := Replacement.prepare(source,source.scene.id,int(source.scene.revision),object.id,object.geometry,job)
	if not result.ok():
		return {"error":result.message}
	var candidate := result.data
	candidate.scene.revision = revision
	if not candidate.scene.water.is_empty():
		candidate.scene.water[0].level = water_level
	if _is_cancelled():
		return {"cancelled":true}
	var seam: Dictionary = Grid.create(candidate.scene.objects[0].geometry).seam_errors()
	if seam.c0>1e-12 or seam.c1>1e-11:
		return {"error":"Generated terrain failed shared-edge continuity validation."}
	var prepared := BezierSceneComposition.prepare_data(candidate)
	if prepared.has("error"):
		return prepared
	return {"candidate":candidate,"prepared":prepared,"bounds":job.bounds(),
		"metrics":job.metrics(),"continuity":seam,"duration_usec":Time.get_ticks_usec()-started}
