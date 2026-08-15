#!/usr/bin/env python3
"""Plot the tail-call-elimination sweep.

    ../../.algorithmica/bin/python plot_results.py [OFF.json ON.json OUT.png]

Defaults to results_off.json / results_on.json / results.png. Reads the _min
row's time/op -- see common/README.md caveats 5 and 6 for why the minimum is the
estimator that matches this machine. Normally invoked via run_experiment.sh.
"""
import json
import math
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.ticker import FuncFormatter

PS_PER_CYCLE = 192.0            # 5.2 GHz P-core turbo

# Categorical slots 1-4 from the dataviz reference palette, light mode.
# Validated on the adjacent pairlist: worst CVD dE 9.1, worst normal-vision 19.6.
# Marker shapes are a second channel, so identity never rests on colour alone --
# which also separates sum_acc from sum_rec where their lines coincide.
SERIES = [
    ("sum_loop",    "#2a78d6", "o"),
    ("sum_acc",     "#eb6834", "s"),
    ("sum_rec",     "#1baf7a", "^"),
    ("sum_acc_ref", "#eda100", "D"),
]
SURFACE   = "#fcfcfb"
INK       = "#0b0b0b"
INK_2     = "#52514e"
INK_MUTED = "#8a8880"
GRID      = "#e3e2dd"


def load(path):
    """-> ({kernel: {n: cycles}}, {repetition counts seen}).

    The repetition count is the number of timed windows the _min is taken over,
    so it belongs to the caption rather than being hardcoded there."""
    out, reps = {}, set()
    for b in json.load(open(path))["benchmarks"]:
        if not b["name"].endswith("_min"):
            continue
        kernel, n = b["name"].split("/min_time")[0].rsplit("/", 1)
        out.setdefault(kernel, {})[int(n)] = b["time/op"] * 1e12 / PS_PER_CYCLE
        reps.add(b["repetitions"])
    return out, reps


def tick_label(v, _=None):
    return f"{v:g}" if v < 1000 else f"{v/1000:.3g}k"


OFF_JSON = sys.argv[1] if len(sys.argv) > 1 else "results_off.json"
ON_JSON  = sys.argv[2] if len(sys.argv) > 2 else "results_on.json"
OUT_PNG  = sys.argv[3] if len(sys.argv) > 3 else "results.png"

(off, off_reps), (on, on_reps) = load(OFF_JSON), load(ON_JSON)

# Every measured depth gets a tick: the sweep is coarse and log-spaced by design,
# so the x axis should show where the samples actually are rather than a pretty
# ladder that lands between them.
DEPTHS = sorted({n for d in (off, on) for k in d for n in d[k]})
LO, HI = math.log2(DEPTHS[0]), math.log2(DEPTHS[-1])
PAD = HI - LO                   # pad in log space so the padding scales with the sweep
XLIM = (2 ** (LO - 0.02 * PAD), 2 ** (HI + 0.04 * PAD))

REPS = sorted(off_reps | on_reps)
REPS_TXT = f"{REPS[0]:,}" if len(REPS) == 1 else f"{REPS[0]:,}–{REPS[-1]:,}"

fig, axes = plt.subplots(1, 2, figsize=(12.5, 6.2), sharey=True,
                         facecolor=SURFACE)
fig.subplots_adjust(left=0.075, right=0.955, top=0.70, bottom=0.115, wspace=0.05)

for ax, data, title in (
    (axes[0], off, "TCE disabled   ·   -fno-optimize-sibling-calls"),
    (axes[1], on,  "TCE enabled   ·   rewritten into loops"),
):
    ax.set_facecolor(SURFACE)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    for s in ("left", "bottom"):
        ax.spines[s].set_color(GRID)
        ax.spines[s].set_linewidth(1)
    ax.grid(True, axis="y", color=GRID, linewidth=1, linestyle="-")
    ax.set_axisbelow(True)
    ax.tick_params(colors=INK_2, labelsize=10, length=0)

    # The 32-entry return stack buffer: the boundary P3 is about.
    ax.axvline(32, color=INK_MUTED, linewidth=1, linestyle=(0, (4, 3)), zorder=1)

    for name, colour, marker in SERIES:
        xs = sorted(data[name])
        ax.plot(xs, [data[name][x] for x in xs], color=colour, linewidth=2,
                solid_joinstyle="round", solid_capstyle="round", marker=marker,
                markersize=5.5, markeredgecolor=SURFACE, markeredgewidth=1.2,
                zorder=3, label=name)

    ax.set_xscale("log", base=2)
    ax.set_xticks(DEPTHS)
    ax.xaxis.set_major_formatter(FuncFormatter(tick_label))
    ax.set_xlim(*XLIM)
    ax.set_xlabel("recursion depth  n", fontsize=10.5, color=INK_2, labelpad=8)
    ax.set_title(title, fontsize=12, color=INK, loc="left", pad=10)

axes[0].set_ylim(0, 9.4)
axes[0].set_ylabel("cycles per recursion level", fontsize=10.5, color=INK_2,
                   labelpad=8)
axes[0].text(34, 9.0, "32-entry RSB", fontsize=9, color=INK_MUTED, va="center")

# Selective direct labels, placed inside the panel where the lines separate --
# the three bands are far enough apart there to label in open space.
# sum_acc and sum_rec are labelled as one pair because they coincide: that
# coincidence is the finding, so splitting them into two labels would misreport it.
for text, x, y in (("sum_acc_ref",       2600, 6.55),
                   ("sum_acc / sum_rec", 2600, 4.80),
                   ("sum_loop",          2600, 1.65)):
    axes[0].text(x, y, text, fontsize=9.5, color=INK_2, va="center")

axes[1].annotate("all four converge\nat 1 cycle/level", xy=(20000, 1.05),
                 xytext=(1500, 3.0), fontsize=9.5, color=INK_2, va="center",
                 arrowprops=dict(arrowstyle="-", color=INK_MUTED, linewidth=1,
                                 shrinkA=4, shrinkB=6))

handles, labels = axes[0].get_legend_handles_labels()
fig.legend(handles, labels, loc="upper left", bbox_to_anchor=(0.072, 0.815),
           ncol=4, frameon=False, fontsize=10, labelcolor=INK_2,
           handlelength=1.8, columnspacing=2.4, borderaxespad=0)

fig.suptitle("Tail call elimination removes 3 of the 4 cycles a recursion "
             "level costs", x=0.075, y=0.955, ha="left", fontsize=15.5,
             color=INK, fontweight="bold")
fig.text(0.075, 0.885,
         f"i7-14650HX P-core, 1 cycle ≈ 192 ps.  Minimum over {REPS_TXT} timed "
         "windows.  Same source file, one compiler flag apart.",
         ha="left", fontsize=10, color=INK_2)

fig.savefig(OUT_PNG, dpi=200, facecolor=SURFACE)
print(f"wrote {OUT_PNG}")
