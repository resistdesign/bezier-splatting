# AGENTS.md — Bézier Splatting

Repository-wide instructions for contributors and coding agents. Read this file before editing, testing or publishing work. This repository is a PaperCraft Games project. The owner-approved direction is recorded in [#46](https://github.com/resistdesign/bezier-splatting/issues/46) and [Architecture](docs/ARCHITECTURE.md). Approval of a direction is not evidence of implementation.

## 1. Product and non-negotiable architecture

- Build one **standalone native desktop modelling application** on Godot, with the released Estragon SDK, Gogo/GGX and supported reactive native components. End users do not need the full Godot IDE or a browser/Electron shell. Use [Estragon](https://github.com/papercraftgames/Estragon) and [Estragon IDE](https://github.com/papercraftgames/estragon-ide) as reference projects, especially for native UI, pinned toolchains, offline installation and workbench workflows. Read their live docs/merged code when integrating. Do not copy their unrelated cleanup authorizations, release policies or engine-version claims.
- One shared, installable native Godot addon contains evaluation, data, rendering, materials, queries and physics integration. Use its actual scene/viewport renderer in the application and in ordinary Godot games. Godot owns SceneTree lifetime, rendering, transforms, input and physics. Keep authoring/UI and editor-import conveniences separate from game runtime. An exported game needs neither the modelling application nor Estragon, unless it independently chooses Estragon for unrelated game UI.
- Mathematical authoring is authoritative: scalar bicubic Bézier terrain heightfields and vector-valued bicubic XYZ patch surfaces for true 3D objects, stable topology and material/transform references. Keep portable authored data distinct from transient rendering samples/carrier primitives and independently controlled collision/navigation approximations. Preserve exact legacy `bezier-terrain-v1` data. Do not force arbitrary objects into height queries, require dense visual tessellation/baked point clouds, or make sampled splats persistent topology.
- Terrain and water are the first production slice. Early foundational #40 proves extending beyond heightfields, informs interfaces and must have an accepted disposition before #8/#9. Production object modelling is a separate required release track (#48–#60). General trims, complex topology, rigging/deformation, streaming and other research have separate issues. Support only measured and validated modeling operations; do not invent unsupported exact NURBS, solid modeling or physically exact optics.
- Native depth, ordinary geometry, scene lights/shadows and preview parity are required where the selected backend supports them. No parallel renderer for the UI, fake screenshots presented as native proof, or fullscreen overlay substituted for native scene integration.

## 2. Toolchain and coding policy

| Layer | Required default |
| --- | --- |
| Standalone UI and application composition | Released, pinned Estragon; Gogo/GGX; typed native integration |
| Runtime CPU, data, import, lifecycle, geometry, physics | Typed GDScript and Godot public APIs |
| GPU pipeline | Godot shader language / supported shader and GLSL compute path selected via #3 |
| New contributor scripts, tests/orchestration, generators of evidence, CI utilities | TypeScript ESM, Yarn, pinned toolchain; use native Godot tests where appropriate |
| Native acceleration | Optional Rust via GDExtension only after profiling, a separately scoped ADR/issue and owner approval; prove measured benefit, fallback and multi-platform build/export impact |

**Do not write new Python, inline Python, Python fallback, CommonJS or new JavaScript automation.** Do not use npm/npx or introduce Bun for contributor workflows. Node/Yarn may be contributor tools only, never required to run the distributed modelling app or game addon. Small shell entrypoints may invoke Godot, external installed utilities or Yarn/TypeScript; no hiding disallowed scripts inside shell, workflow YAML or generated files. Use the pinned SDK's supported native language/delivery path. Generated GDScript and vendor/transitive dependency output are not a license to author parallel runtime logic.

The historical checked-in HTML experiments, .py and .cjs files and frozen golden evidence are explicit legacy references, not our production stack. Preserve their paths/bytes and truthfully document their original environments. Issue #47 owns replacing active legacy orchestration with TypeScript/Yarn, without modifying frozen fixtures/hashes/captures or pretending new and old backends are equivalent. No new product dependency on them. If a proposed integration truly requires a disallowed language or engine fork, stop with evidence and ask the owner for a specific decision; do not silently make an exception. A Blender-side addon is a separate decision, not permission to add Python.

Use typed explicit APIs, small cohesive modules, stable IDs, deterministic data transforms, and single ownership of engine objects/GPU handles. Prefer existing platform capabilities before a custom platform/framework. Avoid unbounded per-frame work or readback; profile before optimizing. Keep editor models and high-frequency render state distinct; use Estragon's supported signal-driven, retained composition rather than full per-frame UI reconstruction.

## 3. Source of truth and task startup

1. Read [Architecture](docs/ARCHITECTURE.md), [execution plan](docs/EXECUTION_PLAN.md), the live [roadmap #1](https://github.com/resistdesign/bezier-splatting/issues/1), task issue, related ADRs and actual merged code. The roadmap tracks dependencies and release gates; live issue states and merged evidence govern status. Historical research does not prove current production support.
2. Inspect Git status/history and the entire repository open-PR list (including draft/docs/research). Confirm the prior delivery PR is merged, not merely closed. Confirm all dependencies have accepted evidence and the owner has chosen the task. If a PR is open, review/finish that PR; no competing, stacked, replacement or successor task. If closed without merge or the dependency is blocked, record the blocker and ask the owner how to proceed.
3. Every assignment is a GitHub issue with complete, scoped requirements and acceptance criteria. A Codex/chat assignment is **at most two concise sentences**, points to the issue, and never duplicates its contents.
4. Record a concise implementation/checkpoint plan on the issue before work. Start a dedicated local branch from latest accepted `main`. Inspect status; do not destroy another contributor's work, reset/clean unrelated files, force-push, delete remote branches, or assume permissions from a different repo's AGENTS.md.

## 4. Delivery protocol — one open PR, owner merge

- One selected task branch; **at most one open PR total**, including docs, research, drafts and agent-created PRs. Never start or assign the next task before the owner has merged the current PR and this is verified. Maintain future plans in issues rather than early PRs. Never merge automatically, force-merge or silently publish releases.
- Iterate locally, run focused relevant checks, review full diff and evidence before first review-ready publication. Prefer one coherent push and one non-draft PR; CI is independent verification, not the development loop. Batch genuine reviewed fixes and test locally. Do not trigger repeated CI for speculative debugging.
- Update issue/checkpoint notes when constraints or assumptions materially change. Include exact summary of changes, implementation versus research boundaries, files/branch/commit, commands, PASS/FAIL/BLOCKED/UNTESTED results, screenshots/logs where relevant, risks and next steps. Leave a durable handoff on interruption. No completion claim without evidence.
- Include the task issue in PR (normally `Closes #N` when all acceptance criteria pass). Preserve labels, history and existing work. The owner approves merge and release; do not close implementation issues to declare success absent delivered acceptance. For an evidence-backed research blocker, obtain owner disposition and make unresolved work explicit before dependent tasks advance.
- No unrelated cleanup/refactor, new product dependency, licensing change, published package or unsupported platform claim. Scope new features/bugs via issues and ask owner when decisions change architecture or release commitment.

## 5. Verification and performance policy

- Preserve 11 frozen browser labs, pinned source and source-derived golden scenes from [#2 / PR #45](https://github.com/resistdesign/bezier-splatting/pull/45); see [golden scene guide](docs/goldens/README.md). Treat snapshots and historical test commands as archives; no byte-changing edits, tolerance widening or expected-image regeneration merely to make a test pass.
- Prefer focused numeric invariants plus real native end-to-end/integration verification (import -> render -> interact/edit -> save/export -> ordinary Godot game) over massive unit-test inventories. Test malformed/unsupported input, finite ranges, stable IDs, shared edges, renderer/physics resource lifecycle and atomic/cancel/undo behavior. Use actual native rendered frames and visual/physics comparisons; do not substitute mocks for runtime proof.
- #3 selects and records one exact compatible Godot/Estragon SDK pair and renderer paths. Pin reviewed versions/checksums and keep a reproducible setup. Routine work uses the pinned Godot version; at most one additional justified compatibility version per effort, avoiding unnecessary matrix expansion. Separate hardware certification and manual GPU tests; no claiming untested engine/device/minor versions. Use proportionate checks during work and one acceptance run before review.
- Compare splats to equivalent sampled/tessellated surfaces with matched camera, geometry, material/light, cache and visual/silhouette/depth error. Record actual framebuffer pixels, GPU/driver/backend, sample counts, carrier triangles, draw calls, CPU/GPU frame time/percentiles, delivered FPS, memory and warmup/cache/moving-camera conditions. Never equate software rasterizer time or GPU-only throughput with physical-device delivered FPS. Report regressions and cases conventional triangles win. 60 FPS is a measurement target where viable (16.67 ms total), not a promise.
- Target desktop editor: Intel macOS, Linux x86-64 and Windows x86-64 (additional architectures when proven). Target desktop game runtime and Android arm64/Pixel 8 Pro; explicitly test real reference Radeon Pro 5300M/Intel UHD 630, Ubuntu Intel UHD 610 and Pixel hardware as available. Forward+, Mobile and Compatibility differ; record support/fallback/untested features, not blanket compatibility.
- Keep resource consumption observable, constrain large inputs, ensure invalid data never corrupts saved assets, and avoid unsafe worker/renderer thread ownership. Keep assets original or reviewed/license-compatible; no new license or redistribution decision without owner approval.

## 6. Where to look

- [README](README.md): product introduction and preserved historical experiments.
- [Architecture](docs/ARCHITECTURE.md) and [decision log](docs/DECISIONS.md): approved target, module boundaries, explicit open technical choices.
- [Execution plan](docs/EXECUTION_PLAN.md): dependency-ordered issue delivery and gates.
- [Contributing](CONTRIBUTING.md): onboarding, review/evidence workflow.
- [Roadmap and live issues](https://github.com/resistdesign/bezier-splatting/issues/1): complete scoped assignments; current status.
- [Golden scenes](docs/goldens/README.md): actual browser and software EGL evidence, not physical GPU results.
- [Estragon native UI/language](https://github.com/papercraftgames/Estragon) and [Estragon IDE](https://github.com/papercraftgames/estragon-ide): upstream contracts and reference patterns.
