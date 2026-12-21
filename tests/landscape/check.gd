extends SceneTree

const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")
const Replacement = preload("res://addons/bezier_splatting/generation/landscape_replacement.gd")
const Grid = preload("res://addons/bezier_splatting/geometry/heightfield.gd")
const Contract = preload("res://addons/bezier_splatting/contract/asset_contract.gd")

var failures: Array[String] = []
var report: Dictionary = {}


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)
		push_error(message)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var fixtures: Array = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var replay: bool = args[2] == "replay"
	var digests: Dictionary = {}
	for fixture: Dictionary in fixtures:
		digests[fixture.name] = _run_fixture(fixture, replay)
	report.digests = digests
	if not replay:
		_check_matrix(fixtures[1].options)
		_check_transactions(fixtures[1].options)
		_check_settings(fixtures[1].options)
	report.failures = failures
	var file := FileAccess.open(args[1], FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t", true, true) + "\n")
	file.close()
	quit(0 if failures.is_empty() else 1)


func _run_fixture(fixture: Dictionary, replay: bool) -> String:
	var memory_before: int = OS.get_static_memory_usage()
	var job := Job.new(Job.VERSION, fixture.options, "terrain-color")
	while job.status() == Job.Status.RUNNING:
		job.advance(7 if replay else 1)
	check(job.status() == Job.Status.COMPLETE, fixture.name)
	var geometry := job.geometry()
	if geometry.is_empty():
		return ""
	if not replay:
		_check_fixture(fixture, geometry, job, OS.get_static_memory_usage() - memory_before)
	return JSON.stringify(geometry, "", true, true).sha256_text()


func _check_fixture(fixture: Dictionary, geometry: Dictionary, job: Job, allocator_delta: int) -> void:
	check(geometry.origin == fixture.origin and geometry.patchSize == fixture.step, fixture.name + " domain")
	check(geometry.patches.size() == fixture.heights.size(), fixture.name + " patch count")
	var max_error: float = 0.0
	for i in geometry.patches.size():
		for j in 16:
			var reference: float = fixture.heights[i][j]
			var error: float = absf(geometry.patches[i].heights[j] - reference)
			max_error = maxf(max_error, error)
			if error > 1e-7 + absf(reference) * 6e-8:
				check(false, fixture.name + " coefficient mismatch: " + str(error))
				return
	var evaluator: Grid = Grid.create(geometry)
	check(evaluator.bounds() == job.bounds(), fixture.name + " shared hull")
	var probe_error: float = 0.0
	for probe: Dictionary in fixture.probes:
		var sample := evaluator.query(probe.x, probe.z)
		probe_error = maxf(probe_error, absf(sample.height - probe.height))
		for axis in 3:
			probe_error = maxf(probe_error, absf(sample.normal[axis] - probe.normal[axis]))
	check(probe_error < 1e-6, fixture.name + " analytic probe accuracy")
	if fixture.name == "large-world":
		_check_large_roundtrip(geometry)
	var seams := evaluator.seam_errors()
	check(seams.c0 <= 1e-12 and seams.c1 <= 1e-11, fixture.name + " continuity")
	report[fixture.name] = {"coefficient_max_error": max_error, "probe_max_error": probe_error, "probes": fixture.probes.size(), "seams": seams, "generation": job.metrics(), "allocator_delta_with_preview_bytes": allocator_delta}


func _check_matrix(base: Dictionary) -> void:
	var max_c0: float = 0.0
	var max_c1: float = 0.0
	var max_row_usec: int = 0
	var edges: int = 0
	var cases: int = 0
	for size: int in Job.WORLD_SIZES:
		for grid: int in Job.GRIDS:
			var options := base.duplicate()
			options.size = size
			options.grid = grid
			options.preset = Job.PRESETS[cases % Job.PRESETS.size()]
			options.relief = 2.0
			options.scale = 0.55
			options.detail = 1.0
			var job := Job.new(Job.VERSION, options, "terrain-color")
			while job.status() == Job.Status.RUNNING:
				var started := Time.get_ticks_usec()
				job.advance()
				max_row_usec = maxi(max_row_usec, Time.get_ticks_usec() - started)
			var evaluator: Grid = Grid.create(job.geometry())
			var seams := evaluator.seam_errors()
			check(seams.edges == 2 * grid * (grid - 1), "matrix shared edges")
			max_c0 = maxf(max_c0, seams.c0)
			max_c1 = maxf(max_c1, seams.c1)
			edges += seams.edges
			cases += 1
	check(max_c0 <= 1e-12 and max_c1 <= 1e-11, "matrix C1")
	report.matrix = {"cases": cases, "edges": edges, "max_c0": max_c0, "max_c1": max_c1,
		"max_observed_row_usec": max_row_usec}


func _check_transactions(options: Dictionary) -> void:
	var codec := Contract.new()
	var original := Job.new(Job.VERSION, options, "terrain-color")
	original.advance(1000)
	var document := _document(original.geometry())
	var target: Dictionary = document.scene.objects[0].geometry
	target.patches[0].id = "custom-patch"
	target.patches[0].heights[5] += 0.25
	target["terrainMaterial"] = {"shorelineHeight":0.25,"overlays":[
		{"materialId":"terrain-color","shoreBand":[0.05,0.65],"opacity":0.7}]}
	var before := codec.encode(document)
	check(before.ok(), "encode edited document " + before.path + " " + before.message)
	if not before.ok():
		return
	var captured := target.duplicate(true)

	var changed := options.duplicate()
	changed.seed += 1
	var replacement := Job.new(Job.VERSION, changed, "unused-preview-material")
	changed.seed += 100 # Changing settings after launch cannot mutate a job.
	check(replacement.geometry().is_empty(), "no partial preview")
	replacement.advance(1000)
	var preview := replacement.geometry()
	check(preview.generator.parameters.seed == options.seed + 1, "settings snapshot")
	preview.patches[0].heights[5] = 99999.0
	check(replacement.geometry().patches[0].heights[5] != 99999.0, "detached preview")
	check(codec.encode(document).text == before.text, "preview preserves edits")
	check(not Replacement.prepare(document, "scene", 0, "terrain", captured, replacement).ok(), "reject stale revision")
	check(not Replacement.prepare(document, "other", 1, "terrain", captured, replacement).ok(), "reject wrong scene")
	target.patches[0].heights[5] += 0.5
	check(not Replacement.prepare(document, "scene", 1, "terrain", captured, replacement).ok(), "reject changed coefficients")
	document = codec.decode(before.text.to_utf8_buffer()).data
	target = document.scene.objects[0].geometry

	var applied := Replacement.prepare(document, "scene", 1, "terrain", target.duplicate(true), replacement)
	check(applied.ok(), "explicit replacement: " + applied.message)
	if applied.ok():
		var result: Dictionary = applied.data.scene.objects[0].geometry
		check(result.patches[0].id == "custom-patch" and result.materialId == "terrain-color", "preserve stable IDs and material")
		check(result.terrainMaterial == target.terrainMaterial, "regeneration keeps authored layer rules")
		check(result.patches[0].heights[5] != target.patches[0].heights[5], "explicit replacement changes coefficients")
		check(applied.data.scene.revision == 2 and codec.encode(document).text == before.text, "atomic detached replacement")
		var runtime := codec.to_runtime(applied.data)
		var encoded := codec.encode(runtime.data)
		var decoded := codec.decode(encoded.text.to_utf8_buffer())
		check(runtime.ok() and encoded.ok() and decoded.ok(), "runtime envelope round trip")
		check(codec.encode(decoded.data).text == encoded.text, "exact portable round trip")
		check(_same_authored_geometry(decoded.data.scene.objects[0].geometry, result), "runtime preserves authored data")
		check(decoded.data.scene.objects[0].geometry.terrainMaterial == target.terrainMaterial,
			"runtime export keeps terrain layer rules")
		check(not Replacement.prepare(applied.data, "scene", 1, "terrain", captured, replacement).ok(), "reject replay after install")

	_check_failed_and_cancelled(document, captured, before.text, options)


func _check_failed_and_cancelled(document: Dictionary, captured: Dictionary, saved_text: String, options: Dictionary) -> void:
	var codec := Contract.new()
	var maximum := options.duplicate()
	maximum.size = 384
	maximum.grid = 96
	var failure_memory: int = OS.get_static_memory_usage()
	var failed := Job.new("unknown", maximum, "terrain-color")
	check(failed.advance() == Job.Status.FAILED and not failed.error_message().is_empty(), "reject unsupported generator version")
	var failed_delta: int = OS.get_static_memory_usage() - failure_memory
	var cancel_memory: int = OS.get_static_memory_usage()
	var cancelled := Job.new(Job.VERSION, maximum, "terrain-color")
	cancelled.advance(120)
	var before_cancel_delta: int = OS.get_static_memory_usage() - cancel_memory
	cancelled.cancel()
	var after_cancel_delta: int = OS.get_static_memory_usage() - cancel_memory
	cancelled.cancel()
	check(cancelled.advance(1000) == Job.Status.CANCELLED and cancelled.geometry().is_empty(), "cancel partial work")
	check(not Replacement.prepare(document, "scene", 1, "terrain", captured, cancelled).ok(), "reject cancelled commit")
	check(codec.encode(document).text == saved_text, "failure and cancellation preserve document")
	report.transactions = {"outcome": "checked", "failed_job": failed.metrics(), "cancelled_job": cancelled.metrics(),
		"failed_allocator_delta_bytes": failed_delta, "before_cancel_allocator_delta_bytes": before_cancel_delta,
		"after_cancel_allocator_delta_bytes": after_cancel_delta}


func _check_settings(base: Dictionary) -> void:
	var original := Job.new(Job.VERSION, base, "terrain-color")
	original.advance(1000)
	for key: String in ["preset", "seed", "relief", "scale", "detail", "grid", "size"]:
		var options := base.duplicate()
		var values := {"preset": "river", "seed": 0, "relief": 1.5, "scale": 0.55, "detail": 1.0, "grid": 18, "size": 48}
		options[key] = values[key]
		var job := Job.new(Job.VERSION, options, "terrain-color")
		var repeat := Job.new(Job.VERSION, options, "terrain-color")
		job.advance(1000)
		repeat.advance(1000)
		check(job.geometry() == repeat.geometry() and job.geometry().patches != original.geometry().patches, "deterministic setting " + key)
	for pair: Array in [["seed", -1], ["seed", 3.5], ["seed", 4294967296], ["relief", NAN],
			["scale", INF], ["preset", "unknown"], ["grid", 10000], ["size", "384"]]:
		var options := base.duplicate()
		options[pair[0]] = pair[1]
		var job := Job.new(Job.VERSION, options, "terrain-color")
		check(job.status() == Job.Status.FAILED and job.metrics().peak_numeric_bytes == 0, "invalid " + str(pair))
	report.settings = "all seven settings and invalid ranges checked"


func _document(geometry: Dictionary) -> Dictionary:
	return {"format": "bezier-document", "version": 1, "scene": {
		"id": "scene", "revision": 1, "coordinateSystem": "rh-y-up-xz", "metersPerUnit": 1,
		"dependencies": [], "layers": [{"id": "landscape", "name": "Landscape", "enabled": true}],
		"instances": [{"id": "placement", "objectId": "terrain", "layerId": "landscape",
			"transform": {"basis": [1,0,0,0,1,0,0,0,1], "translation": [0,0,0]}}], "water": [],
		"materials": [{"id": "terrain-color", "name": "Terrain", "baseColor": [0.3, 0.4, 0.2, 1],
			"roughness": 1, "metallic": 0}],
		"objects": [{"id": "terrain", "name": "Terrain", "geometry": geometry}],
	}}


func _check_large_roundtrip(geometry: Dictionary) -> void:
	var codec := Contract.new()
	var started: int = Time.get_ticks_usec()
	var runtime := codec.to_runtime(_document(geometry))
	var encoded := codec.encode(runtime.data)
	var decoded := codec.decode(encoded.text.to_utf8_buffer())
	check(runtime.ok() and encoded.ok() and decoded.ok(), "maximum grid runtime round trip")
	if decoded.ok():
		check(_same_authored_geometry(decoded.data.scene.objects[0].geometry, geometry), "maximum grid exact controls")
	report.large_roundtrip = {"encoded_bytes": encoded.text.to_utf8_buffer().size(),
		"elapsed_usec": Time.get_ticks_usec() - started}


func _same_authored_geometry(a: Dictionary, b: Dictionary) -> bool:
	for key: String in ["kind", "origin", "patchSize", "columns", "rows", "materialId", "generator"]:
		if not _same_json_value(a[key], b[key]):
			return false
	if a.patches.size() != b.patches.size():
		return false
	for i in a.patches.size():
		if a.patches[i].id != b.patches[i].id:
			return false
		for j in 16:
			if a.patches[i].heights[j] != b.patches[i].heights[j]:
				return false
	return true


func _same_json_value(a: Variant, b: Variant) -> bool:
	if a is Dictionary and b is Dictionary:
		if a.size() != b.size():
			return false
		for key: String in a:
			if not b.has(key) or not _same_json_value(a[key], b[key]):
				return false
		return true
	return a == b
