# COPLANAR-01 — verified handoff to original Hyper 3.x

## Qualification

Verified native head `516c302ed120b5f5cba7823a265b7dc253e7f816`, [run 47963850323](https://github.com/Jugadru/APEX-Hyper-Engine/actions/runs/47963850323), job 147132714139: PASS, 136/136 original triangle fixtures, repeat equality, 67 native witnessed contacts, 68 native separations, one native UNRESOLVED. Independent Fraction oracle: all 68 exact contacts and 68 separations demonstrated. This reproduces the historical aggregate and identifies the missing case as ID 12. The prior JavaScript planar mirror is now independently corroborated by actual C++ execution. No modification of the original kernel.

## Reproducer and certificate

A and B are initially identical local triangles ((0,0,0),(2,0,0),(0,0,2)), relative translation (0,1/4,0), velocity (0,-3/4,0), acceleration and angular velocities zero; duration 1 s. The signed plane displacement is (1-3t)/4. For every 0<=t<1/3, it is strictly positive, so no triangle contact is possible. At rational t=1/3 the two triangles coincide, with common interior point (1/2,0,1/2) and barycentrics (1/2,1/4,1/4) on both. For t>1/3 the displacement is negative. Thus this is an instantaneous coplanar contact; it does not yield a strict transverse segment-face witness. The C++ chronological dyadic search does not sample this exact non-dyadic root.

Native result: UNRESOLVED, lower 0.33333319425582886 s, upper 1 s, 55 nodes. The explicitly supplied nearest binary64 candidate 0.3333333333333333 yields sample_gap=0 in the original floating calculation. That is rounded arithmetic, not proof that the binary64 time equals the rational root. The exact rational root lies strictly between the adjacent binary64 endpoints 0.3333333333333333 and 0.33333333333333337; width 5.551115123125783e-17 s. Independent exact BigInt decoding of these two log values confirms strict containment in addition to the CI Fraction proof.

## Transfer contract

Keep native UNRESOLVED and offline exact CONTACT distinct. An upper bound enclosing a root is not necessarily a sampled contact witness. Do not fabricate a strict witness at that upper bound or feed an impulse from this lab. If the original product line later needs this class of contact, add a separately reviewed exact-root witness representation with domain guards and a consumer that explicitly supports that representation. Preserve all previous CCD, SAT, degeneracy, replay and sporting invariants; use the present 136 fixtures plus adversarial rotated/non-congruent/degenerate, initially overlapping, endpoint and out-of-domain inputs before any broader claim. This certificate is only for congruent parallel triangles moving along their common normal in the given family; no claim of general 3D coplanar CCD.

## Product handoff

PR #35 has independently qualified GDE-01 and GEO-01 at `5315b8c3738f3f519d4d480d2301c5b2ad617408`, 18/18 workflows per PR qualification, 94 indexed queries, 470 fields, 188 stored triangles. Its declared next increment is GEO-02 persistent component forest, broad-phase candidates only. This is the original product line's next priority, not another experimental engine optimization. This branch is complete for the directed question; no GEO-02 changes, no duplication, no merge. Reopen only for a specific product defect or requested evidence.

Reproducibility: exact-head directed workflow, `parallel_translation_probe.cpp`, `verify_parallel.py`, and `coplanar-01-evidence.json` (captured native log rows and independent proof). The new commit documents verified prior execution; no new physical execution claimed.
