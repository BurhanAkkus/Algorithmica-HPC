# Loop Unrolling: Instruction-Level Parallelism

Measuring how manually unrolling a sum-reduction with **independent accumulators**
affects runtime, and how that effect interacts with compiler auto-optimizations and
the CPU cache hierarchy.

---

## Objective

The kernel is the simplest possible reduction — summing an `int` array:

```c
long s = 0;
for (int i = 0; i < n; i++) s += a[i];   // one accumulator: loop-carried dependency on s
```

The `s += a[i]` chain is **latency-bound**: each add must wait for the previous one.
Unrolling with several independent accumulators (`s1..sK`) breaks that chain and exposes
instruction-level parallelism (ILP). We measure kernels at unroll factors **u1, u2, u4,
u8, u16** across a wide range of array sizes, so the working set sweeps from L1 all the
way out to DRAM.

---

## Environment

| | |
|---|---|
| CPU | Intel Core i7-14650HX (Raptor Lake) |
| SIMD | AVX2 / FMA, 256-bit (no AVX-512) |
| Compiler | gcc 13.3.0 |
| OS | Ubuntu 24.04 (WSL2) |

**Cache hierarchy** (`lscpu`; the sweep is single-threaded, so the *per-instance*
column is what one kernel actually gets):

| Level | Total (all instances) | Per core | Holds *n* ints | Marked on plot |
|---|---|---|---|---|
| L1d | 576 KiB (12 inst.) | **48 KiB** | 12,288 | grey dashed |
| L1i | 384 KiB (12 inst.) | 32 KiB | — | — |
| L2 | 24 MiB (12 inst.) | **2 MiB** | 524,288 | grey dashed |
| L3 | 30 MiB (1 inst.) | **30 MiB** (shared) | 7,864,320 | red dashed |

Only the L3 line produces a visible cliff. **The L1d and L2 boundaries are invisible in
the data** — every curve runs flat straight through `n = 12,288` and `n = 524,288`. That
is the expected result for a pure sequential stream: the hardware prefetcher recognises
the access pattern and has the next lines resident before the loads issue, so L1/L2
capacity misses never stall the pipeline. Cache *capacity* only starts to matter once the
prefetcher can no longer hide the fetch, which happens at the DRAM boundary.

The measured rise actually begins near `n ≈ 3·10^6` (12 MB), *before* the 30 MB line —
L3 is shared with the other cores and the OS, so the effective capacity available to this
benchmark is well under its nominal size.

---

## Method

- **Kernels** live in [`libwork.c`](libwork.c) (u1…u16), the harness in [`main.c`](main.c).
  They are in **separate translation units** and called through a **function-pointer
  array**, which blocks inlining and per-call specialization — so we measure each kernel
  as written, not a compiler-fused version.
- **Timing:** each kernel is warmed up and validated against a reference sum, then timed
  `best-of-5` trials with enough repetitions that short arrays still run ~`10^9` element-ops.
  Result is reported as **ns / element**.
- **Sweep:** `n` from 2·10^8 down to ~10^3, halving each step — spanning L1 → L2 → L3 → DRAM.
- All four builds share the base flags **`-O2 -march=native`**; the experiment varies only
  two flags on top.
- **Alignment is controlled** (see below): the harness is compiled once and every build adds
  `-falign-functions=64 -falign-loops=32`, so runtime differences come from kernel code, not
  from where the linker happened to place a loop.

**Known limitations.**

- Halving `n` puts only two sample points either side of the L3 boundary, which is enough
  to establish *that* there is a cliff but too coarse to characterise its shape. A finer
  sweep around `n ≈ 2–12·10^6` would be needed to say anything about the transition itself.
- No hardware performance counters. WSL2 does not virtualize the PMU, so every
  microarchitectural claim below (µop counts, ROB/load-buffer reach, line-fill-buffer
  occupancy) is derived from the disassembly plus published Raptor Cove parameters rather
  than measured. Points that depend on this are flagged where they occur.

### Controlling for code alignment

An earlier version of this experiment applied the varying flags to *both* `main.c` and
`libwork.c` and linked them in one command. That introduced a confound: changing the flags
changed `main.o`'s size, which shifted the kernels to different link addresses and landed
their hot loops on different 32-byte alignments. The result was a spurious ~10% swing in
`u4` between two builds whose **kernel machine code was byte-identical** — a pure alignment
artifact, not an optimization.

The fix, encoded in [`run_experiment.sh`](run_experiment.sh):

1. **Compile the harness once.** `main.c` is only the stopwatch — it holds no kernels — so it
   is compiled a single time with fixed flags into `main.o`, byte-identical in every link.
   The flag combinations are applied **only to `libwork.c`**, where the kernels actually live.
2. **Pin alignment.** Add `-falign-functions=64 -falign-loops=32` to every build so each
   kernel entry and each hot-loop top sits on a fixed boundary regardless of preceding code
   size.

Verified: with this in place, `sum_u4`'s hot loop lands at the *same* 32-byte alignment
(`mod 32 = 0`) in the scalar and vectorized builds alike. Every remaining difference in the
results is therefore attributable to the kernel instructions, not to placement.

### Compile-flag matrix

The two flags each *disable* one compiler optimization, to test whether the compiler's own
vectorization or unrolling changes the manual-unrolling result (spoiler: barely — see below):

| Build (CSV) | Added flags | Code the compiler emits |
|---|---|---|
| `withoutFlags` | *(none)* | u4–u16 auto-vectorized; u1/u2 left scalar |
| `withNoTreeVectorizeFlag` | `-fno-tree-vectorize` | fully scalar |
| `withNoUnrollLoopsFlag` | `-fno-unroll-loops` | same as `withoutFlags` (unroll wasn't happening anyway) |
| `bothFlags` | `-fno-tree-vectorize -fno-unroll-loops` | fully scalar, no compiler unroll |

**What the compiler actually does here** (verified from the assembly, `-O2 -march=native`):

- **`u1` is never vectorized.** GCC will not auto-vectorize a single-accumulator serial
  reduction at `-O2` (SIMD-refs = 0 in every build). So `sum_u1` stays a scalar,
  latency-bound loop in *all four* builds — which is exactly why u1 measures ~0.21
  ns/element regardless of flags. **The flags never touch u1.**
- **`-fno-unroll-loops` has *zero* effect.** GCC doesn't unroll these loops at `-O2`, and
  the object files are byte-identical with and without the flag. With alignment now
  controlled, every column that differs only by this flag is identical to within noise —
  `withoutFlags` ≡ `withNoUnrollLoopsFlag`, and `withNoTreeVectorizeFlag` ≡ `bothFlags`.

- **`-fno-tree-vectorize` moves only `u4`, `u8`, `u16`** (see Conclusion 4): auto-vectorizing
  *hurts* u4 (0.095 → 0.127), *helps* u16 (0.100 → 0.079), and leaves u8 essentially alone
  (0.082 → 0.080); u1 and u2 are unchanged. The `-fno-unroll-loops` axis is byte-identical
  throughout, so it is a pure control.

### Reproduce

```bash
./run_experiment.sh                              # main sweep: compiles all 4 builds,
                                                 # runs each, writes <build>.csv, plots
gcc -O2 -march=native ports.c -o ports && ./ports # execution-port throughput probe
```

(Plotting uses the `.algorithmica` venv python, which has matplotlib.)

[`ports.c`](ports.c) is a separate, self-contained experiment that measures how many
execution ports accept each instruction class. It exists because WSL2 exposes no PMU, so
port counts that would normally come from `perf` had to be measured behaviourally instead.
Its output backs the port claims in Conclusion 4 and the "Expected vs. actual" section.

---

## Results

![All four flag combinations](all_combinations.png)

Each panel is one flag combination; each curve an unroll factor. The **red dashed line**
marks the 30 MB L3 boundary; the shaded region to its right is memory-bound.

**L1-resident (compute-bound), ns/element — averaged over `n ≤ 12,288`, alignment
controlled:**

| Build | u1 | u2 | u4 | u8 | u16 |
|---|---|---|---|---|---|
| `withoutFlags` (vec on)            | 0.211 | 0.119 | 0.127 | **0.080** | 0.079 |
| `withNoTreeVectorizeFlag` (vec off)| 0.209 | 0.117 | 0.094 | **0.081** | 0.099 |
| `withNoUnrollLoopsFlag` (vec on)   | 0.212 | 0.117 | 0.127 | **0.080** | 0.080 |
| `bothFlags` (vec off)              | 0.213 | 0.118 | 0.095 | **0.082** | 0.100 |

> **Why `n ≤ 12,288` and not the whole in-cache range.** An earlier version averaged
> everything below `n = 1.5·10^6`. That silently mixed regimes — 1.5·10^6 ints is a 6 MB
> working set, past the 2 MB L2, so those points are L3-resident and measurably slower.
> The dilution cost ~6% on u8 and understated the headline speedup (2.43× instead of
> 2.58×). Restricting to the true L1 plateau is the honest comparison for a
> *compute-bound* claim.

Read the columns: **u1 and u2 are flag-invariant**; the unroll flag changes nothing
(rows 1≡3 and 2≡4); the vectorize flag moves **u4** (0.095 → 0.127, *worse* vectorized),
**u16** (0.100 → 0.079, *better* vectorized), and **u8** not at all (0.082 → 0.080).

**DRAM plateau (n = 2·10^8), ns/element:**

| Build | u1 | u2 | u4 | u8 | u16|
|---|---|---|---|---|---|---|
| `withoutFlags`            | 0.299 | 0.248 | 0.245 | 0.203 | 0.195 |
| `withNoTreeVectorizeFlag` | 0.300 | 0.243 | 0.234 | 0.230 | 0.232 |
| `withNoUnrollLoopsFlag`   | 0.300 | 0.257 | 0.253 | 0.205 | 0.200 |
| `bothFlags`               | 0.303 | 0.252 | 0.250 | 0.239 | 0.238 | 

---

## Conclusions

**1. Manual unrolling buys ~2.6× — in the compute-bound region.**
On the clean scalar `bothFlags` curve, u1 → u8 drops from 0.213 to 0.082 ns/element
(**2.58×**); with vectorization the sweet spot reaches 0.079 (**2.67×**). This is purely the
dependency chain being broken: independent accumulators let multiple adds be in flight at
once, instead of each `s += a[i]` waiting on the previous one.

**2. u8 is the sweet spot; scalar u16 regresses — and the disassembly says why.**
Beyond 8 accumulators there aren't enough general-purpose registers. In the scalar u16
loop body (35 instructions for 16 elements), **4 of the 16 accumulators live on the stack**:

```asm
add %r13,-0x38(%rsp)      ; accumulator in memory, not a register
```

A register-to-register `add` is 1 µop with 1-cycle latency. A memory-destination `add` is a
read-modify-write: more µops, and the dependency now runs through store-to-load forwarding
(~5 cycles) instead of the ALU. So u16 pays twice — extra µops *and* a longer chain — and
lands at 0.100 vs u8's 0.082. **More unrolling is not automatically better.** Vectorized
u16 avoids this entirely — see Conclusion 4.

**3. `u1` is identical in all four builds — the compiler never optimizes it.**
GCC does not auto-vectorize a single-accumulator serial reduction at `-O2` (SIMD-op count
is 0 in every build), and unrolling it changes nothing because it is still *one* dependency
chain. So u1 sits at ~0.21 ns/element everywhere. **The flags have no effect on u1.**

**4. Vectorization *hurts* u4 — because GCC vectorized it at half width and paid a
widening tax.**

This is the most counter-intuitive result in the experiment, and the cause is visible in
the object file. Counting vector register widths per kernel in the `withoutFlags` build:

**Ints per iteration** = how many array elements one trip through the hot loop consumes.
It is read off the **pointer advance per iteration** (bytes ÷ 4), which is unambiguous —
not off SIMD instruction counts, which include the scalar tail and the horizontal-reduction
epilogue and so overstate the steady state.

| kernel | widest reg in hot loop | advance per iteration | **ints/iter** |
|---|---|---|---|
| `sum_u4` | `%xmm` (128-bit) | `shl $0x4,%rdx` → 16 B | **4** — *same as scalar* |
| `sum_u8` | `%ymm` (256-bit) | `shl $0x5,%rdx` → 32 B | **8** |
| `sum_u16` | `%ymm` (256-bit) | `add $0x40,%rdx` → 64 B | **16** |

**GCC never used a 256-bit register for u4.** It processes 4 ints per iteration — exactly
what the scalar loop already does — so there is no width advantage at all. And it still
pays the widening tax, because the array is 32-bit `int` while the accumulators are 64-bit
`long`:

```asm
; scalar: widening is FREE, folded into the load
movslq (%rax),%rcx              ; load + sign-extend 32→64, one µop

; vectorized: 3 extra µops to widen 4 ints → 4 longs
vmovdqu   (%rdi,%rdx,1),%xmm0   ; load 4 ints
vpmovsxdq %xmm0,%xmm1           ; widen low 2
vpsrldq   $0x8,%xmm0,%xmm0      ; shift high 2 down
vpmovsxdq %xmm0,%xmm0           ; widen those
vpaddq    ...
```

There is no single instruction that turns 4 packed `int`s into 4 packed `long`s, so GCC
spends three shuffles. Net: **same elements per iteration as scalar, but 2.5 µops/element
instead of the ~2.0 a genuinely wider loop would need.** Hence 0.095 → 0.127. This is the
orange u4 line sitting *above* the green u2 line in the two vectorized panels.

u8 and u16 do get real 256-bit YMM registers, so their extra width outweighs the widening
cost and they improve (u16: 0.100 → 0.079, which also removes the spill from Conclusion 2).
u8 is unchanged (0.082 → 0.080).

### Why vectorization is a wash: three routes to the same ceiling

Counting the **single-port** ops (`vpmovsxdq xmm,ymm` and `vextracti128`, both measured at
1/cycle) in each vectorized hot loop, and comparing against the scalar rename bound:

| kernel | binding mechanism | ceiling | measured | achieved |
|---|---|---|---|---|
| scalar u8 | 6-wide rename ÷ 2.25 µops/elem | 2.67 el/cyc | 2.59 | 97% |
| **vec u8** | 3 one-port shuffles / 8 elem → 3 cyc | **2.67 el/cyc** | 2.66 | **100%** |
| **vec u16** | 6 one-port shuffles / 16 elem → 6 cyc | **2.67 el/cyc** | 2.69 | **101%** |
| vec u4 | 3 two-port shuffles / 4 elem → 1.5 cyc | 2.67 el/cyc | 1.68 | 63% |

**Three unrelated mechanisms produce the identical 2.67 el/cyc ceiling, and three of the
four kernels sit exactly on it.** That is the real reason vectorization is a wash here:
the scalar path is capped by µop issue and the vector path is capped by single-port 256-bit
widening throughput, and on this microarchitecture those two limits happen to coincide.
Both vectorized kernels are running at 100% of their ceiling — SIMD is not underperforming,
it simply has no headroom to give.

This also explains the flat ~0.079–0.082 ns/element plateau shared by scalar u8, vec u8 and
vec u16 in the results table: it is the same wall reached three different ways.

`vec u4` is the one kernel that misses its ceiling — see Open questions.

**The speedup in this experiment comes from unrolling, not from the vectorizer.**

**5. Past the L3 cliff the advantage mostly collapses — and what survives is a different
mechanism.**

Crossing 30 MB narrows u1 → u8 from **2.58× to 1.27×** (`bothFlags`). Roughly half the
advantage does disappear. But the interesting part is *why the remaining 1.27× exists at
all*, and the answer is not the dependency chain the rest of this experiment is about.

**This is not a bandwidth wall.** At the plateau the kernels move 17–20 GB/s. This
machine's DDR5-5600 dual-channel memory has a theoretical peak of **~89.6 GB/s**. The
benchmark is using roughly a fifth of it — you cannot be limited by a pipe you are not
filling. The correct label is **memory-latency bound**, or more precisely
**concurrency bound**. This effect is out of scope for this experiment and will be explored further in the future.


**Headline:** breaking the accumulator dependency chain (peaking at u8) is what delivers
the speedup — not SIMD width. That advantage is a compute-bound phenomenon: past the L3
boundary it shrinks from 2.58× to 1.27×, and the remnant is not ILP at all but *memory*
parallelism — fewer µops per element stretching a fixed instruction window further into
the array.

---

## Expected vs. actual gain

**The model** (L1-resident / compute-bound regime), grounded in the scalar hot loops.

The unit that matters here is the **µop** (micro-op): x86 instructions are cracked inside
the core into simpler internal operations, and those are what the CPU actually schedules.
`movslq (%rax),%rcx` is 1 µop; `add %rcx,%rdx` is 1 µop; a `cmp`+`jne` pair macro-fuses
into 1. The core can *start* **6 µops per cycle** at the rename/allocate stage — a hard
architectural limit. So every loop has a throughput ceiling you can compute before running
it:

```
ceiling (elements/cycle) = 6 µops per cycle ÷ µops per element
```

Two different limits apply, and which one binds is the whole point of the experiment:

- **`u1` is latency-bound.** The loop-carried dependency is a single `addq` chain;
  integer-add latency is **1 cycle**, so u1 is capped at **1 element/cycle** no matter how
  fast loads arrive. Its µop ceiling is 1.5 el/cyc — irrelevant, because the chain binds
  first.
- **Unrolled kernels are throughput-bound.** Independent accumulators break the chain, so
  the limit becomes issuing the µops. The `int`→`long` cast is *free* — folded into the
  `movslq` load, not a separate operation — so the steady-state cost is 1 load + 1 add per
  element, **plus loop overhead amortized over the unroll factor**.

**Counting µops from the actual disassembly** (`bothFlags`, scalar):

| kernel | loads | adds | overhead (bump + fused cmp/jne) | µops | elements | **µops/elem** |
|---|---|---|---|---|---|---|
| u1 | 1 | 1 | 2 | 4 | 1 | **4.00** |
| u2 | 2 | 2 | 2 | 6 | 2 | **3.00** |
| u4 | 4 | 4 | 2 | 10 | 4 | **2.50** |
| u8 | 8 | 8 | 2 | 18 | 8 | **2.25** |
| u16 | 16 | 16 + spills | 2 | 34+ | 16 | **2.13+** |

**Each kernel therefore has its own ceiling — there is no single "theoretical gain."**
Loop overhead is fixed per iteration, so it is divided among 4 elements at u4 but 8 at u8.
That is why u4 cannot reach u8's throughput.

**Theory vs. measured** (scalar `bothFlags`, L1-resident; clock ≈ 4.70 GHz¹):

| kernel | µops/elem | binding limit | its ceiling | measured | **% of its own ceiling** |
|---|---|---|---|---|---|
| u1 | 4.00 | dependency chain (1-cyc add) | 1.00 el/cyc | 1.00 | **100%** |
| u2 | 3.00 | 6-wide rename | 2.00 el/cyc | 1.80 | 90% |
| u4 | 2.50 | 6-wide rename | 2.40 el/cyc | 2.24 | 93% |
| u8 | 2.25 | 6-wide rename | 2.67 el/cyc | 2.58 | **97%** |
| u16 | 2.13+ | rename + accumulator spill | ~2.5 el/cyc | 2.12 | ~84% |

¹ Fixing the clock via u1 = 1 elem/cycle gives 1/0.213 ns ≈ **4.70 GHz**. On its own that
would be circular — assuming the model to derive the units, then citing the units as
evidence for the model. It is **independently corroborated** by [`ports.c`](ports.c):
under this clock, eight unrelated instruction-throughput measurements all land within 3%
of integers (5.00, 3.06, 2.91, 2.01, 2.03, 2.00, 0.99, 1.01 ops/cycle).

**Read the last column, not a comparison against 3×.** u1 sits at exactly 100% of its
latency bound; u8 at 97% of its throughput bound. That is the experiment's thesis in one
table: **unrolling moves the kernel off the latency wall and onto the throughput wall, and
u8 gets 97% of the way to that new wall.**


**Regime caveat.** All of the above is the compute-bound ceiling only. Past the 30 MB L3
line the bottleneck switches from µop issue to **memory concurrency** — the number of
cache-line requests one core can keep outstanding — which unrolling raises only indirectly,
by spending fewer µops per element and so reaching further ahead. There the gain shrinks to
**1.27×** (u1 0.303 → u8 0.239). See Conclusion 5.

---

## Open questions

**Vectorized u4 misses every ceiling it should hit.** Its hot loop is 10 µops for 4
elements, giving a 2.40 el/cyc front-end bound; its three shuffles run 2-wide, giving a
2.67 el/cyc port bound. It measures **1.68 el/cyc** — only 63% of the lower of the two.
Every other kernel in this experiment lands within 3% of its predicted ceiling, so this is
a real anomaly, not noise.

One hypothesis, *not* verified: the two widenings are serialized by the shift between them —

```asm
vpmovsxdq %xmm0,%xmm1      ; widen low half   (can start immediately)
vpsrldq   $0x8,%xmm0,%xmm0 ; expose high half
vpmovsxdq %xmm0,%xmm0      ; widen high half  -- must WAIT for the shift
```

so the three shuffle µops cannot be packed into 1.5 cycles regardless of having 2 ports
available; the dependency forces at least 2 cycles, giving 2.0 el/cyc. That is closer to
the measured 1.68 but still does not reach it. Resolving this properly needs port-level
counters (`uops_dispatched.port_*`), unavailable under WSL2.

**The DRAM-region concurrency model is structural, not measured.** The ROB/load-buffer
reach figures in Conclusion 5 predict a 1.5× advantage where 1.27× is observed, with the
L2 prefetcher invoked to explain the difference. That story is consistent but untested;
`l1d_pend_miss.pending` would confirm or kill it.

**Both gaps have the same root cause:** no PMU access. Re-running this experiment on a bare
metal Linux boot would settle all three open items in an afternoon.
