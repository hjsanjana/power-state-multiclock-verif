#!/usr/bin/env bash
# Every test x N seeds (each seed also picks new clock periods and ramp times).
# Usage: regress.sh <sim> <outdir> <seeds>
set -uo pipefail
SIM="$1"; OUT="$2"; SEEDS="${3:-3}"
JOBS="${JOBS:-$(nproc)}"
TESTS="pm_smoke_test pm_random_test pm_retention_test pm_gating_test pm_quiesce_test pm_fault_test pm_busy_test pm_por_test"
mkdir -p "$OUT"; rm -f "$OUT"/*.log "$OUT"/*.dat

run_one() {
  local t=$1 s=$2 tag="${1}_${2}"
  "$SIM" +UVM_TESTNAME="$t" +verilator+seed+"$s" +verilator+coverage+file+"$OUT/$tag.dat" > "$OUT/$tag.log" 2>&1
  if grep -q "TEST PASSED" "$OUT/$tag.log"; then echo "PASS $tag"; else echo "FAIL $tag"; fi
}
export -f run_one; export SIM OUT

for t in $TESTS; do for s in $(seq 1 "$SEEDS"); do echo "$t $((s * 977 + 13))"; done; done \
  | xargs -P "$JOBS" -n 2 bash -c 'run_one "$0" "$1"' | sort | tee "$OUT/results.txt"
command -v verilator_coverage >/dev/null && verilator_coverage --write "$OUT/merged.dat" "$OUT"/*.dat >/dev/null 2>&1
python3 "$(dirname "$0")/summarize.py" "$OUT"
[ "$(grep -c '^FAIL' "$OUT/results.txt")" -eq 0 ]
