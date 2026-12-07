#!/usr/bin/env python3
"""Seeded-bug campaign: apply each mutation in bugs/mutations.json to a copy of
rtl/, rebuild the UVM testbench, run every test with two seeds, and record what
caught it (the first SVA that fired, or the UVM check that reported).

  scripts/mutation_test.py [--only id1,id2] [--seeds N]
"""
import argparse
import json
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TESTS = ["pm_smoke_test", "pm_random_test", "pm_retention_test", "pm_gating_test", "pm_quiesce_test", "pm_fault_test",
         "pm_busy_test", "pm_por_test"]


def detector(text: str) -> str:
    m = re.search(r"Assertion failed in [\w.\[\]]*?\.?(a_\w+)", text) or re.search(r"pm_sva: ([^\n]+)", text)
    if m:
        return f"SVA {m.group(1)}"
    m = re.search(r"UVM_(?:ERROR|FATAL) [^\[]*\[(\w+)\] ([^\n]{0,70})", text)
    if m:
        return {"SB": "scoreboard", "PM": "test check"}.get(m.group(1), m.group(1)) + f": {m.group(2).strip()}"
    if "TEST PASSED" not in text:
        return "simulation did not finish"
    return "-"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only")
    ap.add_argument("--seeds", type=int, default=2)
    a = ap.parse_args()
    muts = json.loads((ROOT / "bugs" / "mutations.json").read_text())
    if a.only:
        muts = [m for m in muts if m["id"] in a.only.split(",")]
    results, t0 = [], time.time()
    for m in muts:
        work = ROOT / "build" / "mut" / m["id"]
        if work.exists():
            shutil.rmtree(work)
        rtl = work / "rtl"
        shutil.copytree(ROOT / "rtl", rtl)
        src = (rtl / m["file"]).read_text()
        if src.count(m["find"]) != 1:
            print(f"{m['id']:26s} PATCH DOES NOT APPLY", flush=True)
            results.append({**m, "verdict": "NOT APPLIED"})
            continue
        (rtl / m["file"]).write_text(src.replace(m["find"], m["replace"]))
        for attempt in range(2):            # a UVM compile needs ~2 GB per job: retry once if it was OOM-killed
            b = subprocess.run(["make", "-s", "sim", f"BUILD={work}", f"RTL_DIR={rtl}", "JOBS=2"], cwd=ROOT,
                               capture_output=True, text=True)
            if b.returncode == 0:
                break
        if b.returncode:
            print(f"{m['id']:26s} BUILD FAILED", flush=True)
            results.append({"id": m["id"], "bug": m["bug"], "verdict": "BUILD FAILED"})
            continue
        failing, det = [], None
        for t in TESTS:
            for s in range(1, a.seeds + 1):
                seed = s * 977 + 13
                try:
                    r = subprocess.run([str(work / "obj" / "Vtb_top"), f"+UVM_TESTNAME={t}", f"+verilator+seed+{seed}"],
                                       capture_output=True, text=True, timeout=300)
                    text = r.stdout + r.stderr
                except subprocess.TimeoutExpired:
                    text = "timeout"
                if "TEST PASSED" not in text:
                    failing.append(f"{t}:{seed}")
                    det = det or detector(text)
        # a mutant that cannot change observable behaviour is listed with the reason (bugs/mutations.json)
        verdict = "KILLED" if failing else ("EQUIVALENT" if m.get("equivalent") else "SURVIVED")
        results.append({"id": m["id"], "file": m["file"], "bug": m["bug"], "verdict": verdict,
                        "detected_by": det or m.get("equivalent", "-"), "failing_runs": len(failing),
                        "runs": len(TESTS) * a.seeds, "first_failing": failing[:3]})
        print(f"{m['id']:26s} {verdict:9s} {len(failing):2d}/{len(TESTS) * a.seeds} runs failed  {det or ''}",
              flush=True)
        shutil.rmtree(work / "obj", ignore_errors=True)
    (ROOT / "results").mkdir(exist_ok=True)
    (ROOT / "results" / "mutations.json").write_text(json.dumps(results, indent=1))
    k = sum(r["verdict"] == "KILLED" for r in results)
    eq = sum(r["verdict"] == "EQUIVALENT" for r in results)
    print(f"{k}/{len(results) - eq} killed ({eq} equivalent) in {time.time() - t0:.0f} s")
    return 0 if k + eq == len(results) else 1


if __name__ == "__main__":
    sys.exit(main())
