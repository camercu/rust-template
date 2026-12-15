#!/usr/bin/env bash
# scripts/check-msrv.sh — check the workspace on its declared MSRV.
#
# Reads `rust-version` from Cargo.toml. Dormant while the MSRV equals the
# pinned toolchain; once a project lowers its MSRV below the toolchain,
# this catches use of newer language/std features that would break MSRV
# consumers. CI installs the MSRV toolchain first; locally, `rustup` must
# have it.
set -euo pipefail

msrv=$(cargo metadata --format-version 1 --no-deps \
    | grep -o '"rust_version":"[^"]*"' | head -1 | cut -d'"' -f4)
if [ -z "${msrv}" ]; then
    echo "no rust-version declared in Cargo.toml; skipping MSRV check"
    exit 0
fi
cargo "+${msrv}" check --workspace
