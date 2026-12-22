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
	_test_tagged(codec)
	for id: String in ["basin","lake"]:
		await _reference(id)
	report.failures = failures
	var result := FileAccess.open(output.path_join("report.json"),FileAccess.WRITE)
	result.store_string(JSON.stringify(report,"\t"))
	result.close()
	print("PASS document transactions, IO, tagged resources and composition" if failures.is_empty() else str(failures))
	quit(0 if failures.is_empty() else 1)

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
