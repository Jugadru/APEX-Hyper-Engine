# R7/R8 — architecture disposition: retain Hybrid Kernel as an offline oracle

Date: 2026-12-07. Scope: experimental branch only, under the agreed finite research roadmap. This decision is based on existing exact-head CI evidence, not a new run or a current-main benchmark.

## Evidence and decision

Verified code: `7ce1c0bd7b31939fe04b25d2e76c8620eb62212f`. Frozen baseline: `87d7adf8c9ca5f4e51b6f74f65453b8924bc7b82`.
[Historical run 47917881303](https://github.com/Jugadru/APEX-Hyper-Engine/actions/runs/47917881303), graphics job 146972664646, all three historical jobs PASS. [Tournament run 47917881324](https://github.com/Jugadru/APEX-Hyper-Engine/actions/runs/47917881324): original reproduction and adaptive competitors PASS their scoped gates; conventional bucket, IPC raw and IPC additive remain FAIL. Do not relabel rejected candidates.

| Same-run historical query sum / median | Time (s) |
|---|---:|
| Frozen original component search (one observed run) | 0.163011 |
| R1 exact hybrid | 33.713277 |
| R2 arithmetic | 19.113848 |
| R3 cache | 11.966898 |
| R5 adaptive filter | 5.558500 |
| R6 scalar, one process | 5.374348 |

R6 reduces R1 query cost by 84.06%, but remains 32.97x slower than the frozen original. These are comparable query measurements from the same job, not a new alternating head-to-head comparison or a claim about the newest main. The baseline is a single recorded observation. R6 four-process independent replay achieves 3.201 s wall median, 1.829x relative to its own serial wall control; this is NOT within-tick acceleration. SSE2 and AVX2 do not beat the scalar control meaningfully. Keep the scalar default. All 444 unique-case replay executions and 458 checks including duplicated first cases passed. The 191,685 fast exclusions agree with the integer shadow checker; 24,139 fallbacks remain. No live integration, physical response, arbitrary-axis motion, full race, aggregate process memory, or target-PC performance has been demonstrated.

**Disposition:** research PASS within its historical contract; replacement rejected for the measured workload. Freeze R6 code as a reusable offline diagnostic oracle, not race authority. Do not delete the branch, change production, promote a binary, or merge. R7/R8 decision closes this optimization sequence; further work requires a concrete product question or new falsifiable architecture hypothesis rather than another routine optimization. The current main was not benchmarked and must be pinned and tested separately if a comparison is needed.

## Reuse without interfering with the game

1. Checkout the verified SHA in an isolated directory. Keep the original game and production collision backend authoritative. The oracle consumes immutable exported motion/triangle inputs only.
2. Reproduce the pinned Tight Inclusion and spdlog checkouts exactly as in `.github/workflows/historical-reconstruction.yml` at that SHA. Eigen and Boost package versions were recorded in CI, not immutably pinned. Do not distribute dependencies or assets without a separate license review.
3. Configure the existing CMake lab with Release, verified `TICCD_SOURCE`, `SPDLOG_SOURCE`, and disconnected dependency resolution. Build `apex_hybrid_native` for pair-level diagnosis or `apex_hybrid_mesh_r6` for historical mesh replay. Do not enable fast-math or global AVX flags.
4. The native pair tool reads whitespace-separated rows: integer case ID, duration, proposed hint, 9 coordinates per triangle A/B, then offset, velocity, angular A, angular B (three each). It emits two status/bracket results (supplied hint, internally generated proposal) and counters. See `hybrid_native.cpp` and `verify_hybrid_native.py`. It accepts constant world-Y angular velocity and linear translation, finite supported times up to 0.2 s, and bounded Taylor domain; it does not certify unsupported general motion. Use the independent Node chord and Decimal witness checks for the original supported corpus.
5. Mesh replay uses the original 37 `*.bin` exports and matching `.groups` files, first-case component topology, and exact motion. Set `APEX_HYBRID_HINT=bucket`, `APEX_HYBRID_FILTER=shadow`, `APEX_HYBRID_SIMD=scalar` for audited diagnosis; `off` uses the integer separator without the binary64 filter. The existing verifier and benchmark scripts contain the full gates. Keep raw input, SHA, output and logs when diagnosing a new case. `UNRESOLVED` is not separation. The inherited BVH pruning is not a universally certified broad phase. Two synthetic unresolved outcomes are intentional.
6. For future transfer, target a concrete ambiguous contact or a bug in the production detector, and run only directed independent comparisons for that case. Do not introduce another source of sporting truth. Any production reuse of a filter or certificate must be a separately reviewed PR on a separately pinned baseline with relevant FAST/regressions and a representative tick budget.

## Conditions for reopening

A new candidate must have an explicit accuracy or gameplay benefit not already supplied by the original, supported-domain and adversarial tests, a representative performance budget specified before testing, and a credible integration/rollback plan. Reuse existing certificates and test corpora. Do not resume the old R9/R10/R11 implementation sequence automatically after this rejection. Preserve physical response, Godot integration, and 24-car race development in the original product line; this laboratory will not modify that line.

Machine-readable evidence summary: `r7-disposition.json`. No source, workflow, tolerance, asset or production changes in this decision commit.
