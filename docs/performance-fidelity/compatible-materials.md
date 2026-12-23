# Compatible materials and retained directional shadows

Issue [#98](https://github.com/resistdesign/bezier-splatting/issues/98) establishes the shared stock-Godot material boundary for #29, #51, #88 and #57. The modelling app and ordinary game use the same addon. A compatible material opts in to selected effects. Standard Godot materials use Godot lighting, depth and native mesh shadows. Official Godot 4.7 remains pinned, with the ordered Forward+ renderer opt-in and the spatial material route still selectable.

## Setup

For a square scalar terrain on the ordered Forward+ route, add a `BezierCachedShadow3D` to the terrain's world and assign its `terrain` and `sun`. Use the existing adaptive and ordered terrain route with `adaptive_lod`, `reference_port` and `reference_order_gpu` enabled, interpolated normals and the World Explorer terrain material. The ordered path requires single-sample scene attachments and its usual compositor capability checks. Inspect `shadows.stats()` for the cache and `terrain.rendering_counts().ordered_gpu` for actual terrain submission. A dry scene requires just that provider. Register rigid ordinary mesh casters explicitly in `casters`.

Save the authored `BezierMeshMaterialAssignment` and referenced `BezierSurfaceMaterial` as Godot resources. Reference the same authored surface in multiple assignments to share its inputs. Duplicate the surface resource explicitly to edit independently. Assignment generates a separate transient material and sets the mesh instance’s explicit material override.

```gdscript
var assignment := ResourceLoader.load("res://materials/slate.tres") as BezierMeshMaterialAssignment
var receiver := assignment.assign(mesh)
if receiver != null:
    shadows.receivers.append(receiver)
    # Optional. Only register with the projector when this instance uses wet light.
    if projector != null and assignment.receives_wet_light:
        projector.mesh_receivers.append(receiver)
```

Assign `projector.shadow_provider = shadows` in a wet scene. Keep one provider and one optional projector per terrain. Existing projector scenes and `BezierWetReceiverMaterial.from_standard()` still work. Register legacy adapters with the projector as before, or with the independent provider when a dry scene needs them. Save the authored assignment resource and recreate the runtime material on load. Use `refresh_surface()` on generated bindings after an explicit shared surface edit.

Ordinary opaque meshes use mesh UVs and shared surface color, albedo texture, repeats, roughness, metallic, tangent-space normal map and paper finish. Mesh coordinates use the UV mapping subset of the shared material contract. Terrain retains its asset-metre mapping and separate layers. The portable terrain/document codecs and legacy terrain exports retain their current fields and texture IDs. Native authored assignment resources retain Godot texture references.

The provider publishes source-space projection, bias and light direction independently of water. Godot's native attenuation still supplies ordinary mesh shadows on compatible receivers. The compatible shader recognizes the chosen directional contribution by direction, with a dot-product threshold of 0.99999. Give other directional lights affecting the same receiver distinct directions outside this tolerance, or separate their receiver layers. Direction matching cannot distinguish coincident lights with the public shader inputs. Ambient and other light contributions remain independent. Compatibility uses the native material and wet-light path with no custom shadow texture. Use per-pixel lighting for the compatible material’s directional callback. Cached shadow binding also requires the active ordered terrain path. Set the assignment’s cached-shadow flag to control one receiver, the terrain’s cast flag to clear and rebuild terrain depth, or the selected light’s shadow flag to turn off its shadow contribution.

The supported planar path reuses compatible materials for registered rigid opaque meshes wholly above the clip plane on the ordered route. Crossing meshes use clipped native fallback materials. Skinning, transparent casters, clipped addon shadow receivers, general XYZ rendering and further optical services have separate scope.

## Source and verification

World Explorer's `viewPatch`, `renderTerrain` and `frame` map to the existing shadow geometry bins and draw in `v9_light/projected_pass.gd`. `v9_light/visibility.gdshaderinc` still implements the same bias and 3×3 depth comparison. `drawProjectedLight` maps to the existing trajectory and deposit shaders which borrow that same retained texture when projection is active. The dry provider runs no height bake, trajectory or irradiance work. Main and mirror terrain share the same texture handle, and registered moving casters update a distinct depth layer. [Pinned World Explorer source](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L729-L835).

The original engine-hook proposal in the historical ordered terrain report was superseded by the owner's stock-engine compatible-material decision in #98.

The dry fixture mounts the native terrain, camera and lights without instantiating water or projection. It records one static draw for 36,864 cells and zero height bake, trajectories and deposition. Clearing and rebuilding depth and toggling a mesh receiver leave the retained texture handle stable. The terrain shadow and a separate unregistered native mesh caster each reduced sampled receiver luminance by 0.063. An unrelated directional light added 0.123 at the same receiver. Two independent worlds bound distinct shadow textures while sharing one authored resource. Assignment save/reopen and provider disposal cleared the previous runtime bindings.

The wet fixture measured a 0.126 terrain-shadow luminance change on the existing bridge and zero change on the unmodified native control. It confirmed ordinary opaque and transparent depth, a moving caster on terrain, a compatible mesh in the planar mirror, binary terrain reload, and reuse of the retained map when projected rays changed from 36,864 to 6,400 to zero. [Dry report](evidence/compatible-materials/dry-direct.json) · [Wet report](evidence/compatible-materials/wet-direct.json).

The exactly matched geometry output includes 180 numeric fingerprints and 540 paired-view checks. Frozen HTML, golden fixtures and historical measurement records retain their existing bytes. [Planner probe](evidence/compatible-materials/planner.json) · [Paired-view probe](evidence/compatible-materials/same-frame.json).

## Reproduce on pinned Godot

Stage and sign both hosts with the existing `yarn native:projects check` and `export` commands. Use the exported executables for pacing and the staged example project for the fixture. On the tested Mac, select Forward+ on Vulkan and keep one graphical process active during a timing run.

```sh
"$GODOT" --path "$STAGED_EXAMPLE" --rendering-method forward_plus --rendering-driver vulkan \
  --audio-driver Dummy --script res://performance/cached_shadow_check.gd -- "$CAPTURES"
"$GODOT" --path "$STAGED_EXAMPLE" --rendering-method forward_plus --rendering-driver vulkan \
  --audio-driver Dummy --script res://performance/ordered_terrain_check.gd -- "$CAPTURES"
"$SIGNED_GAME" --rendering-method forward_plus --rendering-driver vulkan --resolution 2720x1796 \
  --audio-driver Dummy -- --performance-proof "$CAPTURES" large-world \
  --performance-v9-order --performance-v9-port --performance-gpu-water \
  --performance-sustained --performance-path=orbit
```

Append `--performance-v9-direct` after the user-argument separator to exercise direct ordered submission. Run the same signed timing arguments for the modeler without the window resolution override. The modeler workload maximizes its native workbench and reports its actual scene framebuffer. Use `owner` without the path restriction for the sustained owner workload. Record `pmset -g therm` before and after each signed run. Host render completions, browser animation callbacks, scoped GPU timings and physical display presentation are distinct measures.

All 16 fresh browser-to-native comparisons passed the existing limits. Both native submission paths reproduced all 28 frozen GPU replay lists with identical chart membership, density and order. The two geometry-only opaque-water captures varied between repeated launches of the same baseline and the same candidate. The normalized channel MAE was 0.00096–0.00100 within the baseline/candidate repeat sets and 0.00097–0.00098 across builds. [Browser comparison](evidence/compatible-materials/visual-comparison.json) · [Geometry-only repeats](evidence/compatible-materials/geometry-capture-repeat.txt).

Both submission paths differ from the #97 legacy receiver fixture by two one-level red-channel samples. The sampled receiver luminance is identical, and the before/after reload images remain byte-identical within the candidate run. The changed pixels occur on the receiver in the shadowed view and the two reload captures.

## Signed full-quality pacing

The pinned official Godot 4.7 stable macOS exports used Vulkan 1.2.334 on the Radeon Pro 5300M. Both rendered an actual 2720 × 1796 framebuffer, with the modeler maximized. The #97 export tree matches accepted merge `6685e44`. Settings and framebuffer fields matched across the baseline and candidate for both the owner workload and the 384-unit, 96 × 96 sustained large-world orbit. VSync remained enabled. Each large-world entry covers three 90-frame repeats.

| Host and run | p50 / p95 / p99 (ms) | Over 16.67 ms | Render completions/s |
| --- | ---: | ---: | ---: |
| Game, paired #97 baseline | 16.67 / 16.92 / 17.35 | 133/270 | 60.02 |
| Game, #98 first | 16.66 / 16.92 / 17.46 | 124/270 | 60.02 |
| Game, #98 cooled repeat | 16.66 / 16.90 / 17.28 | 125/270 | 60.02 |
| Modeler, paired #97 baseline | 16.65 / 16.92 / 21.42 | 126/270 | 60.02 |
| Modeler, #98 first | 16.66 / 16.89 / 18.31 | 133/270 | 60.02 |
| Modeler, #98 cooled repeat | 16.67 / 16.91 / 18.31 | 136/270 | 60.03 |

All listed large-world pairs began and ended at 100% CPU speed limit. The first #97 game large-world run overlapped local checks and is retained as an unpaired observation. The cooled owner repeats had candidate p95 intervals of 17.11–17.29 ms in the game and 17.11–17.28 ms in the modeler, against 17.14–17.26 and 17.09–17.27 ms for the paired baseline. The owner modeler baseline and candidate ended at 95% and 93% CPU speed limit respectively. The report records each phase's p50/p95/p99, completion rate and over-budget count. [Full timing summary and phase counters](evidence/compatible-materials/timing-summary.json.gz) · [Thermal snapshots](evidence/compatible-materials/thermals.txt).

| Large-world cooled median | Game #97 | Game #98 | Modeler #97 | Modeler #98 |
| --- | ---: | ---: | ---: | ---: |
| Main planner (ms) | 4.589 | 4.634 | 4.593 | 4.509 |
| Mirror planner (ms) | 3.910 | 3.914 | 3.925 | 3.850 |
| Projected-light controller (ms) | 0.204 | 0.228 | 0.203 | 0.227 |
| GPU trajectory (ms) | 0.109 | 0.113 | 0.068 | 0.070 |
| GPU deposition (ms) | 0.267 | 0.264 | 0.252 | 0.258 |
| Main viewport GPU (ms) | 8.871 | 8.901 | 8.796 | 8.739 |

Both hosts retained median main/mirror runs of 2,718/1,756, one API submission per view, and 70,124/45,796 upload bytes. During the candidate orbit, the one static-cache update comprised five draw groups. No native terrain shadow batches or moving-caster draws were submitted, and projection still traced 36,864 rays. The earlier [#97 browser timing](exact-planning.md#initial-signed-full-quality-timing) recorded animation callbacks and scoped GPU time. The signed figures above measure render completions, with no display-presentation timestamp measurement.

Of 123 fixed-pose comparisons, 115 were pixel-identical, including all 34 signed captures against #97. The additional transparent foreground control increased red by 0.259 over terrain, with the fully occluded transparent and opaque background controls matching the unobstructed terrain. [Signed capture comparisons](evidence/compatible-materials/signed-image-delta.txt) · [Transparent depth controls](evidence/compatible-materials/wet-direct.json).

The signed graphical workbench reopened the authored assignment, put the compatible material on a native mesh in its actual preview, and refreshed its color. The measured RGB vector distance at the sampled mesh pixel was 0.631. The workbench, document and generator assertions passed. [Signed workbench report](evidence/compatible-materials/workbench-signed.json) · [Native modeler capture](evidence/compatible-materials/modeler-compatible-preview.jpg).
