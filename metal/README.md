# Metal fluid solver

Run these commands from the repo root on a Mac with Metal and the Xcode command line tools.

```sh
swiftc -O metal/main.swift -o /tmp/sph-metal
/tmp/sph-metal reference > /tmp/metal-step.csv
python3 metal/compare.py /tmp/metal-step.csv
/tmp/sph-metal benchmark
```

The Swift runner sends the particles to the GPU. Each step clears the cell lists, assigns each particle to a cell, computes density and pressure, and updates velocity and position. Neighbor searches visit the surrounding nine cells. Positions and velocities stay on the GPU between steps.

[first-step.csv](first-step.csv) contains the 96-particle GPU output. The checker compares each row with the C++ reference using a tolerance of 0.0001 times the larger of one and the absolute CPU value.

[comparison.csv](comparison.csv) includes fresh CPU and Metal timings from the same Apple M4. Each timing is the median of five trials with three warm-up steps and ten timed steps. Times include grid construction. The Metal timer includes submitting each step and waiting for the GPU to finish. Rendering is off.
