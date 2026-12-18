set shell := ["bash", "-euo", "pipefail", "-c"]

# Git exports these to hooks, and no recipe tool should inherit them:
# cargo-deny updates its advisory db with `git -C <db> fetch` and
# `reset --hard FETCH_HEAD`, and -C does not override GIT_DIR. Inside a
# hook (a submodule's pre-push, say) that reset this repo to its origin,
# dropping unpushed commits. scripts/test-template.sh guards it.
unexport GIT_DIR
unexport GIT_WORK_TREE
unexport GIT_INDEX_FILE

# Adjust for mutually exclusive or OS-specific features.
features := "--all-features"

warnings := "-D warnings"
stable_toolchain := "+stable"

# cargo driver. Defaults to plain `cargo`; set RTK_CARGO="rtk cargo" (see the
# `ci-rtk` target) to route the compile-heavy recipes through rtk for
# token-compressed output. Only used where rtk compresses the subcommand and the
# output is for reading — recipes whose output is consumed (coverage lcov,
# tool-version parsing) stay on plain cargo.
cargo := env("RTK_CARGO", "cargo")

# List recipes.
default:
    @just --list

# Repo files matching `glob`, NUL-separated: tracked plus untracked but
# not ignored. Linters' own globbing ignores .git/info/exclude and so
# walks local working dirs such as .scratch/. `xargs -r` on the consumer
# side: an empty list must not run the tool bare, which globs again.
_git-files glob:
    @git ls-files -z --cached --others --exclude-standard -- '{{glob}}'

# Format Rust and TOML.
[group('format')]
fmt: fmt-rust fmt-taplo

# Format Rust with rustfmt.
[group('format')]
fmt-rust:
    cargo fmt --all

# Format TOML with taplo.
[group('format')]
fmt-taplo:
    {{just_executable()}} _git-files '*.toml' | xargs -0 -r taplo format

# Check Rust formatting.
[group('format')]
fmt-check:
    cargo fmt --all --check

# Run every linter.
[group('lint')]
lint-all: fmt-check lint lint-typos lint-taplo lint-markdown lint-actions lint-deny

# Run clippy with warnings denied.
[group('lint')]
lint *args:
    {{cargo}} clippy --workspace --all-targets {{features}} {{args}} -- {{warnings}}

# Compatibility name used by existing automation.
lint-clippy *args:
    {{just_executable()}} lint {{args}}

# Run clippy on latest stable (advisory).
[group('lint')]
lint-clippy-stable:
    cargo {{stable_toolchain}} clippy --all-targets --workspace

# Check spelling with typos.
[group('lint')]
lint-typos:
    typos

# Check TOML formatting with taplo.
[group('lint')]
lint-taplo:
    {{just_executable()}} _git-files '*.toml' | xargs -0 -r taplo format --check

# Config + ignores live in `.markdownlint-cli2.yaml`.
#
# Lint Markdown structure.
[group('lint')]
lint-markdown:
    {{just_executable()}} _git-files '*.md' | xargs -0 -r markdownlint-cli2

# Catches workflow bugs, including shellcheck findings in `run:` blocks,
# that otherwise only surface on a pushed CI run.
#
# Lint GitHub Actions workflows.
[group('lint')]
lint-actions:
    actionlint

# Check advisories, licenses, bans, and sources with cargo-deny.
[group('lint')]
lint-deny:
    cargo deny check advisories licenses bans sources

# Two passes because nextest does not run doc-tests. `--no-tests=warn`
# keeps a freshly generated project (no tests yet) green.
#
# Run unit, integration, and doc tests.
[group('test')]
test *args:
    {{cargo}} nextest run --workspace {{features}} --no-tests=warn {{args}}
    {{cargo}} test --workspace {{features}} --doc {{args}}

# Opt in when these feature sets are supported. Use an explicit project
# matrix if some features cannot be combined.
#
# Test with no default features and with all features.
[group('test')]
test-features:
    cargo test --workspace --no-default-features
    cargo test --workspace --all-features

# Skips `compile_fixtures` tests (trybuild snapshots pinned to the
# `.tool-versions` toolchain): rustc diagnostic text drifts between
# releases. `just test` runs them on the pinned toolchain.
#
# Run tests on latest stable (advisory).
[group('test')]
test-stable:
    cargo {{stable_toolchain}} nextest run --workspace --no-tests=warn -E 'not test(compile_fixtures)'
    cargo {{stable_toolchain}} test --workspace --doc

# Test the packaged crate, optionally through a consumer file.
[group('test')]
[positional-arguments]
package-test consumer="":
    ./scripts/package-test.sh "$@"

# Print a coverage summary.
[group('coverage')]
coverage:
    cargo llvm-cov nextest --workspace

alias cov := coverage

# Write an HTML coverage report.
[group('coverage')]
coverage-html:
    cargo llvm-cov nextest --workspace --html

alias cov-html := coverage-html

# Write an lcov report to target/llvm-cov/lcov.info.
[group('coverage')]
coverage-lcov:
    cargo llvm-cov nextest --workspace --lcov --output-path target/llvm-cov/lcov.info

alias cov-lcov := coverage-lcov

# Build every target.
[group('build')]
build:
    {{cargo}} build --workspace --all-targets

# Check the workspace on the Cargo.toml `rust-version`.
[group('build')]
check-msrv:
    ./scripts/check-msrv.sh

# Build the API docs with warnings denied.
[group('build')]
doc *args:
    RUSTDOCFLAGS="{{warnings}}" cargo doc --workspace --no-deps {{features}} {{args}}

# Keeps committed test corpora such as proptest-regressions.
#
# Remove build and cargo-mutants output.
[group('build')]
clean:
    cargo clean
    rm -rf mutants.out mutants.out.old

# Mutation-test everything (slow; not in CI).
[group('mutants')]
mutants *args:
    ./scripts/cargo-mutants.sh {{args}}

# Mutation-test code changed since `base` (CI runs it on each PR).
[group('mutants')]
mutants-diff base="origin/main":
    ./scripts/mutants-diff.sh '{{base}}'

# Run cargo-mutants, counting a timed-out mutant as caught.
[private]
cargo-mutants *args:
    ./scripts/cargo-mutants.sh {{args}}

# Compare installed tools to .tool-versions.
[group('setup')]
check-tool-versions:
    ./scripts/check-tool-versions.sh

# Install git hooks and check the dev environment.
[group('setup')]
setup:
    ./scripts/setup-dev.sh

# Mirrors the fast tier of `just lint-all`; clippy, deny, and tests wait
# for `just pre-push`.
#
# Run the fast checks the commit hook runs.
[group('hooks')]
pre-commit: fmt-check lint-typos lint-taplo lint-markdown
    {{cargo}} check --all-targets --workspace --quiet

# Mirrors `just ci` so anything red in CI was already red locally.
# `package-test` gets its own `just` call: it takes an optional argument,
# so a recipe named after it on the same command line becomes that argument.
#
# Run the checks the push hook runs.
[group('hooks')]
pre-push: check-commits
    RUSTFLAGS="{{warnings}}" RUSTDOCFLAGS="{{warnings}}" just lint-all test
    RUSTFLAGS="{{warnings}}" RUSTDOCFLAGS="{{warnings}}" just package-test
    RUSTFLAGS="{{warnings}}" RUSTDOCFLAGS="{{warnings}}" just doc
    RUSTFLAGS="{{warnings}}" RUSTDOCFLAGS="{{warnings}}" just build

# The commit-msg hook misses some: `git revert` and `git cherry-pick`
# skip it, and jj fires no git hooks at all.
#
# Check unpushed commits against Conventional Commits.
[group('hooks')]
check-commits:
    EVENT_NAME=push REF=HEAD PR_BASE= PUSH_BEFORE= PUSH_AFTER=HEAD ./scripts/ci-check-commits.sh

# Run the full CI gate.
[group('ci')]
ci: check lint-all package-test test-release build check-msrv ci-coverage

# Use plain `just ci` for authoritative status and diagnostics.
#
# Run `just ci` with cargo output compressed by rtk.
[group('ci')]
ci-rtk:
    RTK_CARGO="rtk cargo" just ci

# Print a coverage summary without failing (no threshold).
[group('ci')]
ci-coverage:
    -cargo llvm-cov nextest --workspace

# CI runs this in a continue-on-error job, so toolchain regressions
# surface without blocking a merge.
#
# Run clippy and tests on latest stable (advisory).
[group('ci')]
ci-stable: lint-clippy-stable test-stable

# Bump, commit, and tag a release; pushes nothing.
[group('release')]
release:
    ./scripts/release.sh

# Check `just release` and the publish scripts in a scratch repo.
[group('release')]
test-release:
    ./scripts/test-release.sh

# `just test-release` checks that the bump rewrites exactly that line.
#
# Set the [package] version in Cargo.toml.
[group('release')]
set-version version:
    sed -i.bak -E '/^\[package\]/,/^\[/ s/^version = ".*"/version = "{{version}}"/' Cargo.toml
    rm Cargo.toml.bak
    cargo update --workspace

# Verify generated crates here; generated projects run the Cargo gate directly.
check:
    @if ! test -e CLAUDE.md && ! test -L CLAUDE.md; then ln -s AGENTS.md CLAUDE.md; fi
    @if test -f cargo-generate.toml; then ./scripts/check-template.sh; else {{just_executable()}} _check-rust; fi

[private]
_check-rust: fmt-check lint test doc
