@tool
class_name BezierSurfaceMaterial
extends Resource
## Shared opaque surface inputs. Texture scale is metres per repeat.

@export var albedo: Color = Color(0.35, 0.48, 0.24)
@export_range(0.0, 1.0) var roughness: float = 0.95
@export_range(0.0, 1.0) var metallic: float = 0.0
@export_enum("Asset metres", "Surface UV") var texture_mapping: int = 0
@export_range(0.05, 128.0) var repeat_meters: float = 3.125
@export var uv_repeats: Vector2 = Vector2.ONE
@export var albedo_texture: Texture2D
@export var normal_texture: Texture2D
@export_range(0.0, 2.0) var normal_strength: float = 1.0
## Matte dielectric finish with a small nonperiodic cellulose-like grain.
@export_range(0.0, 1.0) var paper: float = 0.0
