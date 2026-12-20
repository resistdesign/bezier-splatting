extends RefCounted
## Bounded strict JSON input. Reject duplicate keys before they can replace data.

const Decimal = preload("res://addons/bezier_splatting/contract/decimal_number.gd")
const MAX_BYTES: int = 16 * 1024 * 1024
const MAX_DEPTH: int = 32
const MAX_VALUES: int = 1_000_000
const MAX_TOKEN: int = 128
const MAX_STRING: int = 8192
const STRING_PATTERN: String = "\\G\"(?:[^\"\\\\\\x00-\\x1f]|\\\\(?:[\"\\\\/bfnrt]|u[0-9a-fA-F]{4}))*+\""
const NUMBER_PATTERN: String = "\\G-?(?:0|[1-9][0-9]*)(?:\\.[0-9]+)?(?:[eE][+-]?[0-9]+)?"

var error: String
var _text: String
var _position: int
var _count: int
var _decimal := Decimal.new()
var _strings := RegEx.create_from_string(STRING_PATTERN)
var _numbers := RegEx.create_from_string(NUMBER_PATTERN)


func read(bytes: PackedByteArray) -> Variant:
	error = ""
	_position = 0
	_count = 0
	if bytes.size() > MAX_BYTES:
		error = "Input exceeds the 16 MiB JSON limit."
		return null
	if bytes.has(0):
		error = "JSON cannot contain a raw NUL byte."
		return null
	# String's UTF-8 decoder can replace invalid input. Compare bytes before use.
	_text = bytes.get_string_from_utf8()
	if _text.to_utf8_buffer() != bytes:
		error = "Expected valid UTF-8 JSON without a byte order mark."
		return null
	var value: Variant = _value(0)
	_skip_space()
	if error.is_empty() and _position != _text.length():
		_fail("Unexpected trailing content")
	_text = ""
	return value if error.is_empty() else null


func _value(depth: int) -> Variant:
	if depth > MAX_DEPTH or _count >= MAX_VALUES:
		_fail("JSON nesting or value-count limit exceeded")
		return null
	_count += 1
	_skip_space()
	match _current():
		123: return _object(depth)
		91: return _array(depth)
		34: return _string()
		116:
			if _consume("true"):
				return true
		102:
			if _consume("false"):
				return false
		110:
			if _consume("null"):
				return null
		45, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57:
			var token: RegExMatch = _numbers.search(_text, _position)
			if token != null and token.get_end() - _position <= MAX_TOKEN:
				var number: float = _decimal.decode(token.get_string())
				if is_finite(number):
					_position = token.get_end()
					return number
			_fail("Expected a finite binary64 number within the numeric token limit")
			return null
	_fail("Expected a JSON value")
	return null


func _object(depth: int) -> Dictionary:
	var result: Dictionary = {}
	_position += 1
	_skip_space()
	if _eat(125):
		return result
	while error.is_empty():
		var key: String = _string()
		if not error.is_empty():
			break
		if result.has(key):
			_fail("Duplicate object key " + JSON.stringify(key))
			break
		_skip_space()
		if not _eat(58):
			_fail("Expected ':' after the object key")
			break
		result[key] = _value(depth + 1)
		_skip_space()
		if _eat(125):
			break
		if not _eat(44):
			_fail("Expected ',' or '}'")
			break
		_skip_space()
	return result


func _array(depth: int) -> Array:
	var result: Array = []
	_position += 1
	_skip_space()
	if _eat(93):
		return result
	while error.is_empty():
		result.append(_value(depth + 1))
		_skip_space()
		if _eat(93):
			break
		if not _eat(44):
			_fail("Expected ',' or ']'")
			break
	return result


func _string() -> String:
	var token: RegExMatch = _strings.search(_text, _position)
	if token == null or token.get_end() - _position > MAX_STRING:
		_fail("Expected a valid quoted JSON string within the string limit")
		return ""
	var raw: String = token.get_string()
	_position = token.get_end()
	if not raw.contains("\\"):
		return raw.substr(1, raw.length() - 2)
	# Validate the original escapes before Godot can normalize ill-formed pairs.
	var escape: int = raw.find("\\")
	while escape >= 0:
		if raw[escape + 1] == "u":
			var unit: int = raw.substr(escape + 2, 4).hex_to_int()
			if unit == 0 or (unit >= 0xDC00 and unit <= 0xDFFF):
				_fail("Invalid Unicode scalar escape")
				return ""
			if unit >= 0xD800 and unit <= 0xDBFF:
				var low: int = raw.substr(escape + 8, 4).hex_to_int()
				if raw.substr(escape + 6, 2) != "\\u" or low < 0xDC00 or low > 0xDFFF:
					_fail("Expected a low surrogate after the high surrogate")
					return ""
				escape += 6
			escape += 6
		else:
			escape += 2
		escape = raw.find("\\", escape)
	var decoded: Variant = JSON.parse_string(raw)
	if decoded is String:
		return decoded
	_fail("Invalid JSON string escape")
	return ""


func _skip_space() -> void:
	while _current() in [9, 10, 13, 32]:
		_position += 1


func _current() -> int:
	return _text.unicode_at(_position) if _position < _text.length() else -1


func _eat(character: int) -> bool:
	if _current() != character:
		return false
	_position += 1
	return true


func _consume(literal: String) -> bool:
	if _text.substr(_position, literal.length()) != literal:
		return false
	_position += literal.length()
	return true


func _fail(message: String) -> void:
	if error.is_empty():
		error = "%s at line %d, character %d." % [message, _text.left(_position).count("\n") + 1, _position + 1]
