#!/usr/bin/env bash
# Run every corpus README through the sandbox and aggregate the result.
#
# One JSON object per repo lands in results/runs/<repo>.json; the aggregate
# table and totals go to results/aggregate.json and are printed.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/.." && pwd)"
CHECKOUT="${ROOT}/corpus/checkout"
RUNS="${ROOT}/results/runs"
mkdir -p "${RUNS}"

for dir in "${CHECKOUT}"/*/; do
    name="$(basename "${dir}")"
    echo "measuring ${name} ..." >&2
    bash "${HERE}/run_in_sandbox.sh" "${dir}" README.md > "${RUNS}/${name}.json"
done

# Aggregate. Pure host-side JSON arithmetic; no container involved.
RUNS_DIR="${RUNS}" OUT="${ROOT}/results/aggregate.json" python3 - <<'PY'
import json, os, glob

rows = []
for path in sorted(glob.glob(os.path.join(os.environ["RUNS_DIR"], "*.json"))):
    name = os.path.basename(path)[:-5]
    data = json.load(open(path))
    rows.append((name, data))

tot_checked = tot_kept = tot_broken = tot_skipped = 0
print(f"{'repo':<22} {'checked':>7} {'kept':>5} {'broken':>6} {'skipped':>7} {'exit':>4}")
print("-" * 60)
table = []
for name, d in rows:
    if d.get("error") or not d.get("parsed"):
        print(f"{name:<22} {'--':>7} {'--':>5} {'--':>6} {'--':>7} {'ERR':>4}")
        table.append({"repo": name, "measured": False, "detail": d.get("error") or "unparsed", "raw": d.get("raw","")})
        continue
    c, k, b, s, rc = d["checked"], d["kept"], d["broken"], d["skipped"], d["exit_code"]
    tot_checked += c; tot_kept += k; tot_broken += b; tot_skipped += s
    print(f"{name:<22} {c:>7} {k:>5} {b:>6} {s:>7} {rc:>4}")
    table.append({"repo": name, "measured": True, "checked": c, "kept": k,
                  "broken": b, "skipped": s, "exit_code": rc})

print("-" * 60)
print(f"{'TOTAL':<22} {tot_checked:>7} {tot_kept:>5} {tot_broken:>6} {tot_skipped:>7}")
pct = (100.0 * tot_broken / tot_checked) if tot_checked else None
print()
print(f"checked (documented commands with a promised output, run in the jail): {tot_checked}")
print(f"broken  (actual output missing what the README promised, or failed):   {tot_broken}")
print(f"kept:                                                                  {tot_kept}")
print(f"skipped (README marked skip, or command promised no output):           {tot_skipped}")
if pct is None:
    print("BROKEN RATE = n/a (no commands checked)")
else:
    print(f"BROKEN RATE = {tot_broken}/{tot_checked} = {pct:.1f}%")

json.dump({
    "totals": {"checked": tot_checked, "kept": tot_kept, "broken": tot_broken,
               "skipped": tot_skipped, "broken_rate_pct": round(pct, 2) if pct is not None else None},
    "repos": table,
}, open(os.environ["OUT"], "w"), indent=2)
PY
