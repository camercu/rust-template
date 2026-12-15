#!/usr/bin/env bash
# scripts/check-tool-versions.sh — compare installed tools to .tool-versions.
#
# Each `.tool-versions` line names a tool and its pinned version; a tool
# without a case below fails loudly rather than drifting unchecked. Also
# checks that rust-toolchain.toml's channel agrees with the rust pin.
set -euo pipefail
drift=0
while read -r name version; do
    case "$name" in
        rust)          actual=$(rustc --version | awk '{print $2}') ;;
        just)          actual=$(just --version | awk '{print $2}') ;;
        cargo-deny)    actual=$(cargo-deny --version | awk '{print $2}') ;;
        cargo-nextest) actual=$(cargo nextest --version | head -1 | awk '{print $2}') ;;
        cargo-mutants) actual=$(cargo mutants --version | awk '{print $2}') ;;
        typos-cli)     actual=$(typos --version | awk '{print $2}') ;;
        taplo-cli)     actual=$(taplo --version | awk '{print $2}') ;;
        markdownlint-cli2)
            # `markdownlint-cli2 --version` prints the version but exits
            # non-zero (it also reports that no globs were given), which
            # `set -o pipefail` would turn into a silent recipe failure.
            raw=$(markdownlint-cli2 --version 2>&1 || true)
            actual=$(printf '%s\n' "$raw" | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/^v//')
            ;;
        actionlint)    actual=$(actionlint --version | head -1) ;;
        cargo-llvm-cov) actual=$(cargo llvm-cov --version | awk '{print $2}') ;;
        cocogitto)     actual=$(cog --version | awk '{print $2}') ;;
        nodejs)        actual=$(node --version | sed 's/^v//') ;;
        *)
            # Loud failure: a new entry in `.tool-versions` without
            # a matching case here would otherwise drift silently.
            printf '  %-14s unrecognized (add a case to scripts/check-tool-versions.sh)\n' "$name"
            drift=1
            continue
            ;;
    esac
    if [ "$actual" != "$version" ]; then
        printf '  %-14s pinned=%s  actual=%s\n' "$name" "$version" "$actual"
        drift=1
    fi
done < <(grep -v '^#' .tool-versions | grep -v '^$')
# `rust-toolchain.toml` is read by rustup when devs `cd` into the
# repo, so its `channel` must agree with `.tool-versions`' rust
# line — otherwise local builds and CI use different toolchains.
if [ -f rust-toolchain.toml ]; then
    rt_channel=$(grep -E '^channel\s*=' rust-toolchain.toml | head -1 | sed -E 's/^channel\s*=\s*"([^"]+)".*/\1/')
    tv_rust=$(grep -E '^rust\s' .tool-versions | awk '{print $2}')
    if [ -n "$rt_channel" ] && [ "$rt_channel" != "$tv_rust" ]; then
        printf '  %-14s .tool-versions=%s  rust-toolchain.toml=%s\n' \
            'rust (channel)' "$tv_rust" "$rt_channel"
        drift=1
    fi
fi
if [ "$drift" -eq 1 ]; then
    echo "tool versions have drifted from .tool-versions"
    exit 1
else
    echo "all tool versions match .tool-versions"
fi
