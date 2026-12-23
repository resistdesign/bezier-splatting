extends RefCounted
## A bounded texture of exact samples of the scalar Bézier receiver in source X/Z.
var texture: ImageTexture
var region: Rect2
var height_range: Vector2
var side: int

func build(asset: BezierTerrainAsset, resolution: int, packed: bool) -> void:
	var bounds := asset.bounds_in_source_units()
	region = Rect2(bounds[0], bounds[2], bounds[3]-bounds[0], bounds[5]-bounds[2])
	height_range = Vector2(bounds[1], maxf(bounds[4]-bounds[1], 0.0001))
	side = resolution
	var evaluator := asset.create_evaluator()
	var dimensions := asset.grid_dimensions()
	var bytes := PackedByteArray()
	var stride := 2 if packed else 4
	bytes.resize(side * side * stride)
	for z in side:
		var v := float(z) * dimensions.y / (side-1)
		var row := mini(floori(v), dimensions.y-1)
		for x in side:
			var u := float(x) * dimensions.x / (side-1)
			var column := mini(floori(u), dimensions.x-1)
			var patch := evaluator.patch_at(row*dimensions.x+column)
			var value := clampf((patch.height(u-column, v-row)-height_range.x)/height_range.y, 0.0, 1.0)
			var index := (z*side+x)*stride
			if packed:
				var encoded := roundi(value * 65535.0)
				bytes[index] = encoded >> 8
				bytes[index+1] = encoded & 255
			else:
				bytes.encode_float(index, value)
	var image := Image.create_from_data(side, side, false, Image.FORMAT_RG8 if packed else Image.FORMAT_RF, bytes)
	texture = ImageTexture.create_from_image(image)

func bind(material: ShaderMaterial, packed: bool) -> void:
	material.set_shader_parameter("receiver_height", texture)
	material.set_shader_parameter("receiver_rect", Vector4(region.position.x, region.position.y, region.size.x, region.size.y))
	material.set_shader_parameter("receiver_range", height_range)
	material.set_shader_parameter("packed_receiver", packed)
	var texel := 1.0 / float(side)
	material.set_shader_parameter("receiver_sample_scale", Vector2.ONE * (1.0 - texel) / region.size)
	material.set_shader_parameter("receiver_sample_bias", texel * 0.5)
