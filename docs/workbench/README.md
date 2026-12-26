# Standalone terrain workbench

The modeler is a native Godot desktop application. Its retained Estragon Gogo/GGX composition hosts a native SubViewport with the same terrain scene and addon as the ordinary example game. Godot owns the camera, depth, shadows, water passes, window, dialogs, focus and input. The standalone application starts directly from its exported executable.

The workbench opens on **Original basin** with animated water and projected sunlight. Choose **Seeded lake** for the second World Explorer reference or **Hills** for the earlier scene with demo water and a preview prop. Use **Sample** to import the bundled shore JSON fixture or **Open…** to select a local Bézier document or runtime file. **Reopen last file** is available after opening an external file. Import validates the entire portable scene before installing its supported native composition. Canceling a picker or opening an invalid file leaves the active document visible. **Save**, **Save As…**, **Export runtime…**, **Undo**, **Redo** and **Recover…** operate on the editable document. **Enable/Disable authored caustics** demonstrates an independent effect command. The preview supports one placed scalar object, one water body and one directional light. Multi-object authoring, general geometry and dedicated material, water and placement tools remain roadmap work. [Document model and workflow](../document-model/README.md).

The toolbar displays host-rendered FPS and mean frame time over roughly 400 ms. **Preview** pauses/resumes scene rendering and the readout. Use the paired actual browser and native captures for changes to terrain, water, lighting or camera coverage. [World Explorer regression guide and signed launch commands](../visual-parity/README.md).

**Generator** opens the deterministic landscape controls. Regenerate a detached preview, then confirm replacement to publish one document revision. Cancel restores the previous authored terrain and water. [Generator workflow and verification](../landscape/authoring/README.md).

The left panel lists the active document and scene participants. Click terrain in the viewport to inspect the stable patch ID, UV, world position and control-height range. Inspector text is selectable. **Lit**, **Patch edges**, **Sunlight** and **Triangles** switch the shared addon path. **Sunlight** inspects the built-in bed with water hidden. **Triangles** uses the addon's indexed comparison at fixed density. On a small window the **Scene / Inspector** control switches the side panel while the viewport stays mounted. The viewport resizes at device-pixel density up to 3,072 pixels per axis. The zoom preference changes interface size independently from camera zoom.

## Input bindings

| Action | Input |
| --- | --- |
| Open terrain | Ctrl+O or Command+O |
| Save / Save As | Ctrl/Cmd+S / Ctrl/Cmd+Shift+S |
| Undo / Redo | Ctrl/Cmd+Z / Ctrl/Cmd+Shift+Z |
| Inspect patch | Left click |
| Orbit | Middle or right drag, or arrow keys with viewport focus |
| Pan | Shift+middle/right drag, trackpad pan, or Shift+arrow keys with viewport focus |
| Zoom | Wheel, pinch, or + / − with viewport focus |
| Frame selection / world | F / Home |
| Perspective / orthographic | P |
| Grid and world axes | G |
| Store camera bookmark | Ctrl/Command+1–3 or Save buttons |
| Recall camera bookmark | 1–3 or View buttons |
| Navigate toolbar and panels | Tab and Shift+Tab, then Space or Enter |

**Settings** adjusts navigation sensitivity and UI scale. Preferences and the last external path are local. Camera bookmarks belong to the current viewing session. Switching documents clears the bookmarks. None of those operations writes the opened terrain JSON.

## Edit the terrain control net

Choose **Edit control net** in the Scene panel and click the land to pick a patch on its continuous mathematical surface. The viewport shows its sixteen authored controls and edges. Click a handle to select it, or Shift-click to add or remove a control. Shift-click land to inspect another patch while keeping the selected handles. Amber marks the selection, green marks shared boundary controls and violet marks inner controls coupled by C1. The Inspector shows the patch ID, row-major control indices, source coordinates, height units, evaluated surface normal and render density limit.

Drag a selected handle to change the selected heights along authored Y. The arrow follows the terrain placement and source-unit scale. Use perspective or orthographic projection and orbit away from the height axis if it projects too narrowly to drag. For precise edits, enter a number in **Authored height** and choose **Set height** or **Add delta**. Enter applies an absolute height. **F** frames the selected controls or patch. **Escape** cancels an active drag or clears the selection when the viewport has focus. Window focus loss, hiding the preview and opening a dialog cancel the active drag. Middle/right drag, wheel and trackpad navigation remain available between height gestures.

Releasing the pointer commits one undoable change, including release outside the viewport. Numeric edits use the same solve. Save or export through the regular document commands. Generated land can be edited after committing the generator preview. The first manual edit removes that geometry's generator provenance, which undo restores along with its coefficients.

| Declared continuity | Effect of a control edit |
| --- | --- |
| Unconstrained | The selected chart coefficient changes independently, including on legacy seams. |
| C0 | A shared boundary height is one logical handle. Corresponding edge controls receive the same delta, including all occurrences at a junction. |
| C1 | Boundary heights and their adjacent inner rows are coupled across each seam. Moving a boundary alone shifts both inner rows by the same amount and preserves the original cross-edge slope. Editing an inner row can adjust both the boundary and the opposite inner row. |

For a C1 seam the ordered deltas are `[b-d, b, b, b+d]` from one inner row to the other, where `b` is the boundary delta and `d` changes the cross-edge slope by `3d / patchSize`. The solver forms a tensor product of the independent seam modes at a four-chart junction. It imposes all requested control deltas simultaneously and minimizes the sum of squared changes over the coefficient occurrences in the stencil. A stencil spans at most two charts per axis, with up to four coefficient occurrences along each axis. Uncoupled controls have a one-coefficient stencil. The solver checks the entire changed seam neighborhood at the document's existing height and physical-slope tolerances. Incompatible numeric requests and nonfinite or out-of-range results are rejected as a group.

Selection is limited to 64 logical controls. The active patch and selected patches have priority for drawing, with nearby coupled nets shown when space permits. The guide canvas belongs to the modeler viewport. Terrain queries, independent collision and applicable lighting and water passes consume the edited terrain revision through the addon. Preview edits are rate-limited to one installation per 120 ms on smaller scenes. Above 1,024 patches the preview waits until the pointer has been still for 240 ms, and release always applies the final position. The document validates edited coefficients and affected seams at commit. Some derived rendering passes still rebuild across the grid on a geometry revision. [Transaction and pending-operation behavior](../document-model/README.md#document-and-runtime-contract).

### Control net verification

The pinned `native:projects check` includes a modeler control edit and an addon-only game round trip. The signed desktop modeler supports a separate graphical proof for each scene.

```sh
mkdir /tmp/control-net-small /tmp/control-net-large
"$MODELER" --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy -- \
  --reference-v9-order --control-net-proof /tmp/control-net-small
"$MODELER" --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy -- \
  --reference-v9-order --control-net-proof /tmp/control-net-large --control-net-large
"$GODOT" --path /tmp/workbench-checks/example --rendering-method forward_plus --rendering-driver vulkan \
  --script res://performance/control_roundtrip.gd -- --scene /tmp/control-net-small/edited.runtime.json \
  /tmp/control-net-small/report.json
```

The proof injects mouse and keyboard events into the workbench controller and reads the native framebuffer. See the [control-net acceptance results](control-net-verification.md) for signed screenshots, authoring latency and the inactive renderer comparison.

## Build and verify

Use the pinned Godot 4.7 stable, Estragon SDK 0.1.0-beta.70, Node 24.16.0 and Yarn 1.22.22. Use fresh output directories. The toolchain verification follows the [build guide](../build/README.md).

```sh
GODOT="$(command -v godot)"
yarn typecheck
yarn native:projects check "$GODOT" /path/to/estragon-0.1.0-beta.70.zip /tmp/workbench-checks
mkdir /tmp/workbench-desktop
"$GODOT" --path /tmp/workbench-checks/modeler --audio-driver Dummy -- --workbench-proof /tmp/workbench-desktop
yarn native:projects export "$GODOT" /tmp/workbench-checks/modeler /path/to/Godot_v4.7-stable_export_templates.tpz /tmp/workbench-package
mkdir /tmp/workbench-export
sandbox-exec -p '(version 1)(allow default)(deny network*)' "/tmp/workbench-package/BezierModeler.app/Contents/MacOS/Bezier Splatting Modeler" --audio-driver Dummy -- --workbench-proof /tmp/workbench-export
```

Without the proof switch the exported executable opens the regular application. The same bundle runs from Finder. The check has a headless path for import, view switching and resource lifecycles. Graphical proof additionally captures the full UI and raw viewport, compares a directly instantiated reference addon scene at the same render size and camera, and measures frame delivery with the camera fixed and orbiting. All captures are native framebuffer output.

## Original #24 verification results

Godot 4.7 stable and Estragon SDK 0.1.0-beta.70 passed the headless fixture, graphical source-project run, and ad-hoc signed export. The graphical runs used Intel macOS 26.7.3 and Radeon Pro 5300M with OpenGL 4.1 ATI-7.1.8 Compatibility. The exported executable ran under a network-denied sandbox. The native window had focus. The window resized from 2360 × 1480 to 1560 × 1100 device pixels (780 × 550 logical) with a 1058 × 712 viewport. Raising the UI scale to 110% kept the same viewport instance and assigned it a 1274 × 645 render size. The integrated quality profile and the preview pause/resume lifecycle passed.

Both source and exported raw viewports were pixel-identical to their respective native reference at 1496 × 1160, with a fixed camera and water phase 1.25. The harness also opens an external temporary copy of the bundled fixture through the file-selected callback and verifies the source bytes survive view changes. It covers the cancellation callback and a failed open with the original document still mounted. Mouse and trackpad events are injected into the viewport handler. The native system picker was configured but interactive picking was not verified by the automation host. Physical trackpad gestures and graphical Linux/Windows qualification remain unverified.

| Exported viewport | Delivered FPS | Frame p95 (ms) | CPU p50 / p95 (ms) | Visible draws / primitives |
| --- | ---: | ---: | ---: | ---: |
| Fixed | 120.4 | 12.84 | 1.94 / 2.49 | 290 / 808,620 |
| Orbiting | 117.9 | 10.28 | 1.69 / 2.18 | 290 / 808,620 |

The display-paced measurements used eight warmup frames followed by 24 observations per condition. Water phase was frozen. Reference and workbench share the same splat submissions. The fixture uses the previous issue's measured desktop profile. Logs include terrain and water carriers, reflection and light diagnostics and engine video accounting of 87.2 MB in this export. GPU viewport timings are unavailable on Compatibility. See the [quality profile comparison](../quality-profiles/README.md) for the separately controlled splat/triangle performance results.

- [Exported workbench](evidence/export/workbench.png), [opened fixture](evidence/export/opened.png), [diagnostic mode](evidence/export/diagnostic.png), [compact layout](evidence/export/compact.png) and [110% UI scale](evidence/export/scaled.png).
- [Embedded framebuffer](evidence/desktop/embedded.png), [direct Godot reference](evidence/desktop/reference.png), [desktop report](evidence/desktop/report.json), [export report](evidence/export/report.json) and [headless log](evidence/headless.log).
