extends SceneTree
## Document, portable runtime import and graphical round-trip proof.
const Document = preload("res://document/document.gd")
const Codec = preload("res://addons/bezier_splatting/contract/asset_contract.gd")
const Preview = preload("res://addons/bezier_splatting/preview/terrain.gd")
const Scene = preload("res://addons/bezier_splatting/preview/terrain.tscn")
const Reference = preload("res://addons/bezier_splatting/preview/world_explorer.gd")
var failures: Array[String] = []
var report: Dictionary = {"checks":[]}
var output: String
var sample: String

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	output = args[0]
	sample = args[1]
	assert(DirAccess.make_dir_recursive_absolute(output)==OK)
	var codec := Codec.new()
	var doc := Document.new()
	var source := codec.read_file("res://addons/bezier_splatting/preview/fixtures/original-basin.json")
	var original := BezierSceneComposition.reference_document(source.data,"basin")
	_check(doc.load_data(original)==OK,"load source reference")
	var saved := output.path_join("original.document.json")
	_check(doc.save(saved)==OK and not doc.dirty(),"new atomic save")
	var initial := doc.snapshot()
	var geometry: Dictionary = initial.scene.objects[0].geometry.duplicate(true)
	var material: Dictionary = initial.scene.materials[0].duplicate(true)
	var effect: Dictionary = initial.scene.effects[0].duplicate(true)
	var light: Dictionary = initial.scene.lights[0].duplicate(true)
	material.roughness = 0.31
	effect.strength = 0.38
	light.energy = 0.64
	_check(doc.begin()==OK and doc.put("materials",material)==OK and doc.put("effects",effect)==OK and doc.put("lights",light)==OK,"group independent edits")
	_check(doc.commit()==OK and doc.dirty(),"commit one semantic revision")
	var edited := doc.snapshot()
	_check(edited.scene.objects[0].geometry==geometry and edited.scene.revision==1,"geometry unaffected by material/light/effect edit")
	doc.undo()
	_check(doc.snapshot()==initial and not doc.dirty(),"undo exact saved state")
	doc.redo()
	_check(doc.snapshot()==edited and doc.dirty(),"redo grouped state")
	var object: Dictionary = edited.scene.objects[0].duplicate(true)
	object.geometry.patches[0].heights[5] += 0.125
	_check(doc.begin()==OK and doc.put("objects",object)==OK and doc.commit()==OK,"geometry command")
	_check(doc.snapshot().scene.effects==edited.scene.effects and doc.snapshot().scene.materials==edited.scene.materials,"geometry edit preserves settings")
	var geometry_doc := Document.new()
	var geometry_path := output.path_join("geometry.document.json")
	var geometry_runtime := output.path_join("geometry.runtime.json")
	_check(geometry_doc.load_data(doc.snapshot())==OK and geometry_doc.save(geometry_path)==OK
		and geometry_doc.open(geometry_path)==OK and geometry_doc.export_runtime(geometry_runtime)==OK,
		"geometry edit saves, reopens and exports")
	var imported := BezierTerrainImport.read_file(geometry_runtime)
	_check(imported.ok() and imported.asset.patch_heights(0)[5]==object.geometry.patches[0].heights[5],
		"ordinary Godot importer preserves edited binary64 coefficient")
	var changed_file := FileAccess.open(geometry_path,FileAccess.WRITE)
	changed_file.store_string("externally changed")
	changed_file.close()
	_check(geometry_doc.save(geometry_path)==ERR_BUSY and FileAccess.get_file_as_string(geometry_path)=="externally changed",
		"save refuses externally changed document")
	doc.undo()
	_check(doc.snapshot()==edited,"undo restores exact controls")
	_check(doc.begin()==OK and doc.remove("lights","sun")==OK and doc.commit()!=OK and doc.snapshot()==edited,"dangling references rejected atomically")
	_check(doc.begin()==OK and doc.put("materials",{"id":"invalid"})==OK and doc.commit()!=OK,"malformed command rejected")
	_check(doc.begin()==OK and doc.put("objects",object)==OK,"begin canceled stroke")
	doc.cancel()
	_check(doc.snapshot()==edited,"cancel preserves history")
	var seam: Dictionary = edited.scene.objects[0].duplicate(true)
	seam.geometry.patches[0].heights[3] += 1.0
	_check(doc.begin()==OK and doc.put("objects",seam)==OK and doc.commit()!=OK,"shared boundary constraint rejects an isolated edge edit")
	var previous_hash := FileAccess.get_sha256(saved)
	var pending := FileAccess.open(saved+".pending",FileAccess.WRITE)
	pending.store_string(codec.encode(edited).text)
	pending.close()
	_check(doc.save(saved,true)==ERR_BUSY and FileAccess.get_sha256(saved)==previous_hash,"interrupted write preserves destination")
	_check(doc.save(output.path_join("missing/scene.json"))!=OK and doc.snapshot()==edited,"IO failure preserves document")
	var autosave := output.path_join("autosave.json")
	_check(doc.autosave(autosave)==OK and doc.dirty(),"autosave keeps edited revision dirty")
	var recovered := Document.new()
	_check(recovered.recover(saved+".pending")==OK and recovered.dirty() and recovered.snapshot()==edited,"recover pending document")
	_check(recovered.recover(autosave)==OK and recovered.snapshot()==edited,"recover autosave")
	var bad := output.path_join("bad.json")
	var file := FileAccess.open(bad,FileAccess.WRITE)
	file.store_string("{broken")
	file.close()
	_check(recovered.open(bad)!=OK and recovered.snapshot()==edited,"invalid file preserves active document")
	var runtime := output.path_join("edited.runtime.json")
	_check(doc.export_runtime(runtime)==OK,"runtime export")
	var loaded := codec.read_file(runtime)
	_check(loaded.ok() and loaded.data.scene==edited.scene and not loaded.data.has("editor"),"runtime excludes editor history")
	_check(BezierTerrainImport.read_file(runtime).ok(),"ordinary terrain importer")
	_terrain_transactions(codec, original)
	_c1_transactions(codec, original)
	await _pending_commands(original)
	_test_tagged(codec)
	for id: String in ["basin","lake"]:
		await _reference(id)
	report.failures = failures
	var result := FileAccess.open(output.path_join("report.json"),FileAccess.WRITE)
	result.store_string(JSON.stringify(report,"\t"))
	result.close()
	print("PASS document transactions, IO, tagged resources and composition" if failures.is_empty() else str(failures))
	quit(0 if failures.is_empty() else 1)

func _terrain_transactions(codec: Codec, original: Dictionary) -> void:
	var local := Document.new()
	var full := Document.new()
	_check(local.load_data(original) == OK and full.load_data(original) == OK, "load paired terrain documents")
	var placement: String = original.scene.instances[0].id
	var asset := BezierTerrainImport.from_data(original).asset
	var edit: Dictionary[int, float] = {15: 0.12345678901234567, 33: -0.2, 416: 0.11}
	var changes := BezierHeightfieldEdits.solve(asset, "c0", edit).changes
	var object: Dictionary = full.snapshot().scene.objects[0]
	for record: Dictionary in object.geometry.patches:
		if changes.has(record.id):
			record.heights = Array(changes[record.id])
	object.geometry.erase("generator")
	_check(full.begin() == OK and full.put("objects", object) == OK and full.commit() == OK,
		"full grouped validation accepts corner and nonlocal edits")
	_check(local.commit_terrain(placement, local.revision(), changes) == OK, "local validation accepts same edits")
	var expected := codec.encode(full.snapshot())
	var actual := codec.encode(local.snapshot())
	_check(actual.ok() and actual.text == expected.text
		and local.history_metrics().current_bytes == actual.text.to_utf8_buffer().size(),
		"local and full path canonical bytes and exact history size agree")
	var committed := local.snapshot()
	var stamp := local.state_token()
	var copy := local.terrain_history_step(false, placement)
	var copy_id: String = copy.keys()[0]
	var copy_heights := copy[copy_id]
	copy_heights[0] = 123.0
	copy.clear()
	_check(local.terrain_history_step(false, placement)[copy_id][0] != 123.0, "history transition is isolated")
	_check(local.commit_terrain(placement, local.revision(), changes) == OK and local.state_token() == stamp,
		"coefficient no-op has no revision or publication")
	var id := asset.patch_id(0)
	var bad: Dictionary[String, PackedFloat64Array] = {}
	bad[id] = asset.patch_heights(0)
	bad[id][3] += 0.5
	_check(local.commit_terrain(placement, local.revision(), bad) == ERR_INVALID_DATA,
		"isolated seam change rejected by local validation")
	bad[id][3] = NAN
	_check(local.commit_terrain(placement, local.revision(), bad) == ERR_INVALID_DATA,
		"nonfinite control rejected")
	bad = {"missing": PackedFloat64Array()}
	_check(local.commit_terrain(placement, local.revision(), bad) == ERR_INVALID_DATA
		and local.commit_terrain(placement, local.revision() - 1, changes) == ERR_BUSY and local.snapshot() == committed,
		"bad IDs and stale revisions leave exact history")
	local.undo()
	_check(not local.dirty() and local.snapshot().scene.revision == 0, "terrain undo restores saved identity")
	local.redo()
	_check(local.snapshot() == committed and local.dirty(), "terrain redo restores canonical data")
	var path := output.path_join("local-terrain.document.json")
	_check(local.save(path) == OK and FileAccess.get_file_as_string(path) == expected.text, "on-disk canonical bytes match")
	local.undo()
	_check(local.dirty() and local.can_redo(), "undo away from saved revision is dirty")
	var branch: Dictionary[String, PackedFloat64Array] = {}
	branch[id] = asset.patch_heights(0)
	branch[id][5] += 0.1
	_check(local.commit_terrain(placement, local.revision(), branch) == OK and not local.can_redo()
		and local.revision() == 2 and local.dirty(), "new edit after undo branches monotonically")
	for i in 36:
		var values := branch[id]
		values[5] += 0.01
		branch[id] = values
		_check(local.commit_terrain(placement, local.revision(), branch) == OK, "bounded history edit")
	_check(local.history_metrics().revisions == Document.MAX_HISTORY
		and local.history_metrics().encoded_bytes <= Document.MAX_HISTORY_BYTES, "history retains documented bounds")

func _pending_commands(original: Dictionary) -> void:
	var document := Document.new()
	_check(document.load_data(original) == OK, "pending fixture loads")
	var before := document.snapshot()
	var changed: Dictionary = before.scene.lights[0].duplicate()
	changed.energy = 0.5
	_check(document.begin() == OK and document.put("lights", changed) == OK and document.start_commit() == OK,
		"start a detached full transaction")
	_check(document.snapshot() == before and document.begin() == ERR_BUSY
		and document.load_data(original) == ERR_BUSY and document.autosave(output.path_join("blocked.json")) == ERR_BUSY,
		"pending edits exclude replacement, other transactions and persistence")
	document.discard_pending_commit()
	_check(await _finish_commit(document) == ERR_SKIP and document.snapshot() == before and not document.dirty(),
		"discarded worker cannot publish")
	_check(document.begin() == OK and document.put("lights", changed) == OK and document.start_commit() == OK,
		"begin after discarded worker retires")
	_check(await _finish_commit(document) == OK and document.revision() == 1 and document.can_undo()
		and document.snapshot().scene.lights[0].energy == 0.5, "worker publishes exactly one accepted revision")
	var accepted := document.snapshot()
	_check(document.begin() == OK and document.remove("lights", "sun") == OK and document.start_commit() == OK,
		"detached full validator receives invalid references")
	_check(await _finish_commit(document) == ERR_INVALID_DATA and document.snapshot() == accepted,
		"invalid worker result cannot publish")
	var path := output.path_join("background.document.json")
	_check(document.start_write("save", path) == OK and document.begin() == ERR_BUSY
		and document.start_write("export", path) == ERR_BUSY, "file writes own one accepted revision")
	_check(await _finish_write(document) == OK and not document.dirty()
		and document.path == path, "background save updates baseline after publication")
	var external := FileAccess.open(path, FileAccess.WRITE)
	external.store_string("outside edit")
	external.close()
	_check(document.start_write("save", path) == OK and await _finish_write(document) == ERR_BUSY
		and FileAccess.get_file_as_string(path) == "outside edit", "background write preserves external file conflict")
	var runtime := output.path_join("background.runtime.json")
	_check(document.start_write("export", runtime) == OK and await _finish_write(document) == OK
		and BezierTerrainImport.read_file(runtime).ok(), "background export remains portable")

func _c1_transactions(codec: Codec, original: Dictionary) -> void:
	var data := original.duplicate(true)
	var object: Dictionary = data.scene.objects[0]
	var flat: Array[float] = []
	flat.resize(16)
	for row: Dictionary in object.geometry.patches:
		row.heights = flat.duplicate()
	object.geometry["continuity"] = "c1"
	var document := Document.new()
	_check(document.load_data(data) == OK, "load C1 coefficient fixture")
	var asset := BezierTerrainImport.from_data(data).asset
	var requests: Dictionary[int, float] = {15: 0.1, 10: -0.012345678912345678, 0: 0.05}
	var changes := BezierHeightfieldEdits.solve(asset, "c1", requests).changes
	var before_grid := asset.create_evaluator()
	var edited_asset := asset.with_patch_edits(changes)
	var after_grid := edited_asset.create_evaluator()
	_check(before_grid.patch_at(0) != after_grid.patch_at(0)
		and before_grid.patch_at(35) == after_grid.patch_at(35)
		and before_grid.patch_at(0).height(0.0, 0.0) == 0.0
		and after_grid.patch_at(0).height(0.0, 0.0) == 0.05
		and after_grid.bounds() == edited_asset.bounds_in_source_units(),
		"edited evaluator retains untouched analytic patches and advances the hull")
	var expected := document.snapshot()
	expected.scene.revision = 1
	for row: Dictionary in expected.scene.objects[0].geometry.patches:
		if changes.has(row.id):
			row.heights = Array(changes[row.id])
	expected.scene.objects[0].geometry.erase("generator")
	var full := codec.encode(expected)
	_check(full.ok() and document.commit_terrain(data.scene.instances[0].id, 0, changes) == OK
		and codec.encode(document.snapshot()).text == full.text, "C1 overlap matches the full codec at binary64 precision")
	var invalid: Dictionary[String, PackedFloat64Array] = {}
	invalid[asset.patch_id(0)] = PackedFloat64Array(document.snapshot().scene.objects[0].geometry.patches[0].heights)
	var first := invalid[asset.patch_id(0)]
	first[14] += 0.05
	invalid[asset.patch_id(0)] = first
	_check(document.commit_terrain(data.scene.instances[0].id, 1, invalid) == ERR_INVALID_DATA,
		"C1 inner-row edits reject isolated tangent changes")
	data.scene.instances[0].transform.basis = [1,0,0,0,2,0,0,0,1]
	var transform_document := Document.new()
	_check(transform_document.load_data(data) == OK, "load stretched dry bounds fixture")
	first = asset.patch_heights(0)
	first[0] = 900000.0
	invalid[asset.patch_id(0)] = first
	_check(transform_document.commit_terrain(data.scene.instances[0].id, 0, invalid) == ERR_INVALID_DATA,
		"local coefficients that overflow placed hull are rejected")

func _finish_commit(document: Document) -> Error:
	var result := document.poll_commit()
	while result == ERR_BUSY:
		await process_frame
		result = document.poll_commit()
	return result

func _finish_write(document: Document) -> Error:
	while document.write_pending():
		var result := document.poll_write()
		if not document.write_pending():
			return result
		await process_frame
	return ERR_BUG

func _test_tagged(codec: Codec) -> void:
	var parsed := codec.read_file(sample)
	_check(parsed.ok(),"read mixed tagged fixture")
	var mixed := parsed.data
	# Supply the declared texture; derived cache files are advisory.
	var root_path := output.path_join("mixed")
	DirAccess.make_dir_recursive_absolute(root_path.path_join("textures"))
	var texture := Image.create_empty(8,8,false,Image.FORMAT_RGBA8)
	texture.fill(Color.RED)
	texture.save_png(root_path.path_join("textures/stone.png"))
	var doc := Document.new()
	var path := root_path.path_join("mixed.document.json")
	_check(doc.load_data(mixed,path)==OK,"load mixed XYZ and scalar document")
	var before := doc.snapshot()
	var material: Dictionary = BezierSceneComposition.find(before.scene.materials,"stone").duplicate(true)
	material.roughness = 0.4
	var copy := material.duplicate(true)
	copy.id = "independent-stone"
	var instance: Dictionary = before.scene.instances[0].duplicate(true)
	instance["materialOverrideId"] = copy.id
	_check(doc.begin()==OK and doc.put("materials",material)==OK and doc.put("materials",copy)==OK and doc.put("instances",instance)==OK and doc.commit()==OK,"linked resource and explicit instance override")
	var updated := doc.snapshot()
	_check(updated.scene.objects==before.scene.objects,"tagged geometry and control ownership preserved")
	doc.undo()
	_check(doc.snapshot()==before,"exact reference graph undo")
	doc.redo()
	_check(doc.snapshot()==updated,"exact reference graph redo")
	_check(doc.save(path)==OK and doc.export_runtime(root_path.path_join("mixed.runtime.json"))==OK,"save mixed and runtime")
	var other := output.path_join("copied")
	DirAccess.make_dir_recursive_absolute(other)
	_check(doc.export_runtime(other.path_join("mixed.runtime.json"))==OK and FileAccess.get_sha256(other.path_join("textures/stone.png"))==FileAccess.get_sha256(root_path.path_join("textures/stone.png")),"export copies relative texture bytes")
	var reopened := Document.new()
	_check(reopened.open(path)==OK and reopened.snapshot()==updated,"reopen mixed document")
	DirAccess.remove_absolute(root_path.path_join("textures/stone.png"))
	_check(reopened.open(path)!=OK and reopened.snapshot()==updated,"missing texture preserves active document")
	_check(doc.save(path,true)!=OK,"missing texture prevents overwrite")

func _reference(id: String) -> void:
	var view := SubViewport.new()
	view.own_world_3d = true
	view.size = Vector2i(480,320)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var scene := Scene.instantiate() as Preview
	view.add_child(scene)
	_check(scene.open_builtin(id)==OK,"open built-in "+id)
	var phase := 1.25 if id=="basin" else 2.5
	scene.water.animated = false
	scene.water.wave_time = phase
	await _frames()
	var graphical := DisplayServer.get_name()!="headless"
	var before_image: Image
	if graphical:
		before_image = view.get_texture().get_image()
		before_image.save_png(output.path_join(id+"-before.png"))
	var doc := Document.new()
	var initial := scene.authored_document
	_check(doc.load_data(initial)==OK,"load reference composition "+id)
	var path := output.path_join(id+".document.json")
	var export_path := output.path_join(id+".runtime.json")
	_check(doc.save(path)==OK and doc.open(path)==OK and doc.export_runtime(export_path)==OK,"save reopen export "+id)
	_check(Codec.new().encode(doc.snapshot()).text==Codec.new().encode(initial).text,"exact reference values "+id)
	var parsed := Codec.new().read_file(export_path)
	_check(parsed.ok() and scene.install_composition(parsed.data,output)==OK,"install exported native composition "+id)
	scene.water.wave_time = phase
	await _frames()
	if graphical:
		var after_image := view.get_texture().get_image()
		after_image.save_png(output.path_join(id+"-after.png"))
		var a := before_image.get_data()
		var b := after_image.get_data()
		var changed := 0
		var total := 0
		var maximum := 0
		for i in a.size():
			var delta := absi(a[i]-b[i])
			total += delta
			changed += int(delta>0)
			maximum = maxi(maximum,delta)
		report[id] = {"changed_channels":changed,"max_channel_error":maximum,"mean_channel_error":float(total)/a.size(),"framebuffer":[480,320]}
		# On the measured Mobile Vulkan adapter the two source scenes reproducibly
		# differ in at most seven channels by at most two 8-bit codes after rebinding.
		# Compatibility and Forward+ retain the exact zero-difference requirement.
		var mobile_rounding := RenderingServer.get_current_rendering_method()=="mobile" and maximum<=2 and changed<=8
		_check(total==0 or mobile_rounding,"native reference round trip "+id)
	if id=="basin":
		await _resource_edits(doc,scene)
	view.free()
	await _frames()

func _resource_edits(doc: Document, scene: Preview) -> void:
	var before := doc.snapshot()
	var image := Image.create_empty(8,8,false,Image.FORMAT_RGBA8)
	image.fill(Color(0.25,0.6,0.9))
	image.save_png(output.path_join("swatch.png"))
	var material: Dictionary = before.scene.materials[0].duplicate(true)
	material.id = "independent-terrain"
	material.palette = "standard"
	material["baseColorTextureId"] = "swatch"
	material["terrainMaterial"] = {"overlays":[{"materialId":"terrain-color","paintChannel":"r"}],"paintTextureId":"swatch"}
	var instance: Dictionary = before.scene.instances[0].duplicate(true)
	instance["materialOverrideId"] = material.id
	var effect: Dictionary = before.scene.effects[0].duplicate(true)
	effect.strength = 0.4
	effect.reflection = false
	var light: Dictionary = before.scene.lights[0].duplicate(true)
	light.energy = 0.5
	var environment: Dictionary = before.scene.environment.duplicate(true)
	environment.ambientEnergy = 0.25
	_check(doc.begin()==OK and doc.put("dependencies",{"id":"swatch","kind":"texture","path":"swatch.png"})==OK
		and doc.put("materials",material)==OK and doc.put("instances",instance)==OK
		and doc.put("effects",effect)==OK and doc.put("lights",light)==OK and doc.set_environment(environment)==OK
		and doc.commit()==OK,"resource override command")
	var edited := doc.snapshot()
	_check(edited.scene.objects==before.scene.objects,"resource override leaves geometry unchanged")
	_check(scene.install_composition(edited,output)==OK,"live runtime resolves edited resources")
	await _frames()
	_check(scene.terrain.asset.metadata().materialId==material.id and scene.terrain.texture_bindings.has("swatch")
		and is_equal_approx(scene.projector.strength,0.4) and not scene.water.reflection_enabled
		and is_equal_approx(scene.sun.light_energy,0.5) and is_equal_approx(scene.world.environment.ambient_light_energy,0.25),
		"material override, texture, mask, environment, light and effect applied")
	doc.undo()
	_check(doc.snapshot()==before and scene.install_composition(doc.snapshot(),output)==OK,"restore runtime after undo")
	_check(scene.water.reflection_enabled and is_equal_approx(scene.projector.strength,0.85),"undo restores independent effect settings")

func _frames() -> void:
	for i in 8:
		await process_frame
		if DisplayServer.get_name()!="headless":
			await RenderingServer.frame_post_draw

func _check(condition: bool, description: String) -> void:
	report.checks.append({"name":description,"passed":condition})
	if not condition:
		failures.append(description)
		printerr(description)
