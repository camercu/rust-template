# Contributing

[![CI](https://github.com/{{gh_username}}/{{project-name}}/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/{{gh_username}}/{{project-name}}/actions/workflows/ci.yml)

## First-time setup

The dev environment is pinned through Nix. One command does the rest:

```sh
nix-shell --run 'just setup'
```

`just setup` is idempotent; safe to re-run any time tool versions or
hook configs drift.

**Prerequisites:** Nix (install from <https://nixos.org/download>). The
script will refuse to run without `nix-shell` on `$PATH`.

`just setup` performs, inside a nix-shell:

1. Regenerates `rust-toolchain.toml` from `.tool-versions` (the
   canonical source for the pinned Rust channel).
2. Triggers `rustup` to materialize the pinned channel on first run.
3. Verifies every tool in `.tool-versions` matches the active
   environment (`just check-tool-versions`).
4. Installs git hooks via `pre-commit install`.

After setup, prefer running every dev command inside `nix-shell` so
PATH resolves to the pinned tool versions; the hook layer wraps its
own invocations in `nix-shell --run` so they stay consistent
regardless.

## Everyday workflow

| Command             | What it does                                        |
| ------------------- | --------------------------------------------------- |
| `just`              | Lists every recipe.                                 |
| `just fmt`          | Rustfmt + taplo across the workspace.               |
| `just lint-all`     | Every linter: Rust, spelling, TOML, Markdown, CI.   |
| `just lint`         | Clippy across all targets and features.             |
| `just check`        | Formatting, Clippy, tests, and rustdoc.              |
| `just test`         | `cargo nextest run` + doctests.                     |
| `just package-test` | Tests the crate as `cargo package` ships it.        |
| `just build`        | Workspace + all targets.                            |
| `just doc`          | Rustdoc with `-D warnings`.                         |
| `just ci`           | The exact set canonical-gate runs in CI.            |
| `just mutants`      | Full `cargo mutants` sweep; CI runs it on demand.   |
| `just mutants-diff` | Diff-scoped mutation gate; CI runs it on each PR.   |
| `just clean`        | Removes build artifacts and cargo-mutants output.   |

Use `just package-test path/to/consumer.rs` to exercise an external Rust
consumer of the package. Import the dependency as `packaged` in the fixture.
It runs offline from a temporary crate and home, with a fresh target directory.
It reuses the Cargo cache and Rust toolchain populated by packaging. Add the
fixture invocation to CI when it protects a supported public contract.

Use `just test-features` in projects that support both no-default and all
features. Add an explicit CI matrix when only specific combinations are
supported. The ordinary `just ci` already validates release workflows with
`actionlint` and exercises release decisions with `just test-release`.

Mutation runs execute the suite under nextest, whose slow-timeout
(`.config/nextest.toml`) kills hung tests, so an infinite-loop mutant fails its
tests and counts as caught. A mutant that still reaches cargo-mutants' own
timeout counts as caught too: its tests did not pass (see `.cargo/mutants.toml`
and `scripts/cargo-mutants.sh`).

## Git hooks

Three tiers, wired into the local clone by `just setup`:

| Hook         | Stage        | What runs (recipe)                                                           |
| ------------ | ------------ | ---------------------------------------------------------------------------- |
| `pre-commit` | every commit | `just pre-commit`: fmt-check, typos, taplo, Markdown, `cargo check`          |
| `pre-push`   | every push   | `just pre-push`: `just check-commits`, then `just lint-all test`, `just package-test`, `just doc`, `just build` |
| `commit-msg` | every commit | `cog verify` against Conventional Commits                                          |

Push hooks are intentionally heavy: they run most of what canonical-gate
runs, so a green local push rarely meets a red canonical-gate.

If a hook fails because tool versions drifted (e.g., after a
`.tool-versions` bump), re-run `just setup`.

## Tool pinning

`.tool-versions` is the single source of truth:

- `shell.nix` pins a `nixpkgs` revision whose ports match every tool
  version in `.tool-versions`. Bumping a tool means bumping
  `.tool-versions` AND finding a `nixpkgs` revision that ships the
  new version.
- `rust-toolchain.toml` is **auto-generated** from `.tool-versions`
  by `just setup`. Do not edit it by hand; edit `.tool-versions` and
  re-run setup.
- `just check-tool-versions` enforces equality across every channel.
  Adding a new pin to `.tool-versions` without a matching case in
  `check-tool-versions` now fails loudly.

## Commit messages

Conventional Commits, enforced by:

- The `commit-msg` git hook (locally).
- `just check-commits`, the first step of `just pre-push`. It catches the
  commits the hook misses (`git revert`, `git cherry-pick`, jj).
- The `Commit check` CI job (on every push **and** every PR).

The release pipeline parses the commit log to drive version bumps
and CHANGELOG.md sections (see `cog.toml`); deviating from
the convention silently drops your commit from the next release.

## CI surface

| Job                    | Toolchain        | Failure mode                                              |
| ---------------------- | ---------------- | --------------------------------------------------------- |
| Canonical gate         | `.tool-versions` | Blocks PR merge.                                          |
| Latest stable advisory | latest stable    | Blocks PR merge — drives `.tool-versions` bumps.          |
| Mutants                | `.tool-versions` | On a PR, blocks merge — changed code must kill its mutants. |
| Commit check           | `.tool-versions` | Blocks PR merge / push.                                   |
| Supply chain           | `.tool-versions` | Weekly `just lint-deny`; notifies, blocks nothing.        |

Dependabot opens monthly PRs against cargo, GitHub Actions, and
pre-commit hook dependencies.

Those monthly PRs only bump crates named in `Cargo.toml`. A vulnerable
transitive-only dependency is never among them, so it sits in
`Cargo.lock` until `cargo deny check advisories` trips over it. Enable
**Dependabot alerts** and **Dependabot security updates** (*Settings →
Advanced Security*) on the generated repository: alerts are what turn a
new RUSTSEC entry into a lockfile PR instead of a red canonical gate on
somebody else's change. The weekly Supply chain job is the backstop
that tells you when that has not happened.

## Release

[cocogitto](https://docs.cocogitto.io/) drives releases from
`.github/workflows/release.yml`:

1. Every push to `main` runs CI. On success, `release.yml` fires
   (workflow_run trigger gated on `conclusion == 'success'`) if the
   repository variable `RELEASE_ENABLED` is `true`.
2. The `bump` job checks out the commit that CI passed and runs
   `just release` through `scripts/ci-bump.sh`. The recipe reads the
   commits since the last `v*` tag. When none needs a release, it changes
   nothing.
3. Otherwise cocogitto runs `just set-version`, which writes the version into
   `Cargo.toml` and `Cargo.lock`. It adds a `CHANGELOG.md` entry, commits
   all three as `chore(version): v<version>`, and tags the commit. `bump`
   hands the commit and tag on as a git bundle.
4. The `prepare` job, read-only, checks out the bundle and, if
   `PUBLISH_CRATE` is `true`, builds it with `cargo publish --dry-run`.
5. The `push` job, which builds nothing, checks the bundle against what
   `bump` cut (`scripts/ci-unbundle.sh`) and pushes the commit and tag to
   `main`.
6. The `crates-io` job uploads the crate without building it if the
   repository variable `PUBLISH_CRATE` is `true`. The `github-release`
   job, which builds nothing, creates a GitHub Release from
   `cog changelog --at v<version>`.

No job both builds code and holds a token that can write, because building
runs dependency code that can read anything the job holds.

`cog.toml` and the `release` recipe hold the bump rules, and
`just test-release` checks them. `feat` bumps the minor version. `fix`,
`perf`, and `revert` bump the patch version. Before 1.0.0, a breaking
change of any type bumps the minor version. Other types release nothing,
so use `ci:` rather than `fix(ci):` for a CI fix, and `build:` for a
release-tooling fix. A release also needs a change to a file the crate
ships (`cargo package --list`, set by `include` in Cargo.toml) somewhere
in the range: a range that touches only unpackaged files releases
nothing. Once a packaged file changed, every commit type counts toward
the bump.
`git revert` writes a `Revert "…"` subject, which fails the commit
check: reword it as `revert: …`.

Before you set `RELEASE_ENABLED` for the first time, tag `main` with the
`Cargo.toml` version, `v0.1.0`, and push the tag. `just release` refuses
to run when the last tag and `Cargo.toml` disagree. Without the tag,
cocogitto would start from 0.0.0 and lower the version.

To retry a release that failed after its tag was pushed, run the Release
workflow by hand (Actions → Release → Run workflow) with that tag. Each
publish step skips what already exists, and the publish scripts come from
`main`, so a fix to one lands before the retry.

The workflow never reaches 1.0, because a breaking change before 1.0.0
bumps the minor version. Cut 1.0 by hand:

1. With `main` checked out (under jj, `jj new main`, then
   `git checkout -B main`, since cocogitto bumps only on a branch named
   `main`), run `cog bump --version 1.0.0`. With `PUBLISH_CRATE` set, also
   run `cargo publish --dry-run --locked`: the workflow uploads without
   building, so this is the build check for 1.0.0.
1. Push the commit and the tag together: `git push --atomic origin main v1.0.0`.
1. Run the Release workflow by hand with the tag `v1.0.0`.

**GitHub setup requirement:** the `push`, `crates-io` and
`github-release` jobs use the `release` environment. The first
successful release requires this environment to exist in the
repository's GitHub settings (Settings → Environments → New environment
→ "release"). Add a `CRATES_API_KEY`
secret there before you set `PUBLISH_CRATE`.
Because the `push` job pushes commits + tags directly to `main`,
any branch-protection rules must permit pushes from
`github-actions[bot]` (or be relaxed for this workflow's
`GITHUB_TOKEN`).

## Reporting issues

File an issue at <https://github.com/{{gh_username}}/{{project-name}}/issues>.
