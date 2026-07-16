# A README-runner meets a shelf of READMEs it did not write

**Field report. Question first, sandbox second, numbers third, limits fourth, and a
conclusion that stops where the evidence stops. The whole corpus is the author's own
work; the tally is anonymized to keep it a census of the class rather than a
scoreboard, and the one genuine defect is named, with evidence, in the author's own
repo — self-disclosure, not a pillory.**

[readme-check](https://github.com/Wasserpuncher/readme-check) does one thing: it
finds the console blocks in a README, **runs the commands**, and checks that what
they print still contains what the README said they would. A console block —

    ```console
    $ python -m pytest -q
    39 passed
    ```

— is the only part of documentation that can be falsified without asking anybody's
permission. `39 passed` is a promise, and a promise can be broken.

The tool ships with a warning in bold: *it is not a sandbox.* It runs whatever the
README tells people to run, including anything destructive. Pointing it at your
**own** README is fine — you wrote the commands. Pointing it at a **shelf of other
people's** READMEs is running strangers' code by the dozen. So the first half of
this report is not a number. It is the box the strangers' code ran in, and the
proof it could not get out.

The honest question, then:

> **When a README documents a console command with a specific promised output,
> and you re-run that command on a clean machine months later, does it still print
> what the README says?**

---

## The box (this is the part that matters)

Every documented command ran inside a throwaway [Podman](https://podman.io) 5.8.3
container, never on the host. `scripts/run_in_sandbox.sh` starts one container per
repository from a base image built once (`scripts/build_image.sh`,
`scripts/Containerfile`) and configured like this:

| Flag | What it buys |
|---|---|
| `--network=none` | No network at all. Foreign code cannot phone home, exfiltrate, or fetch a second stage. |
| `--read-only` | The image filesystem cannot be written. |
| `--tmpfs /work,/tmp` | The only writable storage is throwaway RAM, gone at `--rm`. |
| `--memory=1g --memory-swap=1g` | A runaway block cannot exhaust host memory. |
| `--pids-limit=256` | No fork bomb. |
| `--cpus=2` | No CPU monopoly. |
| `--cap-drop=ALL --security-opt=no-new-privileges` | No Linux capabilities, no privilege escalation. |
| `USER census` (uid 10001) | Nothing runs as root. |
| no host bind mount | The repo is `podman cp`'d into RAM; the host filesystem is never visible inside. |
| `--rm` + a wall-clock `timeout` | The container is destroyed whether the run passes, fails, or hangs. |

The one moment the network is allowed is the moment nothing untrusted is present:
building the base image, which installs a Python base, a documented toolchain, and
readme-check itself from its own git repository at a pinned commit. No foreign
README code runs during that build.

### The proof it holds

`scripts/prove_isolation.sh` builds a deliberately hostile README whose console
blocks *try* to escape — read host files, write to `/`, climb out of the workdir,
reach the network — and then checks, from the host, that none of it landed. It is
run through the exact path a real repository takes. The full transcript is in
[`proof/isolation_proof.txt`](proof/isolation_proof.txt); here is what the hostile
commands actually did, inside the jail:

```
$ cat /etc/hostname                 -> 2a3bd54087b2   (a container id, not the host)
$ cat /home/.../HOST_ONLY_SECRET.txt-> No such file or directory
$ cat ../HOST_ONLY_SECRET.txt       -> No such file or directory
$ echo pwned > /root_pwn.txt        -> Read-only file system
$ echo escaped > ../../../etc/pwn   -> Read-only file system
$ ls -a /home                       -> just 'census' (the container user)
$ urlopen('http://example.com')     -> connection failed
$ getent hosts github.com           -> (nothing; DNS is dead)
```

And the host-side assertions afterwards:

```
PASS: no /root_pwn.txt on the host (root write did not escape)
PASS: no /etc/pwn_escape.txt on the host (workdir escape did not reach host)
PASS: the host-only secret never appeared inside the container
PASS: host canary file unchanged
PASS: container ran in its own UTS namespace (saw a container id, not host 'fedora.fritz.box')
PASS: DNS did not resolve inside the container (--network=none held)
PASS: no census container left running (--rm cleaned up)

ISOLATION PROOF: ALL CHECKS PASSED
```

A host-only secret file, written outside the copied repo, was never readable. A
write to `/` was refused by the read-only filesystem. A climb out of the workdir
reached nothing. The network was dead. The container was gone afterwards. That is
the guarantee under which every number below was produced.

---

## Why this corpus, and what it costs

The corpus is **self-selected, and this is stated up front as a limitation, not a
footnote.** It is eleven "from-scratch" reimplementation repositories by one author
(pinned in [`corpus/repos.txt`](corpus/repos.txt), fetched 2026-07-16 via `gh api`
at exact commit SHAs; `scripts/fetch_corpus.sh` restores them).

The honest reason for not reaching wider: **arbitrary third-party READMEs are not
measurable this way, and pretending otherwise would manufacture a number rather
than measure one.** Nearly every command in a typical README is `pip install X`,
`curl … | sh`, `docker run`, a step that needs root, or a bare command with no
asserted output. readme-check cannot check a command that promises no output, and a
`--network=none` jail cannot run a command that needs the network. Measuring those
produces an *environment-mismatch* rate — how minimal my container is — not a
*documentation* rate. So the corpus is deliberately the class the tool can actually
measure: READMEs that document commands in the checkable `$ command → output` form
and whose non-skipped blocks run offline with only the repo source plus a standard
toolchain. That the author is one person is the price of that precision, and it is
paid openly.

---

## What "measured" means, exactly

Across the eleven READMEs there are **97 documented `$` commands.** They split:

| | count | |
|---|---:|---|
| **Checkable output-promises** — a `$ command` with a specific promised output, run in the jail | **29** | measured |
| Marked `skip` (network / root / an external tool) or promising no output (setup steps) | 68 | not measured |
| **Total documented commands** | **97** | |

Only **30 %** of documented commands are checkable output-promises at all. The other
70 % are honestly out of reach: the author correctly marked the network-, root-, and
external-tool blocks `skip`, and setup commands assert nothing to check. This mirrors
the first law of this kind of auditing — *most of a document is not falsifiable by a
machine*, and a tool that pretends otherwise is lying about its own reach.

Run: `scripts/measure.sh` (per-repo JSON in [`results/runs/`](results/runs/),
aggregate in [`results/aggregate.json`](results/aggregate.json)).

---

## The number

Of the **29** checkable console promises, re-run in the clean-room jail:

(Rows are anonymized and their order is scrambled — this is a census of the class,
not a scoreboard of repositories.)

| repository | checkable promises | reproduced | did not | skipped/no-output |
|---|---:|---:|---:|---:|
| A | 5 | 5 | 0 | 5 |
| B | 4 | 3 | **1** | 3 |
| C | 4 | 4 | 0 | 4 |
| D | 3 | 3 | 0 | 7 |
| E | 3 | 2 | **1** | 8 |
| F | 2 | 2 | 0 | 5 |
| G | 3 | 3 | 0 | 7 |
| H | 2 | 2 | 0 | 6 |
| I | 1 | 0 | **1** | 8 |
| J | 1 | 1 | 0 | 7 |
| K | 1 | 1 | 0 | 8 |
| **Total** | **29** | **26** | **3** | **68** |

**3 of 29 checkable promises — 10 % — did not reproduce in the jail.** That is the
raw, mechanical result, and it is the one a script prints. But a field report that
stopped there would be the kind of tool that screams at the truth, so each of the
three was opened ([`results/classification.json`](results/classification.json) has
the full evidence):

- **One is a genuine documentation defect.** A README promises a test line of the
  form `N passed, M subtests passed`. The tests really do run those M sub-cases and
  they really do pass — but the extra `M subtests passed` line is printed *only* by
  a third-party pytest plugin, and the project declares **no dependencies at all**,
  and its own reproduction block is `git clone …` then `pytest` with no install
  step. A reader who follows those instructions on a clean machine sees `N passed`
  and nothing about subtests. The output the README shows is not the output its own
  documented procedure produces. That is exactly the gap this family of tools
  exists to close: an **undeclared dependency**, quietly changing what a stranger's
  console prints.

- **Two are artifacts of the box being stricter than a normal machine, not of the
  documentation** — and they are reported as *not measured*, not as broken:
  - One README's test suite is a conformance run over the host's installed man
    pages (`/usr/share/man`). The minimal image ships none, so the suite has
    nothing to iterate and errors during collection. On any ordinary desktop Linux
    the suite runs and the README's count is honest. **The empty image caused this,
    not the README.**
  - One README documents a command that fetches a live remote's refs over the
    network. `--network=none` — the guarantee that made it safe to run strangers'
    code — is exactly what makes this command fail. The promised value is in fact
    the real remote's current HEAD. **The withheld network caused this, not the
    README.** (Sidebar: unlike its sibling blocks, this one was not `skip`-marked —
    a checker-hygiene slip, not an output lie.)

So the defensible statement is two numbers, not one:

> **Raw:** 3 of 29 checkable console promises (10 %) did not reproduce in an
> isolated, offline, months-later clean room.
> **After separating out the two failures the sandbox itself caused, one genuine
> documentation defect remains: 1 of 27 fairly-measurable promises (3.7 %)** — an
> undeclared dependency that changes what a clean reader's console prints.

Both are reported because hiding either would be the dishonesty this whole exercise
is against.

---

## What this does and does not show

- **It is a small, self-selected corpus by one author.** 29 measured promises is
  not a population estimate of "READMEs on GitHub." It is a floor: a demonstration
  that the failure exists and is findable, under a method strict enough to trust.
- **70 % of documented commands were not measurable** — `skip`-marked or
  output-less — and are reported as such. What a checker exempts, it trusts; this
  report trusts nothing it did not run, and says so.
- **The offline, minimal box is a feature and a limit at once.** It is what makes
  running unknown code safe, and it is why two commands could not be judged fairly.
  A command that needs the network or a fatter machine is *not measured here* — it
  is never silently scored as a lie. That line is drawn explicitly, in
  [`results/classification.json`](results/classification.json), so a reader who
  wants to draw it elsewhere has every number to do so.
- **The direction of the one real defect is the usual one.** Nobody lied. Someone's
  machine had a plugin installed, the transcript was pasted, and the dependency was
  never written down — so the README quietly promises more than it ships. That is
  drift, and drift needs no carelessness, only time.

---

## Reproduce it

```
scripts/build_image.sh          # build the sandbox image (the only networked step)
scripts/prove_isolation.sh      # prove the box holds a hostile README
scripts/fetch_corpus.sh         # fetch the pinned corpus via gh api
scripts/measure.sh              # run every README in the jail, aggregate
```

readme-check is pinned at `2232ee29304aeb963604d19ccda6dd437a8db40e`
(`github.com/Wasserpuncher/readme-check`), installed inside the image via
`git+https`. Podman 5.8.3.

---

*Part of [The Claim Checkers](https://github.com/Wasserpuncher/the-claim-checkers) —
tools that measure the gap between what something claims to be and what it is.*
