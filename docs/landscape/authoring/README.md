# Landscape generator workbench (#26)

The native **Generator** panel exposes World Explorer version 1 through the existing typed GDScript [landscape service](../README.md). The original six presets, unsigned 32-bit seed, supported world sizes and square patch grids, relief, feature scale and detail retain the accepted generator's meanings and ranges. The original preset uses fixed hills and ignores seed, relief, scale and detail. The generator disables these controls for that preset.

## Generate, inspect and commit

1. Open **Original basin**, **Seeded lake**, **Hills**, or a supported single-terrain document. Select **Generator** in the toolbar. The controls initialize from the current geometry and provenance. For a non-generator document or an unsupported size/grid, the panel offers supported defaults without modifying the document.
2. Cycle the preset, world side and grid using their labeled buttons. Type an unsigned seed or use **Randomize**, and select relief, feature scale and detail. The water level control uses the existing authored water body if present. It stays disabled when the document has no water body.
3. Select **Regenerate preview**. The panel reports knot/patch row progress, then validates the resulting geometry, and installs the detached snapshot into the shared native viewport. It displays generation/validation duration, patch count, extent, control height bounds and shared-edge C0/C1 errors. Generated geometry must pass the accepted #6 limits of C0 ≤ 1e-12 and C1 ≤ 1e-11.
4. Inspect the preview by orbiting, panning or zooming. The native renderer, material and water passes use the candidate controls. Document commands and file actions are disabled until the preview is committed or cancelled. The document revision, dirty state and persisted data remain unchanged during preview.
5. Select **Replace authored terrain…** and confirm. The document publishes the new geometry and requested water level as one undoable command. The previous authored geometry, including manual edits, remains in undo history. Existing independent scene settings, material and texture assignments, water effect assignments, transforms and stable object IDs remain. Same-grid terrain replacements retain existing patch IDs. Changing the topology regenerates patch IDs and refreshes selection. **Undo** restores the exact previous document, and **Redo** restores the committed result.
6. Use **Save**, **Save As…** or **Export runtime…** as ordinary document commands. Reopening the saved document preserves the versioned authoritative binary64 controls and parameters.

Select **Cancel preview** during generation or inspection to restore the prior terrain, materials, water and view. Closing the generator uses the same cancellation path. A cancelled worker may finish its current validation before the panel becomes available again. Its output is discarded. Cancel leaves the document and undo/redo history intact. Edit settings and regenerate again to compare another candidate.

## Implementation and limits

The authoring session owns a private worker thread. The worker advances the existing `LandscapeJob` one row at a time and publishes bounded progress. It runs `LandscapeReplacement.prepare` with the captured scene identity, revision and target geometry. Candidate validation, continuity checks and CPU terrain import occur on the worker using detached data. Texture handles are retained from the original scene. The UI thread installs the candidate using the existing `BezierSceneComposition` and native scene, with the same renderer and resource owners used by ordinary games. Cancellation and stale-document checks prevent publication of an outdated candidate. The final document command is validated through the existing transaction service.

Generation supports the accepted single scalar terrain placement with one optional water body. Multi-object and XYZ editing are separate work. Runtime quality settings and camera state are transient. The existing quality profile determines adaptive density, light coverage and native rendering costs. Large geometry generation and validation do not run on the UI thread, although native GPU-resource submission, explicit document commit and save retain the existing runtime and document lifecycle costs.

## Verification results

The source comparison passed eight fixtures, including the large lake, and independent-process replay reproduced their exact native coefficient digests. Across 30 world-size/grid combinations, 123,960 shared edges had zero C0 error and a maximum world-slope mismatch of 4.27e-14. The [generator source report](evidence/generator-source.json) includes the numeric bounds, cancellation and interrupted replacement checks.

The signed macOS workbench ran the generator on Godot 4.7.stable.official.5b4e0cb0f and Estragon 0.1.0-beta.70, on an Intel MacBookPro16,1 with Radeon Pro 5300M using Compatibility (OpenGL 4.1 ATI-7.1.8). The retained viewport supported the original basin preview, cancellation, repeated generation, confirmed replacement, undo/redo, randomization, a 48-unit lake with seed 250887375, save/export and exact reopening. The large preview was cancelled during generation in one attempt and restored after mounting in another. [Headless report](evidence/headless.json) · [signed workbench report](evidence/workbench.json) · [ordinary game launch](evidence/game.log).

| Signed workbench preview | Worker build and validation | CPU mount call | Patches | Max C1 |
| --- | ---: | ---: | ---: | ---: |
| Original, 24 units | 30 ms | 0.95 ms | 36 | 6.66e-16 |
| Seeded lake, 48 units | 95 ms | 1.16 ms | 144 | 9.99e-16 |
| Seeded lake, 384 units | 4,266 ms | 11.42 ms | 9,216 | 1.33e-15 |

All three measured zero C0 error. The 384-unit worker completed 195 rows and the workbench processed 426 frames while generating and validating. The measured generator numeric payload peaked at 1,258,056 bytes. The CPU mount call excludes deferred renderer rebuilds. The full-world lit preview was slow after mounting on this Radeon adapter, with the screen readout at roughly 5 FPS and the engine's instantaneous sample at 1 FPS. At 988 × 717 framebuffer pixels it submitted 618,576 terrain cells and 644,576 water cells, with 375 and 1,545 respective batch submissions. These observations have different sampling windows and describe this preview workload. The generator retains the existing quality settings, and broader renderer performance qualification remains #35.

| Actual native workbench captures | Evidence |
| --- | --- |
| Original generator preview | [Frame](evidence/generator-original-preview.png) |
| Seeded 48-unit lake preview | [Frame](evidence/generator-lake-preview.png) |
| Large 384-unit preview | [Frame](evidence/generator-large-preview.png) |
| Saved and reopened lake | [Frame](evidence/generator-lake-reopened.png) · [editable document](evidence/generated-lake.document.json) · [runtime export](evidence/generated-lake.runtime.json) |

The actual pinned v9 Chromium SwiftShader and generated native Compatibility comparison passed all 16 existing #87 visual tolerances. The generated native basin has a mean RGB channel error of 10.98 against the browser, and the lake has 12.08. The generator's binary64 controls differ from the frozen float32 exports only within the accepted numeric tolerances. The native generated basin also matched the accepted #87 native lit frame exactly, while the lake had a normalized mean channel error of 8.51e-9. The historical source and golden fixtures remain unchanged. [RGB errors](evidence/rgb-errors.json) · [native measurements](evidence/generated-native.json) · [browser measurements](evidence/browser.json).

| Reference | Original browser | Generated native |
| --- | --- | --- |
| Basin lit | [Frame](evidence/original-basin-lit-browser.png) | [Frame](evidence/original-basin-lit-native.png) |
| Basin shore | [Frame](evidence/original-basin-close-browser.png) | [Frame](evidence/original-basin-close-native.png) |
| Seeded lake lit | [Frame](evidence/seeded-lake-lit-browser.png) | [Frame](evidence/seeded-lake-lit-native.png) |
| Seeded lake shore | [Frame](evidence/seeded-lake-close-browser.png) | [Frame](evidence/seeded-lake-close-native.png) |

This run covers the graphical Compatibility path and the headless native checks. Other GPU/device certifications and manual platform file picker operation remain unverified. The local verified macOS bundle opens with `open /tmp/bezier26-review-modeler/BezierModeler.app`.

## Reproduction

Use the repository's pinned Godot 4.7, Estragon SDK beta.70, Node 24.16.0 and Yarn 1.22.22. Output directories must be new.

```sh
yarn typecheck
yarn landscape:check "$GODOT" /tmp/landscape-source
yarn native:projects check "$GODOT" /path/to/estragon-0.1.0-beta.70.zip /tmp/generator-native
yarn native:projects export "$GODOT" /tmp/generator-native/modeler /path/to/Godot_v4.7-stable_export_templates.tpz /tmp/generator-modeler
mkdir /tmp/generator-proof
"/tmp/generator-modeler/BezierModeler.app/Contents/MacOS/Bezier Splatting Modeler" --audio-driver Dummy -- --workbench-proof /tmp/generator-proof
yarn native:projects export "$GODOT" /tmp/generator-native/example /path/to/Godot_v4.7-stable_export_templates.tpz /tmp/generator-game
"/tmp/generator-game/BezierTerrain.app/Contents/MacOS/Bezier Terrain Example" -- --reference lake --scene /tmp/generator-proof/generated-lake.runtime.json
```

The `generated` option of the existing visual parity runner uses the versioned generator instead of the archived coefficient snapshot. The source fixture hashes, original browser rendering and comparison thresholds remain unchanged.

```sh
yarn golden:fixtures /tmp/generator-fixtures
CHROME=/path/to/chrome-headless-shell yarn visual:browser /tmp/generator-browser
yarn visual:native "$GODOT" /tmp/generator-fixtures /tmp/generator-parity gl_compatibility generated
yarn visual:compare /tmp/generator-browser /tmp/generator-parity/captures
```
