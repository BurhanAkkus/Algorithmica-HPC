#!/usr/bin/env python3
import json
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

PS_PER_CYCLE = 192.0
SUM_ACC_PLATEAU = 4.00

NO_CALL, CALL = "no call", "call / ret"

KERNELS = [
    ("loop_sum",       1, NO_CALL, "o"),
    ("loop_jmp",       2, NO_CALL, "s"),
    ("loop_jmp2",      3, NO_CALL, "^"),
    ("loop_call_free", 3, CALL,    "D"),
    ("loop_call",      3, CALL,    "v"),
]

FAMILY_COLOUR = {NO_CALL: "#2a78d6", CALL: "#eb6834"}

SURFACE   = "#fcfcfb"
INK       = "#0b0b0b"
INK_2     = "#52514e"
INK_MUTED = "#8a8880"
GRID      = "#e3e2dd"


def load(path):
    out, reps = {}, set()
    for b in json.load(open(path))["benchmarks"]:
        if not b["name"].endswith("_min"):
            continue
        kernel, n = b["name"].split("/min_time")[0].rsplit("/", 1)
        out.setdefault(kernel, {})[int(n)] = b["time/op"] * 1e12 / PS_PER_CYCLE
        reps.add(b["repetitions"])
    return out, reps


def fit_line(points):
    k = len(points)
    sx = sum(x for x, _ in points)
    sy = sum(y for _, y in points)
    sxy = sum(x * y for x, y in points)
    sxx = sum(x * x for x, _ in points)
    slope = (k * sxy - sx * sy) / (k * sxx - sx * sx)
    return slope, (sy - slope * sx) / k


def style(ax):
    ax.set_facecolor(SURFACE)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    for s in ("left", "bottom"):
        ax.spines[s].set_color(GRID)
        ax.spines[s].set_linewidth(1)
    ax.set_axisbelow(True)
    ax.tick_params(colors=INK_2, labelsize=10, length=0)


JSON = sys.argv[1] if len(sys.argv) > 1 else "results.json"
OUT_PNG = sys.argv[2] if len(sys.argv) > 2 else "results.png"

data, reps_seen = load(JSON)
N = max(n for k in data for n in data[k])
cycles = {name: data[name][N] for name, _, _, _ in KERNELS}

REPS = sorted(reps_seen)
REPS_TXT = f"{REPS[0]:,}" if len(REPS) == 1 else f"{REPS[0]:,}–{REPS[-1]:,}"

fig, axes = plt.subplots(1, 2, figsize=(12.5, 6.2), facecolor=SURFACE,
                         gridspec_kw={"width_ratios": [1.15, 1]})
fig.subplots_adjust(left=0.115, right=0.965, top=0.70, bottom=0.115, wspace=0.28)

ax = axes[0]
style(ax)
ax.grid(True, axis="x", color=GRID, linewidth=1)
ys = list(range(len(KERNELS)))
ax.barh(ys, [cycles[k] for k, _, _, _ in KERNELS], height=0.62,
        color=[FAMILY_COLOUR[f] for _, _, f, _ in KERNELS], zorder=3)
ax.axvline(SUM_ACC_PLATEAU, color=INK_MUTED, linewidth=1,
           linestyle=(0, (4, 3)), zorder=4)
for y, (kernel, _, _, _) in zip(ys, KERNELS):
    ax.text(cycles[kernel] + 0.07, y, f"{cycles[kernel]:.2f}", va="center",
            fontsize=10, color=INK_2, zorder=5)
ax.set_yticks(ys)
ax.set_yticklabels([k for k, _, _, _ in KERNELS], fontsize=10.5)
ax.invert_yaxis()
ax.set_xlim(0, max(max(cycles.values()), SUM_ACC_PLATEAU) * 1.18)
ax.set_xlabel("cycles per iteration", fontsize=10.5, color=INK_2, labelpad=8)
ax.set_title(f"measured cost   ·   n = {N:,}", fontsize=12, color=INK,
             loc="left", pad=10)
ax.text(SUM_ACC_PLATEAU + 0.06, -0.42, "sum_acc plateau, 4.00", fontsize=9,
        color=INK_MUTED, va="center")

ax = axes[1]
style(ax)
ax.grid(True, axis="y", color=GRID, linewidth=1)
no_call = [(r, cycles[k]) for k, r, f, _ in KERNELS if f is NO_CALL]
slope, intercept = fit_line(no_call)
xs = [0.75, 3.35]
ax.plot(xs, [slope * x + intercept for x in xs], color=FAMILY_COLOUR[NO_CALL],
        linewidth=2, linestyle=(0, (5, 3)), zorder=2)
for kernel, redirects, family, marker in KERNELS:
    ax.plot([redirects], [cycles[kernel]], marker=marker, markersize=9,
            color=FAMILY_COLOUR[family], markeredgecolor=SURFACE,
            markeredgewidth=1.6, linestyle="none", zorder=4, label=family)
    ax.annotate(kernel, (redirects, cycles[kernel]), textcoords="offset points",
                xytext=(11, 7), fontsize=9.5, color=INK_2, zorder=5)

excess = cycles["loop_call_free"] - (slope * 3 + intercept)
ax.annotate("", xy=(2.78, cycles["loop_call_free"]), xytext=(2.78, slope * 3 + intercept),
            arrowprops=dict(arrowstyle="<->", color=INK_MUTED, linewidth=1.1))
ax.text(2.70, (cycles["loop_call_free"] + slope * 3 + intercept) / 2,
        f"{excess:+.2f} cycles\nbeyond 3 redirects", fontsize=9.5, color=INK_2,
        ha="right", va="center")

lo = min(cycles.values())
hi = max(cycles.values())
ax.set_ylim(lo - 0.12 * (hi - lo), hi + 0.22 * (hi - lo))
ax.set_xticks([1, 2, 3])
ax.set_xlim(0.6, 4.0)
ax.set_xlabel("taken branches (fetch redirects) per iteration", fontsize=10.5,
              color=INK_2, labelpad=8)
ax.set_ylabel("cycles per iteration", fontsize=10.5, color=INK_2, labelpad=8)
ax.set_title(f"against the no-call trend   ·   {slope:.2f} cycles per redirect",
             fontsize=12, color=INK, loc="left", pad=10)

seen, handles, labels = set(), [], []
for h, l in zip(*axes[1].get_legend_handles_labels()):
    if l not in seen:
        seen.add(l)
        handles.append(h)
        labels.append(l)
fig.legend(handles, labels, loc="upper left", bbox_to_anchor=(0.112, 0.815),
           ncol=2, frameon=False, fontsize=10, labelcolor=INK_2,
           handlelength=1.4, columnspacing=2.4, borderaxespad=0)

fig.suptitle("What a call/ret pair costs beyond the taken branches it contains",
             x=0.115, y=0.955, ha="left", fontsize=15.5, color=INK,
             fontweight="bold")
fig.text(0.115, 0.885,
         f"i7-14650HX P-core, 1 cycle ≈ 192 ps.  Minimum over {REPS_TXT} timed "
         "windows.  Flat loops at depth 1 — no recursion, no RSB pressure.",
         ha="left", fontsize=10, color=INK_2)

fig.savefig(OUT_PNG, dpi=200, facecolor=SURFACE)
print(f"wrote {OUT_PNG}")
