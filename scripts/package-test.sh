#!/usr/bin/env bash
# scripts/package-test.sh — test the crate as a consumer receives it.
# usage: scripts/package-test.sh [consumer.rs]
#
# Only the files `cargo package` selects ship (Cargo.toml's
# `include`/`exclude`), so a test or build script that reads a file
# outside them passes in the checkout and fails for whoever builds the
# published crate. This unpacks the packaged crate and runs its tests
# there, on the plain harness, so a test that only passes under nextest
# fails here too. --allow-dirty: it tests the files about to be
# committed; whether they are committed is a publishing question.
#
# With consumer.rs, also builds a fresh crate whose src/lib.rs is that
# file and which depends on the packaged copy as `packaged`, so an
# outside caller sees only the public API.
set -euo pipefail

consumer=${1:-}
if [ -n "$consumer" ]; then
    consumer="$(cd "$(dirname "$consumer")" && pwd)/$(basename "$consumer")"
    test -f "$consumer"
fi
toolchain=$(rustup show active-toolchain)
export RUSTUP_TOOLCHAIN="${toolchain%% *}"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cargo package --allow-dirty --target-dir "$work/target"
mkdir "$work/src"
tar xf "$work"/target/package/*.crate -C "$work/src" --strip-components 1
cd "$work/src"
cargo test
if [ -n "$consumer" ]; then
    cd "$work"
    cargo new --lib --vcs none consumer
    cd consumer
    cargo add --offline --path ../src --rename packaged
    cp "$consumer" src/lib.rs
    mkdir -p "$work/home"
    env HOME="$work/home" XDG_CONFIG_HOME="$work/home/config" \
        XDG_CACHE_HOME="$work/home/cache" CARGO_HOME="${CARGO_HOME:-$HOME/.cargo}" \
        RUSTUP_HOME="${RUSTUP_HOME:-$HOME/.rustup}" CARGO_TARGET_DIR="$work/consumer-target" \
        cargo test --offline
fi
