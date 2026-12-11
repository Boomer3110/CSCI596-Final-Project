# Fluid Lab

CSCI 596 final project by **Riya Duddalwar and Jaitra Venkiteela**.

How much time does a spatial grid save on each step of a dam-break simulation, and when does a GPU help? We simulated water in 2D using smoothed particle hydrodynamics (SPH). Each particle uses nearby particles to estimate density and compute pressure and viscosity forces. We kept the fluid model the same and changed how the solver finds neighbors and where it runs.

The clip shows one dam break. The dots are the simulated particles. The surface view draws the water from those same particle positions.

![Dam break switching from particle view to surface view](media/dam-break.gif)

## What we found

The CPU grid was faster than checking every particle pair at all five sizes. At 96 and 384 particles, the CPU grid also beat Metal. At 864 particles, Metal took the lead. At the largest size (3,456 particles), a step took **12.58 ms** with CPU all-pairs, **0.90 ms** with the CPU grid, and **0.16 ms** with the Metal grid. Metal was **5.66× faster than the CPU grid** at that size.

![Time per simulation step for all three solvers across five particle counts](cpu/benchmark.svg)

These are the recorded Apple M4 Pro results from November 30, with rendering off and viscosity at its original default of 0.001. The plotted quantity is wall-clock time per integration step. The stable timestep varies with resolution, so playback FPS and time to simulate a full second are different measurements. [Raw timings](metal/comparison.csv) · [Benchmark configuration and source hashes](metal/benchmark-run.json)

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

The solver uses:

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

This builds the CPU and Metal programs, runs the benchmark on your Mac, and regenerates the timing data and graph. Each point is the median of five trials. Each trial warms up for three steps and times the next ten. Grid timings include rebuilding the grid. Metal timings include submitting each step and waiting for it to finish.

## Contributions

**Riya Duddalwar** implemented the initial C++ and Metal solvers, compared their outputs and timings, and graphed the results. She also added the viscosity control and recorded the README animations.

**Jaitra Venkiteela** built the interactive Mac viewer, added the four scenes and surface renderer, and updated the SPH physics and validation suite across the CPU and Metal implementations.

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
