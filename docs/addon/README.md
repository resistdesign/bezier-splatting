# Install and import Bézier terrain in Godot

Copy `addons/bezier_splatting` intact into `res://addons/bezier_splatting` in a project using the [pinned Godot 4.7 build](../build/README.md). The standalone modeler and ordinary Godot example stage the same directory. An exported game uses the native resource and node scripts. It has no dependency on Estragon, Gogo, Node, Yarn, or the editor adapter.

## In the Godot editor

1. Enable **Bézier Terrain Import** under Project Settings → Plugins. The optional adapter uses an extension specific to this addon so it can coexist with other JSON tools.
2. Copy a versioned terrain JSON file into the project using the extension `.bterrain`. Godot imports the file into a binary resource. Keep the original interchange file as the archival source. The adapter supports `bezier-terrain-v1`, version 1 `bezier-document`, and version 1 `bezier-runtime`.
3. In FileSystem, select the asset to inspect its source object ID, patch grid, patch size, source-unit bounds, and meters per unit. The default selects the only heightfield. For a scene containing several heightfields, set **Terrain Object Id** in the Import dock and reimport.
4. Add a **BezierTerrain3D** node and assign the imported resource to **Asset**. Optionally set **Placement Id** to apply a source instance's affine placement. Leave it empty to place the geometry with the node's own transform. Reuse a resource in multiple nodes or assign a different imported terrain to each node. Save and instance the scene normally.

The terrain node exposes authored data and placement for downstream consumers. Production rendering and collision arrive in #9–#14. The foundation preview remains available for host smoke testing.

Reimport replaces the generated cache only after validation and a successful save. Object selection lives in the Import dock settings, and transforms and material overrides live on the scene node. An invalid source reports the source file, diagnostic code, and JSON path. After correcting a rejected source, select the asset in the Import dock and choose Reimport. Godot skips automatic retries of files marked invalid. The adapter leaves the last accepted binary cache untouched. A scene using an already loaded snapshot can retain that snapshot until a valid replacement is accepted. Disabling the plugin unregisters the editor adapter and leaves native resources and nodes available.

## Runtime and standalone host API

Use `runtime/terrain_import.gd` to import JSON directly without the optional Godot editor plugin. A caller creates a job with `new()`, calls `start(path, object_id)`, and polls once per update until it receives a result. `start` returns a Godot error code, including `ERR_BUSY` when the same job still owns a request. `poll` returns null while the job is running. A completed result has an `asset` or an actionable `diagnostic()`. Hold the job until it returns. Destroying a job joins its worker, so reserve that for controlled shutdown. The explicit synchronous `read_file` is for headless calls or an existing worker.

Import uses the shared strict codec and its 16 MiB file limit, as well as geometry, reference and numeric limits. The worker owns its input, codec and intermediate data. The host polls without joining an active thread. Resource creation follows the data handoff on the caller. The optional editor adapter requests Godot's threaded import and saves each independent resource to a temporary cache file before renaming it. Neither path modifies an active SceneTree from a worker. [Godot EditorImportPlugin](https://docs.godotengine.org/en/4.7/classes/class_editorimportplugin.html) · [Godot thread-safe APIs](https://docs.godotengine.org/en/4.7/tutorials/performance/thread_safe_apis.html)

Godot can call single-file editor imports on its main thread. The adapter redirects sources above 512 KiB to the asynchronous API when that happens. Load them with the worker and save the result as a binary `.res` with `ResourceSaver.save`. This also gives you a native resource independent of its source file and editor import settings.

For export, include the saved scene and its resource dependencies. Keep the adapter enabled in the exporting Godot editor if the scene references `.bterrain` files so the editor can resolve their compiled resources. A scene referencing native `.res` files can export without the adapter. The [local exporter](../build/README.md) includes the schema JSON and excludes the optional editor plugin and its configuration from the game package. Ordinary Godot export presets should apply equivalent filters.

## Data and invalidation boundaries

- A `BezierTerrainAsset` is a semantically validated snapshot of one `heightfield` object. Native storage has its own version. Packed binary64 coefficients preserve row order and patch IDs exactly. Metadata exposes detached copies of source scene identity, revision, object, placement, materials, layers, texture references, water and generator provenance. Legacy renderer/settings and collision grid descriptors are retained as metadata. The original legacy file retains its exact cached collision rows. Derived scene caches and editor state are excluded from the native terrain resource.
- The RH Y-up X/Z convention already matches Godot. Samples, bounds and coefficients stay in source units. A node's geometry transform converts them to meters, applying the source affine basis and translation when a placement is selected. `geometry_to_world()` composes that conversion with Godot's scene transform. Check `is_configured()` before use. `create_evaluator()` explicitly builds an evaluator from the snapshot and should be used on demand or cached by the consumer.
- The resource is a snapshot. Reimport or direct replacement publishes a new validated state. `terrain_changed` on the node signals a resource, placement or material-override change. Consumers own and invalidate derived evaluator, rendering and physics caches by the input they use. Godot owns scene transform lifetime. An ad hoc edit of a detached metadata copy has no effect on the imported snapshot.
- Tagged asset selection, stable object/patch IDs, affine placement, and the node-to-geometry transform are the shared extension points for #48. XYZ charts require their own typed control/topology resource and query interface. Mixed portable scenes can supply a terrain snapshot. Choosing an XYZ object returns an unsupported-geometry diagnostic.

## Verify

From the repository root, build both hosts as described in the [build guide](../build/README.md), then run:

```sh
yarn typecheck
yarn native:projects check "$godot" "$sdk" "$root/checks"
yarn addon:check "$godot" "$root/checks" "$root/addon-check"
```

Use an unused output directory. For verification against the frozen v9 source fixtures, append `frozen` and use a full Git checkout. The headless acceptance suite saves and reopens a scene after a valid reimport, verifies failed reimport cache and scene stability, and mounts the terrain in the standalone host. To verify the compiled resources in a local macOS game bundle:

```sh
yarn native:projects export "$godot" "$root/addon-check/game" "$templates" "$root/addon-export"
"$root/addon-export/BezierTerrain.app/Contents/MacOS/Bezier Terrain Example" \
  --headless --quit-after 120 -- --addon-package-smoke
```

The acceptance suite covers data, import, resources and SceneTree behavior. It does not benchmark or certify physical GPU rendering.

## Recorded acceptance

Godot 4.7.stable.official.5b4e0cb0f on Intel macOS 26.7.3. The frozen v9 original basin and large-world inputs and the canonical editable/runtime courtyard scenes preserved every checked binary64 coefficient. Scene reopening preserved two asset references, source-unit conversion, the user-owned transform and the material override. The malformed reimport retained the prior cache bytes and scene, and the explicit editor retry restored the mapping. An actual macOS game export reopened both packed terrain resources and exercised the editor-free runtime.

The 5,830,544-byte frozen large world contains 9,216 patches. Dispatch returned in 32 µs and parsing, validation and handoff completed in 7.63 s while 1,108 headless process frames advanced. These are import lifecycle measurements. [Frozen report](evidence/frozen-report.json) · [Routine report](evidence/headless-report.json) · [Import and export outcomes](evidence/acceptance.txt)
