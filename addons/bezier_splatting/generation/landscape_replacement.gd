extends RefCounted
## Build a validated replacement candidate after explicit user authorization.
## The caller owns the document, save/undo, and scene revision at installation.

const Contract = preload("res://addons/bezier_splatting/contract/asset_contract.gd")
const Job = preload("res://addons/bezier_splatting/generation/landscape_job.gd")


static func prepare(document: Dictionary, scene_id: String, revision: int, object_id: String,
		expected_geometry: Dictionary, job: Job) -> Contract.Result:
	var codec := Contract.new()
	var checked := codec.validate(document)
	if not checked.ok():
		return checked
	if document.format != "bezier-document":
		return _reject("Expected an editable document.")
	var scene: Dictionary = document.scene
	if scene.id != scene_id or scene.revision != revision or revision >= 9007199254740991:
		return _reject("Scene identity or revision changed, or revision is exhausted.")
	if job == null or job.status() != Job.Status.COMPLETE:
		return _reject("A completed landscape preview is required.")
	for i in scene.objects.size():
		var object: Dictionary = scene.objects[i]
		if object.id != object_id:
			continue
		var previous: Dictionary = object.geometry
		if previous.kind != "heightfield" or previous != expected_geometry:
			return _reject("Terrain changed since the replacement was authorized.")
		var replacement := job.geometry()
		replacement.materialId = previous.materialId
		if previous.has("terrainMaterial"):
			replacement["terrainMaterial"] = previous.terrainMaterial.duplicate(true)
		if previous.has("continuity"):
			replacement["continuity"] = previous.continuity
		# Same topology retains authored patch IDs, including imported/custom IDs.
		if previous.columns == replacement.columns and previous.rows == replacement.rows:
			for index in replacement.patches.size():
				replacement.patches[index].id = previous.patches[index].id
		var candidate: Dictionary = document.duplicate(true)
		candidate.scene.objects[i].geometry = replacement
		candidate.scene.revision = revision + 1
		return codec.validate(candidate)
	return _reject("Target terrain object no longer exists.")


static func _reject(message: String) -> Contract.Result:
	var result := Contract.Result.new()
	result.code = "replacement"
	result.message = message
	return result
