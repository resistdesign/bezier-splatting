extends RefCounted
## Decode a grammar-checked decimal to nearest IEEE-754 binary64, ties to even.
## The pinned engine's String.to_float() may truncate digits before rounding.

const POW5: Array[int] = [
	1, 5, 25, 125, 625, 3125, 15625, 78125, 390625, 1953125, 9765625, 48828125,
	244140625, 1220703125, 6103515625, 30517578125, 152587890625, 762939453125,
	3814697265625, 19073486328125, 95367431640625, 476837158203125,
	2384185791015625, 11920928955078125, 59604644775390625,
]
const RADIX: int = 1000000000
const IMPLICIT_BIT: int = 1 << 52

var _binary := PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0])


func decode(token: String) -> float:
	var negative: bool = token.begins_with("-")
	var magnitude: String = token.substr(1) if negative else token
	var e: int = magnitude.findn("e")
	var scale: int = 0
	if e >= 0:
		var exponent_text: String = magnitude.substr(e + 1)
		if exponent_text.length() > 5:
			return NAN
		scale = exponent_text.to_int()
		magnitude = magnitude.left(e)
	var dot_index: int = magnitude.find(".")
	if dot_index >= 0:
		scale -= magnitude.length() - dot_index - 1
		magnitude = magnitude.erase(dot_index, 1)
	var digits: String = magnitude.lstrip("0")
	if digits.is_empty():
		return -0.0 if negative else 0.0
	var trailing: String = digits.rstrip("0")
	scale += digits.length() - trailing.length()
	digits = trailing
	var decimal_exponent: int = scale + digits.length() - 1
	if decimal_exponent < -324 or decimal_exponent > 308:
		return NAN

	var value: float
	if scale >= 0 and decimal_exponent < 18:
		value = float((digits + "0".repeat(scale)).to_int())
	elif scale < 0 and -scale < POW5.size() and digits.length() <= 18:
		value = _small_ratio(digits.to_int(), POW5[-scale], scale)
	else:
		value = _wide_ratio(digits, scale)
	return -value if negative else value


func _small_ratio(numerator: int, denominator: int, exponent: int) -> float:
	# Move the ratio into [1, 2). The factor 2^scale remains in exponent.
	while numerator < denominator:
		numerator <<= 1
		exponent -= 1
	while numerator >= denominator << 1:
		denominator <<= 1
		exponent += 1
	var remainder: int = numerator - denominator
	var significand: int = 1
	for i in 52:
		remainder <<= 1
		significand <<= 1
		if remainder >= denominator:
			remainder -= denominator
			significand |= 1
	var twice: int = remainder << 1
	if twice > denominator or (twice == denominator and (significand & 1) != 0):
		significand += 1
	return _from_bits(((exponent + 1023) << 52) + significand - IMPLICIT_BIT)


func _wide_ratio(digits: String, scale: int) -> float:
	# Exact integer fallback for long mantissas and very small/large exponents.
	var numerator := PackedInt64Array()
	for end in range(digits.length(), 0, -9):
		var start: int = maxi(0, end - 9)
		numerator.append(digits.substr(start, end - start).to_int())
	var denominator := PackedInt64Array([1])
	for i in absi(scale):
		_multiply(numerator if scale > 0 else denominator, 5)
	var exponent: int = scale
	while _compare(numerator, denominator) < 0:
		_multiply(numerator, 2)
		exponent -= 1
	var twice_denominator: PackedInt64Array = denominator.duplicate()
	_multiply(twice_denominator, 2)
	while _compare(numerator, twice_denominator) >= 0:
		_multiply(denominator, 2)
		_multiply(twice_denominator, 2)
		exponent += 1
	if exponent < -1075 or exponent > 1023:
		return NAN
	if exponent == -1075:
		# Less than one subnormal unit. Its exact midpoint rounds to zero.
		return _from_bits(1) if _compare(numerator, denominator) > 0 else NAN

	var bits: int = mini(52, exponent + 1074)
	var significand: int = 1
	_subtract(numerator, denominator)
	for i in bits:
		_multiply(numerator, 2)
		significand <<= 1
		if _compare(numerator, denominator) >= 0:
			_subtract(numerator, denominator)
			significand |= 1
	_multiply(numerator, 2)
	var comparison: int = _compare(numerator, denominator)
	if comparison > 0 or (comparison == 0 and (significand & 1) != 0):
		significand += 1
	if exponent < -1022:
		return _from_bits(significand)
	return _from_bits(((exponent + 1023) << 52) + significand - IMPLICIT_BIT)


func _from_bits(bits: int) -> float:
	_binary.encode_u64(0, bits)
	return _binary.decode_double(0)


func _multiply(limbs: PackedInt64Array, factor: int) -> void:
	var carry: int = 0
	for i in limbs.size():
		var product: int = limbs[i] * factor + carry
		limbs[i] = product % RADIX
		@warning_ignore("integer_division")
		carry = product / RADIX
	if carry != 0:
		limbs.append(carry)


func _compare(left: PackedInt64Array, right: PackedInt64Array) -> int:
	if left.size() != right.size():
		return 1 if left.size() > right.size() else -1
	for i in range(left.size() - 1, -1, -1):
		if left[i] != right[i]:
			return 1 if left[i] > right[i] else -1
	return 0


func _subtract(left: PackedInt64Array, right: PackedInt64Array) -> void:
	var borrow: int = 0
	for i in left.size():
		var difference: int = left[i] - (right[i] if i < right.size() else 0) - borrow
		borrow = 1 if difference < 0 else 0
		left[i] = difference + borrow * RADIX
	while left.size() > 1 and left[-1] == 0:
		left.resize(left.size() - 1)
