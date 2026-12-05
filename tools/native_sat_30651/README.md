# Native SAT prototype — isolated, experimental

This C++17 command-line program is not a GDExtension and is never called by the game. Run from the repository with verified Godot 4.7.2 and GCC: `python3 tools/native_sat_30651/run.py --output ci-results/native-sat`.

The runner copies the exact GDScript module into an isolated project, generates a seeded corpus of 4096 synthetic cases with four cutoffs, compiles the executable with strict floating point, and requires equality (including NaN classification) across all 16384 samples and threshold decisions. The corpus is little-endian binary64, 36 doubles per row. NaN is not a contact or a separation certificate. The timings exclude input transfer, process startup, Godot ABI, BVH and the continuous temporal search. No live collision functionality is enabled. The frozen contacts JSON is a separate regression gate for the established 37 full-mesh confrontations.
