class_name BezierSceneComposition
extends RefCounted
## Portable composition adapter for the currently supported single terrain preview.
const Codec = preload("res://addons/bezier_splatting/contract/asset_contract.gd")
const SkyShader = preload("res://addons/bezier_splatting/rendering/world_explorer_sky.gdshader")

static func find(rows: Array, id: String) -> Dictionary:
	for record: Dictionary in rows:
		if record.id == id:
			return record
	return {}

static func vector(value: Array) -> Vector3:
	return Vector3(value[0],value[1],value[2])

static func color(value: Array) -> Color:
	return Color(value[0],value[1],value[2],value[3] if value.size()==4 else 1.0)

static func reference_document(legacy: Dictionary, id: String) -> Dictionary:
	var parsed := Codec.new().from_legacy(legacy)
	if not parsed.ok():
		return {}
	return with_reference_settings(parsed.data,id)

static func with_reference_settings(document: Dictionary, id: String) -> Dictionary:
	var scene: Dictionary = document.scene
	scene.id = "reference-"+id
	scene.objects[0].name = "Original basin" if id=="basin" else ("Seeded lake" if id=="lake" else "Hills")
	scene.objects[0].geometry["continuity"] = "c0"
	scene.materials[0]["palette"] = "world-explorer"
	scene.materials[1].baseColor = [0.12,0.36,0.40,1.0]
	scene.materials[1].roughness = 0.25
	scene.water[0].level = 0.15
	scene.water[0].waveAmplitude = 1.0
	scene.water[0]["enabled"] = true
	scene.water[0]["effectId"] = "water-optics"
	scene["lights"] = [reference_light()]
	scene["effects"] = [{"id":"water-optics","lightId":"sun","optics":"resolved","refraction":0.2,
		"reflection":true,"reflectionDistortion":1.0,"reflectionDistance":128.0,"reflectionFallback":[0.59,0.75,0.79],
		"viewTint":true,"absorption":[0.20,0.07,0.045],
		"projectedLight":true,"strength":0.85,"concentration":true,"depletion":true,"receiverTint":true,
		"sunlightAbsorption":[0.40,0.15,0.09],"entryShadows":true,"traceDistance":14.0,"kernel":"world-explorer"}]
	scene["environment"] = reference_environment()
	return document

static func reference_light() -> Dictionary:
	return {"id":"sun","direction":[-0.65,0.75,-0.42],"color":[1,1,1],
		"energy":0.78,"enabled":true,"shadows":true}

static func reference_environment() -> Dictionary:
	return {"sky":"world-explorer","background":[0.11,0.16,0.22],"ambientColor":[1,1,1],
		"ambientEnergy":0.40,"fogEnabled":true,"fogColor":[0.67,0.76,0.77],"fogDensity":0.0035}

static func configure_sky(environment: Environment) -> void:
	if environment.sky==null:
		var material := ShaderMaterial.new()
		material.shader = SkyShader
		var sky := Sky.new()
		sky.radiance_size = Sky.RADIANCE_SIZE_32
		sky.sky_material = material
		environment.sky = sky

static func dependency_path(directory: String, relative: String) -> String:
	if directory.is_empty():
		return ""
	var current := directory
	for segment: String in relative.split("/"):
		var parent := DirAccess.open(current)
		if parent==null or parent.is_link(segment):
			return ""
		current = current.path_join(segment)
	return current if FileAccess.file_exists(current) or ResourceLoader.exists(current,"Texture2D") else ""

## Validate the adapter's supported subset before modifying any live nodes.
static func prepare(data: Dictionary, directory: String) -> Dictionary:
	var prepared := prepare_data(data)
	if prepared.has("error"):
		return prepared
	var bindings: Dictionary[String,Texture2D] = {}
	for dependency: Dictionary in prepared.scene.dependencies:
		if dependency.kind!="texture":
			continue
		var filename := dependency_path(directory,dependency.path)
		if filename.is_empty():
			return {"error":"Missing or unsafe texture: "+dependency.path}
		var image: Image
		if filename.begins_with("res://") and ResourceLoader.exists(filename,"Texture2D"):
			image = (ResourceLoader.load(filename,"Texture2D") as Texture2D).get_image()
		else:
			image = Image.load_from_file(filename)
		if image == null or image.is_empty() or image.get_width()>1024 or image.get_height()>1024:
			return {"error":"Missing or unsupported texture: "+dependency.path}
		bindings[dependency.id] = ImageTexture.create_from_image(image)
	prepared["bindings"] = bindings
	return prepared

## Detached CPU preparation, safe for a private worker. Texture handles belong to the caller.
static func prepare_data(data: Dictionary) -> Dictionary:
	var checked := Codec.new().validate(data)
	if not checked.ok() or data.format=="bezier-terrain-v1":
		return {"error":"Invalid portable scene"}
	var scene: Dictionary = data.scene
	if scene.objects.size()!=1 or scene.objects[0].geometry.kind!="heightfield" or scene.instances.size()!=1:
		return {"error":"Preview supports one placed scalar terrain; other tagged geometry remains portable data."}
	var instance: Dictionary = scene.instances[0]
	if scene.get("lights",[]).size()>1 or scene.water.size()>1:
		return {"error":"Preview composition supports one directional light and one water body."}
	var material_id: String = instance.get("materialOverrideId",scene.objects[0].geometry.materialId)
	var material := find(scene.materials,material_id)
	if material.get("palette","standard")=="world-explorer" and (material.has("baseColorTextureId") or material.has("normalTextureId") or material.has("terrainMaterial")):
		return {"error":"World Explorer procedural palette cannot be combined with authored texture layers yet."}
	if not scene.water.is_empty():
		var water_material := find(scene.materials,scene.water[0].materialId)
		if water_material.has("baseColorTextureId") or water_material.has("normalTextureId") or water_material.has("terrainMaterial"):
			return {"error":"Water supports color and roughness; textured water materials are not implemented."}
	var copy := data.duplicate(true)
	copy.scene.objects[0].geometry.materialId = material_id
	if material.has("terrainMaterial"):
		copy.scene.objects[0].geometry["terrainMaterial"] = material.terrainMaterial
	elif instance.has("materialOverrideId"):
		copy.scene.objects[0].geometry.erase("terrainMaterial")
	var imported := BezierTerrainImport.from_data(copy)
	if not imported.ok():
		return {"error":imported.diagnostic()}
	if not scene.water.is_empty():
		var effect := find(scene.get("effects",[]),scene.water[0].get("effectId",""))
		var transform := imported.asset.geometry_to_local(instance.id)
		if effect.get("projectedLight",false) and (not transform.basis.is_conformal() or transform.basis.determinant()<=1e-9):
			return {"error":"Projected sunlight requires a positive conformal terrain placement."}
	return {"asset":imported.asset,"material":material,"scene":scene}

static func apply(prepared: Dictionary, terrain: BezierTerrain3D, water: BezierWater3D,
		projector: BezierProjectedLight3D, environment: Environment) -> Error:
	if prepared.has("error"):
		return ERR_INVALID_DATA
	var scene: Dictionary = prepared.scene
	var material: Dictionary = prepared.material
	var status := terrain.install_terrain(prepared.asset,scene.instances[0].id)
	if status!=OK:
		return status
	terrain.texture_bindings = prepared.bindings
	terrain.terrain_material = null
	var record: Dictionary = scene.water[0] if not scene.water.is_empty() else {}
	var layer := find(scene.layers,scene.instances[0].layerId)
	terrain.visible = layer.enabled
	var wet: bool = not record.is_empty() and record.get("enabled",record.has("effectId")) and layer.enabled and find(scene.layers,record.get("layerId","")).get("enabled",false)
	water.visible = wet
	projector.enabled = false
	water.reflection_enabled = false
	water.optical_sun = null
	water.optical_mode = BezierWater3D.OpticalMode.OPAQUE
	if not record.is_empty():
		status = water.install_from_terrain(terrain,record.id)
		if status!=OK:
			return status
		water.grid = Vector2i((water.extent.size/4.0).ceil()).clamp(Vector2i.ONE,Vector2i(64,64))
	if material.get("palette","standard")=="world-explorer":
		terrain.terrain_material = BezierTerrainMaterial.world_explorer(record.get("level",0.15))
	var sun := projector.sun
	var lights: Array = scene.get("lights",[reference_light()])
	if not lights.is_empty():
		var light: Dictionary = lights[0]
		var direction := vector(light.direction).normalized()
		var up := Vector3.FORWARD if absf(direction.dot(Vector3.UP))>0.999 else Vector3.UP
		sun.look_at_from_position(direction,Vector3.ZERO,up)
		sun.light_color = color(light.color)
		sun.light_energy = light.energy
		sun.visible = light.enabled
		sun.shadow_enabled = light.shadows
		terrain.cast_shadows = light.shadows
	else:
		sun.visible = false
		terrain.cast_shadows = false
	var effect := find(scene.get("effects",[]),record.get("effectId",""))
	if not effect.is_empty():
		water.optical_mode = ["opaque","direct","resolved"].find(effect.optics) as BezierWater3D.OpticalMode
		water.refraction_amount = effect.refraction
		water.reflection_enabled = effect.reflection
		water.reflection_distortion = effect.reflectionDistortion
		water.reflection_distance = effect.get("reflectionDistance",128.0)
		water.reflection_fallback = color(effect.get("reflectionFallback",[0.59,0.75,0.79]))
		water.tint_enabled = effect.viewTint
		water.absorption = vector(effect.absorption)
		water.optical_sun = sun
		projector.enabled = wet and effect.projectedLight
		projector.filter_receivers = true
		projector.strength = effect.strength
		projector.concentration = effect.concentration
		projector.depletion = effect.depletion
		projector.receiver_tint = effect.receiverTint
		projector.sunlight_absorption = vector(effect.sunlightAbsorption)
		projector.entry_shadows = effect.entryShadows
		projector.trace_distance = effect.get("traceDistance",14.0)
		projector.radial_kernel = effect.kernel=="world-explorer"
	var env: Dictionary = scene.get("environment",reference_environment())
	environment.background_mode = Environment.BG_SKY if env.sky=="world-explorer" else Environment.BG_COLOR
	if env.sky=="world-explorer":
		configure_sky(environment)
	environment.background_color = color(env.background)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = color(env.ambientColor)
	environment.ambient_light_energy = env.ambientEnergy
	environment.fog_enabled = env.fogEnabled
	environment.fog_light_color = color(env.fogColor)
	environment.fog_density = env.fogDensity
	environment.fog_sky_affect = 0.0
	return OK
