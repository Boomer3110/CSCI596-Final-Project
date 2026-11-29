# Work split

**Riya — simulation and benchmarks.** I wrote the two C++ solvers and the Metal solver. I checked the first Metal step against the CPU results, then timed all three versions on the same Mac and plotted how the runtime changed as we added particles. I’ll cover the fluid model and explain the [timing graph](cpu/benchmark.svg) in the write-up.

**Boomer3110 — interactive demo.** Hook the Metal solver up to a Mac window so we can watch the water fall and spread across the tank. Add pause, resume, and reset. Once it runs, record a short clip and add instructions for launching the demo.

**Together.** For the one-minute presentation, we’ll show the graph and play the demo if it’s ready. Before December 11, we’ll test the run instructions from a fresh clone. We each submit the same repo link on Brightspace.
