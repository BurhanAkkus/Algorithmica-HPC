Run the experiment with executeExperiment.sh <FolderName>.
inspect the assembly inspect.sh <FolderName>
Findings:

-fno-pic -no-pie => loads the global variable with rip + offset and saves using the same address. Does the address arithmetic everytime a global variable is involved.  misses the CPU's fast store-to-load forwarding, so on a write the store→load chain pays the full ~5-cycle latency

-fPic -no-pie => loads the global with absolute address access.The address is known at link time because its no-pie. holds onto the address in the register when it loads and saves using the same register. Skips address arithmetic.

-fPic -pie => loads the global with rip arithmetic. reuses the result in the register.

-shared => loads the target symbol's address from GOT, which takes 1 extra memory access(0.14 ns runtime difference in noOp).

-fPIC = generate Position-Independent Code: reach globals via a register/lea/GOT so the code works at any load address. Required for shared libraries.
-fno-pic = the opposite: bake addresses straight into instructions (the RIP-relative memory operand). This was the cause of 3× codegen artifact.

-pie = Position-Independent Executable: the whole program can be loaded at a randomized address (ASLR). Modern Ubuntu's default.
-no-pie = a traditional fixed-address executable.


The actual linking difference is the 0.14ns difference. The other differences are due to the generated code being different. (reusing registers / cpu fast store-to-load forwarding etc..)

PIC (Position-Independent Code):
Machine code that runs correctly no matter what memory address it's loaded at.
It avoids hardcoded absolute addresses and instead reaches things via
RIP-relative addressing (a fixed offset from the current instruction) or,
for symbols in other modules, via the GOT. This is what lets one shared
library be mapped at a different address in every process while its code
pages stay identical and can be shared read-only across all of them.

PIE (Position-Independent Executable):
PIC applied to the whole executable, so the main program itself can be
loaded at a randomized base address. This is what enables ASLR (address-space
layout randomization) for the executable — a security feature. It's just a
regular program built entirely from position-independent code. Modern Ubuntu
builds executables as PIE by default.

shared (.so, shared library / dynamic linking):
A library loaded at runtime and shared across every process that uses it,
instead of being copied into each executable at link time (that's static
linking). Benefits: one copy on disk, and the read-only code pages exist
once in RAM shared by all processes. Cost: the target addresses aren't known
until load time, so calls are resolved through the PLT (functions) and data
through the GOT (globals). And because a .so's symbols are interposable
(another module can override them at load time), even a global defined
inside the library is reached through the GOT — the 1 extra memory access
that is the real ~0.14 ns cost of dynamic linking.

How they relate:
PIC is a property of the *code*. PIE is an *executable* made entirely of PIC.
A shared library (.so) is built from PIC and loaded dynamically at runtime.
"Dynamic linking" = using shared libraries; "static linking" = baking the
library's code into the executable at build time.
