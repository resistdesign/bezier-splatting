extends RefCounted
## Implements the vocabulary used by the checked-in Draft 2020-12 asset schema.
## Dispatch explicitly on the two discriminators so errors retain their field path.

const SCHEMA: String = "res://addons/bezier_splatting/contract/bezier-assets-v1.schema.json"

var path: String
var message: String
var _patterns: Dictionary[String, RegEx] = {}
var _definitions: Dictionary
var _root: Dictionary


func check(value: Variant) -> bool:
	path = ""
	message = ""
	if _root.is_empty():
		var loaded: Variant = JSON.parse_string(FileAccess.get_file_as_string(SCHEMA))
		if not loaded is Dictionary or not loaded.get("$defs") is Dictionary:
			return _reject("", "The installed asset schema could not be loaded. Include the schema JSON in the export.")
		_root = loaded
		_definitions = _root["$defs"]
	return _matches(value, _root, "")


func _matches(value: Variant, rule: Dictionary, at: String) -> bool:
	if rule.has("$ref"):
		return _matches(value, _reference(rule), at)
	if rule.has("oneOf"):
		if not value is Dictionary:
			return _reject(at, "Expected a tagged object.")
		var field: String = "format" if at.is_empty() else "kind"
		for option: Dictionary in rule["oneOf"]:
			var branch: Dictionary = _reference(option)
			if value.get(field) == branch["properties"][field]["const"]:
				return _matches(value, branch, at)
		return _reject(at + "/" + field, "Unknown or missing tag: " + str(value.get(field)))
	if rule.has("const") and value != rule["const"]:
		return _reject(at, "Expected " + JSON.stringify(rule["const"]) + ".")
	if rule.has("enum") and not value in rule["enum"]:
		return _reject(at, "Expected one of " + JSON.stringify(rule["enum"]) + ".")
	match rule.get("type", ""):
		"object": return _object(value, rule, at)
		"array": return _array(value, rule, at)
		"string": return _string(value, rule, at)
		"number", "integer": return _number(value, rule, at)
		"boolean":
			if not value is bool:
				return _reject(at, "Expected a boolean.")
	return true


func _object(value: Variant, rule: Dictionary, at: String) -> bool:
	if not value is Dictionary:
		return _reject(at, "Expected an object.")
	var properties: Dictionary = rule["properties"]
	for field: String in rule["required"]:
		if not value.has(field):
			return _reject(at + "/" + field, "Required field is missing.")
	for field: Variant in value:
		if not field is String:
			return _reject(at, "Object keys must be strings.")
		var child: String = at + "/" + field.replace("~", "~0").replace("/", "~1")
		if not properties.has(field):
			return _reject(child, "Field is not defined in this version.")
		if not _matches(value[field], properties[field], child):
			return false
	return true


func _array(value: Variant, rule: Dictionary, at: String) -> bool:
	if not value is Array or value.size() < rule["minItems"] or value.size() > rule["maxItems"]:
		return _reject(at, "Expected an array of %d–%d items." % [rule["minItems"], rule["maxItems"]])
	var item_rule: Dictionary = rule["items"]
	for i in value.size():
		if not _matches(value[i], item_rule, at + "/" + str(i)):
			return false
	return true


func _string(value: Variant, rule: Dictionary, at: String) -> bool:
	if not value is String or value.length() < int(rule.get("minLength", 0)) or value.length() > int(rule["maxLength"]):
		return _reject(at, "Expected a string of %d–%d characters." % [rule.get("minLength", 0), rule["maxLength"]])
	if rule.has("pattern"):
		var pattern: String = rule["pattern"]
		if not _patterns.has(pattern):
			_patterns[pattern] = RegEx.create_from_string(pattern)
		var found: RegExMatch = _patterns[pattern].search(value)
		if found == null or found.get_end() != value.length():
			return _reject(at, "String does not match the portable ID or path syntax.")
	return true


func _number(value: Variant, rule: Dictionary, at: String) -> bool:
	if not (value is float or value is int) or not is_finite(float(value)):
		return _reject(at, "Expected a finite number.")
	if rule["type"] == "integer" and floor(float(value)) != float(value):
		return _reject(at, "Expected an integer.")
	if rule.has("exclusiveMinimum") and value <= rule["exclusiveMinimum"]:
		return _reject(at, "Expected a number greater than %s." % rule["exclusiveMinimum"])
	if (rule.has("minimum") and value < rule["minimum"]) or value > rule["maximum"]:
		return _reject(at, "Expected a number within the schema bounds.")
	return true


func _reference(rule: Dictionary) -> Dictionary:
	var reference: String = rule["$ref"]
	return _definitions[reference.trim_prefix("#/$defs/")]


func _reject(at: String, reason: String) -> bool:
	path = at
	message = reason
	return false
