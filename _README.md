# {{project-name}}

[![CI][ci]][ci-url] [![License][license]](#license) [![MSRV][msrv]][manifest]

TODO: write a one-paragraph description of what this project does and why.

## Development

Pinned toolchain via [`rust-toolchain.toml`](./rust-toolchain.toml). Deterministic
dev shell via [`shell.nix`](./shell.nix) + [`.tool-versions`](./.tool-versions).

```sh
nix-shell           # or: direnv allow
just setup          # installs git hooks
just ci             # the full check chain CI runs
```

`just --list` enumerates every available recipe.

## Releases

`.github/workflows/release.yml` runs after every successful CI run on
`main` once the repository variable `RELEASE_ENABLED` is `true`. It
runs `just release`, which uses [cocogitto](https://docs.cocogitto.io/)
to read your Conventional Commits and:

- computes the next version from the commits since the last `v*` tag,
- writes the bump into `Cargo.toml` + `Cargo.lock`,
- prepends a `CHANGELOG.md` entry,
- commits as `chore(version): v<version>` and tags `v<version>`.

The workflow then pushes the commit and tag straight to `main` and cuts a
GitHub Release with the changelog entry as notes.

`feat` bumps minor; `fix` / `perf` / `revert` bump patch. Before 1.0.0,
any breaking change bumps minor. `docs` / `style` / `chore` / `refactor`
/ `test` / `build` / `ci` release nothing, so use `ci:` rather than
`fix(ci):` for a CI fix. [`cog.toml`](./cog.toml) and the `release`
recipe hold these rules; `just test-release` checks them.

Publishing to crates.io is **off by default**. Set the repository
variable `PUBLISH_CRATE` to `true` to turn it on.

Prerequisites (one-time, on the repository):

1. Tag `main` with the `Cargo.toml` version (`v0.1.0`) and push the tag.
   `just release` refuses to run when the last tag and `Cargo.toml`
   disagree.
2. Create a GitHub environment named `release` under
   *Settings → Environments*. Add required reviewers or branch rules
   here if you want manual approval / branch protection. The `push`,
   `crates-io` and `github-release` jobs use it, so required reviewers
   approve each of the three.
3. Add a `CRATES_API_KEY` environment secret with a crates.io API
   token scoped for publishing (<https://crates.io/me>) — only needed
   when you set `PUBLISH_CRATE`.
4. Allow GitHub Actions to push to protected branches. The `push`
   job pushes `Cargo.toml` / `Cargo.lock` / `CHANGELOG.md` directly
   to `main`, so any branch-protection rules must exempt the
   `github-actions[bot]` actor or be relaxed for this workflow's
   `GITHUB_TOKEN`.

## License

Licensed under {{license}}.

[ci]: https://github.com/{{gh_username}}/{{project-name}}/actions/workflows/ci.yml/badge.svg?branch=main
[ci-url]: https://github.com/{{gh_username}}/{{project-name}}/actions/workflows/ci.yml
[license]: <https://img.shields.io/badge/license-{{license | replace: "-", "--" | replace: " ", "%20"}}-blue.svg>
[msrv]: <https://img.shields.io/badge/MSRV-{{rust_toolchain_version}}-blue.svg>
[manifest]: ./Cargo.toml
