#!/usr/bin/env python3
"""Summarize a regression directory: pass/fail, words checked, transitions,
merged functional coverage, SVA cover points, transition latencies.
Writes results/regression.json and results/regression.md."""
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

out = Path(sys.argv[1])
root = Path(__file__).resolve().parent.parent
runs, cov, lat = [], defaultdict(int), defaultdict(list)
cov_order = []
for log in sorted(out.glob("*.log")):
    text = log.read_text(errors="replace")
    m = re.search(r"\[CFG\] (clk_aon [^\n]*)", text)
    words = re.search(r"words checked (\d+), mismatched (\d+), unexpected (\d+), lost to power-on reset (\d+)", text)
    tr = re.search(r"(\d+) transitions, (\d+) illegal requests rejected", text)
    runs.append({"run": log.stem, "passed": "TEST PASSED" in text, "clocks": m.group(1) if m else "",
                 "words": int(words.group(1)) if words else 0, "lost_to_por": int(words.group(4)) if words else 0,
                 "transitions": int(tr.group(1)) if tr else 0, "rejected": int(tr.group(2)) if tr else 0,
                 "sva_failures": len(re.findall(r"Assertion failed", text))})
    block = re.search(r"functional coverage \d+/\d+ bins((?:\n    .*)+)", text)
    if block:
        for line in block.group(1).strip("\n").split("\n"):
            name, n = line.strip().rsplit(" ", 1)
            name = name.strip()
            if name not in cov_order:
                cov_order.append(name)
            cov[name] += int(n)
    for k, n, mean in re.findall(r"\n    (\S+>\S+)\s+(\d+) x, mean (\d+) ns", text):
        lat[k] += [int(mean)] * int(n)

sva = {}
merged = out / "merged.dat"
if merged.exists():
    for line in merged.read_text(errors="replace").splitlines():
        m = re.search(r"\x01o\x02(c_\w+)\x01.*' (\d+)$", line)
        if m:
            sva[m.group(1)] = sva.get(m.group(1), 0) + int(m.group(2))

summary = {
    "runs": len(runs), "passed": sum(r["passed"] for r in runs),
    "words_checked": sum(r["words"] for r in runs),
    "transitions": sum(r["transitions"] for r in runs), "illegal_rejected": sum(r["rejected"] for r in runs),
    "sva_failures": sum(r["sva_failures"] for r in runs),
    "coverage": {k: cov[k] for k in cov_order},
    "coverage_hit": sum(1 for k in cov_order if cov[k] > 0), "coverage_bins": len(cov_order),
    "latency_ns": {k: {"n": len(v), "mean": round(sum(v) / len(v)), "max": max(v)} for k, v in sorted(lat.items())},
    "sva_covers": sva,
    "runs_detail": runs,
}
res = root / "results"
res.mkdir(exist_ok=True)
(res / "regression.json").write_text(json.dumps(summary, indent=1))
md = [f"# Regression\n\n{summary['passed']}/{summary['runs']} runs passed, {summary['words_checked']} words checked, "
      f"{summary['transitions']} power-state transitions, {summary['illegal_rejected']} illegal requests rejected, "
      f"{summary['sva_failures']} assertion failures.\n",
      f"## Functional coverage: {summary['coverage_hit']}/{summary['coverage_bins']} bins\n",
      "| bin | hits |\n|---|---|"] + [f"| {k} | {v} |" for k, v in summary["coverage"].items()]
md += ["\n## Transition latency (power-switch ramps of 30-400 ns included)\n", "| transition | count | mean ns | max ns |",
       "|---|---|---|---|"] + [f"| {k} | {v['n']} | {v['mean']} | {v['max']} |" for k, v in summary["latency_ns"].items()]
if sva:
    md += ["\n## SVA cover points\n", "| cover | hits |", "|---|---|"] + [f"| {k} | {v} |" for k, v in sorted(sva.items())]
md += ["\n## Runs\n", "| run | result | clocks | words | transitions |", "|---|---|---|---|---|"] + \
      [f"| {r['run']} | {'PASS' if r['passed'] else 'FAIL'} | {r['clocks']} | {r['words']} | {r['transitions']} |"
       for r in runs]
(res / "regression.md").write_text("\n".join(md) + "\n")
print(f"{summary['passed']}/{summary['runs']} passed, {summary['words_checked']} words, "
      f"{summary['transitions']} transitions, coverage {summary['coverage_hit']}/{summary['coverage_bins']}")
