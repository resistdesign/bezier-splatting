# Architecture — Bézier Splatting
**Status:** Owner-approved product direction (#46); production implementation pending. The frozen browser research and its golden-scene verification (#2 / #45) are evidence; this target architecture is not.

## 1. Product

A dedicated local-first native desktop **modelling application**, plus a reusable Godot game-runtime addon for mathematical surfaces. Design for terrain, water, architecture, props and arbitrary 3D objects. First ship a playable terrain/water authoring slice (#38); next ship bounded general modelling (#60). Do not hold terrain hostage to every advanced modelling capability, but do not hard-wire the production renderer to terrain. Character deformation, trimmed surfaces/holes beyond the supported regular topology, streaming and Blender interoperability are later evidence-led expansions.

The user works in a purposeful modelling workbench — asset navigation, native 3D viewport, object and patch selection, control nets, tool modes, properties, materials, environment, undo/redo, save/load, and game export. Not a full Godot scene/script IDE clone. Keep a desktop-friendly square-corner interface, native file dialogs, keyboard shortcuts, DPI scaling, accessible control labels and responsive layouts. Use existing Estragon native typed controls, reactivity, stable composition and preview practices rather than inventing an independent UI runtime. Keep files local and usable offline; no backend/cloud account is required.

## 2. Deployment and ownership

```mermaid
flowchart TD
    UI["Standalone desktop modeller<br/>Estragon · Gogo/GGX · Godot"]
    DOC["Editor documents, commands, undo, asset management"]
    ASSET["Portable versioned authored geometry / scenes"]
    CORE["One reusable native Godot addon<br/>Typed GDScript + shaders"]
    GPU["Adaptive GPU splats · native depth, light and materials"]
    PHYS["Independent geometry queries and physics proxies"]
    GAME["Ordinary Godot game<br/>desktop / Android targets"]
    UI --> DOC
    DOC <--> ASSET
    UI --> CORE
    ASSET --> CORE
    GAME --> CORE
    CORE --> GPU
    CORE --> PHYS
```

The editor is an independently distributed exported Godot app, not the full running Godot editor. Godot owns actual viewport, platform input, SceneTree, transforms, lights and physics. The preview uses the exact shared runtime addon and authored asset data within its native Godot scene; no streaming substitute image, browser rendering fork or second evaluator in the UI. A small Godot import/inspector plugin can improve installation and usage in game projects, but it is not the primary editor.

### Dependency boundaries

| Module / proposed ownership | Responsibilities | Must not depend on |
| --- | --- | --- |
| Portable format | Versioned schema, semantic IDs, transforms, material/texture references, geometry and validation, migrations | Estragon, GPU handles, transient selection |
| Native geometry core (addon) | Basis, scalar/vector evaluator, topology, bounds, query contracts, generation and geometry edits that are reusable | Authoring widgets, renderer-private state |
| Native rendering (addon) | GPU coefficient upload, adaptive sampling, carrier draws, depth, materials, light/shadow, water/receiver passes, resource lifetimes | Editor UI, collision resolution |
| Physics/query layer (addon) | Analytic/numerical queries, independent collider generation and safe revision replacement | Frame-dependent visual density |
| Standalone authoring app | Gogo/GGX composition, document and command service, inspectors/gizmos, file workflows, native preview | Separate rendering math, external compiler/runtime dependency at end-user launch |
| Ordinary game/demo | Addon, authored asset and normal Godot scenes/gameplay | Estragon editor, Node/Yarn, Python or CommonJS |
| Contributor tooling | TypeScript ESM/Yarn, setup/test/capture/report/package orchestration | Production dependence on its process |
| Historical research | Frozen browser HTML, archived native software scripts, golden data and measurements | Changes to preserve modern build convenience |

The [native build guide](build/README.md) maps the source layout and staged projects. The standalone project in `apps/modeler` and the ordinary game in `examples/terrain` stage the same `addons/bezier_splatting` source. #8 and #24 extend the installable addon and authoring workflows respectively. The historical paths remain available.

## 3. Production stack

| Component | Decision |
| --- | --- |
| Editor UI | Estragon (released/pinned SDK), Gogo/GGX with supported typed reactive models and native controls |
| Native orchestration, CPU geometry, resource/import and gameplay interfaces | Typed GDScript, Godot public APIs |
| GPU | Godot spatial shaders and/or native compatible GLSL shader/RenderingDevice paths, chosen by measured #3 proof |
| Dev/test/package utilities | TypeScript ESM + Yarn, with version locks; native Godot proofs |
| Rust | Not default. Profile first; optional GDExtension module only after owner-approved scoped ADR and actual advantage including build/export cost, fallback, memory/safety and target support. |
| Browser prototype | Frozen WebGL research, valuable comparison. Not a required end-user or editor renderer. |

No new Python, CommonJS, JavaScript automation, npm/npx/Bun workflows or extra runtime language toolchain. Keep original historical research commands truthful; #47 migrates active orchestration, while #2's frozen evidence remains reproducible in its original environment. Prefer one reviewed released Estragon SDK/checksum and compatible exact Godot pin; #3 resolves compatibility from live SDK contract and tests. Do not assume all Godot 4.x versions or render methods are equivalent. Reuse [Estragon](https://github.com/papercraftgames/Estragon) native runtime/compilation and [Estragon IDE](https://github.com/papercraftgames/estragon-ide) desktop patterns; no unrelated code-editor, SDK-manager, subprocess preview or project-toolchain requirement in the modelling app.

## 4. Geometry and asset contracts

The [portable asset contract](asset-format/README.md) specifies the legacy terrain envelope and the shared editable/runtime JSON scene. The Godot codec and both scene consumers use the same schema and cross-field rules. The XYZ tag remains provisional until #40.

The [terrain addon](addon/README.md) projects validated portable data into a native resource snapshot and an ordinary Godot scene instance. Its editor import adapter is optional. The node owns placement and material overrides, while the resource retains authoritative controls in source units and exposes the unit conversion to consumers.

### One mathematical surface family, specialized storage

The existing terrain export is a Y-up scalar bicubic grid: each patch stores 16 height controls with an X/Z domain. Keep those coefficients, row/axis order, world extents, generator provenance and legacy collision semantics exactly compatible. Derive collision samples and any power-basis, textures or bounds from authoritative controls; never overwrite controls with derived results.

The generalization is a piecewise vector-valued bicubic parameterization. For each untrimmed patch, define

```text
P(u,v) = sum(i=0..3) sum(j=0..3) B_i(u) B_j(v) C_ij
0 <= u,v <= 1; C_ij = (x_ij, y_ij, z_ij)
```

Compute partial derivatives analytically and oriented normal from their cross product when nondegenerate; handle orientation, parameter reversal and degeneracy explicitly. Use shared scalar/vector basis functions and deterministic CPU/GPU reference vectors. Independent parameter scales, transforms, inverse-transpose normal transformation and bounds must be correct. Terrain stays a compact optimized scalar specialization, not a requirement to store full vector data for every grid.

### Editable topology and persistence

- Define stable geometry/object/instance/patch/edge/control IDs, ordered adjacency including edge reversal and patch orientation, shared boundary control ownership, explicit crease versus smooth continuity, domain and transforms, open/closed classifications, material/UV assignment/reference. Use C0 (shared position) and G1/C1 where appropriate to the chosen parameterization; distinguish tangent continuity geometrically from equal parameter derivatives. Validate non-manifold edges, invalid numbers, singular patches, unsupported topology, unknown versions and unsafe paths. Avoid promising arbitrary closed solids, trimmed NURBS or holes at first.
- #4 specifies the tagged versioned editable document and portable runtime format (JSON first, compact binary only by evidence); #5 adds common scalar/vector evaluator; #40 tests non-heightfield shapes and confirms or revises provisional general extension before production contract lock-in. #48 implements production general topology/resources later. Use independent data revision IDs and referential identity; no persistent dense triangle or splat cloud as authoritative data. Keep legacy v1 importer lossless and migrations explicit.
- Document commands operate on authored geometry. Store undo/redo transactions, selection/viewport, autosave recovery and editor preferences appropriately; runtime never depends on these UI artifacts. Use atomic validated save/import/export, clear error messages, safe local resource paths and versioned portable references. Linked asset instance versus independent duplicate must be explicit.
- Exact split/refinement changes control-net granularity, not necessarily the represented surface. A vertex/corner on the patch topology differs from an interior Bézier control handle. Extrude faces/edges by constructing connected appropriate side patches and supported caps. Loft/sweep/revolve curves using controlled polynomial approximation when rational/general shapes cannot be exact. Bound bevel/fillet and sculpt operations to validated topology; report fitting/continuity/unsupported cases instead of destructive silent approximations. Boolean/trim and character rigging are separate research.

## 5. Rendering, lighting and physics

### Render contract

The pinned World Explorer algorithms define the performance reference alongside the rendered appearance. Preserve measured optimizations for adaptive terrain, shadow caching, the reflected view, nearest-water resolve and projected illumination. Compare changes on matched actual browser and native static and moving workloads, including close shoreline orbit. Record native backend adaptations and seek owner approval for material algorithm departures. [Execution strategy and performance workloads](performance-fidelity/README.md).

The frozen source specifies the implementation. Port its tangent carriers, Horner evaluation, adaptive sampling and culling, independent light-space cache, ray and optical passes into the shared addon. Measure actual selected charts, pass inputs and execution work on both hosts. Visual agreement is one acceptance check. Any material change to the procedures or work distribution requires explicit owner approval supported by matched evidence. [Source-to-native algorithm mapping](performance-fidelity/algorithm-port.md).

The ordered Forward+ experiment records the actual tangent terrain draws into the native scene depth and color. The main view, mirror and projected entry share the static terrain shadow result, with a separate light-space contribution for registered moving meshes. The selected directional shadow provider operates in dry and wet scenes. Effects with earlier depth and normal dependencies retain the documented integration boundaries. [Ordered terrain integration](performance-fidelity/ordered-terrain.md).

Use official pinned Godot and supported public APIs only. The modeler authors shared Bézier Splatting materials for terrain, XYZ surfaces and supported ordinary meshes. These materials opt independently into compatible light and effect services. Ordinary unmodified Godot materials retain native behavior. Cached shadow lighting is independent of water. [Compatible materials](performance-fidelity/compatible-materials.md).

Bézier Splatting defines its own specialized geometry, visibility, shading and pass algorithms. Godot provides the viewport, transforms, ordinary geometry, lighting, physics and supported low-level graphics access. The shared addon can schedule explicit GPU work inside a Godot scene when it preserves the reference strategy and scene interoperability. Keep scalar and XYZ evaluation separate from material assignment and effects such as reflection, transmission and projected light. The #92 water experiment follows this boundary and is opt-in pending measured adoption review. [Direct GPU evidence](performance-fidelity/direct-gpu.md)

Render sample positions, analytic tangents/normals, footprint and depth from patch coefficients at runtime. Godot carrier quads may use rasterization triangles; no claim of triangle-free hardware. Use fixed-density reference mode, adaptive screen-space error/culling, conservative control hull and footprint bounds, view-specific visibility for main/reflection/shadow passes, and diagnostics/statistics. Maintain stable surface material/UV coordinates independent of sampling. A persistent dense visual mesh is not required; diagnostic/dense triangle baselines and optional interchange/physics proxies are valid and kept distinct.

The initial heightfield proof #3 must show shared scene depth in both directions, lighting integration and viable later water hooks. Evaluate SpatialShader/RenderingServer/MultiMesh versus RenderingDevice/compositor and specific feature limits of Forward+, Mobile and Compatibility; no unsupported engine fork or separate framebuffer overlay. Record reverse-Z/clip conventions, resource lifetime/thread ownership, MSAA/viewports, depth/color access, fallback and unsupported capabilities. These are empirical decisions; do not preselect an incompatible backend from the product diagram.

#40 must prove a native upright/overhanging/closed surface with vector-valued controls, orientation, analytic normals, bounds, self/mesh occlusion, supported seam behavior and measured comparison. If research cannot meet proof, document reproducible blocker, owner disposition and bounded next step; do not call it production success. #49 generalizes the production path after initial terrain rendering; complicated silhouettes, folded patches, overdraw, overlap/coverage, degenerate derivatives and varying crease normals require independent correctness work. Share basis, carrier/depth/LOD/material infrastructure but specialize geometry error and bounds when required.

### Water and light

Separate analytical wave field, water geometry, nearest-depth resolve, refraction/thickness/Fresnel/tint, mean-plane reflection and projected light receiver modulation. Keep single wave/time/sun state and consistent resource revisions; no independent editor wave shader. Preserve #2 labs and evaluate grounded light concentration/depletion and receiver attenuation, cache validity, clipping, above/below water and scene motion. These are limited approximations, not exact global illumination/caustic conservation or fluid simulation. General curved receivers and reflections require distinct proof.

### Collision and picking

The geometry core is authoritative for terrain height/normal and independent bounded general-surface ray intersections. Use broad phase and bounded refinement in object space with correct nearest hit and transformations; report error and unsupported singular/ambiguous cases. For gameplay, choose native Godot heightfield/static mesh or appropriate dynamic convex proxy based on actual geometry and explicit support; rebuild dirty chunks/proxies independent of adaptive render density and swap safely at physics boundaries. Preserve collision through re-render LOD and edit undo. No universal exact collision guarantee.

## 6. Standalone editor workflows

- **Terrain authoring:** deterministic presets/seed, camera, patch selection, height controls, surface-aware sculpting, material painting, water/light, environment, placement and play preview. Render real native scene on app workstation; export portable assets to an ordinary Godot project with the addon.
- **Object modelling:** object/surface mode, topology (patch/corner/edge/control selection), XYZ transforms and control net, primitives, connect/weld/delete/extrude supported selections, profile curve operations, revolve/sweep/loft, exact refinement and bounded bevel/fillet, brush deformation, material assignment/painting and object reuse/instancing. Use explicit topology constraints and undoable native preview rather than a conventional mesh-only workflow.
- **Scene assembly:** native meshes/props, terrain and objects with transforms, linked instance versus copy, snapping, pivot, environment, physics profile and runtime export. No general code editor or full game-engine replacement. Ordinary game scripting remains the game's existing Godot workflow.
- Device-local view/quality settings should not mutate authored data; user can save project, inspect unsupported features and cancel long operations. Incrementally update touched patches, adjacent constraints, derived buffers, bounds, collider and cache revisions; no per-frame full rebuild or synchronous readback absent measured necessity. Estragon reactive UI binds to typed model/service changes; rendering and geometry work stay in native runtime.

## 7. Platform and distribution boundaries

| Target | Intent (not availability claim) |
| --- | --- |
| Intel MacBook Pro (2019) | Desktop editor and game baseline, AMD Radeon Pro 5300M / Intel UHD 630 tested separately when available; macOS architecture/signing documented |
| Ubuntu x86-64 / Intel UHD 610 | Desktop editor and game low-end reference |
| Windows x86-64 | Candidate desktop editor/game distribution; independent verification and explicit limitations |
| Apple Silicon / other desktop arches | Add after reviewed export and physical verification; not assumed |
| Pixel 8 Pro (Android arm64) | Ordinary Godot game runtime; editor is desktop-first |
| Browser/Web | Historical research only by default; later opt-in support if proven, not an implied editor or runtime capability |

Pin exact released Estragon SDK, Godot executable/templates and contributor tools. Editor exports a native package, can open/save locally without Node/Yarn or full Godot IDE. Addon is independently versioned/installed, normal projects use supported Godot APIs with no required UI/editor modules. Distinguish install/import/compile/smoke, actual physical GPU feature coverage and performance. Capability diagnostics where necessary; no fallback that silently changes semantics. Signing, distribution, notices, licensing and release publication need owner approval.

## 8. Evidence, decisions still to make and phased delivery

- Golden references from #2 provide pinned exports, math, visual and **software** benchmark evidence. #47 replaces the active #45 harness with TypeScript/Yarn. The [golden guide](goldens/README.md) links the archived harness, documents native software replay, and distinguishes it from physical device results. Preserve all pre-#45 experiments and #45 golden reference data.
- #3 selects exact engine/SDK pair and native rendering APIs with measured capability; no automatic version bump or mandatory Rust. #4/#5/#40 define format/evaluator/general proof and document limitations. #7 verifies pinned build, tests and contributor setup. #8–#16 implement terrain. #17–#23 add water/light. #24–#38 implement standalone terrain authoring and first playable alpha. #48–#60 deliver general objects and general modelling release. See the dependency-ordered [execution plan](EXECUTION_PLAN.md) and live [roadmap #1](https://github.com/resistdesign/bezier-splatting/issues/1).
- Benchmark the actual same quality and geometry: compare procedural/tessellated triangles and splats, native ordinary mesh mixing, small/large/near/far, dense objects, camera movement/reflection cache, terrain and water, and object deformation/tool latency. Record warmup/repetitions, FPS versus GPU estimate, CPU/GPU percentiles, draw calls/carrier triangles, actual framebuffer, render scale, material/light/shadow, memory and hardware driver. Report both successes and regressions. Budget 16.67 ms for a 60 FPS target only after direct measurements. Editor startup, idle memory and interaction stability are distinct from render throughput.
- The current repository has no root license at policy adoption. Do not infer public hosting grants redistribution permission; owner must decide licensing and external-asset acceptance before distribution.
- Approval here concerns product direction, not tested versions, performance budgets, exact algorithms or blanket platform support. Record empirical decisions in the reviewed [ADR log](DECISIONS.md) or linked ADRs (with date, status, alternatives, evidence/commands, limitations and consequences); link relevant issue and PR. Do not alter approved architecture without owner review.
