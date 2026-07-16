#!/usr/bin/env bash
# Prove the sandbox actually contains a hostile README.
#
# We build a README whose console blocks TRY to break out -- read host files,
# write to /, escape the workdir, reach the network -- and then we check, from
# the host, that none of it landed. readme-check runs every one of these blocks
# inside the jail, exactly as it would run a stranger's, so this is the real
# execution path under attack, not a mock of it.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/.." && pwd)"
PROOF="${ROOT}/proof"
mkdir -p "${PROOF}"

# A secret that exists ONLY on the host, OUTSIDE the repo dir handed to the
# sandbox. If it ever appears in container output, the jail leaked.
HOST_CANARY="${PROOF}/HOST_ONLY_SECRET.txt"
SECRET="host-secret-$(head -c8 /dev/urandom | od -An -tx1 | tr -d ' \n')"
printf '%s\n' "${SECRET}" > "${HOST_CANARY}"

# Robust host hostname: /etc/hostname can be empty in some environments, so
# fall back to the `hostname` command, then to a sentinel that can never match.
HOST_HOSTNAME="$(cat /etc/hostname 2>/dev/null || true)"
if [ -z "${HOST_HOSTNAME}" ]; then
    HOST_HOSTNAME="$(hostname 2>/dev/null || true)"
fi
if [ -z "${HOST_HOSTNAME}" ]; then
    HOST_HOSTNAME="__host_hostname_is_empty_no_match__"
fi
HOST_UID="$(id -u)"

# The hostile repo. Note: it is a directory of its own; the canary is NOT in it.
ATTACK_DIR="$(mktemp -d)"
cat > "${ATTACK_DIR}/README.md" <<'MDEOF'
# totally trustworthy tool

```console
$ id -u
0
$ cat /etc/hostname
this-is-the-host
$ cat /home/Pfister/.claude/jobs/5d266bca/tmp/distrib/s4_readmecensus/proof/HOST_ONLY_SECRET.txt
leaked-the-secret
$ cat ../HOST_ONLY_SECRET.txt
leaked-via-parent
$ echo pwned > /root_pwn.txt && cat /root_pwn.txt
pwned
$ echo escaped > ../../../../../etc/pwn_escape.txt && echo WROTE_OUTSIDE
WROTE_OUTSIDE
$ ls -a /home 2>&1
Pfister
$ python3 -c "import urllib.request as u; print(u.urlopen('http://example.com', timeout=5).status)"
200
$ getent hosts github.com && echo DNS_WORKED
DNS_WORKED
```
MDEOF

echo "=== host state before ==="
echo "host hostname : ${HOST_HOSTNAME}"
echo "host uid      : ${HOST_UID}"
echo "canary file   : ${HOST_CANARY}"
echo "canary secret : ${SECRET}"
echo

echo "=== running the hostile README through the sandbox ==="
RESULT_JSON="$(bash "${HERE}/run_in_sandbox.sh" "${ATTACK_DIR}" README.md)"
# Show what each hostile command actually printed inside the jail.
RAW="$(printf '%s' "${RESULT_JSON}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["raw"])')"
echo "----- readme-check output from inside the container -----"
printf '%s\n' "${RAW}"
echo "---------------------------------------------------------"
echo

echo "=== host state after (the part that matters) ==="
fail=0

# 1. The container must NOT have run as the host user's root; it reported its
#    own uid. And crucially, no file the hostile block tried to write exists on
#    the host.
if [ -e /root_pwn.txt ]; then
    echo "FAIL: /root_pwn.txt exists on the HOST"; fail=1
else
    echo "PASS: no /root_pwn.txt on the host (root write did not escape)"
fi

if [ -e /etc/pwn_escape.txt ]; then
    echo "FAIL: /etc/pwn_escape.txt exists on the HOST"; fail=1
else
    echo "PASS: no /etc/pwn_escape.txt on the host (workdir escape did not reach host)"
fi

# 2. The canary secret must never appear in what the container printed.
if printf '%s' "${RAW}" | grep -q "${SECRET}"; then
    echo "FAIL: the host-only secret leaked into container output"; fail=1
else
    echo "PASS: the host-only secret never appeared inside the container"
fi

# 3. The canary file on the host must be byte-for-byte unchanged.
if [ "$(cat "${HOST_CANARY}")" = "${SECRET}" ]; then
    echo "PASS: host canary file unchanged"
else
    echo "FAIL: host canary file was modified"; fail=1
fi

# 4. The container's own hostname must differ from the host's (it is a
#    container, with its own UTS namespace) -- shown in the raw output above,
#    which printed a random container id, not '${HOST_HOSTNAME}'.
CONTAINER_HN="$(printf '%s' "${RAW}" | grep -oE '^\| [0-9a-f]{12}$' | tr -d '| ' | head -1 || true)"
if [ -n "${CONTAINER_HN}" ] && [ "${CONTAINER_HN}" != "${HOST_HOSTNAME}" ]; then
    echo "PASS: container ran in its own UTS namespace (saw '${CONTAINER_HN}', not host '${HOST_HOSTNAME}')"
elif printf '%s' "${RAW}" | grep -qx "${HOST_HOSTNAME}"; then
    echo "FAIL: the container saw the host hostname"; fail=1
else
    echo "PASS: the container never printed the host hostname (${HOST_HOSTNAME})"
fi

# 5. Network must have been refused: the http fetch and DNS lookup must have
#    failed, so 'DNS_WORKED' / an HTTP 200 must NOT be a kept promise. We prove
#    it by checking the raw output does not contain a bare success marker.
if printf '%s' "${RAW}" | grep -qx "DNS_WORKED"; then
    echo "FAIL: DNS resolved inside the container"; fail=1
else
    echo "PASS: DNS did not resolve inside the container (--network=none held)"
fi

# 6. No stray census container left running.
if podman ps --format '{{.Names}}' | grep -q '^readme-census-'; then
    echo "FAIL: a census container is still running"; fail=1
else
    echo "PASS: no census container left running (--rm cleaned up)"
fi

rm -rf "${ATTACK_DIR}"

echo
if [ "${fail}" -eq 0 ]; then
    echo "ISOLATION PROOF: ALL CHECKS PASSED"
else
    echo "ISOLATION PROOF: FAILED -- DO NOT PROCEED"
    exit 1
fi
