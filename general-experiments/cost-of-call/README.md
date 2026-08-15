# The cost of a call/ret pair

`sum_acc` and `sum_rec` in the tail-call-elimination experiment both plateau at
**4.00 cycles per recursion level** against a predicted floor of 2, and they agree
to within 1% despite carrying different dependency chains and different amounts of
stack traffic. So the binding constraint is what they share exactly: one `call` and
one `ret` per level.

This measures what that pair actually costs, in flat loops at **depth 1** — the RSB
is never exhausted, the stack never grows, and the out-of-order window is never
saturated. Whatever shows up here is the bare price of a call/ret.

---

## Setup

One build, no flag variation. `-O2 -fno-inline-functions -falign-functions=64
-falign-loops=32`; the alignment is load-bearing, since it keeps each loop body
inside a single 32-byte fetch block and that is what makes the kernels comparable
to `sum_acc`, whose entire body sits in one 64-byte block.

Every kernel carries the same 1-cycle loop-carried chain (`sum += i`) and the same
single taken back-edge, and differs only in what is added on top. `ops_per_rep` is
`n`, so `time/op` reads as cost per iteration. The callee, `nop_fn`, is
`mov %rdi,%rax; ret`.

**Clock.** 1 cycle = 192 ps, confirmed directly: a 16-deep dependent
`add %rbx,%rax` chain measures 0.99 adds/cycle.

> An earlier version used `a = a + 1` as the chain. That is **not** a 1-cycle
> dependency on this core — a 16-deep `add $1,%rax` chain runs at **5.31 adds per
> cycle**, against 0.99 for the register-register form. Every kernel was
> uop-throughput-bound instead of chain-bound and the whole floor was fictitious.
> If you reuse these kernels elsewhere, keep the chain register-register.

---

## Kernels

### `loop_sum`
The baseline: one 1-cycle loop-carried chain and one taken branch, so it fixes the
unit every other kernel is read against.
*Hypothesis:* 1.00 cycles/iteration.
*Result:* **1.00** — the floor is real and flat across `n`.

### `loop_jmp`
Adds one unconditional intra-block jump, holding the chain and the back-edge fixed,
so the difference is exactly one extra taken branch.
*Hypothesis:* 2.00 if the core sustains one taken branch per cycle; 1.00 if a jump
whose target is already in the fetch block needs no redirect.
*Result:* **1.01** — free.

### `loop_jmp2`
Adds a second such jump, so the per-redirect cost is a line through three points
rather than a single difference.
*Hypothesis:* 3.00 at one redirect per cycle.
*Result:* **1.01** — fitted slope **0.00 cycles per redirect**.

### `loop_call_free`
Adds a call/ret pair *off* the dependency chain — the argument depends on the chain,
the result is discarded — matching `loop_jmp2`'s three taken branches, so the
difference is what a call/ret costs beyond being two taken branches.
*Hypothesis:* equal to `loop_jmp2` if a call/ret pair is just two taken branches.
*Result:* **2.01**, i.e. **+1.00 cycles** over the same redirect count.

### `loop_call`
The same pair with the chain running *through* the call, so any round-trip latency
the off-path version hides becomes visible.
*Hypothesis:* at least `loop_call_free`, since it has the same redirects and uop
count plus a serial dependency.
*Result:* **1.34** — faster, which no model here predicts.

---

## Results

Minimum over 100 timed windows, pinned to one core. ps per iteration, cycles at
192 ps in parentheses.

| n | `loop_sum` | `loop_jmp` | `loop_jmp2` | `loop_call_free` | `loop_call` |
|---:|---:|---:|---:|---:|---:|
| 256 | 194.6 (1.01c) | 200.8 (1.05c) | 241.1 (1.26c) | 398.1 (2.07c) | 305.6 (1.59c) |
| 1024 | 193.9 (1.01c) | 194.6 (1.01c) | 204.9 (1.07c) | 389.6 (2.03c) | 269.0 (1.40c) |
| 4096 | 193.5 (1.01c) | 193.3 (1.01c) | 196.4 (1.02c) | 386.5 (2.01c) | 261.0 (1.36c) |
| 16384 | 192.7 (1.00c) | 193.5 (1.01c) | 193.5 (1.01c) | 385.7 (2.01c) | 258.0 (1.34c) |

`_min` sits within 8% of `_median` everywhere, mostly within 3%.

### What it implies for the 4.00 plateau

Intra-block taken branches are free, so the taken-branch floor in the TCE README
does not apply to a recursion whose body fits in one block. A call/ret pair at
depth 1 costs ~1 cycle, not the ~3 this experiment was built to confirm:

```
flat equivalent of sum_acc  =  chain (1.00) + call/ret (1.01)  ≈  2.0
sum_acc measured                                               =  4.00
                                                  unexplained  ≈  2.0
```

**About half the plateau exists only when there is depth**, and nothing in a flat
loop can reach it.

---

## Open questions

1. Why is `loop_call` faster than `loop_call_free` when its chain runs through the call and its uop count is only one lower?
2. How much of `loop_call_free`'s +1.00 is call/ret machinery rather than the ~1 cycle of rename bandwidth its ~11 uops cost at 6-wide issue?
3. What produces the ~2 cycles per level that appear only under recursion — RSB exhaustion, stack growth, or out-of-order window saturation?
4. Does an intra-block jump stay free once its target crosses a fetch-block or cache-line boundary, and where is that threshold?
5. Why do `add $imm, reg` chains run at ~5 per cycle on this core while `add reg, reg` chains run at exactly 1?
6. Does the call/ret cost change when the callee sits in the caller's own 64-byte block, as it does for a self-recursive call and does not here?

---

## Running it

```
./run_experiment.sh              # results.json, results.png
./run_experiment.sh <tag>        # keep runs side by side
FORCE=1 ./run_experiment.sh      # overwrite
CPU=5 REPS=1000 ./run_experiment.sh
```

The build gates on codegen before timing anything: each kernel must contain exactly
one 32-byte-aligned loop, `loop_jmp`/`loop_jmp2` must contain 1 and 2 forward jumps
spanning exactly 4 bytes, and only the two call kernels may contain a `call`. A
kernel the optimizer folded into a closed form fails the gate rather than
benchmarking beautifully.
