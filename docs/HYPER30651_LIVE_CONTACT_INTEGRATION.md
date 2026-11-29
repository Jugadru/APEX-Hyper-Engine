# 3.0.6.5.1 E — live motion boundary (candidate)
Base: D2E merged as d1c853c07a1c8b55c9c204c144bbc846a083d12e. D2E exact-head CI: 16 workflows, 48 jobs, 22 directed checks, 36 persistent parameter cases, four REV4 hashes and 402 completed pit services. Local Python and terminal were blocked by ClientError; no local Godot execution is claimed.

## Integration decision
The actual race movement path calls Vehicle.advance through SimulationKernel, VehicleKernel, DriverKernel and Hyper wrappers. Vehicle.advance previously combined force preparation, free longitudinal integration and final accounting in one function. An end-of-tick collision correction would invalidate fuel, KERS, tyre wear, lap and pit entry accounting. Duplicating a parallel force model would risk divergence.

This candidate splits the existing implementation, without changing its formulas:
- prepare_motion: computes the real per-car force, acceleration, cap, free trajectory and transient powertrain/tyre proposals without mutating the car.
- commit_free_motion: commits the original free trajectory and original energy, fuel, tyre and progress accounting.
- advance: delegates to both functions in the same order, preserving legacy callers.

The plan is internal, transient and one-shot; the same input car/profile must be used. No new persisted state or schema is introduced. The extra plan allocation may affect runtime; benchmark comparison remains required before release.

## Native gate
A new fixture uses real Vehicle.advance inputs from Hyper revisions 2, 6 and 16, dry and wet conditions, three speeds and two caps (36 cases). It verifies immutable preparation, force/acceleration contract, byte parity with the live free-motion wrapper, fractional travel/progress accounting and profile immutability. Existing native gates and exact REV4 hashes are retained. New candidate tests and performance: pending CI, NOT_RUN locally.

## Remaining real integration
Not a live collision implementation yet. Next use an explicit opt-in experimental race configuration, freeze the physical roster after authorized commands and driver decisions and before official movement, prepare each eligible actor with the same force law, resolve chronological contacts and continuous constraints jointly, then settle the actual piecewise trajectory and external work before lap/pit/finish accounting. Contact impulses must be accounted separately from engine, brake and resistance work; the free target-cap energy function cannot be applied to post-impact velocity. Respect lateral motion, wrapped topology, pit route isolation, speed boundaries, persistent identity and checkpoint/replay. Add controlled collisions in the actual race kernel, no-contact exact parity, conservation, replay and full GP tests. Do not merge this candidate as a complete E or advance the version.
