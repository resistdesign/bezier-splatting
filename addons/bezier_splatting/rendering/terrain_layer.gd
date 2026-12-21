@tool
class_name BezierTerrainLayer
extends Resource
## An ordered overlay on a scalar terrain. Bands fade outside their core.

@export var surface: BezierSurfaceMaterial
@export var elevation: Vector2 = Vector2(-1e6, 1e6)
@export_range(0.001, 128.0) var elevation_fade: float = 0.4
## 0 is level. 1 approaches vertical.
@export var slope: Vector2 = Vector2(0.0, 1.0)
@export_range(0.001, 1.0) var slope_fade: float = 0.12
## Inner and outer distance from the shoreline. Zero disables the rule.
@export var shore_band: Vector2 = Vector2.ZERO
@export_enum("None", "Red", "Green", "Blue", "Alpha") var paint_channel: int = 0
@export_range(0.0, 1.0) var opacity: float = 1.0
