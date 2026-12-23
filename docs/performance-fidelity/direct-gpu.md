# Experimental scene-integrated GPU water

The #92 continuation applies the frozen reference's nearest-depth and single optical-resolve strategy to the shared Godot addon. `BezierWater3D.OpticalMode.GPU_RESOLVED` selects it on a graphical, single-sample Forward+ camera. The production node still defaults to `RESOLVED`. The existing material path remains available without the experiment, including on Compatibility. Mobile, MSAA, XR, reference-triangle mode and a second direct water effect on one camera are outside this prototype. Unsupported configurations expose their reason through `optical_capabilities()`.

## Passes and resources

```mermaid
flowchart LR
  Terrain[Native terrain, shadows and ordinary opaque meshes] --> Scene[Godot scene color and reverse-Z depth]
  Projected[Projected-light ray accumulation] --> Terrain
  Mirror[Clipped adaptive reflection viewport] --> Resolve
  Plan[Existing water culling, density and joined edges] --> Charts[Retained chart buffer and index grids]
  Wave[Shared analytical wave spectrum and phase] --> Depth
  Wave --> Resolve
  Charts --> Depth[Water-only raster depth]
  Scene --> Snapshot[GPU opaque color and depth snapshot]
  Snapshot --> Resolve[One nearest-visible optical triangle]
  Depth --> Resolve
  Resolve --> Attachments[Godot scene color and merged reverse-Z depth]
  Attachments --> Transparent[Ordinary transparent objects and scene post-processing]
```

| Frozen procedure | Shared addon candidate |
| --- | --- |
| `drawWaterTiles` and `waterDepthOnly` submit adaptive displaced carriers | Uses the same water-node cull, density budget, joined boundaries and animated height as the current native path. Explicit indexed raster uses a compact four-integer chart record. The current native indexed surface samples remain the depth geometry, so carrier construction is still a native adaptation of the original tangent tiles. |
| `resolveWater` resolves nearest water against opaque scene depth once | Water-only D32 depth clears to reverse-Z far. One triangle compares nearest water against an immutable snapshot of the real opaque attachments and evaluates optics only on surviving pixels. It writes original raster depth into the engine attachment for subsequent native depth tests. |
| Visible-interface reconstruction and wave, refraction, reflection and attenuation | The RD resolve reconstructs the sampled interface from native depth and the engine's render projection. Native spatial and RD paths share the wave and optical shader kernels. Authoring color, absorption, tint, reflection and sun parameters remain independent. |
| Reflected view, cached shadow map and projected-light trajectories | Reflection stays live and shares the existing clipped, adaptive native mirror path. Godot still owns ordinary scene shadows. Projected receivers retain their ray budget and use the same phase as water. The previous stock Compatibility point-carrier probe failed at shader compilation. |

[World Explorer v9 pass scheduling](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-World-Explorer.html#L806-L881) · [Earlier resolved-water implementation](https://github.com/resistdesign/bezier-splatting/blob/a2925f587b9dd32b243a3c62f21e1a8392bfce4d/Bezier-Splat-Lab-Resolved-Water.html#L652-L679) · [Compatibility point probe](pacing.md#reference-point-primitive-probe)

The camera-local effect publishes immutable chart and parameter snapshots from the scene thread. The render callback creates and frees device resources on the rendering thread. It uploads the chart table only when the retained submission changes and reuses index buffers by density. Scene attachment RIDs are borrowed during the callback, and size or attachment replacement rebuilds private framebuffer state. The device schedules dependencies between snapshot, depth and optical draws through the declared sampled and attachment resources. There is no runtime GPU-to-CPU readback. The GPU snapshot is an explicit raster copy because stock single-sample scene attachments do not carry transfer-source flags, and sampling the same attachment being written would create texture feedback. Forward+ uses the engine's single-sample render projection with reverse-Z and jitter already applied. MSAA would require a tested rule for both the multisample depth attachment and the opaque resolve, so it selects the existing path. [Godot compositor](https://docs.godotengine.org/en/stable/tutorials/rendering/compositor.html) · [Pinned scene callback order](https://github.com/godotengine/godot/blob/4.7-stable/servers/rendering/renderer_rd/forward_clustered/render_forward_clustered.cpp#L2367-L2428) · [Pinned texture usages](https://github.com/godotengine/godot/blob/4.7-stable/servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.cpp#L795-L835) · [Pinned projection implementation](https://github.com/godotengine/godot/blob/4.7-stable/servers/rendering/renderer_rd/storage_rd/render_scene_data_rd.cpp#L42-L68).

## Repeat the checks

Use the [pinned Godot and Estragon staging and signed export commands](README.md#reproduce-the-timed-runs). Launch the two binaries individually. Use the modeler's actual maximized subviewport size for the game and for the pinned v9 browser. Append `--performance-sustained` after `owner` for three 90-frame repeats. For a same-backend control omit `--performance-gpu-water`. For the Compatibility control omit the renderer and driver overrides as well.

```sh
yarn water:optics-check "$GODOT" "$ROOT/gpu-optics" render forward_plus
yarn visual:native "$GODOT" "$FIXTURES" "$ROOT/gpu-visual" forward_plus generated gpu-water
yarn visual:compare "$BROWSER_CAPTURES" "$ROOT/gpu-visual/captures"
mkdir "$ROOT/gpu-modeler" "$ROOT/gpu-game"
"$ROOT/modeler/BezierModeler.app/Contents/MacOS/Bezier Splatting Modeler" --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy -- --performance-proof "$ROOT/gpu-modeler" '' --performance-gpu-water
"$ROOT/game/BezierTerrain.app/Contents/MacOS/Bezier Terrain Example" --rendering-method forward_plus --rendering-driver vulkan --resolution 2720x1796 --audio-driver Dummy -- --performance-proof "$ROOT/gpu-game" '' --performance-gpu-water
```

## Large-world allocation

The existing near-first allocator reserves the minimum density for every surviving chart, then spends the remaining cells in stable depth order. The large-world trace shows that the budget binds. Once distant charts can no longer spend an extra cell, reusing the current integer density cap skips recalculating the same square root for the budget-limited suffix. Density quantization, caster retention, tie order, seams and the hard cell budget are preserved. The focused native probe uses the actual generated 384-unit landscape and renders no frames during the measured planner calls. Run it against both staged revisions.

```sh
"$GODOT" --headless --path "$ROOT/projects/example" --script res://performance/planner_probe.gd
yarn lod:check "$GODOT" "$ROOT/lod" core
```

This change does not replace native terrain submission. The large-world readout attributes the main planner, group update, mirror and projected receiver costs separately. The main planner remains the dominant measured CPU component. Native shadows still render ordinary scene casters, and the point-trajectory optimization was not adopted. Moving that work to shader buffers would also need a depth, materials and shadow submission contract with the native scene. The current compositor does not schedule custom terrain into Godot's shadow passes.
