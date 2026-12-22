# Terrain runtime API

Install `addons/bezier_splatting` in a Godot project and add a `BezierTerrain3D` to the scene. The standalone workbench preview mounts this same node in its native viewport. Games can ship the runtime addon and native terrain resources independently of the workbench, Estragon, and the Godot import plugin. The plugin is useful when preparing resources in the Godot editor. See the [addon installation guide](../addon/README.md).

## Loading and identity

| API | Behavior |
| --- | --- |
| `BezierTerrainImport.read_file(path, object_id = "")` | Validate a portable runtime or authoring document or a legacy v1 file. Return a `Result` with a typed `asset` on success or a `code`, `path` and `message` on failure. `ok()` and `diagnostic()` are available on the result. Choose an object ID when the file contains several heightfields. |
| `BezierTerrainImport.from_data(data, object_id = "")` | Validate and snapshot a generated or in-memory document. Supply texture bindings explicitly for in-memory data. |
| `BezierTerrainImport.new().start(path, object_id)` and `poll()` | Start one bounded worker job per import object. Keep the job and poll on the main thread. A pending poll returns `null`. A completed poll returns a `Result`, including failures. Releasing the last reference to an unfinished job joins its worker and can block the caller. |
| `node.asset`, `node.placement_id` | Inspector properties for native `.res` and `.tres` snapshots. An empty placement selects the unplaced object with source unit conversion applied. Use the transactional methods to replace both properties together. |
| `install_terrain(snapshot, placement = "", expected_revision = -1)` | Install an imported or packaged resource as one operation. Clears the remembered file source. |
| `load_terrain(path, object_id = "", placement = "", expected_revision = -1)` | Synchronously import and install, retaining the file and resolved object ID for reload. Use for bounded loads. Portable files read via `res://` can resolve project-relative texture dependencies. Include these files explicitly in the export filter or ship native resources. |
| `reload_terrain(expected_revision = -1)` | Re-read the successful file load's object with the current placement. Replaces this instance's runtime geometry edits. A failed reload preserves the live asset, query state, revisions, and reload source. File-backed reload reports `no_source` after a direct asset replacement, install, or clear. |
| `clear_terrain(expected_revision = -1)` | Clear the geometry, selected placement and file source. Queries stop immediately and the native renderer and collision shapes are released through the deferred updates. The node retains its chosen quality, masks and material settings for the next install. |

`runtime_instance_id()` is the lifetime ID of the Godot node in this process. Use metadata `sceneId`, `objectId`, `sourceRevision` and the selected `placement_id` to identify authored data. Those values are independent of the local instance ID and runtime revisions. Imported resources expose `is_valid()`, `geometry_kind()`, `grid_dimensions()`, `patch_count()`, `patch_id(index)`, `patch_heights(index)`, `bounds_in_source_units()`, `patch_size_in_source_units()`, `metadata()`, `meters_per_unit()`, `has_placement(id)` and `geometry_to_local(id)`. Geometry accessors operate in authored units and return copies for mutable buffers and metadata.

Local placement and source units are composed with ordinary `Node3D` transforms by `geometry_to_world()`. `render_layers` interacts with `Camera3D.cull_mask` and Godot light layers. `cast_shadows` and `preserve_shadow_casters` control visual shadow submission. `collision_enabled`, `collision_spacing` (in metres), `collision_layer` and `collision_mask` configure the optional native proxy independently. `visible` is the inherited visual visibility setting. Queries remain available for hidden terrain and when collision is disabled.

## Runtime edits and signals

- `terrain_revision` starts at zero on each node and increments for each geometry publication, placement change, clear or bound resource change. `terrain_changed` signals synchronously after publication, with no arguments. Read the revision on the node. World-space queries use the new geometry immediately while renderer and collision updates are deferred and coalesced. A change to the inherited transform is immediately visible to world-space queries and schedules collision upkeep without changing the terrain revision. Check `collision_stats()` for proxy readiness and budget failures.
- `apply_patch_edits(changes, expected_revision = -1)` accepts a typed `Dictionary[String, PackedFloat64Array]` of stable patch IDs and 16 finite Bernstein heights per patch, with the contract's coordinate bounds. The edit preserves source metadata and topology. Submit every affected chart in one batch when changing a shared edge. Empty batches are accepted without a revision. `asset.with_patch_edits(changes)` produces a detached edited snapshot for staging or persistence.
- `material_revision` starts at zero. The `material_changed(revision)` signal covers explicit settings updates and changes to the imported material binding inputs. Collision and geometry revisions are independent. `apply_terrain_material(stack, expected_revision = -1)` copies the base, overlays, and their settings into instance-local containers. Pass `null` to restore the portable material stack. Share source texture handles as read-only. With a native stack active, `replace_paint_mask(image, expected_revision = -1)` uploads a new instance-owned texture (uncompressed, up to 1024 × 1024). Direct Inspector resource assignments are shared by design. Call `refresh_surface_material()` after an intentional in-place settings edit. `texture_bindings` maps dependency IDs to native textures, and `material_override` accepts the existing `StandardMaterial3D` scalar override. `material_diagnostics()` reports missing or unsupported texture bindings.
- Supply an observed terrain or material revision to reject stale main-thread publication, including a worker result submitted after a competing edit. `-1` opts out. Stale mutations return `ERR_BUSY`, and file methods return a `stale_revision` diagnostic. Invalid inputs preserve the current revision. The editor owns its document, save, and undo history. Game-side runtime edits live on the corresponding node until deliberately saved or reapplied.
- `apply_quality(BezierTerrain3D.Quality.FIXED)` uses fixed density 16 for small scenes within the fixed renderer budget. `BALANCED` uses camera-adaptive density 4–32 and 0.35 px projected error. `PERFORMANCE` uses 2–16 and 0.8 px. The tiers select joined splats. Adaptive tiers use camera culling, projected LOD and native grouped submissions where supported by the renderer. Inspector controls can tune the settings individually. The tiers preserve collision, render masks, authored geometry, and the shadow retention setting. See [native grouping and backend limits](../terrain-batching/README.md).

## Analytical queries

`contains_geometry(x, z)` tests the closed chart domain in source units. On a configured node in the scene tree, `sample_geometry(x,z)` samples authored coordinates. `sample_world(point)` projects along the terrain's local Y, and `sample_world_column(x,z)` finds the topmost hit along global Y. `intersect_segment(start,end)` and `intersect_ray(origin,direction,max_distance)` find the first hit. A miss or unsupported transform returns `null`. Hits carry stable `patch_id`, chart `uv`, world `position` and `normal`, segment `fraction`, and authored-unit `height_residual`. Terrain height and chart queries are specific to the scalar terrain node. Future XYZ surfaces can use the same snapshot, node, and ownership conventions with their own query contract.

### Example

This script can be placed on an ordinary game node with a camera and a packaged asset at the project-relative path shown below.

```gdscript
extends Node3D

const LAND: BezierTerrainAsset = preload("res://assets/land.res")

func _ready() -> void:
	var ground := BezierTerrain3D.new()
	ground.position = Vector3(20, 0, 0)
	ground.apply_quality(BezierTerrain3D.Quality.BALANCED)
	ground.render_layers = 1
	ground.collision_enabled = true
	if ground.install_terrain(LAND) != OK:
		ground.free()
		return
	add_child(ground)
	var hit := ground.sample_world_column(20.0, 0.0)
	if hit != null:
		print(hit.patch_id, " at ", hit.position)
```

## Ownership and teardown

The caller owns each terrain node and may share immutable authored snapshots. Mutations publish a per-node snapshot. All evaluator, LOD, material binding and collision state belongs to that node or its children. The node's own viewport camera drives adaptive LOD, including when the node is mounted in a separate `SubViewport` world. A temporarily detached node retains its data. Reattachment schedules reconstruction as needed.

This terrain path uses Godot-owned `ImageTexture`, `ArrayMesh`, `MultiMesh`, `ShaderMaterial` and physics resources. Their server handles belong to the engine. Same-layout reload retains eligible render allocations and updates dirty chart data. A layout change releases the previous renderer and superseded collision shapes. Call `clear_terrain()` to unload or `queue_free()` to release an instance and its owned resources, including during scene teardown. Godot handles backend destruction when the last resource reference goes away. Future RenderDevice passes must own and retire their own device allocations on the correct thread. The current terrain API exports no raw device handles.

## Reproduce the verification

Set `GODOT` to the pinned 4.7 binary and `ROOT` to a new temporary directory. From the checkout run:

```bash
yarn runtime:check "$GODOT" "$ROOT/headless"
yarn runtime:check "$GODOT" "$ROOT/native" render
yarn native:projects export "$GODOT" "$ROOT/native/project" "$TEMPLATES" "$ROOT/package"
mkdir "$ROOT/export-run"
"$ROOT/package/BezierTerrain.app/Contents/MacOS/BezierTerrain" --audio-driver Dummy -- "$ROOT/export-run" packaged
```

`TEMPLATES` is the pinned Godot export template archive from the [build guide](../build/README.md). The last command is the macOS export example. The runner stages a clean game project, writes imported resources and portable reload files, and records machine-readable logs. Headless checks cover the runtime and physics lifecycle. A graphical run also verifies camera masks against native framebuffer pixels and verifies detached paint uploads. Real frame captures and counts are in [the evidence report](EVIDENCE.md).
