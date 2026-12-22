# Deterministic landscape generation

The shared native generator ports the six World Explorer v9 presets into typed GDScript. It can run in the authoring application or in headless data tooling using the same addon. The service returns scalar heightfield controls and provenance in the existing [portable asset format](../asset-format/README.md). Bounds come from the [shared bicubic evaluator](../geometry/README.md).

## Version 1

The `world-explorer` generator uses an explicit version string, currently `"1"`. Keep this implementation stable when adding versions. The v9 legacy importer continues to preserve archived coefficients and its existing unversioned browser provenance.

| Setting | Supported values |
| --- | --- |
| Preset | `original`, `lake`, `hills`, `river`, `islands`, `ridges` |
| Seed | Unsigned integer 0–4,294,967,295 |
| Relief | 0.30–2 |
| Feature scale | 0.55–1.65 |
| Detail | 0–1 |
| World side | 24, 48, 96, 192, 384 units |
| Patch count per axis | 6, 12, 18, 24, 48, 96 |

Original uses the historical fixed hills and ignores seed, relief, feature scale and detail. World size rescales its domain and grid density changes sampling. Provenance records the requested preset, seed, relief, scale and detail. Grid and world dimensions are already encoded by rows, columns, patch size and origin. Water, rendering and collision caches remain scene/runtime concerns.

The sampler uses v9's unsigned 32-bit coordinate hash and shared knot lattice with one halo knot at either end of each axis. Apply Catmull–Rom-to-Bézier conversion in X then Z, retaining row-major control order. Shared knot positions give C0 and shared central differences give C1 on equal-sized patch edges. Native jobs retain binary64 controls. The historical browser meshes rounded controls to float32 before export, so numeric comparisons allow that quantization. Legacy assets remain authoritative and are never regenerated on import.

## Preview and explicit replacement

Construct `LandscapeJob.new(version, settings, material_id)` using the script at `addons/bezier_splatting/generation/landscape_job.gd`. Each call to `advance()` consumes one knot or patch row. Background scheduling can advance multiple rows between updates. A caller owns an individual job and can cancel between calls. `status()`, `error_message()`, and `metrics()` provide progress and diagnostics. After completion, `geometry()` returns a detached snapshot suitable for the shared heightfield evaluator. `bounds()` returns the local control hull. Reuse that snapshot for preview frames.

For an existing terrain, capture the scene ID, scene revision and a detached copy of the target geometry at the start of the preview. After the user chooses replacement, call `LandscapeReplacement.prepare(document, captured_scene_id, captured_revision, object_id, captured_geometry, job)`. The result uses the common contract result type. It validates the current document, checks for stale identity, revision or target geometry, and returns a validated document candidate with a new revision. The original document, material and scene references are preserved. Same-grid replacement retains existing patch IDs. A grid change regenerates per-cell IDs, so the caller should refresh topology-dependent selection. At installation the caller owns the revision check, undo transaction and eventual save. Runtime projection drops stale derived artifacts through the existing codec.

Generation does bounded work over at most 9,801 knots and 9,216 patches, with cancellation clearing the working data and partial output. Cancellations and validation failures cannot publish a result. The job contains no scene nodes or GPU resources. The standalone authoring application exposes this service through the [landscape generator workbench](authoring/README.md).

## Reproduce

Run these commands from a full checkout with the repository’s pinned Godot, Node and Yarn.

```sh
yarn typecheck
yarn landscape:check /path/to/godot /tmp/landscape-new
```

The output directory must be unused. The runner verifies the frozen sources, reproduces the four archived exports and invokes the same pinned v9 lab for hills, river and both island layouts. It compares every coefficient with a tolerance of `1e-7 + 6e-8 * abs(reference)` to account for float32 export rounding. It also checks frozen height and normal probes with a tolerance of `1e-6`, and replays all eight fixtures in a fresh headless Godot process using a different work batch size. Cross-platform bitwise equivalence of transcendental functions remains untested. Saved controls are the portable result.

## Recorded acceptance run

Godot 4.7.stable.official.5b4e0cb0f, headless on Intel i7-9750H, macOS 26.7.3 (25G342). `yarn typecheck` and `yarn landscape:check` passed. All eight fixtures matched across independent processes. Maximum coefficient difference from the frozen sources was 4.65e-7. Maximum height or normal-component probe difference was 4.08e-7. Across the 30 supported size/grid pairs, 123,960 shared edges had zero C0 error and maximum world slope mismatch 4.27e-14. The run also verified edit preservation, stale revision and geometry rejection, cancellation, and native runtime encode/decode. [Full measurements](evidence/report.json)

| Case | Active generation time | Peak stored numeric payload | Measured Godot allocator change |
| --- | ---: | ---: | ---: |
| 384-unit lake, 96 × 96 patches | 455 ms | 1,258,056 bytes | +19,908,204 bytes with a detached preview retained |
| Cancellation after 120 of 195 rows | 285 ms | 336,456 bytes | +2,341,844 bytes before cancellation, +2,760 bytes after |
| Unsupported generator version | 2 µs | 0 bytes | +2,036 bytes for the failed job and result state |

Active time covers validation, stepped work and cleanup. The largest observed single row in the size/grid matrix took 3.39 ms. The payload counts knot and coefficient values using 8 bytes each. The Godot allocator samples include variant containers and process bookkeeping and are point-in-time deltas. The full-size runtime envelope was 3,059,723 bytes and took 5.43 s to project, validate, encode and decode with the existing portable codec. That path runs separately from preview generation. The acceptance run exercises CPU data only.
