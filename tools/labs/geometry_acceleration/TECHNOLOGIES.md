# Technology investigation registry (GAL-01)
Official project sources inspected for initial screening; candidates NOT_RUN, no third-party code incorporated. License labels are initial screening, not final dependency audit; verify exact revision and transitive notices before adoption.

| Candidate | Initial role | Key test / concern | Source |
|---|---|---|---|
| Google Benchmark | Measurement alternative, Apache-2.0 | warmup, repetitions, timing, counters; compare raw sample access and allocation overhead against stdlib harness | https://github.com/google/benchmark/blob/main/docs/user_guide.md |
| Highway | Portable SIMD | binary64 lanes, runtime dispatch, tail handling, strict arithmetic | https://google.github.io/highway/en/master/README.html |
| ISPC | SPMD compiler, BSD | SSE2/SSE4/AVX2/AVX512/NEON, double arithmetic and fallback | https://ispc.github.io/ |
| Embree | Spatial acceleration reference, Apache-2.0 | ray-tracing API is not a CCD proof; float precision and build/refit cost | https://github.com/RenderKit/embree/blob/master/doc/src/overview.md |
| Tracy | Profiling, BSD-3-Clause | CPU zones, allocation instrumentation overhead, capture/reproduction | https://github.com/wolfpld/tracy |
| Taskflow | Task scheduling, MIT | stable ordering, task granularity, 1/2/4 cores | https://taskflow.github.io/taskflow/index.html |
| oneTBB | Task scheduler / allocator | compare scheduler overhead and deterministic reductions; exact license review pending | https://github.com/uxlfoundation/oneTBB |
| mimalloc | Allocator, MIT | allocation count, RSS, fragmentation and lifetime | https://github.com/microsoft/mimalloc |
| Meshoptimizer | Spatial ordering reference | no quantization/simplification; preserve full coordinates, bijective ID remap | https://github.com/zeux/meshoptimizer |
| Linux perf | Optional PMU evidence | availability/permissions, multiplexing, event scope | https://man7.org/linux/man-pages/man1/perf-stat.1.html |
| Vulkan compute | GPU experimental path | float64 capability, transfer/barriers/sync included in time, no unsafe exclusion | https://docs.vulkan.org/guide/latest/compute_shaders.html |

AoS/SoA/AoSoA, cache line alignment, L1/L2/L3 capacity and misses, prefetch, memory pools/arenas, persistent buffers, compact layouts and Morton order are hypotheses, not adopted optimizations. Test one controlled change at a time; report conversion costs, immutable geometry, stable IDs, memory and tails. Architecture-independent alternatives are allowed if measured; never replace exact binary64 reference with compressed/quantized input merely for speed.
