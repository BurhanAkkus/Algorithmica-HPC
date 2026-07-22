# Inlining: The Cost of a Call Is What It Blocks

Summing `f(a[i]) = a[i]*a[i]` over an L1-resident `int` array. Two kernels differ
only in how the per-element callee is reached: `inl` inlines it (`always_inline`,
same translation unit); `ext` calls it out of line (separate TU, no LTO, a real
ABI-conformant `call`). Measured at `-O2 -march=native`, with vectorization
toggled by a single flag.

## Environment

| | |
|---|---|
| CPU | Intel Core i7-14650HX (Raptor Lake), ~4.7 GHz |
| SIMD | AVX2 / FMA, 256-bit |
| Compiler | gcc 13.3.0, `-O2 -march=native` |
| Working set | L1-resident (4 KiB and 32 KiB, both under 48 KiB L1d) |

## Result

Best-of-200 trials, ns/element at `n = 8192`:

| config | `inl` | `ext` | ext / inl |
|---|---|---|---|
| **scalar** (`-O2`)                  | 0.206 | 0.390 | **1.9×** |
| **vec** (`-O2 -ftree-vectorize`)    | 0.036 | 0.391 | **10.9×** |


## What the numbers say

**1. The call itself costs ~1.9×.** In the scalar config both kernels run identical
scalar arithmetic; the only difference is the `call`. The gap is the `call`/`ret`
pair, the ABI argument/return `mov`, and the four callee-saved registers `ext`
must push/pop because the opaque callee may clobber any scratch register:

```asm
; inl — squares in place, in registers
mov  (%rdi),%eax
imul %eax,%eax
add  %eax,%edx
add  $0x4,%rdi          ; 1 int / iteration

; ext — arguments marshalled, result returned, state spilled to callee-saved regs
push %r13; push %r12; push %rbp; push %rbx
...
call square_ext
add  %eax,%ebp
```

**2. The call blocks vectorization, and that is the larger cost.** Turning on the
vectorizer speeds `inl` up **5.7×** (0.206 → 0.036) — it becomes 256-bit SIMD,
8 ints per iteration:

```asm
vpmulld %ymm3,%ymm3,%ymm0    ; square 8 ints
vpaddd  %ymm0,%ymm1,%ymm1    ; accumulate 8
add     $0x20,%rax           ; 8 ints / iteration
```

`ext` gets **nothing** from the same flag (0.390 → 0.391): the call is a barrier
the vectorizer cannot cross, so it stays scalar. This flat line is the proof —
the flag's benefit exists only where the code was inlined.

**3. Together, the call costs ~11×.** With vectorization available, `ext` is 10.9×
slower than `inl`. The overhead of the call instruction (~1.9×) is the small part;
the optimization the call prevented (~5.7×) is the big part.

## Conclusion

The cost of a function call in a hot loop is rarely the `call`/`ret`. It is
everything the compiler could not do — here, auto-vectorization — because the call
stood in the way. Inlining is worth ~1.9× as instruction overhead removed, and a
further ~5.7× as the optimizations it unlocks.
