#!/usr/bin/env bash
# Check both generated crate kinds without compiling Liquid placeholders.
set -euo pipefail
template="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
for kind in library binary; do
    (cd "$scratch" && cargo generate --path "$template" \
        --name "check-$kind" --silent --vcs none --no-workspace \
        --define gh_username=test --define 'license=MIT OR Apache-2.0' \
        --define "kind=$kind")
    (cd "$scratch/check-$kind" && just check)
    # cargo-generate omits symlinks; the first check restores this entry point.
    test "$(readlink "$scratch/check-$kind/CLAUDE.md")" = AGENTS.md
done
