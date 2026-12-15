#!/usr/bin/env bash
# Generate a project of each crate kind from this working tree and run its
# full `just ci`. Nothing else exercises generated output: a binary project
# failed `just ci` (doc-tests need a lib target) until this existed.
# Kept out of generated projects by the [template] ignore list.
# usage: scripts/test-template.sh [library|binary ...]   (default: both)
set -euo pipefail

template="$(cd "$(dirname "$0")/.." && pwd)"
kinds=("$@")
[ ${#kinds[@]} -gt 0 ] || kinds=(library binary)
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
fails=0

# cargo-generate from the template's own nixpkgs pin, so local and CI
# runs agree on its version.
nixpkgs=$(sed -n 's/^ *url = "\(.*\)";$/\1/p' "$template/shell.nix")
[ -n "$nixpkgs" ] || { echo "FAIL no nixpkgs url in shell.nix"; exit 1; }

for kind in "${kinds[@]}"; do
  name="tt-$kind"
  # --vcs none: `just setup` must create the repository itself, as it
  # does for a cargo-generate built without git support.
  (cd "$scratch" && nix-shell -I "nixpkgs=$nixpkgs" -p cargo-generate --run \
    "cargo generate --path '$template' --name $name --silent --vcs none \
      --define gh_username=test --define 'license=MIT OR Apache-2.0' \
      --define kind=$kind" \
    >/dev/null)
  # Template-only files must not ship (the [template] ignore list).
  leaked=0
  for f in scripts/test-template.sh .github/workflows/template.yml; do
    if [ -e "$scratch/$name/$f" ]; then
      echo "FAIL $kind: template-only $f shipped"
      leaked=1
    fi
  done
  [ "$leaked" = 0 ] && echo "ok   $kind: template-only files not shipped"
  fails=$((fails + leaked))

  if (cd "$scratch/$name" && nix-shell --run 'just setup && just ci') >"$scratch/$kind.log" 2>&1; then
    echo "ok   $kind: just ci"
  else
    echo "FAIL $kind: just ci (last lines below)"
    tail -n 5 "$scratch/$kind.log"
    fails=$((fails + 1))
  fi

  # The pre-push hook runs `just pre-push`, which calls recipes on a
  # command line rather than as dependencies, so `just ci` passing does
  # not cover it: a recipe taking an argument swallowed the next name.
  # Runs before later checks edit the project; the commit gives the
  # commit-message check a history, skipping the hooks `just setup` set.
  if (
    set -e
    cd "$scratch/$name"
    git add -A
    git -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null commit -q -m "chore: generate project"
    nix-shell --run 'just pre-push'
  ) >>"$scratch/$kind.log" 2>&1; then
    echo "ok   $kind: just pre-push"
  else
    echo "FAIL $kind: just pre-push (last lines below)"
    tail -n 5 "$scratch/$kind.log"
    fails=$((fails + 1))
  fi

  # An outside consumer must see public items from the packaged copy.
  if (
    set -e
    cd "$scratch/$name"
    printf '\n/// Example value.\nfn example() -> u8 { 42 }\n' >> src/lib.rs
    printf '#[test]\nfn public_api() { assert_eq!(packaged::example(), 42); }\n' > "$scratch/consumer.rs"
    if nix-shell --run "just package-test '$scratch/consumer.rs'" >"$scratch/$kind-consumer-red.log" 2>&1; then
      echo "consumer reached a private function" >&2
      exit 1
    fi
    grep -F 'function `example` is private' "$scratch/$kind-consumer-red.log"
    sed 's/^fn example/pub fn example/' src/lib.rs > "$scratch/lib.rs"
    mv "$scratch/lib.rs" src/lib.rs
    nix-shell --run "just package-test '$scratch/consumer.rs' && just test-features"
  ) >"$scratch/$kind-consumer.log" 2>&1; then
    echo "ok   $kind: packaged consumer and opt-in feature checks"
  else
    echo "FAIL $kind: packaged consumer or opt-in feature checks"
    cat "$scratch/$kind-consumer.log"
    if [ -f "$scratch/$kind-consumer-red.log" ]; then cat "$scratch/$kind-consumer-red.log"; fi
    fails=$((fails + 1))
  fi

  # Git hooks export GIT_DIR. cargo-deny (lint-deny) updates its advisory db
  # with `git -C <db> fetch` + `reset --hard FETCH_HEAD`, and -C does not
  # override GIT_DIR: inside a hook, that fetched the project's own origin
  # and reset HEAD to it, dropping unpushed commits (seen pushing a
  # submodule). The project here has one commit its origin lacks. Fixture
  # commits skip hooks: `just setup` installed cog verify.
  if (
    set -e
    cd "$scratch/$name"
    git init -q --bare "$scratch/origin-$kind.git"
    git remote add origin "$scratch/origin-$kind.git"
    git add -A && git -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null commit -q -m generated
    git -c core.hooksPath=/dev/null push -q origin HEAD:main
    git -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null commit -q --allow-empty -m unpushed
    head=$(git rev-parse HEAD)
    GIT_DIR="$PWD/.git" nix-shell --run 'just lint-deny' >/dev/null 2>&1 || true
    [ "$(git rev-parse HEAD)" = "$head" ]
  ) >>"$scratch/$kind.log" 2>&1; then
    echo "ok   $kind: recipes ignore an inherited GIT_DIR"
  else
    echo "FAIL $kind: lint-deny under a hook's GIT_DIR reset away an unpushed commit"
    fails=$((fails + 1))
  fi

  # Self-globbing linters lint what git sees: a file excluded through
  # .git/info/exclude (the .scratch/ convention) is skipped, an untracked
  # one is not.
  if (
    set -e
    cd "$scratch/$name"
    bad=$'# Bad\n* list'
    mkdir -p .scratch && printf '%s\n' "$bad" >.scratch/bad.md
    echo 'a=1' >.scratch/bad.toml
    echo .scratch/ >>.git/info/exclude
    nix-shell --run 'just lint-markdown lint-taplo'
    printf '%s\n' "$bad" >bad.md
    ! nix-shell --run 'just lint-markdown'
    rm bad.md
    echo 'a=1' >bad.toml
    ! nix-shell --run 'just lint-taplo'
    rm bad.toml
  ) >>"$scratch/$kind.log" 2>&1; then
    echo "ok   $kind: linters skip excluded files, lint untracked"
  else
    echo "FAIL $kind: linter file selection"
    fails=$((fails + 1))
  fi
done
[ "$fails" = 0 ]
