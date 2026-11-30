# CPU fluid solvers

Both C++ solvers run the same 2D weakly compressible SPH model. The baseline
checks every particle for neighbors; the grid version visits surrounding cells.

From the repository root:

```sh
clang++ -std=c++17 -O3 cpu/main.cpp -o /tmp/sph
/tmp/sph check
/tmp/sph reference
/tmp/sph benchmark
```

The model includes a Wendland C2 kernel, calibrated mass, symmetric pair forces,
mirrored free-slip wall/corner support, hydrostatic wall pressure, low-restitution
collisions, and a velocity-dependent stable time step. See [PHYSICS.md](../PHYSICS.md)
for equations and validation. `check` includes neighbor/trajectory agreement,
kernel tests, wall density, analytic free fall, collision energy, conservation,
dissipative viscosity, CFL response, and hydrostatic settling.

[first-step.csv](first-step.csv) is regenerated from `reference`. It records
initial coordinates, density before the update, and position/velocity after it.
The Metal checker uses this fixture; both runners now start particles on cell
centers. The old fixed 0.001-second reference is superseded by the stable step.

Run `./scripts/benchmark.sh` to refresh all CPU/GPU timings and the graph on the
same Mac. Hardware and source hashes are in [benchmark-run.json](../metal/benchmark-run.json).
Times are per integration step, not per simulated second or rendered frame.

![Time per step for all three solvers](benchmark.svg)
