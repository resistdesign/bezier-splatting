# Architecture decisions

This log records approved policy separately from measured technical decisions. It is intentionally small; add new ADRs through scoped issues and owner review. A decision being accepted does not establish implementation or test success.

## ADR-0001 — Standalone native authoring, shared addon and generalized surface direction

**Status:** Accepted product direction; documentation review tracked in [#46](https://github.com/resistdesign/bezier-splatting/issues/46). Production work pending.

**Context:** Browser labs proved a promising adaptive scalar Bézier-heightfield technique and demonstrated bounded water/lighting experiments. The owner wants a lightweight dedicated desktop modelling application capable of building landscapes and arbitrary 3D geometry, and a reusable runtime in native Godot games. The full Godot IDE is not the desired primary end-user editor. Existing [Estragon](https://github.com/papercraftgames/Estragon) native UI and [Estragon IDE](https://github.com/papercraftgames/estragon-ide) desktop work demonstrate a relevant technology family.

**Decision:**
- Export a standalone native Godot modelling app using a pinned reviewed Estragon SDK (Gogo/GGX reactive UI). Embed the actual shared Godot addon/viewport. The ordinary game runtime has no required Estragon/editor dependency.
- Production defaults to typed GDScript, Godot shaders and public engine APIs. New contributor tooling is TypeScript ESM with Yarn. No new Python/CommonJS or additional production language/runtime. Preserve historical experiments and evidence; migrate active tooling separately (#47).
- Rust via GDExtension is a conditional profiled optimization requiring separate owner approval; neither Rust-only editor nor engine fork is the starting assumption.
- Treat terrain as a compact scalar specialization; design shared basis/data contracts for vector-valued arbitrary 3D patch control nets, stable topology and explicit constraints. Keep authored geometry, transient GPU samples/carriers and physics approximations independent.
- Prove general native shapes early (#40), but deliver first playable terrain/water alpha (#38) before the scoped production modelling release (#60). Benchmark real geometry/quality/hardware; do not claim all modeling operations or universal speed.

**Alternatives considered:** full Godot editor addon/workspace (good game integration but heavier and constraining at authoring runtime); browser-based editor (builds on research but risks a second rendering implementation and preview divergence); independent Rust desktop application (potentially lean, but requires UI, engine/renderer integration and cross-platform maintenance and does not itself guarantee faster GPU rendering). A minimal Godot editor import convenience may still complement the standalone app.

**Consequences:** Two distributions with one runtime source, explicit engine/SDK pins, common format and tests, local offline authoring and native independent game installs. Initial object support is bounded to validated untrimmed patch topology/operations; later trim/animation work is separate. Renderer/SDK choices and actual performance still require proof.

**Evidence / follow-ups:** [Golden scenes](goldens/README.md), [#3 native integration](https://github.com/resistdesign/bezier-splatting/issues/3), [#4 format](https://github.com/resistdesign/bezier-splatting/issues/4), [#5 evaluator](https://github.com/resistdesign/bezier-splatting/issues/5), [#40 generalized proof](https://github.com/resistdesign/bezier-splatting/issues/40), [architecture](ARCHITECTURE.md) and [execution plan](EXECUTION_PLAN.md). Original research is evidence for the historical browser environment, not certification of the native product.

## Subsequent ADR requirements

New ADRs record status (proposed/accepted/superseded, explicit owner approval where needed), context, alternatives, decision, rationale, exact version/backend and reproducible evidence, limitations/consequences, linked issue/PR and migration/fallback. Initial open decisions to resolve through proof: #3 engine/SDK pins and renderer integration; #4/#40 general schema/topology and surface extension; #47 active tooling equivalence/limitations; #35/#59 hardware budgets and comparisons. Optional Rust/native extension or engine-fork changes require focused evidence and explicit owner approval before adoption.

## ADR-0002 — Native heightfield draws and optional RenderingDevice passes

**Status:** Measured spike, proposed for owner review in [#3](https://github.com/resistdesign/bezier-splatting/issues/3).

**Engine and authoring host:** Use official Godot 4.7 stable (`4.7.stable.official.5b4e0cb0f`) with the published, compatible Estragon SDK `v0.1.0-beta.70`. The reviewed SDK release descriptor lists this exact pairing. The Gogo/GGX workbench wraps the same `terrain.tscn` and native shader used by the independent scene. Godot owns transformations, viewport, depth, lights and shadows. See the [exact locks and artifact checksums](../spikes/native-rendering/toolchain.json) and [runnable proof](native-rendering/README.md).

**Decision:** Use a spatial shader on a Godot MultiMeshInstanced carrier batch for the initial terrain path. The vertex shader evaluates scalar Bernstein heights and analytical normals, then positions the carrier in local space. Node/RenderingServer own ordinary instance state, bounds, culling and shadow passes. The prototype declares the full displaced batch AABB. In production #10/#15 should limit batch size, draw submission and upload churn. Supply one explicit representation per pass. The triangle comparison shows the same surface, materials and light with a flat indexed input grid evaluated by the same shader. Instancing keeps carrier mesh storage small. Both representations rasterize triangles, and their measured performance depends on the scene and GPU.

**Alternative measured:** Forward+ and Mobile without MSAA can execute a bounded RenderingDevice compute pass at `PRE_TRANSPARENT` and read native opaque color and depth. The check dispatches one 8 × 8 workgroup per viewport and reads the resulting 512-byte storage buffer asynchronously. This used engine-owned opaque visibility. A separate custom draw-list renderer would need explicit target, pipeline, visibility and shadow integration. The spike chooses the spatial path for terrain and reserves the compositor hook for scoped later passes that need it. This measures hook viability rather than a head-to-head render of a second terrain implementation. GDExtension adds no needed capability here.

**Renderer policy:**

- Forward+ is the initial desktop target where supported. Its resolved-depth compositor callback is usable at single sample and 4× MSAA on the tested Vulkan/MoltenVK path.
- Mobile is the initial Android candidate. The single-sample viewport supports the native transparent material and the pre-transparent compute hook. Godot 4.7 Mobile lacks the post-opaque callback and does not resolve MSAA depth for the compositor. On the tested Mobile/Vulkan path the 4× MSAA spatial material also produced no usable reconstructed depth. Keep Mobile MSAA for the opaque path and require single-sample rendering for the demonstrated depth-dependent effects.
- Compatibility supports the spatial terrain, native object depth, shadows and the transparent depth probe on tested OpenGL. It has no compositor compute path. Limit it to features demonstrated through spatial materials or separately validated low-end alternatives. Depth textures used by spatial shaders belong to the active viewport.
- Select these modes explicitly. An unsupported feature needs a visible capability decision at its owning milestone. No engine fork or alternative authoring renderer is selected.

The Radeon Pro 5300M passed all three source-project renderer configurations. The runnable local macOS export uses Compatibility because forcing Forward+ in the exported app stalled on Metal drawable acquisition. The Pixel 8 Pro passed Mobile and Compatibility in the Android debug export. The tested Intel UHD 630 Vulkan combination emitted engine pipeline compilation errors in both Forward+ and Mobile. Its terrain and per-viewport diagnostic results remain evidence for investigation, rather than support for shipping on that driver. Try Compatibility on an independently verified low-end driver before enabling that target.

**Depth and lifecycle:** Godot 4.7 uses reverse-Z. The spatial terrain writes local `VERTEX` and leaves projection and depth to Godot. The transparent diagnostic reconstructs view space with `INV_PROJECTION_MATRIX`. Vulkan depth uses the [0, 1] NDC range, and Compatibility maps the sampled depth to [-1, 1] before unprojection. The compositor dispatch and frees use the render thread. Scene texture RIDs are borrowed only during the callback. Each effect owns its shader, pipeline, sampler and output buffer. Readback is asynchronous, and result publication is deferred to the scene thread. Separate viewports have separate worlds, cameras and effect state. The code samples view 0, and later multiview work must explicitly route the correct array layers and per-eye projections.

**Evidence and follow-up:** The [spike guide](native-rendering/README.md) links the actual captures, reports, measured resource limits, backend and device checks. Establish performance budgets and coverage on additional physical targets in [#35](https://github.com/resistdesign/bezier-splatting/issues/35). Keep water, reflection, refraction, caustic receiver integration and their pass lifecycle in #17–#23. Validate per-eye attachment routing with real multiview hardware before advertising XR support. Windows, Linux, UHD 610 and other desktop drivers require their own validation.

## ADR-0003 — Shared portable scene and scalar terrain contract

Proposed for owner review in [#4](https://github.com/resistdesign/bezier-splatting/issues/4). Historical v8/v9 interpretation is verified. The XYZ topology revision is provisional.

The editor and ordinary Godot games require one native contract for authoritative geometry and instances. Frozen v8/v9 exports already establish a scalar grid. The pinned Godot JSON reader accepts some malformed syntax and changes some of the archived binary64 values in a parse/serialize round trip.

Use UTF-8 JSON with a common scene object inside versioned editable and runtime envelopes. Preserve the legacy v1 payload and all its numeric values on import. Use the checked-in schema for structural checks and a shared typed GDScript codec for exact binary64 input and cross-field validation. Give instances stable references to objects, layers and materials. Encode heightfields as scalar patches and give XYZ topology its own revision and explicit control/edge ownership. Treat derived artifacts as advisory and keep editor commands and preferences outside the portable scene.

Separate editor and runtime geometry schemas would duplicate migrations and give preview and runtime different interpretations. Storing every heightfield as a vector net would discard the scalar specialization. A binary wire format adds versioning and tooling cost before there are measured size or load bottlenecks.

The archive retains both original v1 shapes and can deterministically migrate authoritative coefficients and domain into a new document. The validator proves explicit XYZ structure, oriented C0 joins, regularity in its conservative chart subset and manifold edge/vertex incidence. Smooth flags carry intent pending derivative checks in #5/#40. #40 decides whether to retain or revise provisional XYZ topology. Consult the [contract and reproduction guide](asset-format/README.md) for limits, canonical encoding, test fixtures and migration rules.
