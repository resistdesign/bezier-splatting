@tool
class_name BezierTerrainMaterial
extends Resource
## One base and at most two ordered overlays for desktop and mobile budgets.

const MAX_OVERLAYS: int = 2

@export var base: BezierSurfaceMaterial
@export var overlays: Array[BezierTerrainLayer] = []
@export var paint_mask: Texture2D
@export var shoreline_height: float = 0.0
## Optional procedural World Explorer palette for a source-matched terrain preset.
@export var landscape_grain: Texture2D

static var _reference_grain: Texture2D

static func world_explorer(height: float) -> BezierTerrainMaterial:
	var stack := BezierTerrainMaterial.new()
	stack.shoreline_height = height
	if _reference_grain == null:
		var data := PackedByteArray()
		data.resize(128*128)
		var seed: int = 312
		for y in 128:
			for x in 128:
				seed = (seed*1664525+1013904223) & 0xffffffff
				var noise := 90.0*(float(seed)/4294967296.0-0.5)
				var wave := 40.0*sin(float(x)*TAU*3.0/128.0)*cos(float(y)*TAU*4.0/128.0)
				data[y*128+x] = int(clampf(112.0+wave+noise+25.0*sin(float(x+y)*PI/8.0),0.0,255.0))
		var image := Image.create_from_data(128,128,false,Image.FORMAT_L8,data)
		image.generate_mipmaps()
		_reference_grain = ImageTexture.create_from_image(image)
	stack.landscape_grain = _reference_grain
	return stack


## Copy editable settings while sharing texture inputs as read-only resources.
func copy_settings() -> BezierTerrainMaterial:
	var snapshot := duplicate() as BezierTerrainMaterial
	snapshot.base = base.duplicate() as BezierSurfaceMaterial if base != null else null
	var layers: Array[BezierTerrainLayer] = []
	for overlay in overlays:
		if overlay == null:
			layers.append(null)
			continue
		var layer := overlay.duplicate() as BezierTerrainLayer
		layer.surface = overlay.surface.duplicate() as BezierSurfaceMaterial if overlay.surface != null else null
		layers.append(layer)
	snapshot.overlays = layers
	return snapshot


static func grass_and_sand(height: float = 0.0) -> BezierTerrainMaterial:
	var stack := BezierTerrainMaterial.new()
	stack.base = BezierSurfaceMaterial.new()
	stack.base.albedo = Color(0.37, 0.49, 0.22)
	stack.base.paper = 0.46
	var soil := BezierTerrainLayer.new()
	soil.surface = BezierSurfaceMaterial.new()
	soil.surface.albedo = Color(0.39, 0.30, 0.17)
	soil.surface.paper = 0.38
	soil.slope = Vector2(0.68, 1.0)
	soil.slope_fade = 0.48
	var sand := BezierTerrainLayer.new()
	sand.surface = BezierSurfaceMaterial.new()
	sand.surface.albedo = Color(0.62, 0.50, 0.30)
	sand.surface.paper = 0.43
	sand.shore_band = Vector2(0.06, 0.65)
	sand.opacity = 0.85
	stack.overlays.assign([soil, sand])
	stack.shoreline_height = height
	return stack
