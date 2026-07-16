#!/usr/bin/env bash
# Fetch each corpus repo at its pinned SHA into corpus/checkout/<repo>/.
#
# Uses `gh api` to download the tarball at the exact pinned commit, so the
# corpus is reproducible from corpus/repos.txt alone. No `git clone` of a
# moving default branch; the SHA is the whole point.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/.." && pwd)"
REPOS="${ROOT}/corpus/repos.txt"
OUT="${ROOT}/corpus/checkout"

mkdir -p "${OUT}"

while IFS=$'\t' read -r repo sha; do
    case "${repo}" in
        ''|'#'*) continue ;;
    esac
    [ -z "${sha:-}" ] && continue
    name="${repo##*/}"
    dest="${OUT}/${name}"
    if [ -d "${dest}" ]; then
        echo "have ${name} @ ${sha:0:12}" >&2
        continue
    fi
    echo "fetching ${repo} @ ${sha:0:12}" >&2
    tmp="$(mktemp -d)"
    gh api "repos/${repo}/tarball/${sha}" > "${tmp}/src.tar.gz"
    mkdir -p "${dest}"
    # GitHub tarballs have a single top-level dir; strip it.
    tar -xzf "${tmp}/src.tar.gz" -C "${dest}" --strip-components=1
    rm -rf "${tmp}"
done < "${REPOS}"

echo "corpus in ${OUT}" >&2
