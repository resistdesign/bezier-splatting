# Editable document and portable composition (#25)

The workbench owns one versioned authored document through `apps/modeler/document/document.gd`. The native shared asset codec validates every import and transaction. Both the document and runtime export use the existing version-1 scene contract with optional additive composition fields. Exact binary64 coefficient values and stable tagged geometry IDs survive serialization. The historical scalar file format and frozen browser fixtures retain their existing meaning.

## Authoring and file workflow

- Start a new document from **Original basin**, **Seeded lake** or **Hills**. **Open…** imports a legacy terrain or opens a supported portable scene. The preview supports one placed scalar terrain, up to one water body and one directional light. It explains unsupported scene combinations. The document service also supports validated multi-object and XYZ records as portable data, with production XYZ rendering and editing scheduled in #48–#60.
- **Enable/Disable authored caustics** in the inspector changes the reusable projected-light effect's concentration setting as one semantic command. **Undo** and **Redo** restore the authored setting and the dirty indicator. **Lit**, **Sunlight**, **Patch edges**, projection, selection, camera bookmarks, and preview visibility remain transient. The dedicated material, terrain, wave and placement tools follow in their respective issues.
- **Save** writes the current document to its established path. **Save As…** creates a new editable JSON file. Opening a legacy or runtime file imports a copy into a new editable document. Saving that copy uses Save As, preserving the source unless the user explicitly chooses and confirms replacement. The native save dialog confirms an existing destination.
- **Export runtime…** writes the shared scene as `bezier-runtime`. Undo, redo, selection, camera, editor state and derived rendering resources are absent from this export. Export can run while the document is dirty and does not mark it saved. The editable file cannot be replaced by exporting to its current path.
- A dirty document is autosaved every 30 seconds to a sibling `.autosave.json` file, or `user://document-autosave.json` for a new built-in document. **Recover…** can open a valid autosave or a sibling `.pending` file left by an interrupted write. Recovery opens an unsaved document for review. A corrupted recovery file leaves the active document untouched. Switching documents or closing the window asks before discarding unsaved edits.

The save service encodes and validates a complete snapshot before writing a sibling pending file, flushes and closes it, validates the on-disk bytes, and renames it over the destination. An existing pending file is preserved for recovery. Validation and IO failures leave the active document, undo history and previous saved document intact. Save rejects an externally changed current file unless replacement is explicitly confirmed through Save As. The workflow assumes a single authoring process owns the file. There is no distributed locking or multi-writer reconciliation is provided. Filesystem power-loss durability and platform-specific rename behavior beyond the tested macOS host remain unverified.

Texture dependencies use the existing relative path validation and reject symlinked path segments. Save As and runtime export copy referenced textures to equivalent relative paths when required, compare their bytes, and reject existing destination textures with different bytes. Texture copies happen before the document rename. If a later write fails, already copied identical assets remain available for a retry. Missing authoritative texture dependencies fail open, save and export. Derived collision and receiver caches remain advisory. The runtime projection drops stale cache references exactly as the existing codec specifies.

## Document and runtime contract

| Record | Ownership and behavior |
| --- | --- |
| Object / tagged geometry | Stable object ID owns its patch IDs and authoritative scalar heights or XYZ vector controls. Optional scalar `continuity` is `unconstrained`, `c0` or `c1`. The native validator checks the shared edges using existing bicubic math (height error at most 1e-9 and slope error at most 1e-6 for C1). Unspecified constraints preserve legacy inputs. XYZ joins retain explicit shared control and edge ownership. |
| Material | Reusable scene resource identified by ID. Existing base color, roughness, metallic, texture mapping and texture IDs remain. Optional reusable `terrainMaterial` stores overlay assignments, shoreline and mask references independently of geometry. Existing geometry-local terrain material records remain compatible. |
| Instance | Links an object and layer and provides the authored transform. Optional `materialOverrideId` explicitly substitutes the linked material for that placement. A new material ID is an independent copy of settings. Referenced texture resources remain shared until the dependency assignment is changed. |
| Water | References a scalar terrain instance, layer, material and optional reusable `effectId`. Level, amplitude and authored enable are persistent. Water follows the selected terrain transform via the existing native water binding. |
| Light and environment | Reusable directional light records have stable IDs with direction, enabled, energy, RGB color and shadow state. A scene environment has native color or World Explorer sky, ambient and fog settings. |
| Effect | References a directional light by ID. Stores native optical mode, refraction, reflection and distortion/distance/fallback, absorption, projected sunlight strength, concentration, depletion, receiver filtering tint, absorption, entry shadow and compact/standard kernel settings. |
| Dependency | Texture and paint-mask references refer to the same existing typed texture dependency table. Runtime texture handles and derived buffers are constructed from these references at load. |

The reusable effect and material records are entity records with distinct IDs, so independent edits never require replacing topology. An instance override takes precedence over an object's default material. An override does not inherit the old geometry-local terrain stack unless it explicitly supplies its own reusable stack. Native preview supports standard material texture/mask layers, the original procedural World Explorer palette as a separate supported material choice, color/roughness water, planar reflection and the existing scalar water sunlight projector. Combining the procedural palette with arbitrary texture layers, textured water, multiple simultaneous terrain composition instances, arbitrary XYZ rendering, generalized optical projection or unsupported transforms is explicitly outside this preview adapter. Projected sunlight requires a positive conformal transform. Portable data may represent additional valid tagged geometries and placements without claiming rendering support.

The document service publishes one revision for a validated grouped command. A caller begins a transaction, puts or removes stable-ID records (or sets the environment), and commits or cancels. All references validate together, including forward references introduced in the same transaction. A failed command does not change the document. Undo and redo restore exact canonical snapshots and the saved-state comparison. A new command after undo receives a fresh semantic revision and discards its redo branch. History is bounded to 32 snapshots and 32 MiB of encoded scene data, apart from a single current snapshot. The application uses bindable state for the dirty, undo and redo controls and retains the same native viewport.

Scalar height editing uses the document owner's revision-checked coefficient transaction. It accepts stable patch IDs, keeps the validated reference graph and topology, and validates changed binary64 rows, all incident C0/C1 seams, the new hull against every referencing placement, dependencies and file limits. Unchanged records are shared between immutable revisions. History still charges each revision's full canonical wire size. An undo across such a command restores the existing patch coefficients and document snapshot. Whole-scene commands use the full codec. The application compares the current revision identity with the saved revision to display dirty state.

The workbench runs full grouped validation and save, export and autosave on private workers. It reports the pending action and keeps the last accepted document authoritative. Navigation remains available. Editing, undo/redo, replacement and overlapping writes wait for that operation to finish. Escape can discard full validation before publication. An active write finishes the validated pending-file procedure. A close request settles the pending work before continuing the normal close or discard workflow. Workers publish no scene or renderer state.

## Reference compositions

The basin and lake authoring presets are constructed from the existing exact source coefficient files and portable materials, water, light and environment records. The modeler and ordinary game apply those records through `BezierSceneComposition`, which uses the existing importer and runtime terrain, water, material and projector nodes. There is no new renderer. Camera pose, wave clock, diagnostic views, render density, target resolution, ray count, reflection cache and device quality remain runtime settings. The reference preview requests the same #87 default quality (192² light rays, 384² irradiance map, 0.7 reflection scale). Fixed reference phases are supplied by the launch command.

The document check renders each reference at 480 × 320 on the physical Radeon Pro 5300M Compatibility backend, saves, reopens and exports the composition, then mounts the exported data in the actual shared scene. It compares each framebuffer to the immediately preceding view and the accepted #87 baseline. The pinned v9 browser is also rerun with the existing #87 visual gate. See the [visual regression guide](../visual-parity/README.md) for the remaining native shading differences and camera settings.

## Verification results

Godot 4.7.stable.official.5b4e0cb0f and Estragon 0.1.0-beta.70 passed the local native project checks and 54 headless document checks. The graphical suite adds two framebuffer checks. The host was an Intel MacBookPro16,1 with macOS 26.7.3 and AMD Radeon Pro 5300M. Compatibility uses OpenGL 4.1 ATI-7.1.8. Forward+ and Mobile use Vulkan 1.2.334. [Headless report](evidence/headless.json).

| Renderer | Basin changed RGB channels | Lake changed RGB channels | Maximum absolute channel delta (out of 255) |
| --- | ---: | ---: | ---: |
| Compatibility | 0 | 0 | 0 |
| Forward+ | 0 | 0 | 0 |
| Mobile | 7 | 4 | 2 |

Both reference Compatibility exports also match the accepted #87 native framebuffer at phase 1.25 and 2.50 respectively, with zero differing pixels. The Mobile run initially failed exact equality. Repeated captures reproduced seven and four changed channels out of 460,800 RGB values per image with maximum differences of two and one 8-bit codes. The Mobile-only regression check bounds this measured quantization to eight channels and two codes. Compatibility and Forward+ still require exact equality, and the archived browser and native #87 thresholds remain unchanged. [Compatibility report](evidence/compatibility.json) · [Forward+ report](evidence/forward_plus.json) · [initial Mobile report](evidence/mobile-initial.json) · [Mobile repeat](evidence/mobile.json) · [accepted baseline comparison](evidence/accepted-baseline.txt).

| Reference | Initially mounted | Loaded runtime export | Editable and runtime data |
| --- | --- | --- | --- |
| Original basin | [Native frame](evidence/basin-before.png) | [Native frame](evidence/basin-after.png) | [Document](evidence/basin.document.json) · [Runtime](evidence/basin.runtime.json) |
| Seeded lake | [Native frame](evidence/lake-before.png) | [Native frame](evidence/lake-after.png) | [Document](evidence/lake.document.json) · [Runtime](evidence/lake.runtime.json) |

The actual pinned v9 Chromium SwiftShader and native comparison passed all 16 #87 RGB thresholds, including the composed, close shoreline, bed, and geometry diagnostic states. The mean RGB errors remain 10.98 for the basin and 12.08 for the lake in the default lit frame. The frozen source and golden data are unchanged. [RGB errors](evidence/browser-native-rgb.json) · [native coverage metrics](evidence/browser-native-coverage.json).

The signed modeler and ordinary game were launched offline. The workbench proof exercised the authored caustics command, dirty state, undo/redo, Save, runtime export and reopening the edited file. The regular workbench camera, preview, resizing and retained viewport checks also passed. File picker actions were dispatched through the existing native dialog callbacks during automation. Manual platform file picker operation and other-device certification remain unverified. [Signed app modified document](evidence/document-modified.png) · [reopened document](evidence/document-reopened.png) · [workbench report](evidence/workbench.json) · [ordinary game launch log](evidence/game.log).

The actual signed workbench delivered 120.3 FPS fixed and 120.1 FPS during the short orbit sample at 1496 × 1092. Frame p95 was 12.98 and 12.18 ms respectively. The expanded document toolbar changes the viewport height, so these measurements are descriptive of this app configuration. Compatibility GPU-only timing is unavailable. The local tested build can be opened with `open /tmp/bezier25-release-modeler/BezierModeler.app`.

## Reproduce

Use the pinned Godot 4.7 and Estragon SDK, Node/Yarn contributor tools, and a real desktop GPU for graphical proof.

```sh
yarn typecheck
yarn native:projects check "$GODOT" /path/to/estragon-0.1.0-beta.70.zip /tmp/document-check
"$GODOT" --path /tmp/document-check/modeler --audio-driver Dummy --script res://document/check.gd -- /tmp/document-render "$PWD/docs/asset-format/samples/courtyard.document.json"
yarn native:projects export "$GODOT" /tmp/document-check/modeler /path/to/Godot_v4.7-stable_export_templates.tpz /tmp/document-app
mkdir /tmp/document-ui
"/tmp/document-app/BezierModeler.app/Contents/MacOS/Bezier Splatting Modeler" --audio-driver Dummy -- --workbench-proof /tmp/document-ui
yarn native:projects export "$GODOT" /tmp/document-check/example /path/to/Godot_v4.7-stable_export_templates.tpz /tmp/document-game
"/tmp/document-game/BezierTerrain.app/Contents/MacOS/Bezier Terrain Example" --resolution 480x320 -- --reference basin --reference-time 1.25 --scene /tmp/document-render/basin.runtime.json
```

Use `--reference lake --reference-time 2.5` with `lake.runtime.json` for the other reference. The same runtime addon and native scene are used by the ordinary Godot game without Estragon. The #87 pinned browser commands and native compare are unchanged.
