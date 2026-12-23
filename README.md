# rust-template

[![CI][ci]][ci-url] [![License][license]](#license)

[`cargo-generate`](https://github.com/cargo-generate/cargo-generate) template
for new Rust projects with the following batteries included:

- **Pinned toolchain** via `rust-toolchain.toml`
- **Deterministic dev shell** via `shell.nix` + `.envrc` + `.tool-versions`
- **Task runner** via `justfile` with recipes for fmt / lint / test / build /
  doc / check / ci / pre-commit / pre-push / check-tool-versions
- **Pre-commit hooks** for fast checks (fmt-check + typos + cargo check) and
  slow checks (clippy + test + doc)
- **Conventional Commits enforcement** via [`cocogitto`](https://docs.cocogitto.io/)
  (commit-msg hook, pre-push check, CI job)
- **Dependency audit** via `cargo-deny` (advisories, licenses, bans, sources),
  gated on every push and re-run weekly so a newly published advisory surfaces
  on its own schedule
- **Spell check** via `typos`
- **TOML formatting** via `taplo`
- **GitHub Actions CI** with a canonical-gate job (pinned tools),
  stable-advisory job (latest stable), mutants job (mutation-tests a PR's
  diff, or the whole crate on demand), commit-check job, and a weekly
  supply-chain audit job
- **Automated releases** (opt-in: set repository variable `RELEASE_ENABLED=true`
  after tagging a `v0.1.0` baseline) via
  [`cocogitto`](https://docs.cocogitto.io/): once enabled, every successful CI
  run on `main` triggers a release pass that bumps `Cargo.toml` +
  `Cargo.lock`, prepends a `CHANGELOG.md` entry, pushes the
  `chore(version): v<version>` commit directly to `main`, tags `v<version>`,
  and cuts a GitHub Release with the changelog entry as notes. The job is
  gated on a GitHub `environment: release` (one-time setup under *Settings →
  Environments*) so secrets and required reviewers live in one place.
  Crates.io publish is wired but off by default: set repository variable
  `PUBLISH_CRATE=true` once `CRATES_API_KEY` is set in the environment. Bump
  rules (`feat` → minor, `fix`/`perf`/`revert` → patch, any breaking change
  before 1.0 → minor, everything else → no release) live in `cog.toml` and
  the `release` recipe, and `just test-release` checks them.
- **Workspace lints**: `forbid(unsafe_code)`, `warn(missing_docs)`, clippy
  `all` + `pedantic`

## Usage

### Install the generator

```sh
cargo install cargo-generate
```

### Generate a new project

```sh
cargo generate --git https://github.com/camercu/rust-template
```

You'll be prompted for:

| Prompt | Notes |
|---|---|
| `project-name` | kebab-case crate name |
| `authors` | `Name <email@example.com>` |
| `gh_username` | for the repository URL |
| `license` | one of `MIT OR Apache-2.0` (default), `MIT`, `Apache-2.0`, `MPL-2.0` |
| `kind` | `library` (default) or `binary` (library plus a thin `main.rs`) |
| `rust_toolchain_version` | pinned Rust version (default `1.88.0`) |

After generation:

```sh
cd <project-name>
nix-shell           # or: direnv allow
just setup          # installs hooks
just ci             # runs the full check chain
```

## Local testing

To iterate on the template against a local checkout:

```sh
cargo generate --path /path/to/rust-template --name throwaway --destination /tmp
```

## Layout (template root)

```text
rust-template/
├── cargo-generate.toml      # Liquid placeholders + conditional file rules
├── post-script.rhai         # rhai hook: rename _README.md + _rust-toolchain.toml
├── README.md                # this file — template-repo docs (ignored at gen)
├── _README.md               # generated-project README (Liquid templated)
├── Cargo.toml               # tokenized
├── _rust-toolchain.toml     # renamed to rust-toolchain.toml at gen time
├── .tool-versions           # mirrors shell.nix; consumed by drift check
├── shell.nix                # pinned nixpkgs dev shell
├── .envrc                   # use nix
├── .gitignore
├── justfile
├── AGENTS.md               # Rust engineering rules and verification gate
├── clippy.toml             # permits unwrap in tests
├── .pre-commit-config.yaml
├── cog.toml                 # cocogitto: commit types, bumps, changelog
├── deny.toml
├── .typos.toml
├── scripts/check-template.sh   # `just check`: verify both generated crate kinds
├── scripts/setup-dev.sh
├── scripts/test-release.sh      # `just test-release`: bump rules in a scratch repo
├── scripts/ci-bump.sh           # release bump the release workflow runs
├── scripts/ci-unbundle.sh       # checks the bundled bump before a job uses it
├── scripts/ci-check-commits.sh  # commit check over the range a push brings
├── scripts/publish-release.sh   # GitHub Release from the cocogitto changelog
├── scripts/publish-crate.sh     # crates.io publish (opt-in: PUBLISH_CRATE)
├── .github/workflows/ci.yml
├── .github/workflows/audit.yml    # weekly `just lint-deny` (advisory clock)
├── .github/workflows/release.yml
├── .taplo.toml                 # taplo exclusions (target)
└── src/
    ├── lib.rs               # always; holds the logic
    └── main.rs              # kind == "binary" only; thin entry point
```

## License

This template is dual-licensed under MIT or Apache-2.0; pick whichever you prefer.
Generated projects pick their own license via the `license` prompt.

[ci]: https://github.com/camercu/rust-template/actions/workflows/template.yml/badge.svg?branch=main
[ci-url]: https://github.com/camercu/rust-template/actions/workflows/template.yml
[license]: https://img.shields.io/badge/license-MIT%20OR%20Apache--2.0-blue.svg
