# APEX Scientific Architecture Tournament — R0
Frozen base 87d7adf8c9ca5f4e51b6f74f65453b8924bc7b82, PR #34 remains draft and unchanged. Experimental branch only. No merge, no live physics, no asset changes.
R2 historical 144 fixtures: 74 expected contacts, 70 separations; 38 precision failures, zero classification mismatches. Exact BigInt review of decimal log round trips reproduced all 38. Local terminal ClientError and Python probe did not execute; new native and IPC code NOT_RUN locally.
The six CI jobs compare original pinned Tight Inclusion BFS (1e6 cap), Bucket DFS (1e6), adaptive BFS and Bucket DFS (1e5 per query, 17 dyadic subdivisions when reported precision exceeds target), IPC Toolkit 1.6.1 raw Tight Inclusion and AdditiveCCD. All use original 144 scenarios, 2048 top-level calls, unchanged acceptance (early <=2e-5, late <=1e-12); extra queries separately counted. Adaptive path is a restricted linear fixture experiment, not a general certified kernel; unresolved fallback counted. For baseline only the expected failure set is a reproduction gate, not a production PASS. The exact rational Python oracle is independent of solver outputs, but only covers the analytical fixture family; no claim of arbitrary geometry certification. IPC raw shares Tight Inclusion lineage, additive is safe-step semantics and not an exact TOI reference. Wheel pinned to PyPI SHA-256; numpy 2.2.6 and Eigen package versions recorded, not immutable pins. No production adoption.
## Experiment ledger
EXP-01 frozen Hyper reference: historical regression PASS; R2 scientific FAIL. R0 reproduction scheduled.
EXP-02 adaptive BFS: candidate implemented, NOT_RUN.
EXP-03 Bucket DFS direct and adaptive: candidates implemented, NOT_RUN.
EXP-04 IPC Toolkit raw and additive: adapters implemented, NOT_RUN.
EXP-05 exact math: restricted analytical oracle implemented; previous logs independently reproduced. General polynomial/interval kernel NOT_RUN.
EXP-06 Rigid IPC: research, NOT_RUN.
EXP-07 FCL/Coal: research, NOT_RUN.
EXP-08 Rapier: research, NOT_RUN.
EXP-09 Scalable CCD: research, NOT_RUN.
EXP-10 hybrid kernel: proposed, NOT_RUN.
EXP-11 Chrono physical response: proposed, NOT_RUN.
EXP-12 independent Hyper 4.0: proposed, NOT_RUN.
Next: examine per-fixture exact verdict, actual tolerances, query budgets, runtime and peak RSS before choosing R1; add external NYU dataset and adversarial general geometry, then rotations. Preserve original 18 workflows/37 original mesh cases/292 degeneracies/703 fields as mandatory migration gates; experimental workflow cannot substitute for them.
References: https://continuous-collision-detection.github.io/tight_inclusion/ ; https://continuous-collision-detection.github.io/scalable_ccd/ ; https://ipc-sim.github.io/rigid-ipc/ ; https://github.com/ipc-sim/ipc-toolkit/tree/19bcab7e1f5a0d2addfcd28513422ff248ea504e ; https://pypi.org/project/ipctk/1.6.1/ .

CI harness hardening: checkout includes frozen parent for protected-path diff, captures expected failing baseline exit code without aborting, records elapsed time and peak RSS, and refuses adaptive approval on any unresolved leaf fallback. No acceptance relaxation.

IPC smoke failed at import with missing scipy (job 146179912908), after successful wheel SHA-256 check. The pinned upstream pyproject explicitly requires numpy and scipy; add scipy==1.15.3 to isolated wheel download, record its hash, and rerun. No scientific result obtained from failed IPC imports.

## Historical reconstruction R1
Separate candidate certificate based on chord interpolation and fixed point outward interval arithmetic (2^-80), no external solver authority and no change to production. Executed the mathematical prototype directly on nine exact original yaw records from R2 graphics job 146094943955: 9/9 certified, 211 nodes vs 295 historical rational proof nodes (28.47% fewer; not a measured speedup). Min positive bound ~5.2074e-9 m. The new certificate uses arbitrary proposed axes but proves separation using enclosing endpoint projections and a conservative acceleration-based chord bound; no sampled contact/separation claims. Scope constant world-Y angular velocities and linear translation only. Local terminal ClientError and Python probe did not execute; committed Node implementation and full CI NOT_RUN at publication. Added a separate historical workflow containing the original game, graphical, full 37-case flat/component and 292-degeneracy regressions, plus the new pair-level shadow verifier on nine historical records, seven component refinement pairs, and 37 independently witnessed pair prefixes. A prefix is not proof of global mesh separation. Any uncertified case remains INCONCLUSIVE, not PASS. The old R2 failing external scientific gate is not copied into this historical-only workflow; it remains unchanged in its original workflow and the tournament scientific workflow is separate. No merge, no history rewrite, no geometry reduction. 
