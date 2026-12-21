# Terrain collision and continuous surface queries

Import a terrain asset and assign it to a `BezierTerrain3D`. Gameplay and editor picking use the same scalar Bézier controls as rendering. The terrain's optional static collision proxy owns its own sample spacing and never depends on the active camera.

## Query the authored surface

| API | Coordinates and result |
| --- | --- |
| `contains_geometry(x, z)` | Tests membership in the closed authored X/Z domain in source units. |
| `sample_geometry(x, z)` | Evaluates the exact local height and differential. Returns the corresponding world position and normal. |
| `sample_world(point)` | Converts the input to authored coordinates and projects along terrain-local Y. |
| `sample_world_column(x, z)` | Finds the topmost hit along world Y. Read `hit.position.y` for the world height. Handles tilted terrain. |
| `intersect_segment(a, b)` | Returns the nearest continuous hit from world-space endpoint A toward B. |
| `intersect_ray(origin, direction, max_distance)` | Normalizes the world direction and searches the finite distance in metres. Suitable for editor camera picks. |

Hits include stable patch ID, local patch UV, world normal and position. Segment hits also include a normalized fraction and a height residual in authored units. Queries return `null` on a miss, invalid input or an unsupported transform. The geometry transform includes the asset's metres per unit, placement and scene hierarchy. Normals use its inverse transpose. Point queries choose the positive-side patch on interior seams. At a shared continuous edge, picking follows point ownership when the hit lands exactly on the boundary. At differing authored edge heights, the hit keeps the intersected chart. Coplanar intervals report their nearest endpoint.

The segment solver clips the path to the X/Z domain and walks its patch intervals. Within an interval the ray and the analytic chart produce a degree-six Bernstein equation. Its derivative roots partition the equation into monotone pieces, preserving tangent contacts and the order of multiple hits. This is a numerical query with a 1e-8 source-unit residual threshold in the polynomial solver. World-space position precision also depends on the engine's vectors and placement scale. Near a grazing contact a small height residual can correspond to a larger distance along the ray. The proof tested ordinary-scale affine positions to 0.1 mm and polynomial root fractions to 1e-5. The terrain-local height API remains specific to scalar terrain. The world hit shape and static collider lifecycle can inform arbitrary-surface work in #50.

## Build the static proxy

Enable `collision_enabled` on the terrain node and set the native `collision_layer` and `collision_mask` as needed. Collision is opt-in for existing scenes. The default `collision_spacing` is 0.5 m. This is a maximum step along each transformed X/Z chart-plane axis. Each patch gets an integer number of subdivisions, so adjacent patches use coincident boundary samples. Steep surface distances can exceed the planar interval.

The proxy uses a `StaticBody3D` with a front-face concave shape per group of up to 4×4 authored patches. The triangle chart uses X-major columns and Z-major rows. The source origin is used directly. Godot's centered `HeightMapShape3D` convention would require a separate centering and scale conversion. The triangle path bakes the affine basis into vertices and leaves each physics body at unit scale. It also corrects winding under a reflection. This avoids relying on a nonuniformly scaled CollisionShape3D. The proxy approximates terrain between samples. An authored discontinuity retains its two boundary profiles without an invented vertical face. Legacy collision samples remain derived archive data. The runtime samples the authoritative coefficients. [Godot static concave shapes](https://docs.godotengine.org/en/stable/classes/class_concavepolygonshape3d.html) · [Godot collision scale](https://docs.godotengine.org/en/stable/classes/class_collisionshape3d.html) · [Godot heightmap layout](https://docs.godotengine.org/en/stable/classes/class_heightmapshape3d.html)

Replacing or editing the terrain data queues a refresh. The collider compares chunk control snapshots and builds replacement shapes before publishing them together in a deferred callback outside physics queries. Unchanged shapes keep their identities. Translation moves the static bodies without rebuilding their shapes. Basis and sampling changes can rebuild all chunks. Analytical queries see the new asset immediately, while physics keeps the previous revision until the deferred publication. `collision_stats()` reports the active revision, changed chunk counts, face bytes and update time. Invalid transform or spacing requests preserve the last valid revision and return a status code. The limits are 64 subdivisions per patch axis and 524,288 submitted triangles per terrain. World updates are for static placement and edits. They do not provide moving-platform velocity, vertical cliff walls or guaranteed contact for fast small bodies. The draft build runs on the scene thread and can take longer than a frame at dense settings.

## Reproduction and results

Use pinned Godot 4.7 stable, Node and Yarn. Each output directory must be new.

```sh
yarn typecheck
yarn physics:check "$GODOT" /tmp/bezier-physics
yarn physics:check "$GODOT" /tmp/bezier-physics-frames render
yarn native:projects check "$GODOT" "$ESTRAGON_SDK_ZIP" /tmp/bezier-physics-hosts
yarn addon:check "$GODOT" /tmp/bezier-physics-hosts /tmp/bezier-physics-addon
```

The native fixture uses 8×8 patches across a 16 m course. An actual `CharacterBody3D` walked across the central chunk boundary with zero airborne ticks. A driven, freely rotating `RigidBody3D` sphere crossed the same boundary, and a second rigid body rested on it with zero measured drift after settling. The largest absolute vertical offsets from nominal analytic contact were 10.0 mm for the character and 10.5 mm for the sphere. The render LOD switched from 3,968 to 35,712 cells while the collider revision stayed fixed. Editing one patch replaced one of the four shapes. A reflected, sheared and nonuniform placement with 0.5 m source units had 0.89 mm measured native ray error at the tested point. [Seam crossing](evidence/character-seam.png) · [End of course](evidence/gameplay-end.png) · [Native report](evidence/native-report.json)

The following table compares Godot ray hits to analytic world-column hits at 803 between-sample points per row, with zero misses. Slope error is the angle between the analytic normal and the native triangle normal. Tests ran at 60 physics ticks/s using Jolt on Godot 4.7.stable.official.5b4e0cb0f on an Intel i7-9750H Mac. The captures use Compatibility/OpenGL on a Radeon Pro 5300M. Other physics backends and device timing remain untested.

| Fixture | Spacing m | Triangles | Max / RMS height error m | Max / RMS normal angle ° | Full build ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Rolling | 0.50 | 2,048 | 0.00622 / 0.00272 | 2.405 / 0.978 | 9.00 |
| Cliff | 1.00 | 512 | 0.34897 / 0.08971 | 27.619 / 4.457 | 2.82 |
| Cliff | 0.50 | 2,048 | 0.12038 / 0.02543 | 14.931 / 2.599 | 7.40 |
| Cliff | 0.25 | 8,192 | 0.03673 / 0.00736 | 9.173 / 1.134 | 24.07 |

For a 1.55 m capsule on terrain like the rolling fixture, start at 0.5 m spacing. Use 0.25 m or finer near abrupt slopes when the contact error matters, then measure against the local controls. The 3.6 m cliff rises over 2 m, so even the finer proxy showed a 36.7 mm maximum vertical error. The one-chunk rolling edit took 1.93 ms in the graphical run. The 2,048-triangle proxy uses 73,728 bytes of submitted float32 face vertices, before engine collision structures and temporary copies. [Cliff capture](evidence/cliff.png) · [Headless report](evidence/headless-report.json)
