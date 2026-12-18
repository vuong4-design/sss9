# P1596 GPU-off attribution — offline Host v2 extension

Purpose: preserve the causal boundaries between UFS bus wake, GPU-off
admission, PosterBoard load, backboardd GL context ownership, and first
GPU job. The collector/kernel remain unchanged. This utility reads
captured files ONLY and writes a new JSON and Markdown report.

## Running

PowerShell from D:\sss9:

    node .\_diag_hostv2\tools\p1596-gpu-off-attribution.mjs .\logs\v2-hostv2-A .\logs\v2-hostv2-B .\logs\v2-hostv2-gpu-off-attribution.json

It also writes .\logs\v2-hostv2-gpu-off-attribution.md.

No need to rerun the Host v2 decoder: the new tool reads the immutable
trace directly from charger-protect.json, the serial events from
serial.log, and the exact pairing from P1590-JOB-AUDIT.txt. If a
p1596-hostv2-analysis.json sidecar contains SHA-256 capture bindings,
these must match the raw files exactly or the command fails closed.
A/B must have different boot nonces, the same kernel+installer SHAs,
and no fault/guard/host-write. A failing pair is not accepted.
If B trace is partial or corrupt, the tool does not produce a precise
GPU blocker interval (UNKNOWN rather than a false zero).

The synthetic+real test is:

    cd D:\sss9\_diag_hostv2
    node .\tools\test-p1596-gpu-off-attribution.mjs

The real v2/v1 assertions run only when those captures exist; CI can
run the synthetic portion without archived device logs.

## What the evidence says

v2 A/B share:
kernel 62595c6c42abfb3cc141a8408eb4b58a6eacc48f,
installer ef66da158a3427e8413a817c2416842273de7369.

v2-B: 345/345 trace events and 12/12 clock records, no missing ring
sequences, no invalid records, and no ring overwrite to final head.
The collector may label some individual bursts capped; a recovered
complete final head resolves their lost-observation risk. It does not
turn snapshots into continuous physical DDR rate measurements.

B event sequence on the 26 MHz device clock:

- Poster sample interval begins about 342.600956 s.
- UFS wake ep5 at 343.533164 s (P96D_SRC_UFS=256).
- Synchronous bus restore finishes at 343.539309 s, 6.145 ms.
- First GPU job #5 is queued at 344.185207 s.
- GPU-off requirement becomes unsatisfied at 344.193787 s and remains
  unsatisfied through transitions with bit masks 32/48 until
  405.327562 s. Longest continuous interval = 61.133774 s.
- MIF enters LOW at 406.334403 s.
- 13/13 mali-power snapshots during that interval report awake=1,
  domain=1; 10/13 report a last-job age under 2 s. Sampled g3d-lab
  off_count stays 5 across the first/last snapshots. This supports
  repeated activity, not continuous shader execution or wattage.
- Across 295-475 s, the sum of *closed* MIF LOW intervals is 83.803370 s
  = 46.557%. Separate bounded governor count window estimates can vary
  around this due to endpoint uncertainty.

A: GPU job #5 at 352.549486 s pairs with a small 6,912 byte GL group;
first observed Poster load begins about 360.218842 s and the first
large sampled upload group is at 362.913460 s. B #5 at 344.185207 s
pairs with a 10,921,472 byte sampled GL group around 344.301213 s.
These are different workloads, not a controlled experiment.

Both contexts are registered as backboardd PID 18:
A ctx=0x113f1c000, B ctx=0x1017d4000. This identifies the process
owning the GL context for the observed uploads, NOT the process
that submitted ticket #5 to the kernel nor the initiator of PosterBoard.

A sampled 4 KiB UFS read submitted by PosterBoard PID 117 around
343.337 s precedes the UFS wake by 196.151 ms. It is 1-in-128
sampling and below the P1596 UFS wake threshold of 256 KiB.
It CANNOT be assigned as the request that triggered the wake.

## Kernel source attribution

- drivers/power/exynos/hakios.p1596_diag.h:
  source UFS=256, MALI=32; blocker GPU=32, PSR=16, UFS=128.
- drivers/power/exynos/hakios.exynos_cpufreq.c:
  GPU-off gate comes from hakios_p1594_gpu_is_off(), and is
  logged in p96d_block_update(). UFS>=256KiB can call
  hakios_p1594_bus_wake_reason_sync(P96D_SRC_UFS).
- drivers/gpu/mali/hakios.mali.c:
  hakios_p1594_gpu_is_off() requires (g3d_sleep OR lab_gate1),
  NOT g3d_awake, and fault=0. mali-power reports g3d_awake at
  intermittent samples. A 61 s blocker does NOT prove 61 s of
  shader work, or that lowering GPU grace is safe.

The GPU-off blocker timer accumulates overlap with PSR and other
block bits, so per-bit totals must not be added. A UFS wake is a
source for leaving LOW, not proof the original UFS request held
MIF out of LOW for the whole interval.

## Safe next evidence

The remaining UNKNOWNs are: actual first GPU job submitting PID/TID,
originating PRB/PosterBoard request, and precise GPU-off refusal cause
if no sampled awake state is available. If these are still required,
evaluate a separate bounded *read-only* instrumentation proposal with
boot-reserve 300-470 s and rollback/thermal priority preserved.
Do not enable additional high-frequency sampling inside reserve
without explicit review.

No GPU grace, GPU clock, MIF OPP, USB poll, PSCI, thermal or charger
policy has been changed. No build or flash is required for this tool.
