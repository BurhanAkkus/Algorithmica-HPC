#!/usr/bin/env bash
# Confine the WSL2 VM to this laptop's P-cores, driven from inside WSL.
#
#   ./processorAffinity.sh            # pin to all 16 P-core threads (0xFFFF)
#   ./processorAffinity.sh 0x5555     # one thread per P-core -- see the warning below
#   ./processorAffinity.sh --verify   # prove from the guest whether it worked
#
# WHY THIS IS A BASH SCRIPT THAT WRITES POWERSHELL
# ------------------------------------------------
# The knob lives on the Windows side: affinity has to be set on the vmmemWSL
# process, which is the host process backing this VM. Nothing inside Linux can
# reach it -- sched_setaffinity here binds a vCPU, and the hypervisor still
# places that vCPU on whatever physical core it likes. So this script drives
# powershell.exe through WSL interop.
#
# Two wrinkles it works around:
#   1. Setting affinity on vmmemWSL needs Administrator. From a normal shell the
#      write fails with "Access is denied", so we relaunch elevated via UAC.
#   2. An elevated process generally CANNOT read \\wsl.localhost paths -- that
#      mount is per-user and does not survive elevation. So the PowerShell is
#      staged into Windows %TEMP% and run from there, and its output comes back
#      through a log file rather than a pipe.
#
# THE MASKS, read from Windows' own GetSystemCpuSetInformation on this machine:
#   EfficiencyClass 1 (P): 16 threads on 8 cores -> LPs 0-15   mask 0xFFFF
#   EfficiencyClass 0 (E):  8 threads on 8 cores -> LPs 16-23  mask 0xFF0000
#   one thread per P-core, no SMT sibling        -> LPs 0,2..14 mask 0x5555
#
# 0xFFFF is the default because it leaves headroom: the same 8 vCPUs, but 16 host
# logical processors to land on instead of 8, so the VM's housekeeping threads do
# not have to displace a vCPU. 0x5555 is the tidier idea on paper -- one thread
# per physical core, no SMT sibling competing for execution ports -- and if you
# want the cleanest setup, pair it with `processors=6` so six vCPUs have eight
# dedicated cores between them.
#
# In practice the difference was not measurable here. An earlier version of this
# comment blamed 0x5555 for 1.6-1.8x spreads in the probe below; that was a bad
# read. Those spreads were transient host preemption, which the probe was
# measuring with an extreme-value statistic. Re-scored on per-cpu medians, 0x5555
# and 0xFFFF both come out uniform.
#
# Pair either with `processors=N` in C:\Users\<you>\.wslconfig so the guest does
# not oversubscribe its vCPUs onto fewer logical processors.
#
# NOTE: affinity is per-process, so this is lost on every `wsl --shutdown` and
# every reboot, and the pid changes each time. Re-run it before a benchmarking
# session. It may also simply not stick: vmmemWSL is a "minimal process" and the
# affinity property is not fully functional on all Windows builds -- which is why
# this script always reads the value back and tells you what it saw.
set -euo pipefail

MASK="${1:-0xFFFF}"

if ! command -v powershell.exe >/dev/null 2>&1; then
    echo "error: powershell.exe not reachable -- WSL interop is off?" >&2
    exit 1
fi

# There is deliberately no --show mode. Querying vmmem*'s affinity from an
# unelevated shell is impossible: .NET's Process.ProcessorAffinity needs
# PROCESS_QUERY_INFORMATION and a direct GetProcessAffinityMask P/Invoke needs
# PROCESS_QUERY_LIMITED_INFORMATION, and BOTH return "Access is denied" here. The
# .NET getter does not even throw -- it hands back an empty value, so a --show
# printed a blank column whether or not the pin was in effect. A check that
# cannot fail is not a check. Use --verify, which measures the outcome instead of
# asking Windows about the setting.

# --verify: the empirical check. Proves the result from inside the guest.
#
# The idea: saturate every visible cpu at once with an identical latency-bound
# chain. Running them simultaneously is what forces the host's hand -- if the VM
# still has E-cores available, some threads must land on them, and those threads
# come back distinctly slower. A single-threaded probe cannot show this, because
# Windows will happily put one busy thread on a P-core either way.
#
# It judges each cpu by its MEDIAN across rounds, not by any single reading, so
# that a transient host preemption (which hits a random cpu once) cannot be
# mistaken for an E-core (which would be slow in every round). Stalls are counted
# and reported separately, since they widen a benchmark's tail without saying
# anything about which core you are on.


if [[ "$MASK" == "--verify" ]]; then
    src="$(mktemp -d)/coreprobe.c"
    cat > "$src" <<'CEOF'
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <pthread.h>
#include <sched.h>
#include <time.h>
#include <unistd.h>

static pthread_barrier_t bar;
static double *ms;

static void *worker(void *arg) {
    long id = (long)arg;
    cpu_set_t s; CPU_ZERO(&s); CPU_SET(id, &s);
    pthread_setaffinity_np(pthread_self(), sizeof(s), &s);

    /* volatile => a dependent store/load every iteration, so this is latency
       bound and tracks the core's clock rather than its width. */
    volatile unsigned long long x = 1;
    for (int i = 0; i < 500000; i++) x = x * 3 + 1;   /* warm up / ramp clocks */

    pthread_barrier_wait(&bar);                       /* all cores loaded at once */
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    for (int i = 0; i < 20000000; i++) x = x * 3 + 1;
    clock_gettime(CLOCK_MONOTONIC, &t1);

    ms[id] = (t1.tv_sec - t0.tv_sec) * 1e3 + (t1.tv_nsec - t0.tv_nsec) / 1e6;
    return NULL;
}

static int cmp(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

/* Judge each cpu by its MEDIAN across rounds, never by the worst single reading.
 *
 * The earlier version compared max/min over every thread-run. That is an
 * extreme-value statistic: one transient stall anywhere in the matrix decides
 * the verdict, so on an idle laptop under a hypervisor it returned 1.24x, 1.55x
 * and 1.46x on three consecutive runs of an unchanged configuration. A test that
 * disagrees with itself is not measuring the system.
 *
 * A median per cpu separates the two things that were being conflated:
 *
 *   E-core placement is STRUCTURAL -- the same cpu is slow in every round, so it
 *     survives the median and shows up as a high per-cpu median.
 *   Host preemption is TRANSIENT -- it hits a different cpu each round, so the
 *     median steps over it entirely.
 *
 * Stalls are still counted and printed, because they matter for benchmarking
 * noise. They are just no longer allowed to masquerade as a core-type verdict. */
#define ROUNDS 7
#define STRUCTURAL 1.45  /* per-cpu median ratio that means a different core type */
#define NOISE_FLOOR 1.15 /* below this the cpus really are alike; above, unclear */
#define STALL 1.25      /* single reading over the global median = a stall */

static double median_of(double *v, int n) { /* sorts v in place */
    qsort(v, n, sizeof *v, cmp);
    return (n % 2) ? v[n / 2] : 0.5 * (v[n / 2 - 1] + v[n / 2]);
}

int main(void) {
    int nt = (int)sysconf(_SC_NPROCESSORS_ONLN);
    ms = calloc(nt, sizeof *ms);
    pthread_t *th = calloc(nt, sizeof *th);
    double *all = malloc((size_t)nt * ROUNDS * sizeof *all);
    double *hist = malloc((size_t)nt * ROUNDS * sizeof *hist);
    double *scratch = malloc((size_t)ROUNDS * sizeof *scratch);
    double *med = malloc((size_t)nt * sizeof *med);

    printf("  identical work on all %d cpus, run simultaneously (ms, lower = faster)\n", nt);
    for (int round = 0; round < ROUNDS; round++) {
        pthread_barrier_init(&bar, NULL, nt);
        for (long i = 0; i < nt; i++) pthread_create(&th[i], NULL, worker, (void *)i);
        for (int i = 0; i < nt; i++) pthread_join(th[i], NULL);
        pthread_barrier_destroy(&bar);

        printf("    round %d:", round + 1);
        for (int i = 0; i < nt; i++) {
            hist[(size_t)round * nt + i] = ms[i];
            printf(" %6.1f", ms[i]);
        }
        printf("\n");
    }

    for (int i = 0; i < nt * ROUNDS; i++) all[i] = hist[i];
    double global = median_of(all, nt * ROUNDS);

    printf("    median: ");
    double lo = 1e300, hi = 0.0;
    for (int i = 0; i < nt; i++) {
        for (int r = 0; r < ROUNDS; r++) scratch[r] = hist[(size_t)r * nt + i];
        med[i] = median_of(scratch, ROUNDS);
        if (med[i] < lo) lo = med[i];
        if (med[i] > hi) hi = med[i];
        printf(" %6.1f", med[i]);
    }
    printf("   <- per cpu, across rounds\n");

    int stalls = 0;
    for (int i = 0; i < nt * ROUNDS; i++)
        if (hist[i] > STALL * global) stalls++;

    double ratio = hi / lo;
    printf("  global median %.1f ms; per-cpu medians span %.2fx; %d of %d readings "
           "stalled above %.0f%% of median\n",
           global, ratio, stalls, nt * ROUNDS, STALL * 100);

    /* Three-way, because two-way overclaims. On a busy laptop under a hypervisor
     * the noise floor of this measurement is itself around 1.2-1.5x: three
     * back-to-back runs of an unchanged config produced spans of 1.18, 1.34 and
     * 1.53, with the global median wandering 9.9 -> 13.1 ms as background load
     * came and went. Anything inside that band tells you nothing, and saying
     * UNIFORM there would be a guess wearing a verdict's clothing. */
    if (ratio >= STRUCTURAL)
        printf("  => HETEROGENEOUS: one cpu is slower in most rounds, which survives\n"
               "     the median. Consistent with an E-core still being in play.\n");
    else if (ratio >= NOISE_FLOOR)
        printf("  => INCONCLUSIVE: the span sits inside this probe's own noise floor.\n"
               "     Re-run with the machine quiet. If it stays here, the probe cannot\n"
               "     settle it -- trust your benchmark's CV instead.\n");
    else
        printf("  => UNIFORM: every cpu has the same median, so all one core type.\n");

    if (stalls)
        printf("     %d stall(s): transient host preemption, not core type. These widen\n"
               "     a benchmark's tail, never its median -- which is why GB's CV over\n"
               "     --benchmark_repetitions is the number that actually matters.\n", stalls);
    return 0;
}
CEOF
    out="${src%.c}"
    gcc -O1 -pthread "$src" -o "$out" || { echo "error: could not build the probe" >&2; exit 1; }
    echo "==> guest sees $(nproc) cpus"

    # The log the last elevated pin left behind. This is the only readable record
    # of what the pin actually did -- Windows will not tell us the current value.
    # Note it says what was set, not what is set now: a `wsl --shutdown` since
    # then would have dropped the pin without touching this file.
    win_temp="$(powershell.exe -NoProfile -Command '[Console]::Write($env:TEMP)' 2>/dev/null | tr -d '\r')"
    if [[ -n "$win_temp" ]] && log="$(wslpath -u "$win_temp")/pin-wsl.log" && [[ -f "$log" ]]; then
        echo "==> last pin run reported (from ${win_temp}\\pin-wsl.log):"
        # Set-Content -Encoding UTF8 prefixes a BOM. Strip it by its bytes rather
        # than by pasting the character itself, which is invisible in source and
        # easily lost to an editor's normalisation.
        sed '1s/^\xEF\xBB\xBF//' "$log" | tr -d '\r' | grep -v '^\s*$' | sed 's/^/    /'
    else
        echo "==> no pin-wsl.log found -- this VM has not been pinned from this script"
    fi

    echo "==> core uniformity probe:"
    "$out"
    rm -rf "$(dirname "$src")"
    exit 0
fi

if [[ ! "$MASK" =~ ^0[xX][0-9a-fA-F]+$ ]]; then
    # A leading dash is a mistyped flag, not a bad mask. Saying "mask must look
    # like 0xFFFF" to someone who typed `-- verify` sends them to fix the wrong
    # thing, so answer the question they were actually asking.
    if [[ "$MASK" == -* ]]; then
        echo "error: unknown option '$MASK'" >&2
    else
        echo "error: mask must look like 0xFFFF (got '$MASK')" >&2
    fi
    cat >&2 <<'USAGE'

usage:
  ./processorAffinity.sh            pin the WSL2 VM to the P-cores (0xFFFF)
  ./processorAffinity.sh 0x5555     pin to one thread per P-core
  ./processorAffinity.sh --verify   measure, from the guest, whether it worked

note: --verify is a single token; `-- verify` is parsed as the mask '--'.
USAGE
    exit 1
fi

WIN_TEMP="$(powershell.exe -NoProfile -Command '[Console]::Write($env:TEMP)' | tr -d '\r')"
if [[ -z "$WIN_TEMP" ]]; then
    echo "error: could not read Windows %TEMP%" >&2
    exit 1
fi
LINUX_TEMP="$(wslpath -u "$WIN_TEMP")"
WIN_PS1="${WIN_TEMP}\\pin-wsl.ps1"
WIN_LOG="${WIN_TEMP}\\pin-wsl.log"

# The payload. Written fresh each run so the script stays the single source of
# truth -- there is no stale copy in %TEMP% to drift out of sync.
cat > "${LINUX_TEMP}/pin-wsl.ps1" <<'PSEOF'
param([string]$Mask = '0x5555')
$log = Join-Path $env:TEMP 'pin-wsl.log'
Set-Content -Path $log -Value "" -Encoding UTF8
function Say($m) { Add-Content -Path $log -Value $m -Encoding UTF8 }

try {
    # PowerShell will not cast '0x5555' to an integer, so parse it explicitly.
    $value = [Convert]::ToUInt64(($Mask -replace '^0[xX]', ''), 16)

    $proc = Get-Process vmmemWSL -ErrorAction SilentlyContinue
    if (-not $proc) { $proc = Get-Process vmmem -ErrorAction SilentlyContinue }
    if (-not $proc) { Say "FAIL: no vmmemWSL/vmmem process -- is WSL running?"; exit 1 }

    Say ("target: {0} (pid {1})" -f $proc.Name, $proc.Id)
    $proc.ProcessorAffinity = [IntPtr][int64]$value

    # Re-fetch rather than trusting the object we just wrote to: the point of
    # this check is to catch the case where the write is silently ignored.
    $check = Get-Process -Id $proc.Id
    $got = $check.ProcessorAffinity
    if ($got -and [int64]$got -eq [int64]$value) {
        Say ("OK: affinity is now 0x{0:X} ({1} logical processors)" -f [int64]$got,
             ([Convert]::ToString([int64]$got, 2).ToCharArray() | Where-Object { $_ -eq '1' }).Count)
    } elseif ($got) {
        Say ("MISMATCH: asked for 0x{0:X}, read back 0x{1:X}" -f [int64]$value, [int64]$got)
    } else {
        Say "UNVERIFIED: the write did not throw, but affinity reads back blank."
        Say "            vmmem* is a minimal process; this Windows build may ignore it."
    }
} catch {
    Say ("FAIL: " + $_.Exception.GetBaseException().Message)
}
PSEOF

echo "==> requesting elevation (accept the UAC prompt on the Windows desktop)"
powershell.exe -NoProfile -Command "
    Start-Process -FilePath powershell.exe -Verb RunAs -Wait -ArgumentList @(
        '-NoProfile','-ExecutionPolicy','Bypass','-File','${WIN_PS1}','${MASK}')
" >/dev/null 2>&1 || { echo "error: elevation was declined or failed" >&2; exit 1; }

echo
if [[ -f "${LINUX_TEMP}/pin-wsl.log" ]]; then
    tr -d '\r' < "${LINUX_TEMP}/pin-wsl.log" | grep -v '^\s*$' || true
else
    echo "error: elevated run produced no log at ${WIN_LOG}" >&2
    exit 1
fi

cat <<'EOF'

Reminder: this does not survive `wsl --shutdown` or a reboot -- re-run it before
benchmarking. To confirm it is helping, compare CV before and after:

    ./bench_gb_scalar --benchmark_repetitions=20 --benchmark_report_aggregates_only=true

Expect the *_cv rows to drop and _mean to converge toward _median. The median
itself should barely move: Windows already favours P-cores for active work, so
what this buys you is the removal of the occasional E-core outlier, not a faster
typical case.
EOF
