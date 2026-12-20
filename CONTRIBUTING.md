# Contributing to Bézier Splatting

Thanks for contributing to PaperCraft Games' mathematical-surface modelling and rendering project! Start with [AGENTS.md](AGENTS.md), [Architecture](docs/ARCHITECTURE.md), [execution plan](docs/EXECUTION_PLAN.md), and [live roadmap](https://github.com/resistdesign/bezier-splatting/issues/1). The native runtime/editor are planned production work, not installed products yet; exact install/build commands will be recorded with #3/#7/#8 and actual packaging.

## Current research

The 11 root lab HTML files are preserved standalone browser research; start with [World Explorer](Bezier-Splat-Lab-World-Explorer.html). [Golden scenes](docs/goldens/README.md) document frozen source pins, exports, math, captures and original commands (including archived legacy Python/CommonJS). Those original commands reproduce the historical environment; they are **not** the new contributor toolchain. #47 migrates active tooling to TypeScript ESM + Yarn and documents supported replacements, without rewriting evidence.

## Development

- Use the owner-approved native stack: pinned Godot + released Estragon/Gogo/GGX for the standalone editor, typed GDScript and Godot shader code for the shared runtime. New orchestration is TypeScript/Yarn only; no new Python/CommonJS/JS tooling or npm/npx/Bun. Optional Rust acceleration requires a separate approved proof. Do not copy the full Godot IDE or require contributors/end users to install extra runtime tools for the game.
- Exact engine, SDK, checksum, Yarn and supported backend setup will be established in #3/#7. Follow documented local commands and only verified versions; separate routine local/CI from hardware-specific benchmarks.
- Use deterministic fixtures and native integration tests. Keep data math and runtime services independent of UI; use stable IDs, clear typed contracts and validated transactions. Avoid dense visual geometry as the authored source. Preserve ordinary Godot gameplay/light/physics and actual preview parity.

## Workflow

1. Pick an owner-approved, unblocked GitHub issue with scope and acceptance; check previous PR is merged and confirm no other open PR/draft.
2. Write complete plan, acceptance and handoff notes in the issue. Start a branch from current main; iterate and check locally, preserving others' work and research.
3. Review the complete diff; run relevant focused native tests plus acceptance, record exact commands, results, captures, metrics and limitations. Do not treat software frames as physical GPU timings.
4. Open **one review-ready PR** linking the issue and testing evidence; only owner merges. If it remains open, finish it before beginning another task. Do not auto-merge or open competing/stacked PRs. Do not start a successor if the previous PR is closed without merge.
5. Update the issue and handoff; report failures honestly. New feature requests and architectural exceptions are new issues/ADRs, not incidental changes.

## Verification / reviews

- Preserve historical demos, pinned files, golden evidence and reproducible limits. Avoid rewriting reference data to hide changes. Test native scene depth, actual viewport and import/export, physics, topology/continuity, safe invalid input and lifecycle when relevant.
- Compare matched quality, framebuffer, hardware/backend, timings and caches. Label hardware unavailable, software-only, blocked or untested, as applicable. A GPU-only throughput estimate is not measured game FPS. Never claim general speed superiority based only on sample/triangle count.
- Document user-visible changes, compatibility limits, asset/data migrations and tests with enough context to repeat the result. Use clean, locally tested review commits. CI does not replace review and native hardware checks.
- The project is public, but no root license was present at adoption. Ask the owner for the project's licensing/distribution decision and review third-party notices before publishing or including external assets. Do not add a license, distribute dependencies or release automatically.
