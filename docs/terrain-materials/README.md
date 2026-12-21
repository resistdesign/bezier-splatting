# Terrain material layers and painted textures

The workbench and independent preview use a procedural grass, soil and shoreline sand material derived from the World Explorer palette and its slope and shoreline rules. It uses nonperiodic grain in terrain space and needs zero texture files. Existing unlayered assets continue to use their base material. The [authored example](samples/painted-terrain.bterrain) uses a tiled albedo, an optional tangent-space normal map and a painted blue mineral layer that crosses patch boundaries. It also includes a [runtime envelope](samples/runtime.json) and its three texture dependencies.

## Author and bind layers

- Create a `BezierTerrainMaterial` in the `BezierTerrain3D.terrain_material` slot to author directly in a native scene. Give it a `BezierSurfaceMaterial` base and up to two ordered `BezierTerrainLayer` overlays. Later layers blend over earlier ones. Leave the slot empty to use the portable asset's materials. An explicitly assigned native stack takes precedence over the portable stack and the legacy flat override.
- A surface supplies opaque albedo, roughness, metallic, optional albedo and normal textures, normal strength and a `paper` finish. Defaults are green albedo, roughness 0.95, metallic 0, no maps, normal strength 1 and a repeat every 3.125 asset metres. The **Surface UV** mode instead repeats across the full normalized terrain domain. Paper adds filtered grain, reduces specular and metallic response and raises roughness toward a matte finish. Godot supplies lighting and shadows in both styles.
- Terrain layers multiply the ordered elevation and slope windows, shoreline weight, opacity and optional paint channel. Elevation and shoreline heights use authored source units. Slope is `1 − normal.y` from the analytic local surface. Defaults allow every slope and elevation, disable the shore rule and paint channel, and use opacity 1. A paint channel with an unavailable mask contributes zero. Two overlays can use any two of the linear R, G, B or A channels of one clamped texture. Paint storage is independent of carrier density and patch count.
- Use `refresh_surface_material()` after changing a nested native resource at runtime. Change an existing `ImageTexture` in place for an equal-size paint update. Visual edits need no replacement of the carrier or height evaluator. The native resources save in a Godot scene or resource file. Brush interaction and paint undo are tracked separately in #29.

Portable documents keep simple material IDs and the optional `heightfield.terrainMaterial` record, which holds ordered overlay IDs, their rules, a shoreline datum and the paint dependency ID. Common material records can reference albedo and normal dependencies, mapping and paper settings. Editable and runtime envelopes preserve these IDs. Terrain regeneration preserves the layer rules. Older readers that enforce the earlier schema reject the added keys. Plain legacy assets still pass through the existing codec.

Copy the sample directory into a Godot project's `res://` tree with its filenames intact. The optional addon importer recognizes `.bterrain`. Runtime import also reads the portable JSON envelope. Texture IDs resolve relative to the original `res://` document. For imported files outside the project, set terrain `texture_bindings` with the dependency IDs and the corresponding Godot `Texture2D` resources. Explicit bindings also give selected-resource exports native dependency edges. For all-resource exports, adjacent imported textures are available through their project paths. Missing albedo uses tint, missing normal uses the analytic normal and missing paint disables the affected painted layers. `material_diagnostics()` reports missing or oversized bindings.

## Texture handling and limits

Albedo and tint are sRGB inputs. Weights, roughness, metallic and normal-map data are linear. Forward+ samples sRGB sources in linear light. Compatibility converts its sRGB shader inputs for blending and converts the result to its expected output space. Normal maps use red and green tangent offsets and reconstruct positive Z. On terrain red follows +X and green follows the bitangent toward −Z. The texture projection uses chart coordinates plus the patch offset. It stays attached to the asset under camera changes, LOD, and instance placement. All overlays sample the same continuous chart domain and analytic slope/elevation. Join behavior for authored discontinuous controls follows the existing geometry rules.

Use lossless PNG or lossless WebP for masks. Enable mipmaps for albedo, normal and paint. Leave alpha premultiplication and alpha-border repair disabled for independent RGBA mask channels. The harness imports lossless mip chains. Tiled maps use repeat addressing and anisotropic sampling. A raw mask uses linear filtering and clamped addressing. The nonperiodic paper grain fades high-frequency detail as the pixel footprint grows. Imported textures can still show their own periodic patterns. [Godot shader color-space conventions](https://docs.godotengine.org/en/stable/tutorials/shaders/shader_reference/shading_language.html#using-source-color)

One base and two overlays can bind at most seven maps, with 1,024 pixels per side per map. Seven uncompressed RGBA8 1,024² textures with full mip chains are about 37.3 MiB, before engine alignment and temporary resources. The example shares one albedo, uses one 64² normal and one 128² paint map, for about 128 KiB at that format. Native references share texture resources across patches. Opaque depth and shadow coverage use the same carrier geometry. Alpha cutouts, triplanar projection, physically exact paper, streaming and arbitrary object UV/crease policies are outside this terrain slice. The reusable [surface resource](../../addons/bezier_splatting/rendering/surface_material.gd) and [shader sampler](../../addons/bezier_splatting/rendering/surface_material.gdshaderinc) take surface inputs independently of the [terrain-specific rules](../../addons/bezier_splatting/rendering/terrain_layers.gdshaderinc).

## Reproduce

Use pinned Godot 4.7 stable and Node/Yarn. Output directories must be new. The macOS export uses the repository's pinned templates and local ad-hoc signing.

```sh
yarn typecheck
yarn terrain:check "$GODOT" /tmp/bezier-materials materials
yarn terrain:check "$GODOT" /tmp/bezier-materials-compat materials-compat
yarn terrain:check "$GODOT" /tmp/bezier-materials-core materials-core
yarn landscape:check "$GODOT" /tmp/bezier-materials-landscape
yarn native:projects export "$GODOT" /tmp/bezier-materials-compat/project "$GODOT_TEMPLATES" /tmp/bezier-material-game
mkdir /tmp/bezier-material-game-captures
game='/tmp/bezier-material-game/BezierTerrain.app/Contents/MacOS/Native terrain proof'
"$game" --audio-driver Dummy -- export-check /tmp/bezier-material-game-captures \
  /tmp/bezier-materials-compat/native-reopened.png /tmp/bezier-materials-compat/default-grass-sand.png
```

The native harness verifies a 24-unit planar fixture with 16 patches, so cross-LOD image differences isolate material sampling from terrain approximation. It also captures the hilly default preview. The paint calibration compares half-weight white over black with a CPU-computed sRGB value. The test moves its camera through five poses and uses a separate mirrored viewport. With the sun held fixed, the shadow witness changes only the prop's participation in the caster mask.

## Native results

[Default grass and sand](evidence/default-grass-sand.png) · [Workbench viewport](evidence/workbench.png) · [Painted material](evidence/authored-main.png) · [Moved camera](evidence/authored-moved.png) · [Mirrored viewport](evidence/authored-mirror.png) · [Normal detail](evidence/native-normal-detail.png)

The 8-cell cap and 24-cell triangle reference differed by 0.01019 mean RGB channel values out of 255 on Forward+ at 480×320. No pixel exceeded a summed RGB difference of nine. The portable runtime re-open, native Godot scene re-open, editable material re-open and independent mirror comparison each reproduced their respective reference frames exactly. On Forward+, excluding the prop from the shadow mask changed 468 pixels. Compatibility passed the same linear paint and re-open checks. [Forward+ report](evidence/report.json) · [Compatibility report](evidence/compatibility-report.json)

The signed macOS debug export ran as a standalone Compatibility game. Its [authored scene](evidence/exported-game.png) and [default preview](evidence/exported-default.png) matched their source-project framebuffers pixel for pixel. [Export report](evidence/export-report.json)

Godot 4.7.stable.official.5b4e0cb0f, Intel Core i7-9750H, macOS 26.7.3 (25G342), Radeon Pro 5300M. Forward+ used Vulkan API 1.2.334. Compatibility used OpenGL 4.1 ATI-7.1.8. Viewport timings use 12 measured frames after eight warm-up frames at a fixed pose, with shadows active. VSync was disabled. Post-draw cadence and p90 are in the reports. Display-delivered FPS was unmeasured.

| Forward+ mode | Terrain triangles | Draws | Median CPU ms | Median GPU ms |
| --- | ---: | ---: | ---: | ---: |
| Adaptive, selected density 4 | 512 | 17 | 0.150 | 1.361 |
| Carriers, fixed density 24 | 18,432 | 17 | 0.098 | 1.122 |
| Indexed reference, density 24 | 18,432 | 17 | 0.098 | 1.501 |

The matched density captures differed by 0.036 mean RGB channel values out of 255. Relative times varied between the local runs, so these timings characterize this fixture and run. The adaptive scene used about 6.06 MB of engine buffers and 38.52 MB of engine textures, including native render targets and shadows. Compatibility's timing API returned no GPU timing. Mobile, other GPUs and large-world material throughput remain untested.
