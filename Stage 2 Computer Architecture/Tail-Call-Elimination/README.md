# Tail Call Elimination

A tail call is one whose result is returned unmodified, with nothing in the
caller's frame live afterwards. The frame is dead weight the instant the call is
made, so the compiler may reuse it — turning recursion into a loop.

```cpp
sum_rec:      return sum_rec(n - 1) + n;      // NOT a tail call; `n` must survive
sum_acc:      return sum_acc(n - 1, p + n);   // tail call; nothing is live
sum_acc_ref:  accumulator carried through a pointer instead of an argument
sum_loop:     the loop the first three are supposed to become
```

---

## Setup

One source file, two builds differing in exactly one flag.

| | |
|---|---|
| variable | `-fno-optimize-sibling-calls` |
| held fixed | `-fno-inline-functions` in both, so recursive self-inlining cannot dilute depth |
| held fixed | `-O2` in both — `-O3` vectorizes `sum_loop` and destroys comparability |
| held fixed | `#pragma GCC unroll 1` on `sum_loop`, so it runs one element per iteration |
| held fixed | every timed body serialized via `zero_mask()`, so figures are per-call **latency**, not cross-call throughput |

Depth is the swept axis. `ops_per_rep` is `n`, so `time/op` reads as cost per
recursion level and is comparable across the whole sweep.

**Clock.** The i7-14650HX P-core turbo is 5.2 GHz, so **1 cycle ≈ 192 ps**. Every
conversion below uses this.

---

## Return Stack Buffer(RSB)

`ret` is an *indirect* branch — its target is not encoded in the instruction, it
is whatever sits at `[rsp]`. Determining it for real means a load, ~5 cycles on an
L1 hit. Far too slow for a ~17-stage pipeline that needs a fetch address every
cycle, tens of instructions ahead of execution.

So the frontend keeps a **Return Stack Buffer** — a small hardware stack,
unrelated to the program's stack, living inside the branch predictor:

```
on `call`  ->  PUSH the address of the instruction following the call
on `ret`   ->  POP it and use it as the predicted target, immediately
```

Both happen at fetch/decode, speculatively, long before either instruction
executes. Calls and returns nest, so the top entry is nearly always correct:
zero-cycle prediction at near-perfect accuracy. The `ret` still loads `[rsp]`
later and compares, but that only *verifies*; a mismatch costs a full pipeline
flush at ~15–20 cycles.

It is a *buffer*, not an unbounded stack: **32 entries** on modern Intel P-cores,
circular, so pushing beyond capacity overwrites the oldest entry.

Recursing deeper than 32:

```
descending:  every call pushes; past 32, each push evicts the oldest.
             At the bottom the RSB holds only the ~32 most recent levels.
ascending:   the first ~32 rets pop correct entries.
             the rest find nothing useful.
```

### Why we do not expect the textbook cliff

When the RSB cannot help, the core falls back to its general indirect-branch
predictor (the BTB — the structure behind `jmp *rax`, virtual calls, switch
dispatch).

In *self*-recursion, every `ret` at every level returns to **the same address**:
the instruction after the `call`, inside that one function. Across all
levels there is exactly one target. A predictor that has seen only a singular
target gets it right.

So we expect **no pipeline flush**, and the 15–20 cycle penalty should not appear.
What should appear is a smaller secondary cost once the RSB is exhausted —
verification and RSB-repair work that the RSB path otherwise hides.

---

## Per-level cost

Counting uops per level, from the actual `-O2 -fno-inline-functions
-fno-optimize-sibling-calls` codegen. Two corrections apply throughout:

- **compare + conditional jump macro-fuse** into a single uop on Intel.
- **`rsp` arithmetic is nearly free.** A dedicated frontend *stack engine* resolves
  `rsp` updates for `push`/`pop`/`call`/`ret` outside the execution ports, so the
  `subq $8, %rsp` / `addq $8, %rsp` pair costs no ALU slot.

### The taken-branch floor

A **taken** branch is one where control actually goes to the target rather than
falling through to the next sequential instruction. `call` and `ret` are always
taken; a conditional jump only when its condition holds.

The frontend fetches instructions in contiguous aligned blocks. Falling through is
free — the next instructions are already in the block. A taken branch breaks the
stream: the prediction unit must produce a new fetch address and restart fetching
elsewhere, and it can generate roughly **one taken-branch redirect per cycle**. So
however wide the machine is,

```
cycles/level  >=  taken branches per level  /  taken-branch rate
```

This is a *frontend throughput* limit. It is separate from dependency latency,
issue width, and misprediction penalty, and it applies **even with perfect
prediction**. Hence "floor": whatever else is slack, this cannot be beaten.

The rate is the soft spot — one per cycle is the classic Intel figure through
Skylake, and Golden Cove may sustain two in favourable cases. Intel does not
document it crisply, so the floors below are upper bounds on the constraint, and
the experiment effectively measures the core's real rate.

### Why the base case is marked `UNLIKELY`

Left to itself GCC guessed the *early return* was the likely path and laid the hot
path out behind a taken jump. That cost `sum_acc` and `sum_acc_ref` a third taken
branch per level — while `sum_rec` escaped it, because `sum_rec` must restore
`%rbx` on both paths and therefore has a shared epilogue its two exits can merge
into. `sum_acc`'s exits cannot merge: the recursive one needs `addq $8, %rsp` and
the base case does not, so GCC emits two `ret`s and must pick one to fall through.

That is a layout accident of a branch-probability heuristic, and it landed
directly on the `sum_rec` vs `sum_acc` comparison. `UNLIKELY` is not tuning: the
base case genuinely runs once per n levels, so it supplies true information the
compiler could not infer. With it, all three normalize:

| kernel | taken branches/level | hot-path uops |
|---|---|---|
| `sum_loop` | 1 (loop back-edge) | 3 |
| `sum_rec` | 2 (`call`, `ret`) | 5 |
| `sum_acc` | 2 (`call`, `ret`) | 4 |
| `sum_acc_ref` | 2 (`call`, `ret`) | 6 |

⇒ **a floor of 2 cycles/level for every recursive kernel, and 1 cycle/element for
the loop**, at one taken branch per cycle.

### Descent and ascent are separate phases

A recursion is not one serial chain per level. It runs all the way **down** (n
calls), then all the way back **up** (n returns), and the two phases are separated
in time. So per-level cost is:

```
cycles/level  =  descent cost  +  ascent cost
```

and within each phase the machine **pipelines across levels** — while level k is
executing, level k−1's branch has already been predicted and fetched.

This is why you cannot add up the latencies of `n-1`, `call`, `+n` and `ret` and
call the sum the per-level cost: those four events do not occur inside one level's
time window. `call` and `ret` are control transfers, not data-path latency, and
their cost is already accounted for by the taken-branch floor — one taken branch
in each phase, so 1 cycle per phase.

What each phase costs is the **larger** of its dependency chain and its branch
floor:

```
phase cost  =  max( serial dependency chain, taken branches in that phase )
```

### `sum_acc`

```
       endbr64             # CET landing pad
       testq  %rdi, %rdi   ┐ fused
       je     .L11         ┘ n == 0 -> cold path; NOT taken while recursing
       subq   $8, %rsp     # alignment only — stack engine, no ALU slot
       addq   %rdi, %rsi   # p + n   ┐ independent, issue same cycle
       subq   $1, %rdi     # n - 1   ┘
       call   _Z7sum_accll # TAKEN — 1 stack write (return address)
       addq   $8, %rsp
       ret                 # TAKEN — 1 stack read
.L11:  movq   %rsi, %rax   # cold: stage p in the return register
       ret
```
endbr64 is 1 uop + fused contidional jump is 1 uop + (p + n) is 1uop + (n-1) is 1 uop=
**4 uops** plus `call` and `ret` — so 6 counting those as one each, 9 using
Agner Fog's Skylake figures (`call` 3, `ret` 2). Either way, at ~6-wide issue
that is ~1–1.5 cycles, **below the taken-branch floor**, so the uop count is not
the binding constraint and its uncertainty does not propagate.

Both argument chains are 1 cycle and **issue in the same cycle**. They read the
same old `%rdi` and neither consumes the other's result; the only relationship is
a write-after-read on `%rdi`, which is a naming conflict rather than a data
dependency and is erased by register renaming. So program order matters for
correctness — `addq` must see `n`, not `n-1` — but not for scheduling:

```
level k          level k+1        level k+2
  %rdi ──subq──►  %rdi ──subq──►  %rdi      1 cycle/level, serial
  %rsi ──addq──►  %rsi ──addq──►  %rsi      1 cycle/level, serial
       (the two chains run in parallel)
```

Two serial chains side by side, each advancing one cycle per level, so the
arithmetic contributes **1 cycle/level**. By the time the `call` issues,
`%rdi` and `%rsi` already hold what the next level's ABI expects.

The 8 bytes it allocates hold **nothing** — `subq $8, %rsp` exists only to realign
the stack for the call.

**Ascent is dependency-free.** After the `call`, nothing touches `%rax`; the
callee's return value passes straight through. The accumulator was already
complete when the base case was reached, so returns are limited by throughput
rather than latency.

> **Expected: 2 cycles/level ≈ 384 ps.**
>
> Descent: two serial 1-cycle chains running in parallel (`%rdi` and `%rsi`), and
> one taken branch (`call`). max(1, 1) = **1 cycle**.
> Ascent: **no dependency chain at all** — just one taken branch (`ret`).
> max(0, 1) = **1 cycle**.

### `sum_rec`

```
       endbr64
       testq  %rdi, %rdi   ┐ fused
       je     .L3          ┘ NOT taken while recursing
       pushq  %rbx         # stack write — saves `n` across the call
       movq   %rdi, %rbx
       leaq   -1(%rdi), %rdi
       call   _Z7sum_recl  # TAKEN — stack write (return address)
       addq   %rbx, %rax   # the deferred work: + n, AFTER the call returns
       popq   %rbx         # stack read
       ret                 # TAKEN — stack read
.L3:   xorl   %eax, %eax   # cold: return 0
       ret
```
endbr64 is 1 uop + conditional jump is 1 uop + leaq is 1 uop + addq is 1 uop =
**4 uops** plus `call` and `ret` — so 6 counting those as one each, 9 using
Agner Fog's Skylake figures.
**Two** stack writes and **two** stack reads per level, against `sum_acc`'s one
each — because `n` must survive the call, so a callee-saved register is spilled.
This is the frame being used for something rather than merely allocated.

**And the ascent is a dependency chain.** `addq %rax, %rbx` cannot execute until
the callee has produced a result, so level k waits on level k+1 — a serial 1-cycle
chain running back up, alongside the one running down. That is the non-tail
property appearing directly as latency: work deferred past a call is work that
must wait for the call.

> **Expected: 2 cycles/level ≈ 384 ps.**
>
> Descent: `leaq -1(%rdi), %rdi` is a serial 1-cycle chain, and the phase contains
> one taken branch (`call`). max(1, 1) = **1 cycle**.
> Ascent: `addq %rbx, %rax` is a serial 1-cycle chain — level k genuinely waits on
> level k+1 — and the phase contains one taken branch (`ret`). max(1, 1) =
> **1 cycle**.
>
> The natural reading is to add the four latencies — `n-1`, `call`, `+n`, `ret` —
> and predict 4. That overcounts twice over. `call` and `ret` are control
> transfers, not data-path latency, and they are already paid for as the one taken
> branch in each phase. And the two arithmetic steps are in *different phases*, so
> they add across phases but each is pipelined across levels within its phase.
>
> **`sum_rec` is at its limit in both phases**: the dependency chain exactly equals
> the branch floor going down *and* coming back up. `sum_acc` has slack on the
> ascent. So if the core sustains more than one taken branch per cycle, `sum_acc`
> gets faster and `sum_rec` cannot — see its section for the consequence.

### `sum_acc_ref`

```
       endbr64
       movq   (%rsi), %rax # load *p  — before the test; the base case returns it
       testq  %rdi, %rdi   ┐ fused
       je     .L22         ┘ NOT taken while recursing
       addq   %rdi, %rax   # *p + n
       subq   $8, %rsp
       subq   $1, %rdi     # n - 1
       movq   %rax, (%rsi) # store *p back
       call   _Z11sum_acc_reflPl   # TAKEN — 1 stack write
       addq   $8, %rsp
       ret                 # TAKEN — 1 stack read
.L22:  ret                 # cold: *p already in %rax
```

Moving the accumulator into memory does not merely *add* a load — it **replaces
the binding constraint**. Consecutive levels chain through one address:

```
addq (level k) produces the value
   |
   |  ~5 cycles   store-to-load forwarding
   |              The store into *p and the next level's load out of it are a
   |              SINGLE edge. A store has no destination register, so nothing
   |              waits on it; what the load waits on is the store's data being
   |              ready plus the forwarding delay -- and the ~5 cycles already
   |              spans the store executing, entering the store buffer, and the
   |              load matching against it. Charging the store its own cycle on
   |              top would double-count it.
   v
load *p (level k+1) result available
   |
   |  1 cycle     addq
   v
addq (level k+1) produces the value           => ~6 cycles/level
```

**Load-to-use on this core is ~5 cycles, not 1.** That figure is soft in both
directions — recent cores have store-forwarding fast paths — so treat it as a
range. Either way it swamps the 2-cycle branch floor entirely, which is the part
of the claim that matters: moving the accumulator into memory does not add to the
binding constraint, it *replaces* it.

> **Expected: ~7 cycles/level ≈ 1340 ps (range 6–8).**
>
> Descent: the store-to-load chain through `*p`, ~5 cycles forwarding plus 1 cycle
> `addq` = **~6 cycles**, which dwarfs the phase's single taken branch.
> Ascent: dependency-free like `sum_acc` — `*p` is already in `%rax` — so one
> taken branch, **1 cycle**.
>
> **~3.5× `sum_acc`, for a reason unrelated to tail calls.** Both are tail
> recursive and both get eliminated in the TCE-on build; the gap is purely that a
> register accumulator became a memory accumulator. Worth keeping distinct from
> the TCE result in the write-up.

---

## Why `sum_loop` should be 1 cycle/element

```
       movq %rsi, %rax      # sum = seed  (the previous call's result)
       testq %rdi, %rdi
       jle  .L38
       addq $1,   %rdi
       movl $1,   %edx
.L40:  addq %rdx, %rax      # sum += i
       addq $1,   %rdx      # i++
       cmpq %rdi, %rdx  ┐ fused
       jne  .L40        ┘
```

`sum_loop` takes a `seed` for the same reason the other bodies take a masked
argument: without it the accumulator chain never reads `n` — only the exit test
does — so the branch predictor lets call r+1's loop body run before call r has
finished, and shallow-n points report cross-call throughput rather than
per-element latency. Seeding `sum` puts the argument into the chain. The loop body
itself is untouched, so the 1 cycle/element analysis below still applies.

Three uops per element. At ~6-wide issue, uop count is not the constraint.

The constraint is the **loop-carried dependency**: iteration k+1's `sum += i`
cannot begin until iteration k's has produced `%rdx`. That is a chain of 1-cycle
`addq`s. `i++` is a second, independent 1-cycle chain running alongside.

> **Expected: 1 cycle/element ≈ 192 ps, at every n.**
>
> No descent/ascent split — a flat loop has one phase. The serial `sum += i` chain
> is 1 cycle, and the body contains one taken branch (the back-edge), so
> max(1, 1) = **1 cycle**.
>
> Alone among the four, this has **no depth dependence to predict**: it touches no
> stack, makes no calls, and consumes no RSB entries. It should be a flat line
> across the whole sweep in both builds — which is what makes it the reference the
> other three are measured against.

---

## Predictions

**P1.** `sum_loop` = **192 ps/element ±5%**, at every depth, in both builds.

**P2.** TCE-on: all four kernels converge to ~192 ps.

**P3.** TCE-off: a **sharp increase somewhere between n=8 and n=128** as the RSB
runs out — but a **small** one. The step should be a few cycles per level, and
clearly **less than the 15–20 cycles a genuine misprediction would cost**, because
the single return target keeps the fallback predictor correct.

> The magnitude is deliberately unquantified. Intel does not document whether
> `ret` consults the BTB on RSB underflow, so we have no independent basis for a
> number — only for the claim that it is far below a flush.

**P4.** After that step, a **plateau**: no further structure at the L1 (~3k frames)
or L2 (~131k frames) thresholds.

> Mechanism: the kernels touch nothing but the stack, and they touch it
> sequentially — descending addresses on the way down, ascending on the way back
> up. Hardware prefetchers track both directions, so the return-address loads
> should hit L1 by the time they are needed. Control flow does not wait on them
> either way, since prediction supplies the target and the load only verifies —
> but the load must still complete before the `ret` retires, so if prefetching
> failed and it missed to DRAM, the reorder buffer would fill and this prediction
> would break. P4 is a bet on the prefetcher.

## Falsifiers

| if | then |
|---|---|
| P1 fails | the latency model is wrong and every cycle figure here is void |
| P3's step is ~15–20 cycles | the fallback predictor is *not* handling the single return target; it is a real flush, and the RSB reasoning above is wrong |
| P3 shows no step at all | the RSB is irrelevant to self-recursion entirely, and the shallow/deep distinction does not exist |
| P4 fails — a step at ~3k or ~131k | stack traffic is not prefetcher-friendly, and the return-address load reaches the critical path after all |

## Known gaps

1. **Resolution at the RSB edge is coarse.** With 8/16/32/128 the transition is
   located only within a factor of 2. Adding 24/48/64 would pin it to ±8 and
   distinguish a sharp cliff at 32 (RSB) from a gradual ramp near ~57 levels
   (store-buffer capacity, ~114 entries at ~2 stores/level).
2. **P3's magnitude is unquantified**, for the reason given above.
3. **`sum_acc_ref` has no prediction yet** — pending the per-level analysis above
   being turned into a number.

## Depth ceiling

All four kernels use 16-byte frames, so an 8 MB stack allows ~524,288 levels. The
sweep stops at 400,000: a segfault would take the process and every result already
collected with it. The wall is a result, but it belongs here rather than inside a
timed run.
