# Metal fluid solver and Mac demo

From the repository root on a Metal-capable Mac:

```sh
./scripts/build.sh
.build/FluidDemo.app/Contents/MacOS/FluidDemo reference > /tmp/metal-step.csv
python3 metal/compare.py /tmp/metal-step.csv
./scripts/check.sh --demo
```

The Swift runner keeps particle positions and velocities on the GPU. Each step
clears and builds linked cell lists, computes density/pressure, and integrates
velocity/position. Cells have the kernel support radius `H = 2.5 × spacing`;
searches visit the surrounding nine cells. Mirrored wall samples reuse those
neighbors, including double reflections at corners.

The CPU and GPU use the same Wendland kernel, pressure law, viscosity, reflected
wall support, hydrostatic pressure extension, particle clearance, collision
response, and stable-step bound. The GPU additionally records a four-byte maximum
speed for the next step or frame batch. See [PHYSICS.md](../PHYSICS.md).

[first-step.csv](first-step.csv) contains fresh GPU output. `compare.py` checks
it against the current C++ fixture with tolerance `1e-4 × max(1, |CPU value|)`.
The shared check script also compares 20/100-step trajectories.

## Demo

Run `./run-demo.command`. Playback defaults to quarter speed. Use Space to
pause/resume, Command-R to replay, or the controls. Changing particle resolution
resets the scene. The Scene menu under the title selects dam break, wave collision, pool splash,
or sloshing; Command-1 through Command-4 switch quickly. The same solver runs
each set of initial conditions. The CLI benchmark keeps its smaller reference column.

`encodeStep(into:)` batches substeps and drawing in one command buffer. One frame
is in flight at a time. Reset/replacement waits for completion. Actual simulation
time is accumulated across step-size changes. Rendering and interaction stay
separate from the force model.

The surface display splats particles into a density/velocity field, smooths it,
and estimates absorption depth and moving cosmetic foam. Particle view displays
the underlying samples. Both use the same antialiased container mask. A final
three-point frame pass remains visible above the water. App checks cover all
walls/corners, clipping, frozen frames, controls, looping, and real-clock speed.

## Benchmarks

```sh
./scripts/benchmark.sh
```

This refreshes [comparison.csv](comparison.csv), the individual solver CSVs, and
the plot. [benchmark-run.json](benchmark-run.json) records the device, run time,
method, and source hashes. Five trials use three warm-up and ten timed steps;
the median trial mean is reported. Timings include grid construction, submission,
and waiting for each GPU step. Rendering is off. Demo batching and rendered FPS
are different measurements.

`Scenarios.swift` owns the seed layouts and time-dependent forcing. Scenario and
resolution changes are applied together after the previous GPU frame completes.
They preserve pause/speed/render/loop settings, clear foam, and reset the clock.
The check suite validates each layout and runs low/high-resolution scenarios
for six simulated seconds. Window tests cover selecting and replaying every
scenario, changing its resolution, and evaluating sloshing force in simulated time.
