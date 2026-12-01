# Fluid Lab

An interactive 2D dam-break simulation for CSCI 596, with matching CPU all-pairs,
CPU grid, and Metal GPU grid implementations of a SPH model.

![Dam break switching from particle view to surface view](media/dam-break.gif)

## Run

Requires macOS 13+, a Metal-capable Mac, and Xcode command-line tools
(`xcode-select --install` if needed).

```sh
./run-demo.command
```

Or double-click `run-demo.command` in Finder. It builds and opens a new instance
of `.build/FluidDemo.app`; quit older windows when comparing changes. The app
contains its shaders and can be moved elsewhere on the same Mac after building.

- **Scene menu** below “Fluid lab”, or **Command-1…4**: choose a scenario.
- **Pause / Resume** or **Space**: freeze and continue motion and foam.
- **Replay** or **Command-R**: restore the starting scene; preserve pause state.
- **¼× / ½× / 1×**: playback rate. **¼× is the default** so impacts are easier
  to follow. Four real seconds target one simulated second at quarter speed.
- **Surface / Particles**: switch visualization.
- **Viscosity**: move the slider to change how quickly neighboring particles smooth out velocity differences. Try 0.001 and 0.05, pressing Replay after each change to compare the same starting scene. The setting carries across scenes and particle counts.
- **Particle count**: 384, 864, 1,536, or 3,456; resets the scene.
- **Drag inside the tank**: stir the water with a bounded velocity brush.
- **Loop**: restart after six simulated seconds; enabled by default.
- **Command-Q** or close the window: quit.

The header displays actual simulated time, frame rate, and selected playback
rate. The playback clock accumulates the actual duration of the integration
steps, including when the stable step size changes. It targets the selected
rate against a monotonic real clock and may run slower under heavy GPU load.
Time stops while paused or minimized.

## Scenarios

| Scene | Behavior |
| --- | --- |
| Dam break | A tall column collapses into the tank. |
| Wave collision | Matching columns on both sides meet in the middle. |
| Pool splash | A circular body of water falls into a shallow pool. |
| Sloshing tank | Gentle side-to-side forcing keeps the water moving. |

![Wave collision: two water columns collapse and meet in the middle](media/wave-collision.gif)

Changing scenes restarts simulated time and clears the old foam. Pause state,
playback speed, resolution, render style, and loop preference are preserved.
Replay and looping restart the selected scene. Each scene has the same particle
count at a given resolution.

## Viscosity comparison

The same dam break at two viscosities, shown on the same simulation clock. The thicker setting damps differences in velocity more strongly.

![Dam break at viscosities 0.001 and 0.05](media/viscosity.gif)

## Physics

The updated solver includes:

- A normalized 2D Wendland C2 kernel and its matching pressure gradient.
- Symmetric pressure and viscosity forces, with calibrated particle mass.
- Mirrored wall and corner samples that complete density support.
- Hydrostatic pressure extension at walls and free-slip tangential motion.
- Particle clearance from walls and low-restitution normal collisions.
- Modest effective viscosity and approach-only shock damping.
- An acoustic CFL/diffusion step-size bound, reduced for high velocities.
- Time-step-independent stirring strength.

The dam-break demo starts with a 0.56 × 0.84 column; CLI reference/benchmark runs use a
0.32 × 0.48 column. Both use cell-centered particles and the same force model.
See [PHYSICS.md](PHYSICS.md) for equations, constants, checks, and limitations.

The GPU surface renderer is separate from the solver: it reconstructs a smooth
density field, estimates absorption depth, and adds display-only moving foam.
Foam does not affect particle motion. Surface and particle views share one
antialiased container mask; the frame is drawn last to keep walls continuous.

This is a graphics-oriented, weakly compressible 2D approximation. It does not
model air, true 3D turbulence, calibrated molecular viscosity, surface tension,
or wetting/contact angles. Passing the checks below is not CFD validation.

## Checks

Requires Python 3 as well as the build tools. Run with GPU access:

```sh
./scripts/check.sh --demo
```

Omit `--demo` for checks that do not open a window. The suite covers:

- CPU all-pairs/grid neighbor and trajectory agreement.
- Kernel normalization and a finite-difference check of its gradient.
- Fresh CPU/GPU reference output and 20/100-step trajectory comparisons.
- Density support at all four walls and corners of a stationary full tank.
- Analytic free fall, collision energy loss, free-slip tangential velocity,
  linear momentum conservation, and dissipative viscosity.
- High-velocity CFL response and hydrostatic settling of a shallow pool.
- Scenario seed counts, non-overlap, mirror symmetry, and wall clearance.
- Six simulated seconds for each new scenario at low/high resolution, including
  the splash body’s free fall and driven motion in the sloshing tank.
- Six simulated seconds at three dam-break resolutions, checking finite state,
  wall clearance, bounded speeds, and transient density.
- Reset/restart, batched versus separately submitted GPU steps, pause/resume,
  render styles, stirring, playback speed, looping, scenario switching, and
  preservation of settings across replay and resolution changes.
- A real-clock check of quarter-speed playback; identical paused frames.
- Continuous container edges and particle clipping at walls and corners.

The window checks save `.build/demo-preview.png` and a full interface preview
at `.build/demo-preview.window.png`.

## Benchmarks and reference data

```sh
./scripts/benchmark.sh
```

This rebuilds all three runners, measures them on this Mac, updates the CSVs,
and regenerates `cpu/benchmark.svg`. It uses only the Python standard library.
Current benchmark hardware, method, and source hashes are recorded in
[metal/benchmark-run.json](metal/benchmark-run.json).

Each reported number is a median of five trial means, with three warm-up and ten
timed steps. Grid construction is included. GPU timing includes submission and
waiting after each step. Rendering is off. Timings are per integration step;
the stable step duration varies with resolution, so these are not FPS or cost
per simulated second.

The committed first-step fixtures and benchmark results were regenerated for
the updated physics. See [CPU notes](cpu/README.md), [Metal notes](metal/README.md),
and the [comparison](metal/comparison.csv).

## CLI

```sh
./scripts/build.sh
GPU=".build/FluidDemo.app/Contents/MacOS/FluidDemo"
"$GPU" reference
"$GPU" benchmark
"$GPU" check
"$GPU" snapshot 100 4
"$GPU" preview 700 .build/wave.png
"$GPU" preview 400 .build/collision.png wave-collision
"$GPU" demo pool-splash

clang++ -std=c++17 -O3 cpu/main.cpp -o /tmp/sph
/tmp/sph check
/tmp/sph reference
/tmp/sph benchmark
/tmp/sph snapshot 100 4
```

Both CPU and GPU accept `snapshot STEPS SCALE [VISCOSITY]` with values from 0.0001 to 0.1 (default 0.001).

`snapshot STEPS SCALE` prints state after a number of integration steps;
refinement scales 1–6 are supported. `preview MILLISECONDS OUTPUT.png [SCENARIO]` opens the
window, waits for the selected simulated time, pauses, checks frame stability,
and saves both tank and full-interface previews before exiting.

To record a presentation clip, launch the app, pause and replay it, then use
macOS **Shift-Command-5** to record the window area and resume the simulation.

Scenario names for CLI launch/preview are `dam-break`, `wave-collision`,
`pool-splash`, and `sloshing`. `check-scenarios` runs just the scenario checks.
