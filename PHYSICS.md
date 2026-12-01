# 2D fluid model and validation

The CPU all-pairs, CPU grid, and Metal grid runners implement the same weakly
compressible SPH equations. The spatial search is the only algorithmic difference
between the two CPU paths. Density and integration passes always read the old
particle state.

## Kernel, mass, and pressure

Let `s` be the initial spacing and `H = 2.5 s` the support radius. For `q = r/H`
inside the support, the normalized 2D Wendland C2 kernel is:

`W(r) = 7 / (π H²) (1 − q)⁴ (1 + 4q)`

Its gradient is `G(r) (xi − xj)`, where:

`G(r) = −140 / (π H⁴) (1 − q)³`.

Both are zero outside the support. The zero-distance gradient is zero. The mass
is `m = ρ0 s² / 1.0137760599860612`, where the denominator is the discrete kernel
sum of an infinite square lattice at this support radius. This makes a regular,
fully supported particle lattice start at the rest density instead of with an
artificial pressure offset. The tests independently integrate the kernel and
compare its gradient to a finite difference.

Density is the sum of `m W` over real and reflected neighboring particles. The
rest density is `ρ0 = 1000`; the linear equation of state is:

`p = c² max(ρ − ρ0, 0)`, with `c = 40` units/s.

Negative pressure is omitted to avoid tensile attraction in this free-surface
model. This is a weakly compressible pressure law, not an incompressibility
projection. Impact densities can temporarily exceed the rest density.

Pressure acceleration uses the symmetric pair expression:

`aᵢ = − Σⱼ m (pᵢ/ρᵢ² + pⱼ/ρⱼ² + Πᵢⱼ) ∇Wᵢⱼ`.

Here `Π` is an approach-only Monaghan-style shock viscosity with coefficient
`0.03`; it is zero for separating pairs. Symmetric real-particle forces preserve
linear momentum in the absence of gravity and walls.

## Viscosity and gravity

The effective kinematic viscosity defaults to `ν = 0.001` in model units. The viewer supports values from 0.0001 to 0.1. A symmetric,
regularized Laplacian applies the positive diffusion coefficient:

`Dᵢⱼ = −4 ν m r² G(r) / ((ρᵢ + ρⱼ)(r² + 0.01 H²))`

and adds `Dᵢⱼ (vⱼ − vᵢ)` to acceleration. The coefficient is nonnegative, so the
pair test loses kinetic energy while conserving linear momentum. This effective
viscosity includes numerical damping; it is not a claim to reproduce measured
water viscosity at a particular temperature. Gravity is `(0, −9.81)`.

## Solid walls and corners

The tank bounds are `(0, 0)` through `(1.6, 1.0)`. Near a wall, neighboring fluid
particles are mirrored across that plane to supply the missing part of the
kernel. A double reflection completes corner support. Reflections cannot be
closer than their real particle, so the existing neighboring-cell search still
contains every required sample.

Ghost velocities reflect the normal component and retain the tangential one:
an impermeable, free-slip approximation. Ghost pressure is extended as:

`pghost = max(0, pⱼ + ρⱼ g · (xghost − xⱼ))`.

This supplies hydrostatic support at the floor instead of relying entirely on
position clamps. It also avoids adding a visible lattice of fixed wall particles.

A final collision safeguard keeps centers at least `s/2` inside each wall. It
handles the overshoot and changes only outward normal velocity, with restitution
`0.05`; tangential velocity is retained. Regular ordering near a solid wall can
still occur in a particle discretization. It should not be interpreted as
molecular behavior, adhesion, or a resolved wall boundary layer.

## Time integration and playback

Integration is symplectic Euler. Each step obeys the conservative bound:

`Δt ≤ min(0.0005, 0.2 H / (40 + max(12, vmax + 2)), 0.125 H² / ν)`.

The CPU evaluates velocity before each step. The GPU records the maximum speed
as a four-byte aggregate; the CLI reads it after each step, and the window uses
the preceding completed batch to choose a conservative step for its next batch.
The margin and 12-unit/s budget cover the tested dam-break scenes. This is not a
guarantee for arbitrary externally imposed forces within a GPU batch.

The window accumulates actual integrated time rather than multiplying a step
count by the most recent step size. Its default playback rate is `¼×`; `½×` and
`1×` are also available. Playback rate changes the amount of simulated time
advanced against the real clock. It does not scale gravity or pressure. The
stirring brush uses exponential relaxation `1 − exp(−35 Δt influence)` so its
strength is consistent when the integration step changes.

## Interactive scenario initial conditions

`metal/Scenarios.swift` defines the initial positions and external acceleration.
All four scenes use `96 × refinement²` equal-mass particles, with no initial
velocity, and the same SPH kernels and wall treatment.

- **Dam break:** an 8r × 12r column, spacing `0.07/r`.
- **Wave collision:** two mirrored 4r × 12r columns, spacing `0.07/r`, at the
  left and right walls. There is no horizontal driving force.
- **Pool splash:** a 24r × 3r pool across the tank floor plus a circular lattice
  of 24r² particles centered at `(0.8, 0.72)`. Spacing is `1.6/(24r)`. The
  circular seed has four-way symmetry and is separated from the pool initially.
- **Sloshing:** a 24r × 4r pool at spacing `1.6/(24r)`. In the fixed tank frame,
  horizontal body acceleration is `1.6 (1 − exp(−3t)) sin(2πt/2.4)`, while
  vertical gravity remains `−9.81`. This represents translational forcing;
  the container drawing stays fixed. The forcing is evaluated at each simulated
  substep, so slow motion and pausing also slow or freeze the sway.

Switching scenarios and replaying reset both the force phase and particle state.
Foam history is cleared, and changes wait for outstanding GPU work to finish.
The splash is a meter-scale free-surface exercise, not a capillary droplet model;
surface tension and air are still absent.

## Checks and observed behavior

`./scripts/check.sh --demo` checks analytical and invariant cases, CPU/GPU
agreement, six-second dam-break runs, and the interface. On the current run:

- A shallow pool with initial mean height `0.200` settled near `0.1994` after two
  simulated seconds. CPU and GPU RMS residual speeds were about `0.020` units/s.
- A full stationary tank without gravity maintained density within `0.5` of
  `1000`, including all four walls and corners.
- The highest-resolution dam break remained finite and inside the wall-clearance
  limits throughout six simulated seconds. Its peak sampled density was about
  `1123`; this transient compression is a limitation of the WCSPH model.
- Quarter-speed playback advanced about `0.123` simulated seconds over `0.502`
  real seconds in the window test, within one-frame timing allowance.

These are regression checks and numerical diagnostics, not a validation against
experimental dam-break measurements. Air, surface tension, wetting/contact
angles, true 3D turbulence, and a resolved no-slip boundary layer are absent.
The rendered foam and absorption tint are display effects and never affect
particle trajectories.

## Method references

- [SPH kernel properties and derivatives](https://learn.physics-simulation.org/examples/sph_kernel.html)
- [Symmetric pressure forces and boundary density support](https://learn.physics-simulation.org/examples/iisph.html)
- [Adami, Hu, and Adams: wall-boundary formulation](https://portal.fis.tum.de/en/publications/a-generalized-wall-boundary-condition-for-smoothed-particle-hydro/)

The implementation is a compact WCSPH model using mirrored planar walls. It does
not implement the IISPH pressure solve or claim to reproduce the full Adami
boundary algorithm.
