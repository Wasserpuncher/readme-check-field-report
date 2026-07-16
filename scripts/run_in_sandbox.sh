#!/usr/bin/env bash
# Run readme-check against ONE repo's README inside a throwaway container.
#
#   run_in_sandbox.sh <repo_dir> [readme_relpath]
#
# The repo's source is copied into a container started from readme-census:base
# with:
#   --network=none        no network at all (foreign code cannot phone home,
#                         exfiltrate, or fetch a second stage)
#   --read-only           the image filesystem cannot be written
#   --tmpfs /work /tmp    the only writable storage is throwaway RAM, gone at --rm
#   --memory / --cpus / --pids-limit   a runaway block cannot exhaust the host
#   USER census (uid 10001, from the image)   nothing runs as root
#   NO host bind mount    the host filesystem is not visible inside at all
#
# readme-check runs INSIDE, so every documented `$ command` executes in that
# jail. What it prints (which promises kept / broken / skipped, and the exit
# code) is written to stdout as one JSON object. The container is removed
# whether the run passed, failed, or hung.
#
# Exit-code note: readme-check's exit code is captured directly from the
# `podman exec`, never through a pipe -- a pipe would hand back the exit code
# of the last stage, not of readme-check.
set -euo pipefail

IMAGE="${IMAGE:-readme-census:base}"
MEMORY="${MEMORY:-1g}"
PIDS="${PIDS:-256}"
CPUS="${CPUS:-2}"
# Wall-clock ceiling around the whole check, host-side, so a documented block
# with a huge internal timeout (e.g. a 900s benchmark) cannot wedge the census.
EXEC_TIMEOUT="${EXEC_TIMEOUT:-600}"

repo_dir="${1:?usage: run_in_sandbox.sh <repo_dir> [readme_relpath]}"
readme_rel="${2:-README.md}"

if [ ! -f "${repo_dir}/${readme_rel}" ]; then
    echo "{\"error\":\"no ${readme_rel} in ${repo_dir}\"}"
    exit 0
fi

name="readme-census-$(head -c6 /dev/urandom | od -An -tx1 | tr -d ' \n')"

cleanup() {
    podman rm -f "${name}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

# Boot the jail. `sleep` holds it open so we can copy in and exec.
start_err="$(podman run -d --rm \
    --name "${name}" \
    --network=none \
    --read-only \
    --tmpfs /work:rw,size=512m,mode=1777 \
    --tmpfs /tmp:rw,size=256m,mode=1777 \
    --memory="${MEMORY}" \
    --memory-swap="${MEMORY}" \
    --pids-limit="${PIDS}" \
    --cpus="${CPUS}" \
    --cap-drop=ALL \
    --security-opt=no-new-privileges \
    -w /work \
    "${IMAGE}" sleep "${EXEC_TIMEOUT}" 2>&1 >/dev/null)" || {
        echo "{\"error\":\"could not start container: ${start_err}\"}"
        exit 0
    }

# Copy the repo source into the writable tmpfs workdir. No host mount is used,
# so the host filesystem is never reachable from inside.
if ! cp_err="$(podman cp "${repo_dir}/." "${name}:/work" 2>&1)"; then
    echo "{\"error\":\"could not copy repo in: ${cp_err}\"}"
    exit 0
fi

# Run readme-check inside. Capture stdout+stderr to a file and the exit code
# directly -- no pipe on the exit-code path.
out_file="$(mktemp)"
rc=0
timeout "${EXEC_TIMEOUT}" podman exec -w /work "${name}" \
    readme-check "${readme_rel}" --no-color >"${out_file}" 2>&1 || rc=$?

# The summary line readme-check prints last is the ground truth. Parse it with
# Python (still on the host, only reading text the tool wrote) into JSON.
REPO_DIR="${repo_dir}" README_REL="${readme_rel}" RC="${rc}" OUT_FILE="${out_file}" \
python3 - <<'PY'
import json, os, re

out = open(os.environ["OUT_FILE"], encoding="utf-8", errors="replace").read()
rc = int(os.environ["RC"])

kept = broken = checked = skipped = None
m = re.search(r"(\d+) of (\d+) promise\(s\) broken(?:, (\d+) skipped)?", out)
if m:
    broken = int(m.group(1)); checked = int(m.group(2))
    kept = checked - broken
    skipped = int(m.group(3)) if m.group(3) else 0
else:
    m = re.search(r"(\d+) promise\(s\) kept(?:, (\d+) skipped)?", out)
    if m:
        checked = kept = int(m.group(1)); broken = 0
        skipped = int(m.group(2)) if m.group(2) else 0

result = {
    "repo_dir": os.environ["REPO_DIR"],
    "readme": os.environ["README_REL"],
    "exit_code": rc,
    "checked": checked,      # commands with a promised output that were run
    "kept": kept,            # of those, how many still matched
    "broken": broken,        # of those, how many did not
    "skipped": skipped,      # commands the README marked skip, or that print nothing
    "parsed": m is not None,
    "raw": out,
}
print(json.dumps(result))
PY

rm -f "${out_file}"
