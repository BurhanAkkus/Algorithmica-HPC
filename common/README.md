# common — the benchmarking harness

Shared measurement code for the experiments in this repo, plus a record of what
this particular machine gets wrong about its own timing.

Everything is measured on **one machine**, and that machine lies about several
things. The caveats below are most of this document, because most of them cost a
wrong answer before they were found.

---

## The harness

A thin registration layer over [Google Benchmark](https://github.com/google/benchmark).
GB owns the timing, calibration, statistics and reporting; the layer exists so an
experiment can register a kernel in one call instead of hand-writing a
`BENCHMARK` function per kernel per size.

```cpp
#include "bench.h"
extern "C" int sum_inl(const int*, size_t);

int main(int argc, char** argv) {
    int* a = make_input(8192);
    bench::add("sum_inl/8192", /*ops_per_rep=*/8192,
               [=](long reps) {
                   int acc = 0;
                   for (long r = 0; r < reps; r++) acc += sum_inl(a, 8192);
                   benchmark::DoNotOptimize(acc);
               },
               /*verify=*/[=] { return sum_inl(a, 8192) == expected; });
    return bench::run(argc, argv);
}
```

Build, from an experiment directory — compile the harness **once** with fixed
flags, and let only the kernels vary:

```bash
g++ -O2 -std=c++17 -I../../common -c ../../common/benchmark.cpp -o bench_common.o
g++ -O2 -std=c++17 -I../../common -c bench.cpp -o bench.o
g++ bench.o bench_common.o libwork_scalar.o extern.o -lbenchmark -pthread -o bench_gb_scalar
```

Needs `libbenchmark-dev` (`sudo apt install libbenchmark-dev`).

### Why the body takes `reps`

The registered body runs a whole batch, not one call. A `void()` body would put a
`std::function` indirect call inside every timed iteration — which is exactly the
cost the inlining experiment exists to measure. With `void(long reps)` the rep
loop inlines in the experiment's own translation unit, under the experiment's own
flags, and the single type-erased call is amortized across.

The same discipline applies to the build: `benchmark.cpp` is the instrument, not
the subject. Compiling it once, byte-identically, means it contributes no
code-size or alignment differences to a comparison.

---

## Caveats

### 1. The kernel's TSC frequency is wrong by 10%

`/proc/cpuinfo`, `dmesg` and Google Benchmark's own banner all report **2419.2 MHz**.
The TSC actually ticks at **2688 MHz**. Confirmed by burning a known tick count
and timing it against an external wall clock:

```
12,096,000,000 TSC ticks → real 4.501s   ⇒ 2.688 GHz, not 2.419
                            user 4.996s  ⇐ 11% more CPU than elapsed (!)
```

**Consequence: Google Benchmark's `CPU` column is inflated ~11% on this machine.**
The guest derives CPU-time accounting from the bad `tsc_khz`, which is also why
`time` on a busy loop reports more `user` than `real`. Wall-clock `Time` is
unaffected.

> **Read the `Time` column and the `time/op` counter. Never the `CPU` column.**

### 2. There is no stable TSC frequency to calibrate against

Worse than a constant error: the TSC↔`CLOCK_MONOTONIC` ratio *drifts*, because
the host slews the guest clock. Measured across one session, each value rock
solid at the time and mutually inconsistent:

```
2.6880 GHz   (18 consecutive measurements, and an external wall clock agrees)
2.6411 GHz   (~20 minutes later, all 24 vCPUs agreeing to 4 digits)
```

That is 1.7% apart. Absolute nanoseconds from `rdtscp` are good to about ±2% here
no matter how carefully you calibrate. This is why the harness uses Google
Benchmark's `CLOCK_MONOTONIC` timing rather than a hand-rolled `rdtscp` path — a
custom timer buys precision this machine cannot deliver.

### 3. The TSC loses time when the vCPU is descheduled

Hyper-V does not credit the guest TSC for time the vCPU spent not running.
Directly visible during calibration:

| window | reads |
|---|---|
| undisturbed 30 ms busy-wait | 2.6880 GHz |
| same, while the machine was compiling | 2.6297 GHz |
| spanning a `nanosleep` | 2.5612 GHz |

Preemption can only bias the ratio *downward*, so if you ever do calibrate a TSC
here, take the **max** over several short busy-wait windows — never sleep, never
average.

### 4. The guest cannot see P-cores vs E-cores

This is an i7-14650HX: **8 P-cores + 8 E-cores, 24 threads**. Linux under WSL2
sees none of that.

```
CPUID leaf 0x1A (hybrid info)   → 0x00000000 on every vCPU
/sys/devices/cpu_core, cpu_atom → absent
topology/core_type              → absent
"hybrid" flag in /proc/cpuinfo  → absent
reported topology               → 12 cores × 2 threads (fiction)
cpu MHz                         → 2419.201, identical on all (that is the TSC rate)
```

From Windows, via `GetSystemCpuSetInformation`, the truth:

```
EfficiencyClass 1 (P): 16 threads on 8 cores → LPs 0-15    mask 0xFFFF
EfficiencyClass 0 (E):  8 threads on 8 cores → LPs 16-23   mask 0xFF0000
one thread per P-core, no SMT sibling                      mask 0x5555
```

**`sched_setaffinity` inside Linux binds a vCPU, not a physical core.** The
hypervisor still places that vCPU wherever it likes. Proof: an identical workload
on each of the 24 vCPUs reached the *same* floor on all of them — if a vCPU were
bound to an E-core, its floor would sit 1.4–1.8× higher, consistently.

### 5. The sample is the repetition, not the batch

Easy to get backwards, and the mistake changes which knob you reach for.

**Google Benchmark takes one pair of timestamps per repetition**, wrapping the
entire iteration loop. `KeepRunningInternal` only decrements a counter — there is
no clock read per iteration:

```cpp
if (BENCHMARK_BUILTIN_EXPECT(total_iterations_ >= n, true)) {
    total_iterations_ -= n;
    return true;
}
```

So the nesting is:

```
repetition      one clock pair each; BENCH_REPS (100) of them; _mean/_min span these
  iterations    not timed individually; GB sizes the count to fill BENCH_MIN_TIME (1 ms)
    reps        not timed; our batch, calibrated to BENCH_BATCH_US (10 µs)
      ops       the kernel's own unit
```

and `time/op = window_elapsed / (iterations × reps × ops_per_rep)`.

**Consequence: `BENCH_BATCH_US` does nothing for noise.** Preemption anywhere in
the ~0.5 s window inflates that repetition equally, however the window is
subdivided. The batch exists only to amortize the `std::function` dispatch and
GB's loop bookkeeping — about 3–6 ns per iteration, so ~0.05% of a 10 µs batch.
That is ~200× more margin than needed; there is no accuracy case for raising it,
and raising it would not tighten anything.

> The 19.5 ms figure in this section's earlier version came from the **pre-GB
> hand-rolled harness**, where each batch really was individually timed and the
> estimator was min-over-batches. Shortening batches genuinely moved floors ~11%
> lower *there*. Under GB the batch is not a sample, so that reasoning no longer
> applies to `BENCH_BATCH_US`. It does still apply to `min_time` — see below.

**The knob that actually matters is `--benchmark_min_time`** (default 0.5 s), the
window each repetition averages over. Host steal and guest scheduling are both
rate-based, so `E[noise] ≈ c·T`, and:

| | as the window grows |
|---|---|
| relative bias of the mean | roughly **constant** — `(T_true + cT_true)/ops = true·(1+c)` |
| relative spread (`_cv`) | **falls** as `1/√T` |
| chance a window is preemption-free | **falls** as `e^(−λT)` |

A longer window therefore reports a *tighter* `_cv` carrying the *same* bias — it
looks better without being better. What it costs is the minimum: short windows are
often entirely clean, so min-over-repetitions recovers the true floor; long
windows never are, so even the minimum carries the full `c`.

> **Buy precision with repetitions, not with window length.**

Measured here, with a fixed ALU kernel and 30–100 repetitions per row:

| `min_time` | `_mean` | `_min` | `_cv` |
|---|---|---|---|
| 0.5 s (GB default) | 38.9 ns | 38.2 ns | **0.84%** |
| 0.02 s | 38.7 ns | 37.6 ns | 2.57% |
| 0.005 s | 39.2 ns | 37.1 ns | 5.10% |
| **0.001 s** | 38.4 ns | **37.0 ns** | 5.30% |
| 0.0005 s | 40.2 ns | **37.0 ns** | 11.57% |
| 0.0001 s | 38.5 ns | **37.0 ns** | 9.16% |

The true floor is **37.0 ns**. GB's default over-reports it by 3.2%, and its mean
by 5.1% — while showing the *best* `_cv` on the page. The floor is reached at
~1 ms and does not improve below it: that plateau is the scheduling quantum. Above
it windows reliably contain preemption, below it they reliably don't.

**These are now the defaults** — `BENCH_REPS=100` repetitions of
`BENCH_MIN_TIME=0.001` seconds, with a `min` aggregate registered in `run()`.
Cost is 0.1 s per kernel against 5 s for GB's 10 × 0.5 s, so this is faster *and*
more accurate; nothing is traded. Validated by repeating a whole run five times:

```
        mean_t/op   median_t/op   min_t/op
run 1   1.14920ns   1.11292ns     1.09912ns
run 2   1.13684ns   1.11120ns     1.09907ns
run 3   1.15251ns   1.11665ns     1.09895ns
run 4   1.13394ns   1.11045ns     1.09783ns
run 5   1.18337ns   1.18457ns     1.09918ns   (calibrated reps=8, not 9)
```

`_min` reproduces within **0.12%**; `_mean` wanders **4.4%**. Run 5 landed on a
different batch size and still hit the same floor, which is the normalization
working.

### 6. GB's default output hides the distribution

A GB result is a mean over many iterations, so by the central limit theorem it is
a near-deterministic constant — plot a hundred and you get a vertical line. It
tells you nothing about bimodality or tail behaviour.

The harness therefore defaults to 100 repetitions with aggregates-only reporting,
so every run prints `_mean`/`_median`/`_stddev`/`_cv`/`_min` instead of one
unqualified number.

> **`_min` is the number to read.** Noise is one-sided, so the floor is the
> kernel; the mean is the kernel plus whatever the host stole. See caveat 5.

**`_cv` is no longer a machine-health signal at these defaults.** That advice
belonged to 0.5 s windows. At 1 ms, spread is dominated by window shortness rather
than host noise, and 5–25% is normal and fine. Two consequences:

- Do not tune `min_time` to make `_cv` look better — spread falls as `1/√T` while
  the bias stays put, so you would be buying a prettier number and a worse one.
- `_cv` is only comparable **at a fixed `min_time`**. Across different window
  lengths it is meaningless.

For "was the machine behaving", compare `_min` against `_median`: close together
means most windows were clean, far apart means preemption was landing in most of
them. And run the whole benchmark twice — `_min` should reproduce within a few
tenths of a percent.

---

## Reading a result

```
sum_acc/1000/min_time:0.001/repeats:100_mean     10765 ns  ...  reps=9  time/op=1.19612ns
sum_acc/1000/min_time:0.001/repeats:100_median   10028 ns  ...  reps=9  time/op=1.11424ns
sum_acc/1000/min_time:0.001/repeats:100_cv       26.21 %   ...  reps=0.00%
sum_acc/1000/min_time:0.001/repeats:100_min       9921 ns  ...  reps=9  time/op=1.10237ns
```

- **`time/op` on the `_min` row** — this is the answer. Normalized per op, floor
  rather than mean. Everything else is diagnostics.
- `_cv` at 26% here is **not** a problem; see caveat 6. Judge the run by `_min`
  against `_median` (10237 ps vs 11424 ps — some preemption, floor still clean).
- `reps` — batch size the harness calibrated. `reps=0.00%` CV confirms it was
  calibrated **once per process** and reused, so repetitions differ in the kernel,
  not the batch size.
- `CPU` — see caveat 1. Do not read it.

> **`Time` is per batch, and the batch size is recalibrated every run.** So the
> `Time` column is not comparable across processes: the same kernel measured twice
> can print 3301 ns and 9888 ns purely because calibration landed on `reps=3` once
> and `reps=9` the next time. `time/op` divides `reps` back out and is stable to
> ~0.1%. Compare `time/op`, never `Time`.

---

## Files here

| | |
|---|---|
| `bench.h` | registration API — `bench::add`, `bench::run`, and the knobs |
| `benchmark.cpp` | the harness itself; compile once with fixed flags |
| `processorAffinity.sh` | Windows-side P-core pinning, and `--verify` to check it |

The experiments that consume this live one level up, under
`Stage 2 Computer Architecture/` and `Stage 4 Compilation/`. Each has its own
README with the specific question, the codegen it rests on, and its results.
