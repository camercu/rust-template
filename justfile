set shell := ["bash", "-euo", "pipefail", "-c"]

# Git exports these to hooks, and no recipe tool should inherit them:
# cargo-deny updates its advisory db with `git -C <db> fetch` and
# `reset --hard FETCH_HEAD`, and -C does not override GIT_DIR. Inside a
# hook (a submodule's pre-push, say) that reset this repo to its origin,
# dropping unpushed commits. scripts/test-template.sh guards it.
unexport GIT_DIR
unexport GIT_WORK_TREE
unexport GIT_INDEX_FILE

warnings := "-D warnings"
stable_toolchain := "+stable"

# cargo driver. Defaults to plain `cargo`; set RTK_CARGO="rtk cargo" (see the
# `ci-rtk` target) to route the compile-heavy recipes through rtk for
# token-compressed output. Only used where rtk compresses the subcommand and the
# output is for reading — recipes whose output is consumed (coverage lcov,
# tool-version parsing) stay on plain cargo.
cargo := env("RTK_CARGO", "cargo")

default:
    @just --list

# ── Formatting ──────────────────────────────────────────────

fmt: fmt-rust fmt-taplo

fmt-rust:
    cargo fmt --all

# Format every TOML file in the workspace via taplo. Mirrors fmt-rust
# so a single `just fmt` keeps both Rust and TOML aligned.
fmt-taplo:
    {{just_executable()}} _git-files '*.toml' | xargs -0 -r taplo format

# Repo files matching `glob`, NUL-separated: tracked plus untracked but
# not ignored. Linters' own globbing ignores .git/info/exclude and so
# walks local working dirs such as .scratch/. `xargs -r` on the consumer
# side: an empty list must not run the tool bare, which globs again.
_git-files glob:
    @git ls-files -z --cached --others --exclude-standard -- '{{glob}}'

fmt-check:
    cargo fmt --all --check

# ── Linting ─────────────────────────────────────────────────

lint: fmt-check lint-clippy lint-typos lint-taplo lint-markdown lint-actions lint-deny

lint-clippy:
    {{cargo}} clippy --all-targets --workspace -- {{warnings}}

lint-clippy-stable:
    cargo {{stable_toolchain}} clippy --all-targets --workspace

lint-typos:
    typos

# Check that every TOML file in the workspace is formatted by taplo.
# Runs in `just lint` and `just ci`; surfaces drift before it slips
# into a review.
lint-taplo:
    {{just_executable()}} _git-files '*.toml' | xargs -0 -r taplo format --check

# Lint Markdown structure (headings, lists, fenced-code languages).
# Config + ignores live in `.markdownlint-cli2.yaml`.
lint-markdown:
    {{just_executable()}} _git-files '*.md' | xargs -0 -r markdownlint-cli2

# Lint GitHub Actions workflows (syntax, expression typos, shell issues
# in `run:` blocks via shellcheck). Catches workflow bugs that otherwise
# only surface on a pushed CI run.
lint-actions:
    actionlint

lint-deny:
    cargo deny check advisories licenses bans sources

# ── Testing ─────────────────────────────────────────────────

# Two passes because nextest does not yet support doc-tests upstream;
# `cargo test --doc` covers them, `nextest` covers unit + integration
# tests with parallel execution + better output. `--no-tests=warn`
# keeps a freshly generated project (no tests yet) green.
test:
    {{cargo}} nextest run --workspace --no-tests=warn
    {{cargo}} test --workspace --doc

# Opt in when these feature sets are supported. Use an explicit project
# matrix if some features cannot be combined.
test-features:
    cargo test --workspace --no-default-features
    cargo test --workspace --all-features

# Latest-stable sanity check. Skips any `compile_fixtures` test
# (typically a trybuild harness whose `.stderr` snapshots are
# byte-exact against the canonical toolchain pinned in
# `.tool-versions`); rustc diagnostic text drifts between minor
# releases and would otherwise break this advisory job every time
# stable ticks. The canonical-gate job (`just test`) runs every
# test, including the fixtures, on the pinned toolchain.
test-stable:
    cargo {{stable_toolchain}} nextest run --workspace --no-tests=warn -E 'not test(compile_fixtures)'
    cargo {{stable_toolchain}} test --workspace --doc

# ── Coverage ────────────────────────────────────────────────

coverage:
    cargo llvm-cov nextest --workspace

alias cov := coverage

coverage-html:
    cargo llvm-cov nextest --workspace --html

alias cov-html := coverage-html

coverage-lcov:
    cargo llvm-cov nextest --workspace --lcov --output-path target/llvm-cov/lcov.info

alias cov-lcov := coverage-lcov

# ── Building / checking ─────────────────────────────────────

build:
    {{cargo}} build --workspace --all-targets

# Verify the crate still compiles on its declared MSRV (Cargo.toml
# `rust-version`). Dormant while the MSRV equals the pinned toolchain;
# once a project lowers its MSRV below the toolchain, this catches use of
# newer language/std features that would break MSRV consumers. CI installs
# the MSRV toolchain first; locally, `rustup` must have it.
check-msrv:
    #!/usr/bin/env bash
    set -euo pipefail
    msrv=$(cargo metadata --format-version 1 --no-deps \
        | grep -o '"rust_version":"[^"]*"' | head -1 | cut -d'"' -f4)
    if [ -z "${msrv}" ]; then
        echo "no rust-version declared in Cargo.toml; skipping MSRV check"
        exit 0
    fi
    cargo "+${msrv}" check --workspace

# Test the crate as a consumer receives it. Only the files `cargo package`
# selects ship (Cargo.toml's `include`/`exclude`), so a test or build script
# that reads a file outside them passes in the checkout and fails for whoever
# builds the published crate. This unpacks the packaged crate and runs its
# tests there, on the plain harness, so a test that only passes under nextest
# fails here too. --allow-dirty: it tests the files about to be committed;
# whether they are committed is a publishing question.
[positional-arguments]
package-test consumer="":
    #!/usr/bin/env bash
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

# Remove run artifacts: build tree and cargo-mutants output. Deliberately
# keeps any committed test corpora (e.g. proptest-regressions).
clean:
    cargo clean
    rm -rf mutants.out mutants.out.old

# ── Documentation ───────────────────────────────────────────

doc:
    RUSTDOCFLAGS="{{warnings}}" cargo doc --workspace --no-deps

# ── Mutation testing ────────────────────────────────────────

# Full sweep; not part of CI — run periodically to find test coverage gaps.
mutants *args:
    just cargo-mutants {{args}}

# Mutation-test only code changed since `base` (including uncommitted
# changes and new, untracked files): fast gate that new/changed code arrives with killing tests,
# without paying for a full sweep. CI runs this on each PR.
mutants-diff base="origin/main":
    #!/usr/bin/env bash
    set -euo pipefail
    diff_file=$(mktemp)
    trap 'rm -f "$diff_file"' EXIT
    git diff "$(git merge-base "{{base}}" HEAD)" > "$diff_file"
    # `git diff` leaves out files git does not track yet; add each as new.
    git ls-files -z --others --exclude-standard | while IFS= read -r -d '' f; do
        git diff --no-index -- /dev/null "$f" >> "$diff_file" || true
    done
    just cargo-mutants --in-diff "$diff_file"

# cargo-mutants, with a timed-out mutant counted as caught: its tests did not
# pass. Exit 3 cannot say that alone, because cargo-mutants returns it whenever
# any mutant timed out, ahead of the 2 for a missed one; so 3 passes only when
# `mutants.out/missed.txt` exists and is empty. An earlier run's file is removed
# first, so a run that writes elsewhere (`-o DIR`) finds none and 3 fails.
[private]
cargo-mutants *args:
    #!/usr/bin/env bash
    set -uo pipefail
    rm -f mutants.out/missed.txt
    cargo mutants {{args}} && exit 0
    rc=$?
    if [ "$rc" -eq 3 ] && [ -f mutants.out/missed.txt ] && [ ! -s mutants.out/missed.txt ]; then
        echo "cargo-mutants: some mutants timed out and none were missed; a timeout counts as caught" >&2
        exit 0
    fi
    exit "$rc"

# ── Tool versions ───────────────────────────────────────────

check-tool-versions:
    #!/usr/bin/env bash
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
                printf '  %-14s unrecognized (add a case to check-tool-versions)\n' "$name"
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

# ── Setup ───────────────────────────────────────────────────

setup:
    ./scripts/setup-dev.sh

# ── Hooks ───────────────────────────────────────────────────

# Fast checks run on every git commit via pre-commit. Mirrors the
# fast tier of `just lint` (fmt + typos + taplo + markdown); the heavier
# checks (clippy, deny, tests) live in `just pre-push`.
pre-commit: fmt-check lint-typos lint-taplo lint-markdown
    {{cargo}} check --all-targets --workspace --quiet

# Slower checks run on every git push via pre-commit. Mirrors `just
# ci` so anything red in CI was already red locally; the gap that
# previously skipped lint-taplo allowed taplo drift to land on main.
# `package-test` gets its own `just` call: it takes an optional argument,
# so a recipe named after it on the same command line becomes that argument.
pre-push: check-commits
    RUSTFLAGS="{{warnings}}" RUSTDOCFLAGS="{{warnings}}" just lint test
    RUSTFLAGS="{{warnings}}" RUSTDOCFLAGS="{{warnings}}" just package-test
    RUSTFLAGS="{{warnings}}" RUSTDOCFLAGS="{{warnings}}" just doc build

# Check the commits not yet on origin/main against Conventional Commits,
# with the range rules CI uses. The commit-msg hook misses some: `git
# revert` and `git cherry-pick` skip it, and jj fires no git hooks at all.
check-commits:
    EVENT_NAME=push REF=HEAD PR_BASE= PUSH_BEFORE= PUSH_AFTER=HEAD ./scripts/ci-check-commits.sh

# ── CI ──────────────────────────────────────────────────────

ci: lint test package-test test-release build check-msrv doc ci-coverage

# Agent-facing CI: same steps as `ci`, but routes the compile-heavy recipes
# (clippy/nextest/test/build) through rtk for quick feedback. Use plain
# `just ci` for authoritative status and diagnostics.
ci-rtk:
    RTK_CARGO="rtk cargo" just ci

# Best-effort coverage summary. Prints to stdout but does not fail CI
# (no minimum threshold set).
ci-coverage:
    -cargo llvm-cov nextest --workspace

# Stable-channel best-effort sanity check; runs in a continue-on-error
# CI job so toolchain regressions surface without blocking PR merge.
ci-stable: lint-clippy-stable test-stable

# ── Release ─────────────────────────────────────────────────

# Bump the version from the commits since the last tag, commit it with the
# changelog, and tag it. Pushes and publishes nothing:
# .github/workflows/release.yml runs this once after a successful CI run on
# main, then builds the result (`cargo publish --dry-run`, when
# PUBLISH_CRATE is set) and pushes and publishes it in later jobs. cocogitto reads cog.toml and calls
# `set-version` before its bump commit. When no commit since the last tag
# needs a release, this leaves HEAD alone and exits 0.
#
# Two cases where `cog bump --auto` alone is wrong, both pinned by
# `just test-release`:
# - Before 1.0.0 it bumps a breaking change by the commit's type, so `fix!`
#   gives a patch release and `refactor!` gives none. A breaking change must
#   bump the minor version.
# - With no tag it starts from 0.0.0 and would lower the Cargo.toml version.
#   The last tag must therefore match Cargo.toml before any bump.
release:
    #!/usr/bin/env bash
    set -euo pipefail
    cargo_version=$(sed -nE '/^\[package\]/,/^\[/ s/^version = "(.*)"/\1/p' Cargo.toml)
    last_tag=$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)
    if [ "$last_tag" != "v${cargo_version}" ]; then
        echo "release: last tag '${last_tag:-none}' does not match Cargo.toml version ${cargo_version}" >&2
        echo "  hint: tag the commit that set this version as v${cargo_version}" >&2
        exit 1
    fi
    # A tag on HEAD itself, such as one set by hand, leaves nothing to
    # release. cog would read an empty range as the tagged commit alone.
    if [ -z "$(git rev-list "${last_tag}..HEAD")" ]; then
        echo "release: no commits since ${last_tag}"
        exit 0
    fi
    # Release only when the published crate changed: a range that touches
    # no packaged file releases nothing, whatever its commit types. Once a
    # packaged file changed, every commit type in the range counts toward
    # the bump. Files cargo generates for the package (such as
    # Cargo.toml.orig) do not exist here and are skipped. The list goes
    # into a variable first, so a failing `cargo package` stops the
    # recipe instead of leaving an empty list that matches every file.
    list=$(cargo package --list --allow-dirty --quiet)
    packaged=()
    while IFS= read -r f; do
        if [ -e "$f" ]; then packaged+=("$f"); fi
    done <<<"$list"
    if git diff --quiet "$last_tag" HEAD -- "${packaged[@]}"; then
        echo "release: no packaged file changed since ${last_tag}"
        exit 0
    fi
    # Ask cog which commits are breaking, so the bump and the commit check
    # share one parser: cog accepts `Fix!:`, which a hand-written pattern
    # missed. Its changelog marks each breaking commit, omitted types
    # included. Read it into a variable first: `cog changelog | grep -q`
    # under pipefail fails when grep exits early and cog dies of SIGPIPE.
    notes=$(cog changelog "${last_tag}..HEAD")
    if [ "${cargo_version%%.*}" = "0" ] && grep -qF '>BREAKING<' <<<"$notes"; then
        cog bump --minor
    else
        cog bump --auto
    fi

# Run `just release` against commit sequences in a scratch repository and
# check the tags it cuts, then the publish scripts against stubs.
test-release:
    ./scripts/test-release.sh

# Set the crate version: the `version` line of the [package] table only.
# `just test-release` checks that the bump rewrites exactly that line.
set-version version:
    sed -i.bak -E '/^\[package\]/,/^\[/ s/^version = ".*"/version = "{{version}}"/' Cargo.toml
    rm Cargo.toml.bak
    cargo update --workspace
