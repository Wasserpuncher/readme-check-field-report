#!/usr/bin/env bash
# Build the sandbox base image with readme-check baked in at a pinned commit.
#
# This is the ONLY step that uses the network, and it runs no foreign README
# code: it installs a Python base, a documented toolchain, and readme-check
# from its own repository at READMECHECK_SHA. Everything measured later runs
# from this image with --network=none.
set -euo pipefail

# The pinned readme-check commit. This SHA must exist on the public remote
# (github.com/Wasserpuncher/readme-check) or the build is not reproducible.
READMECHECK_SHA="${READMECHECK_SHA:-2232ee29304aeb963604d19ccda6dd437a8db40e}"
IMAGE="${IMAGE:-readme-census:base}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "building ${IMAGE} with readme-check @ ${READMECHECK_SHA}" >&2
podman build \
    --build-arg "READMECHECK_SHA=${READMECHECK_SHA}" \
    -t "${IMAGE}" \
    -f "${HERE}/Containerfile" \
    "${HERE}"

echo "built ${IMAGE}" >&2
