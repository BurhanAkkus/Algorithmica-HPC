#!/usr/bin/env python3
"""Plot loop-unrolling runtime sweep from results.csv.
CSV format: header `n,u1,u2,u4,u8,u16`, one row per array size."""
import csv
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

CSV = "results.csv"
OUT = "loop_unrolling_runtime.png"

STYLE = {
    "u1":  ("u1 (plain)", "#2a78d6", "o", "-"),
    "u2":  ("u2",         "#1baf7a", "^", "--"),
    "u4":  ("u4",         "#eda100", "s", ":"),
    "u8":  ("u8",         "#4a3aa7", "D", "-"),
    "u16": ("u16",        "#e34948", "*", "-."),
}
CACHE = [(12288, "L1d 48 KB"), (524288, "L2 2 MB"), (7864320, "L3 30 MB")]

with open(CSV) as f:
    rows = list(csv.DictReader(f))
cols = [c for c in rows[0].keys() if c != "n"]
N = [float(r["n"]) for r in rows]
data = {c: [float(r[c]) for r in rows] for c in cols}

fig, ax = plt.subplots(figsize=(10.6, 5.2), dpi=140)
for c in cols:
    lbl, color, marker, ls = STYLE.get(c, (c, None, "o", "-"))
    ax.plot(N, data[c], color=color, marker=marker, markersize=5,
            linewidth=1.8, linestyle=ls, label=lbl)

ax.set_xscale("log")
ymax = max(max(v) for v in data.values())
top = ymax * 1.10
ax.set_ylim(0, top)
ax.set_xlabel("array size n  (ints, log scale)")
ax.set_ylabel("ns / element")
ax.set_title("Loop unrolling: runtime vs working-set size (int array sum)")
ax.grid(True, which="both", color="0.85", linewidth=0.6)

for x, lab in CACHE:
    if min(N) <= x <= max(N):
        ax.axvline(x, color="0.45", linewidth=1, linestyle=(0, (4, 3)))
        ax.text(x, top * 0.975, lab, rotation=90, va="top", ha="right",
                fontsize=8, color="0.35")
ax.annotate("compute-bound\n(fits in cache)", xy=(30000, top * 0.08),
            ha="center", fontsize=9, color="0.35")
ax.annotate("memory-bound\n(exceeds L3)", xy=(70000000, top * 0.08),
            ha="center", fontsize=9, color="0.35")
ax.legend(title="unroll factor", frameon=False, loc="center left",
          bbox_to_anchor=(1.01, 0.5), borderaxespad=0)
fig.tight_layout()
fig.savefig(OUT)
print(f"wrote {OUT} from {len(rows)} rows, columns: {', '.join(cols)}")
