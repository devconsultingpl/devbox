#!/bin/sh
# tests/cli.test.sh — the CLI resolves its own repo through a symlink. `~/bin/devbox`
# is how it gets onto PATH beside `pi`, and `dirname "$0"` names the link's directory
# rather than the checkout: every derived path (harnesses/lib, profiles, compose) then
# points at the caller's home. No container is touched here — the failure is upstream
# of docker, so the suite stays fast.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "$HOME/.devbox-cli.XXXXXX")
trap 'find "$work" -depth -delete 2>/dev/null || true' EXIT

# A caller's home that looks like the repo's parent, so a wrong resolution lands
# somewhere plausible instead of failing on a missing directory by accident.
mkdir -p "$work/bin"
ln -s "$root/bin/devbox" "$work/bin/devbox"

pass=0
fail=0
check() { # check <label> <command ...>
  label=$1; shift
  if "$@" > "$work/out" 2>&1; then
    pass=$((pass + 1)); printf 'ok    %s\n' "$label"
  else
    fail=$((fail + 1)); printf 'FAIL  %s\n' "$label"; sed 's/^/      /' "$work/out"
  fi
}
says() { # says <pattern> <label>
  label=$2
  if grep -qF -- "$1" "$work/out"; then
    pass=$((pass + 1)); printf 'ok    %s\n' "$label"
  else
    fail=$((fail + 1)); printf 'FAIL  %s: no %s\n' "$label" "$1"; sed 's/^/      /' "$work/out"
  fi
}

check "a symlinked CLI prints its usage" \
  env -C "$work" "$work/bin/devbox" --help
says "devbox up     <profile> <path>" "the usage text comes from the real script"
says "profiles: base default go-postgres" "profiles resolve from the checkout, not the link's parent"
check "the same holds one level deeper" \
  env -C "$work/bin" "$work/bin/devbox" --help
says "devbox doctor <profile> <path>" "a second invocation resolves identically"

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
