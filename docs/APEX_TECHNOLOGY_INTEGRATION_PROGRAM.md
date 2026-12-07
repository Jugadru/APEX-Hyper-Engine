# APEX Technology Integration Program

Approved by user. Incremental experimental work; no replacement of APEX sporting or physics authority, no model simplification, no lowering gates. External code must have pinned source, license and dependency review before adoption. No third-party source copied by this change.

| Reference | Initial role |
|---|---|
| [FCL](https://github.com/flexible-collision-library/fcl) | BVH refit concepts and independent geometric checks |
| [TinyBVH](https://github.com/jbikker/tinybvh) | Hierarchy and local geometry reuse concepts; ray traversal is not CCD |
| [IPC Toolkit](https://github.com/ipc-sim/ipc-toolkit) | Independent continuous collision validation; account for nonlinear motion |
| [Tight Inclusion](https://github.com/Continuous-Collision-Detection/Tight-Inclusion) | Conservative linear CCD oracle; curved trajectories need bounded deviations |
| [Godot C++](https://github.com/godotengine/godot-cpp) | Planned GDExtension bridge, binary64 buffers, Linux/Windows |
| [Tracy](https://github.com/wolfpld/tracy) | Optional profiling after bridge |
| [Jolt](https://github.com/jrouwe/JoltPhysics) / [MuJoCo](https://github.com/google-deepmind/mujoco) | Independent response and deterministic scheduling experiments |
| [Chrono](https://github.com/projectchrono/chrono) | Vehicle calibration laboratory, not mandatory live dependency |
| [SUMO](https://github.com/eclipse-sumo/sumo) | Traffic and driver interaction reference |

Sequence: native refit, multilevel hierarchy, integrated temporal CCD/refinement, bridge, batch buffers, profiling/parallelism, computational budget, response, pits, 24-car race, replay, final gate. Preserve frozen 37 contacts and all existing CI gates. External libraries are proposed, not installed or benchmarked.

B2B3C3B2: isolated two-level component hierarchy candidate, fixed IDs and selective transaction staging. Compare with homologated flat BVH before exporting actual component motions; no external dependency adopted. Query performance not yet consistently better; retain flat reference. Next: real-component mapping and conservative swept bounds before temporal integration. No changes to the existing gates.

B2B3C3B2A: export original short-window snapshots and check native component grouping and swept boxes against Godot and flat BVH for all 37 events. Separate from live motion or full temporal CCD; no external dependency or asset alteration. Preserve all frozen witnesses and previous gates.

B2B3C3C1A: flat native temporal scheduler exact-order comparison with existing partition. Before temporal multilevel scheduling, preserve original contacts and provenance, handle degenerate narrow-phase fail closed. No live activation or external dependency.

B2B3C3C1B1: native degenerate separation-only path and targeted exact Godot parity, before introducing temporal multilevel scheduling. Preserve inconclusive outcomes; no direct external dependencies or live activation.

B2B3C3C1B2: experimental component-partition temporal search, same certified narrow phase and single global heap, original full-interval component counts, independent witness and rational refinement verification. Flat exact oracle retained; different hierarchy can change counts and brackets within the existing physical acceptance envelope. No temporal selective refit or live activation yet.
