import json
def load(p):
    d = {}
    for b in json.load(open(p))["benchmarks"]:
        if not b["name"].endswith("_min"): continue
        nm = b["name"].split("/min_time")[0]
        k, n = nm.rsplit("/", 1)
        d.setdefault(int(n), {})[k] = b["time/op"] * 1e12      # seconds -> ps
    return d
off, on = load("results_off.json"), load("results_on.json")
ks = ["sum_loop", "sum_acc", "sum_rec", "sum_acc_ref"]
C = 192.0                                                      # ps per cycle
for title, d in (("TCE OFF", off), ("TCE ON", on)):
    print(f"\n### {title}   ps/level  (cycles at {C:.0f}ps)")
    print(f"{'n':>8} " + " ".join(f"{k:>22}" for k in ks))
    for n in sorted(d):
        print(f"{n:>8} " + " ".join(f"{d[n][k]:>10.0f} ({d[n][k]/C:>5.2f}c)" for k in ks))
