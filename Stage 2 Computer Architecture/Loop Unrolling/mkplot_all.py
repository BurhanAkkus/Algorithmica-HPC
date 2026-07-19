#!/usr/bin/env python3
"""Combined plot: the 4 flag-combination sweeps in one figure (2x2 grid).

Each panel is one compile-flag combination showing all unroll factors u1..u16.

Cache boundaries are marked on every panel (L1d 48 KB and L2 2 MB per core in grey,
L3 30 MB shared in red). Only L3 produces a visible cliff -- the hardware prefetcher
hides L1/L2 capacity misses completely for a sequential stream.

Past L3 the kernels run at 17-20 GB/s against a ~90 GB/s DDR5 peak, so the region is
NOT bandwidth-bound: it is limited by how many cache-line requests a single core can
keep outstanding (~16 line-fill buffers x 64 B / ~80 ns). Labelled accordingly.
"""
import csv
import os
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

# combo file  ->  human title + compile line
COMBOS = [
    ("withoutFlags.csv",            "-O2  (vectorize + unroll ON)"),
    ("withNoTreeVectorizeFlag.csv", "-O2 -fno-tree-vectorize"),
    ("withNoUnrollLoopsFlag.csv",   "-O2 -fno-unroll-loops"),
    ("bothFlags.csv",               "-O2 -fno-tree-vectorize -fno-unroll-loops"),
]

STYLE = {
    "u1":  ("u1 (plain)", "#2a78d6", "o", "-"),
    "u2":  ("u2",         "#1baf7a", "^", "--"),
    "u4":  ("u4",         "#eda100", "s", ":"),
    "u8":  ("u8",         "#4a3aa7", "D", "-"),
    "u16": ("u16",        "#e34948", "*", "-."),
}
# cache boundaries in array elements (ints): bytes / 4
CACHE = [(12288, "L1d 48 KB"), (524288, "L2 2 MB")]
L3_N = 30 * 1024 * 1024 // 4          # 7,864,320 ints = 30 MB working set


def load(path):
    with open(path) as f:
        rows = list(csv.DictReader(f))
    cols = [c for c in rows[0].keys() if c != "n"]
    N = [float(r["n"]) for r in rows]
    data = {c: [float(r[c]) for r in rows] for c in cols}
    return N, cols, data


fig, axes = plt.subplots(2, 2, figsize=(15, 9.5), dpi=140)
axes = axes.ravel()
handles_labels = None

for ax, (fname, title) in zip(axes, COMBOS):
    if not os.path.exists(fname):
        ax.set_title(f"{title}\n(missing {fname})", fontsize=10)
        ax.text(0.5, 0.5, "no data", ha="center", va="center",
                transform=ax.transAxes, color="0.6")
        continue

    N, cols, data = load(fname)
    for c in cols:
        lbl, color, marker, ls = STYLE.get(c, (c, None, "o", "-"))
        ax.plot(N, data[c], color=color, marker=marker, markersize=4.5,
                linewidth=1.7, linestyle=ls, label=lbl)

    ax.set_xscale("log")
    ymax = max(max(v) for v in data.values())
    top = ymax * 1.12
    ax.set_ylim(0, top)
    ax.set_xlabel("array size n  (ints, log scale)")
    ax.set_ylabel("ns / element")
    ax.set_title(title, fontsize=11)
    ax.grid(True, which="both", color="0.88", linewidth=0.6)

    # faint secondary cache markers
    for x, lab in CACHE:
        if min(N) <= x <= max(N):
            ax.axvline(x, color="0.6", linewidth=0.9, linestyle=(0, (4, 3)))
            ax.text(x, top * 0.98, lab, rotation=90, va="top", ha="right",
                    fontsize=7.5, color="0.45")

    # the L3 spike -- highlighted: red line + shaded memory-bound region
    if min(N) <= L3_N <= max(N):
        ax.axvspan(L3_N, max(N), color="#e34948", alpha=0.06)
        ax.axvline(L3_N, color="#c0392b", linewidth=1.8, linestyle="--")
        # park the caption in the empty band under all the curves so it never
        # collides with data; the shaded span already marks the region itself
        ax.text(L3_N * 1.15, top * 0.13,
                "L3 30 MB exceeded -> memory-LATENCY bound\n"
                "~17-20 GB/s vs ~90 GB/s DDR5 peak:\n"
                "request concurrency limits, not bandwidth",
                rotation=0, va="center", ha="left",
                fontsize=7.5, color="#c0392b", fontweight="bold",
                linespacing=1.5)

    if handles_labels is None:
        handles_labels = ax.get_legend_handles_labels()

fig.suptitle("Loop unrolling x compiler flags: runtime vs working-set size "
             "(int array sum)", fontsize=14, y=0.99)
# reserve bottom margin for the legend, then anchor it there growing upward
fig.tight_layout(rect=(0, 0.08, 1, 0.97))
if handles_labels:
    fig.legend(*handles_labels, title="unroll factor", frameon=False,
               loc="lower center", ncol=5, bbox_to_anchor=(0.5, 0.01))

OUT = "all_combinations.png"
fig.savefig(OUT, bbox_inches="tight", pad_inches=0.25)  # bbox_inches keeps legend unclipped
print(f"wrote {OUT}")
