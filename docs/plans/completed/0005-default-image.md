# 0005 — one default image: the whole working toolchain in every box

## Status: completed — delivered, verified, signed off 2026-11-27

Supersedes the toolchain split of `0001` (`base` → `sbcl` | `go`) and extends
`0004`: the agent was workstation-grade while the toolchain stayed a per-language
profile. This plan collapses that: the box the developer actually uses is one
image carrying what ordinary work needs, and a project-specific image is the
exception, built after a real gap shows up in a session.

## Goal

```console
$ devbox up default ~/source/priv/devconsulting.pl
# box now has: SBCL 2.6.9 · slr (+ the .slr/ volume) · qlot · quicklisp · ocicl · roswell
#              · python3 (+ pip, venv) · node/npm · playwright headless shell
#              · git, rg, zsh/tmux, curl, wget, less, vim · jq · make, gcc, libssl-dev
#              · psql client · the full agent payload of 0004

$ devbox up go-postgres ~/source/priv/other   # the escape hatch: a project needed more
$ devbox up base ~/source/priv/scratch        # harness "none", still agent-free
```

Every tool in it is the **current upstream release, pinned by `ARG`**, not whatever
the Ubuntu freeze left behind (D9) — SBCL 2.6.9 where apt would offer 2.2.9, node
26.13.1 where the harness pinned 22.19.0.

`sbcl` retires — it becomes a strict subset of `default`. `base` stays harness-free
because criterion 7 of `0004` asserts a `none` box carries no agent, no browser and
no `/root/.pi`.

Git follows the same rule (D10): the image builds 2.56.1 rather than accepting the
distribution's 2.43, which is what makes a repository written by the host's git
readable in-box.

The permission posture is **unchanged**, and this plan records why: slr is already
unrestricted in the box because `harnesses/pi.sh` writes
`/root/.pi/agent/extensions/pi-permission-system-slr/config.json` as
`{"enabled": false}`. Removing that file does not remove restriction — it restores
it: the package's own defaults (`config/default.json`) are `enabled: true` with
`delete/network/exec/unclassified/fallback` all `ask`, resolved as
`project?.enabled ?? global?.enabled ?? DEFAULTS.enabled`
(`pi-permission-system-slr/extensions/config.ts:93`), and an `ask` in an unattended
run is a stall (ADR 0001 decision 2).

## Facts this plan is built on

| # | Claim | Evidence |
|---|---|---|
| F1 | `base` carries git, rg, tmux, zsh, curl, wget, unzip, vim-tiny, less, procps and no python/jq/make/gcc | `images/base/Dockerfile` apt line |
| F2 | node, npm, pi and the pinned headless shell arrive with the `pi` harness, not with the toolchain | `harnesses/pi.sh`; `images/base/Dockerfile` `RUN sh /opt/devbox/harness.sh` |
| F3 | `sbcl` adds exactly two things: apt `sbcl`, and slr built from its private context | `images/sbcl/Dockerfile` |
| F4 | slr is in the box but its pi surface (`slr_image`/`slr_source`/`slr_debug`) is not: no box package list names `pi-slr-service`, while `.pi/settings.json` of `devconsulting.pl` and `smart-lisp-repl` references it by an out-of-tree path | `harnesses/pi.sh` settings.json; `ls ~/source/priv/*/.pi/settings.json` |
| F5 | slr's restriction is off through a written config file, not by absence | `harnesses/pi.sh` heredoc; `pi-permission-system-slr/config/default.json`, `extensions/config.ts:93` |
| F6 | quicklisp's current dist is `2026-01-01` and its `distinfo` URL is `http://beta.quicklisp.org/dist/quicklisp/<date>/` | `curl http://beta.quicklisp.org/dist/quicklisp.txt` (2026-01-01) |
| F7 | qlot's current release is `1.8.4`, a source tarball built by `scripts/setup.sh` + `scripts/install.sh`, requiring SBCL and OpenSSL headers | `api.github.com/repos/fukamachi/qlot/releases/latest`; qlot README "Requirements/Manual installation" |
| F8 | ocicl's current release is `v2.21.0`; its deb/rpm repo is **x86_64 only**, arm64 builds from source with `sbcl --load setup.lisp` into `~/.local/bin` | ocicl README "Linux Packages", "From Source" |
| F9 | Roswell ships prebuilt `roswell-26.10.119-linux-arm64.tar.bz2` (also `-glibc2.31`, `-musl`, `x86_64`) | release asset list, `api.github.com/repos/roswell/roswell/releases/latest` |
| F10 | `.qlot/` inside the worktree is what makes project dependencies survive `down`/`up`; qlot recommends excluding it from ASDF's source registry | qlot README "Shared cache", "ASDF configuration to prevent from loading by mistake" |
| F11 | the stamp covers payload sources + harness + browser mode and nothing else, so editing a Dockerfile needs a remembered `--rebuild` | `bin/devbox` `prepare_agent_payload`; README "The agent payload"; ADR 0002 consequence 4 |
| F12 | image today: 2.03 GB, ~1 m 48 s cold build (measured 2026-11-14) | AGENTS.md environment facts |
| F13 | **the whole CL stack builds on arm64 Ubuntu 24.04** — trial image, all recipes below, `qlot 1.8.4`, `ocicl 2.21.0`, `roswell 26.10.119`, quicklisp `2026-01-01`, `slr unknown 2026-11-26`, `SBCL 2.2.9.debian`, `Python 3.12.3`, `jq-1.7`, `psql 16.15`, `cc 13.3.0` | measured 2026-11-26, scratch build `devbox-cl-trial:local`, every binary invoked at build |
| F14 | qlot's `scripts/install.sh` **symlinks** `/usr/local/bin/qlot` → `<tree>/bin/qlot` and `/usr/local/share/common-lisp/systems/qlot.asd` → `<tree>/qlot.asd`, and its launcher compiles `.bundle-libs` on first run (55.9 s). The source tree is part of the install: extracting to `/tmp` and deleting it breaks `qlot` | measured: `cd /tmp/qlot… && rm -rf` variant → `qlot: not found`; `/opt/qlot` variant → `Qlot 1.8.4` |
| F15 | ocicl builds from source in 66 s into `/root/.local/bin/ocicl`; `ocicl setup` installs the runtime the `.sbclrc` probe expects; **it is not on `PATH` for a non-login shell** — the base image only adds `~/.local/bin` in `~/.zshenv` (zsh), and pi's bash tool is not zsh | measured: `ocicl version` → `not found`; with `ENV PATH=…:/root/.local/bin` → `ocicl version: 2.21.0` |
| F16 | with `ocicl-runtime:*download*` nil, `ocicl install str` alone leaves `asdf:load-system :str` failing on `:FLEXI-STREAMS`; with download enabled it succeeds | measured both variants in the trial |
| F17 | gating that flag on `(probe-file "ocicl.csv")` gives both behaviours: an ocicl project loads, a plain directory keeps auto-download off | measured: `gated-ok` in the ocicl project; flag still nil in `/tmp/plain` |
| F18 | Roswell's release tarball is source-shaped (`roswell/ros`, `roswell/lisp/`, `Makefile`) and installs with `make install prefix=/usr/local`; needs `bzip2` to unpack. `ros version` works, `ros -L sbcl --load f.lisp` runs Lisp (`hello-ros`); a bare `.ros` file is **not** directly runnable — Roswell scripts need their own header, and `ros install` puts the entry point in `~/.roswell/bin` | measured in the trial image |
| F19 | `qlot install` really is project-local: `qlot exec sbcl --no-userinit --no-sysinit --eval '(ql:quickload :alexandria)'` succeeds, and moving `.qlot/` away makes the same call fail with "Run 'qlot install'" | measured in the trial image |
| F20 | qlot's shared cache puts **symlinks into `/root/.cache/qlot`** inside `.qlot/dists/<system>/software/…`, which dies with the container | measured: `readlink` on `.qlot/dists/alexandria/software/alexandria-20241012-git` → `/root/.cache/qlot/releases/…` |
| F21 | trial image size 1.32 GB with no agent payload; layer sizes: apt CL set **442 MB**, slr **44.4 MB**, qlot **69.6 MB**, ocicl **52.8 MB**, roswell **19.4 MB**, quicklisp + dist **3.2 MB** | `docker image history` on the scratch image |
| F22 | **SBCL has no arm64 binary upstream** — every release publishes `-x86-64-linux-binary` only, so "newest SBCL" means building from source. Latest is **2.6.9**; Ubuntu 24.04 ships 2.2.9 | `sourceforge.net/projects/sbcl/files/sbcl/2.6.9/`: `sbcl-2.6.9-source.tar.bz2`, `sbcl-2.6.9-x86-64-linux-binary.tar.bz2` |
| F23 | `sh make.sh --prefix=/usr/local --xc-host='sbcl --dynamic-space-size 4096'` bootstraps **2.6.9 from the distro's 2.2.9 in 118 s**, and `install.sh` puts it at `/usr/local/bin/sbcl` | measured 2026-11-26: `installed: SBCL 2.6.9 at /usr/local/bin/sbcl` |
| F24 | with `--no-install-recommends`, `gcc` ships **no libc headers**: the SBCL build dies on `stdio.h: No such file or directory`. `libc6-dev` must be explicit | measured first failure, then fixed |
| F25 | slr, qlot, ocicl and Roswell all work **against 2.6.9**: `slr version`, `qlot-local-ok` (project-local load with `--no-userinit --no-sysinit`), `ocicl-ok`, `ros-ok`, `ocicl version: 2.21.0` reporting `Lisp runtime: SBCL 2.6.9` | measured in the SBCL trial image |
| F26 | qlot 1.8.4 on 2.6.9 prints its version and **exits 255** for `--version` and `help`, while `qlot install` and `qlot exec` exit 0 and work. The exit code is cosmetic; a version test must read the output, never the status | measured: `qlot --version` → `Qlot 1.8.4` + `exit=255`; `qlot install` → `exit=0` |
| F27 | node 26.13.1 runs on Ubuntu 24.04 arm64 only with **`libatomic1`** installed; without it every node/npm call is `error while loading shared libraries: libatomic.so.1` (exit 127) | measured failure, then with `libatomic1` → `node --version` ok |
| F28 | the current upstream harness set works together: **node 26.13.1 · pi 1.6.1 · playwright 1.65.1 · chromium-headless-shell 1255** | measured: `pi --version` → `1.6.0` in the trial (pin becomes 1.6.1), `playwright --version` → `1.65.1`, headless shell downloaded to `chromium_headless_shell-1255` |

## Decisions

**D1 — one general image.** `profiles/default.yaml` + `images/default/Dockerfile`
(`FROM base`) is the box for ordinary work. `sbcl` is deleted (`profiles/sbcl.yaml`,
`images/sbcl/Dockerfile`) rather than kept as a thinner duplicate; a project that
needs something extra gets a new profile documented as the exception, with
`go-postgres` as the worked example. `base` keeps its current shape.

**D2 — the CL stack is five pinned installs, in the shapes F13/F22–F25 measured.**
**SBCL 2.6.9 built from source** (no arm64 binary upstream, F22) with the distro's
2.2.9 as `--xc-host`, then the distro `sbcl` purged so exactly one SBCL exists; slr
built **after** it, from its private context (`install.sh --prefix=/usr/local`, then
`slr version` — `slr` has no `--version` flag); quicklisp at dist **2026-01-01** by
quickstart; qlot **1.8.4** extracted to **`/opt/qlot` and left there** (F14 —
`install.sh` symlinks into it); ocicl **v2.21.0** built from source into
`/root/.local/bin` plus `ocicl setup` (F15); Roswell **v26.10.119** unpacked with
`make install prefix=/usr/local` and its tree removed (F18). Versions are `ARG`s in
the Dockerfile, so a bump is a visible one-line edit.

**D9 — newest upstream release, not whatever apt froze.** The rule the developer
asked for, applied tool by tool with the number that decided it:

| Tool | In the box | Was | Why |
|---|---|---|---|
| SBCL | **2.6.9**, source build | apt 2.2.9 | F22–F23: no arm64 binary; 118 s once, cached after |
| node | **26.13.1** (LTS) | 22.19.0 | F27–F28; needs `libatomic1` |
| pi | **1.6.1** | 1.6.0 | current npm `latest` |
| playwright | **1.65.1** (+ headless shell 1255) | 1.63.0 (1243) | current release |
| jq | **1.8.2** (upstream static `jq-linux-arm64`) | apt 1.7 | two minor versions behind, static binary is one `curl` |
| qlot / ocicl / roswell / quicklisp | 1.8.4 / 2.21.0 / 26.10.119 / dist 2026-01-01 | — | already the current release |
| git | **2.56.1**, built in its own stage of `images/base` | apt 2.43 | folded in on the developer's call: the host's git writes repository extensions (relative worktrees, reftable) that 2.43 cannot read, and the name-list guard that used to refuse them was a workaround for the gap rather than a fix — see D10 |
| python3 · psql | apt 3.12.3 · apt 16.15 | — | left deliberately: a source build of Python buys nothing a project venv cannot, and the psql client is version-compatible with any server |

**D2a — `ENV PATH` includes `/root/.local/bin` and `/root/.roswell/bin`.** `~/.zshenv`
is zsh-only and pi's bash tool is not zsh (F15). Without this the tools exist and are
unreachable, which is the failure mode hardest to diagnose from inside a session.

**D3 — `~/.sbclrc` is written at build, like `~/.zshenv`.** quicklisp setup, the
ocicl runtime probe, and `.qlot` added to `asdf::*default-source-registry-exclusions*`
(F10). Written by the image, never mounted or copied from the host (D9 of `0001`,
criterion 11). ocicl's auto-download is **gated on `ocicl.csv` in the working
directory** (F16, F17): in an ocicl project a missing transitive dependency is
fetched, elsewhere an ASDF miss stays the error the agent should read. Blanket-off
breaks `ocicl install <system>` (F16); blanket-on is the host-side crash the developer
switched off.

**D4 — the toolchain joins the stamp.** ADR 0002 amendment (Appendix A): the stamp
becomes payload sources + harness + browser + a digest of the profile file and every
`images/*/Dockerfile`. Editing a version pin or adding an apt package then rebuilds
by itself; `--rebuild` stays as the manual override, not the required habit. This is
what makes D2 safe — pinned versions that nothing re-checks would otherwise be
silently ignored by a stale image.

**D5 — `pi-slr-service` joins the box package list** (F4), unconditionally for every
agent harness. Its three tools register `exposure: "deferred"` and activation is
contextual (`extensions/activation.ts`: a running `.slr/socket`, a project marker, or
Lisp files), so a non-Lisp box pays one hidden awareness line and nothing else. This
closes the hole where the project's own `slr` skill promises the gate tools and the
box cannot answer. It does **not** widen what the project declares — a project
naming a package the image does not carry still silently loses it, and `up` will not
guess.

**D6 — `.slr/` volume moves to `default`**, unchanged in mechanism and name
(`devbox-<worktree>-slr`), because `slr` is now in every agent-carrying box.

**D6a — `/root/.cache/qlot` becomes a named volume too** (`devbox-<project>-qlot`).
qlot's shared cache is otherwise container-ephemeral while the `.qlot/` that points
into it lives on the host (F20): after `down`/`up` every dependency symlink in a
project dangles and `qlot exec` fails with a message about running `qlot install`.
Per-worktree rather than one global cache volume, so a `down --purge` of one project
cannot empty another's cache and two boxes never write one cache concurrently.

**D7 — the CL toolchain does not install its own SBCL.** No `ros install sbcl`, no
second implementation store under `~/.roswell/impls` shadowing apt's `sbcl`; Roswell
uses the system one. Go stays out of `default` (nothing in ordinary Lisp/web work
uses it); python is `python3` + `pip` + `venv` only, no `uv`/`poetry`.

**D10 — git is the upstream release, and the guard goes with the gap it bridged.**
`GIT_VERSION=2.56.1` is compiled in a build stage of `images/base` (no compiler or
header in the shipping layer) and installed into `/usr/local/bin`; the apt `git` is
gone from the runtime list. `refuse_unknown_extensions` — a hardcoded list refusing
`relativeworktrees`/`refstorage`/`compatobjectformat` by name — is deleted: it existed
because the image's git (2.43) could not read what the host's (2.56) writes, and a
list that refuses by name goes stale the moment either side moves. What replaces it
is the case that made it necessary, as a test: a repository with a relative worktree
comes up in a `base` box and `git status` works there. A host git ahead of
`GIT_VERSION` is the one remaining mismatch, fixed by bumping the pin.

**D8 — pinning beats `latest` at build.** Each `ARG` has a concrete default; no
`curl … | sh` from a moving branch, no apt repo added for ocicl (x86_64 only, F8).

## Acceptance criteria

1. `devbox doctor default <project>` reports ok and prints a stamp; `devbox up
   default <project>` starts a box.
2. Inside that box each of these exits 0: `sbcl --version`, `slr version`,
   `qlot --version`, `ocicl version`, `ros --version`, `python3 --version`, `jq
   --version`, `make --version`, `cc --version`, `psql --version`, `node --version`,
   `rg --version` — each on a **non-login** shell, the shell pi's bash tool gets.
3. `qlot install` in a worktree carrying `qlfile`/`qlfile.lock` succeeds in-box and
   `.qlot/` appears on the host at the same path; no tracked file changes. The load
   it enables is project-local: `qlot exec sbcl --no-userinit --no-sysinit --eval
   '(ql:quickload :alexandria)'` succeeds, and the same call fails once `.qlot/` is
   moved away.
4. Plain `sbcl` evaluates `(ql:quickload :alexandria)` with no `.qlot/` present.
5. In a scratch worktree, `ocicl install str` then `sbcl --eval
   '(asdf:load-system :str)'` both succeed, leaving `ocicl/` + `ocicl.csv` on the host;
   in a directory with no `ocicl.csv` an unresolvable system stays an error rather
   than an auto-download.
6. Roswell runs Lisp: `ros -L sbcl --load f.lisp` prints, and a correctly formed
   `.ros` script installed with `ros install` is executable from `~/.roswell/bin`.
7. slr is unrestricted: an unattended `slr` exec in the box completes without an
   ask, and the permission review log contains no ask for it.
8. `devbox doctor` reports a different stamp after `images/default/Dockerfile` is
   edited, and `up` then rebuilds with no `--rebuild` flag.
9. Dependency state survives the box: after `qlot install`, `devbox down` and `up`
   again, `qlot exec …` still resolves the project's dependencies with no re-install.
10. `devbox up base <scratch>` still carries no `/root/.pi`, no `node`, no `slr`, and
    exposes `git --version` = the pinned upstream release; a repository written with
    `git worktree add --relative-paths` comes up in a `base` box and `git status`
    succeeds inside it (D10).
11. `tests/doctor.test.sh` passes over the new profile set, `tests/worktree.test.sh`
    passes with the refusal case inverted, and `tests/agent-image.test.sh` passes with
    `default` in place of `sbcl`.

## Budget

| File | Change | Lines |
|---|---|---|
| `images/default/Dockerfile` | new: apt set, `ENV PATH`, SBCL source build, slr, quicklisp, qlot, ocicl, roswell, jq, `.sbclrc`, build-time proof — **146 as delivered**: one comment per pin saying why that shape (the estimate assumed bare instructions) | ~120 → 146 |
| `profiles/default.yaml` | new: harness pi, `base` + `slr` contexts, `.slr` and qlot-cache volumes — **40 as delivered**, the extra lines documenting the second volume | ~30 → 40 |
| `images/sbcl/Dockerfile`, `profiles/sbcl.yaml` | deleted | −42 |
| `images/base/Dockerfile` | `libatomic1`; `~/.roswell/bin` on zsh `path`; git 2.56.1 built in its own stage and copied in | ~30 |
| `harnesses/pi.sh` | node 26.13.1, pi 1.6.1, playwright 1.65.1; `pi-slr-service` in the package list | ~6 |
| `bin/devbox` | toolchain digest folded into the stamp, now also covering `harnesses/*.sh`; `refuse_unknown_extensions` deleted with its two call sites | ~12, −13 |
| `tests/doctor.test.sh` | profile names `sbcl` → `default` | ~3 |
| `tests/worktree.test.sh` | the refusal case inverted: a relative worktree must now come up and work in-box | ~10 |
| `tests/agent-image.test.sh` | profile rename + CL-stack and stamp assertions | ~25 |
| `README.md` | profile table, toolchain paragraph, slr prerequisite, layout | ~35 |
| `AGENTS.md` | image size/time and `sbcl`-profile wording | ~8 |
| `docs/decisions/0003-toolchain-in-the-stamp.md` | the Appendix A record | ~40 |
| `docs/plans/0005-default-image.md` | this file | — |

New dependencies: none in the repository (every tool is an image package). Build
network fetches are the four pinned upstream artifacts of D2. Implementation logic
~150 lines; with image doc-comments and banners, ~190.

## Approach

The compose skeleton, the harness seam and the payload machinery do not change.
`default` is the existing `sbcl` chain (`devbox-base` → toolchain layer) with more
apt packages and five pinned installs in one Dockerfile, so the whole toolchain
layer stays one reviewable file and `go-postgres`/`base` are untouched.

Order inside the Dockerfile follows failure cost: apt layer first (cached when only a
version pin moves), then the two binaries that need a compiler (qlot, ocicl), then
the two that are unpacked/installed (roswell, quicklisp), then `.sbclrc`. The
final `RUN` proves the layer in the build itself — every tool in acceptance
criterion 2 is invoked there on a non-login shell, so a broken install fails
`docker build` instead of the first agent session.

## Steps

1. **`images/default/Dockerfile`** — `FROM base`; apt: `sbcl python3 python3-pip
   python3-venv make gcc libc6-dev libssl-dev libpq-dev postgresql-client zip bzip2
   automake texinfo` (`libc6-dev` is not optional under `--no-install-recommends`,
   F24); then, in order:
   - `ARG SBCL_VERSION=2.6.9` → `sbcl-<v>-source.tar.bz2` → `sh make.sh --prefix=/usr/local
     --xc-host='sbcl --dynamic-space-size 4096' && sh install.sh` → `apt-get purge -y
     sbcl` → assert `command -v sbcl` is `/usr/local/bin/sbcl` and `sbcl --version`
     is the pinned one (F23; the purge is a hypothesis until this assertion runs);
   - slr from `--from=slr /` → `install.sh --prefix=/usr/local && slr version` —
     **after** SBCL, because slr compiles its core against the image's SBCL;
   - `/opt/qlot` + `scripts/setup.sh`/`install.sh`, tree kept (F14);
   - ocicl source → `sbcl --load setup.lisp && ocicl setup` (F15);
   - Roswell → `make install prefix=/usr/local`, tree removed (F18);
   - jq 1.8.2 static `jq-linux-arm64`/`jq-linux-amd64` → `/usr/local/bin/jq` (D9);
   - quicklisp at dist **2026-01-01**;
   - `ENV PATH=…` (D2a), `/root/.sbclrc` (D3), then the criterion-2 verification
     `RUN` over a non-login shell.
2. **`profiles/default.yaml`** — copy of today's `sbcl.yaml` with
   `dockerfile: images/default/Dockerfile`; same `additional_contexts`
   (`base: service:devbox-base`, `slr: ${SLR_SRC}`), the same `.slr` volume, plus
   `devbox-qlot:/root/.cache/qlot` (D6a).
2a. **`harnesses/pi.sh`** — `node_version=26.13.1`, `pi_version=1.6.1`,
   `playwright_version=1.65.1` (D9); apt `libatomic1` must already be in the image
   (F27) or node dies with `libatomic.so.1` before pi is installed.
3. **Delete** `images/sbcl/Dockerfile` and `profiles/sbcl.yaml`; `grep -rn sbcl`
   across the tree in the same change and update every live reference (AGENTS.md,
   README, both tests, `docs/plans/completed/0004` stays as history).
4. **`images/base/Dockerfile`** — add `/root/.roswell/bin` to the `path=(...)` line.
5. **`harnesses/pi.sh`** — append
   `/opt/devbox/agent/pi-extensions/packages/pi-slr-service` to `packages`.
6. **`bin/devbox`** — in `prepare_agent_payload`, digest `"$profile_file"`, every
   `images/*/Dockerfile` **and every `harnesses/*.sh`** (`find … -print0 | sort -z |
   xargs -0 cat | shasum`) and add the value as a `toolchain=` line to the stamp
   input; keep the stamp's shape (16 hex chars) so nothing downstream parses
   differently. The harness is in the digest because D9's node/pi/playwright pins
   live there, not only in the image.
7. **Tests** — `tests/doctor.test.sh` clean-profile list; `tests/agent-image.test.sh`
   rename, plus: criterion-2 tools present on a non-login shell, `qlot install` on a
   fixture worktree with the `.qlot`-moved falsifier, `ocicl install str` in an
   ocicl project and the no-`ocicl.csv` control, `ros -L sbcl --load`, an unattended
   `slr` exec with no ask, the qlot-cache survival across `down`/`up`, and the
   stamp-moves-after-a-Dockerfile-edit assertion (both halves: stamp differs, and a
   `doctor` run does not write to the machine's real store — `prepare_agent_payload`
   already takes a scratch root).
8. **Docs** — README profile table and the "the box is deliberately smaller than a
   workstation — no Python, `jq`, `make`" paragraph, which becomes false; the slr
   prerequisite line becomes a `default`-profile prerequisite (every agent box, not
   one language); layout table gains `images/default`. AGENTS.md environment facts:
   replace the 2.03 GB / 1 m 48 s baseline with the new measurement, and the
   `sbcl`-profile sentence.
9. **File ADR 0003** from Appendix A.
10. **Measure and record** — cold `--no-cache` build time and image size for
    `default`; put both in AGENTS.md with the date.

## Live verification (invariants, runnable in this repo)

Everything marked **measured** was run on 2026-11-26 in a scratch image carrying
these exact recipes; the rest are the same assertions ported into the box.

- **Each recipe works before it is written down**: measured — F13–F21, including the
  three that first failed (`qlot` unpacked to `/tmp`, `ocicl` off `PATH`, Roswell
  unpacked with `tar --strip-components`). Every one of those failures happened in the
  trial, not in the plan.
- **The install is reachable from the shell the agent gets**: measured — `ocicl
  version` fails on `/bin/sh` without `ENV PATH`, succeeds with it. The test asserts
  through `bash -c`, never through zsh.
- **The image is what `up` builds**: `devbox doctor default <path>` twice → same
  stamp; edit a comment in `images/default/Dockerfile` → stamp moves and `up`
  rebuilds without `--rebuild`. *Measured*: F11 read from `bin/devbox`; the
  behaviour itself is a hypothesis until step 6 lands.
- **No stale image is reused after a pin bump**: bump `QLOT_VERSION` in a scratch
  copy → `doctor` prints a different stamp. Falsifies a digest that reads only the
  profile file.
- **qlot is project-local**: measured — `qlot exec sbcl --no-userinit --no-sysinit
  --eval '(ql:quickload :alexandria)'` succeeds, and moving `.qlot/` away makes the
  same call fail with "Run 'qlot install'" (F19). The global quicklisp is what would
  otherwise mask a broken project-local dist.
- **ocicl is project-local and its download is gated**: measured — `ocicl install
  str` + `asdf:load-system :str` succeeds with download on and fails with it off
  (F16); the `ocicl.csv` gate gives both behaviours in the right directory (F17).
- **qlot's cache survives the box**: after `down`/`up`, `readlink` on a
  `.qlot/dists/.../software/...` entry still resolves and `qlot exec` works. The
  falsifier is the current state: measured, that symlink points into
  `/root/.cache/qlot` (F20), so without D6a it dangles.
- **slr unrestricted**: run `slr compile <file>` and `slr "(+ 1 1)"` in a box with
  no TTY; assert exit 0 and `grep -c '"decision":"ask"'` is 0 in
  `logs/pi-permission-system-permission-review.jsonl`. Deleting the `enabled:false`
  config as a control must make it ask — that is the assertion that the file is
  load-bearing, not decoration.
- **`base` stays clean**: `ls /root/.pi` and `command -v node sbcl slr` all fail in a
  `base` box.
- **Build is network-pinned**: `grep -c 'quicklisp/2026-01-01'` in the built image's
  quicklisp config equals 1, i.e. the dist that was installed is the pinned one.

## Risks

- **Build time and size grow materially, and the numbers are now measured rather than
  guessed**: the CL stack alone is 442 MB apt + 68 MB SBCL 2.6.9 (source tree +
  core) + 44.4 MB slr + 69.6 MB qlot + 52.8 MB ocicl + 19.4 MB roswell + 3.2 MB
  quicklisp (F21, F23), on top of today's 2.04 GB (`devbox/dev-sbcl:local`, measured).
  Expected: **~2.8 GB** and **~8 min** cold — SBCL 118 s, qlot 56 s, ocicl 46 s, apt
  ~40 s, the rest seconds. Every one of those layers is cached until its own pin
  moves, so the day-to-day `up` pays none of it. Step 10 records the real numbers.
- **SBCL is the only component without a binary distribution for arm64.** The source
  build is the price of "newest"; it is paid once per `SBCL_VERSION` bump and it
  needs `libc6-dev`, `automake`, `texinfo` at build time (F24). On x86-64 the same
  Dockerfile should prefer the published `-x86-64-linux-binary` tarball — the plan
  keeps the source build for both to have one path, and flags the binary as the
  optimisation to take later if the amd64 build time matters.
- **qlot's install is not relocatable** (F14): `/opt/qlot` must survive the build and
  the `.qlot/qlot.conf` of every project names it (`:qlot-source-directory
  "/opt/qlot/"`). Moving or deleting that tree silently breaks every project that
  already ran `qlot install` — it is a durable path, so it gets a comment saying so.
- **Roswell's `ros install` scripts are a second bin dir** (`~/.roswell/bin`). `ENV
  PATH` covers it for the agent; a project that adds its own tooling there inherits
  the same rule.
- **A pinned quicklisp dist ages.** Upstream moves; the pin stays until someone bumps
  `QUICKLISP_DIST`, which is the point (reproducible), and `ql:update-dist` inside a
  session still works for a one-off.
- **Every Dockerfile edit now rebuilds every profile** (D4). Cost accepted: builds
  are cached from the apt layer down and this is exactly the edit that must not be
  reused.
- **`default` becomes a big shared layer**: one broken pin breaks every box. The
  build-time verification `RUN` is what keeps that failure in the build.

## Surfaced, not adopted

- `bin/devbox:28` — `~/quicklisp` and `~/.roswell/impls` stay container-ephemeral. The
  qlot cache was surfaced here and is now adopted (D6a); the global quicklisp dist is
  image content and needs nothing.
- `harnesses/pi.sh` — the box's package list is a fixed set, while projects declare
  their own; a file naming a package the image lacks is silently dropped (F4). A
  `doctor` warning for out-of-tree `.pi/settings.json` package paths is the cheap
  half of a fix. Not in this plan: no project needs it once `pi-slr-service` is in.
- `README.md:105` — "the box is deliberately smaller than a workstation" stops being
  true here; the *reason* it was written (no socket, no credentials, no sibling
  projects) must survive the rewrite, so the paragraph is rewritten around the
  invariant rather than deleted.
- `images/base/Dockerfile` — `~/.zshenv` is the only place `~/.local/bin` reaches
  `PATH`, which is zsh-only (F15). The `ENV PATH` in `default` fixes the box; the base
  image would still be wrong for any future toolchain that installs there.

## Open questions

1. `gcc`/`make`/`libc6-dev`/`libssl-dev` are now in every box because the CL tools
   need them at build. Keeping them at *run* time costs roughly 200–300 MB and buys
   native-module builds (`npm rebuild`, `cffi`). Recommended: keep — an agent that
   cannot compile will discover it mid-session.
2. Retire `go-postgres` as a *profile* too, or keep it as the documented example of
   "custom image after a real need"? Recommended: keep — it is the escape hatch's
   only worked example.
3. ~~git at apt's 2.43~~ — **resolved 2026-11-27**: the developer asked for the bump
   to be folded in. It is D10: git 2.56.1 built in `images/base`, the name-list guard
   deleted, and the relative-worktree case inverted into a passing test.

## Confidence

**98%.** Nothing load-bearing is a hypothesis any more except where the plan says so
(the apt-`sbcl` purge). The whole stack was built and exercised twice on arm64
Ubuntu 24.04 on 2026-11-26: once at the toolchain level (F13–F21) and again on
**SBCL 2.6.9** with slr, qlot, ocicl, Roswell and quicklisp all compiled against it
(F22–F26), plus the harness set at current upstream pins (F27–F28). Each recipe that
failed was corrected from its own output — `tar` with no `-C` target, qlot unpacked
to `/tmp`, ocicl off `PATH`, Roswell's tarball shape, `gcc` without `libc6-dev` under
`--no-install-recommends`, node 26 without `libatomic1` — and each fix was re-run
rather than assumed. The remaining 2% is repo-side integration: the stamp digest,
the `default` profile wiring and the test-suite renames cannot be exercised without
making the change.

## Appendix A — ADR 0003 (draft, filed during implementation)

`docs/decisions/0003-toolchain-in-the-stamp.md`

**Status:** accepted (date of implementation). Amends
`docs/decisions/0002-agent-payload-by-source-content.md`.

### Context

ADR 0002 identifies what a box carries by a content stamp: the two payload sources,
the harness name and the browser mode. Everything else that shapes the image —
`images/*/Dockerfile`, the profile that selects one — is outside it, and consequence
4 states the discipline this creates: *a change to this repo's own Dockerfiles or
harnesses is outside the stamp and needs `--rebuild`*. While the image was one
Ubuntu layer with a harness on top, that was a small, rarely-taken risk.

Plan `0005` puts four third-party toolchains plus a quicklisp dist in the default
image, each pinned by an `ARG` in a Dockerfile: qlot, ocicl, Roswell, the quicklisp
dist. Those pins exist so
the box is reproducible, and a pin that a stale image silently ignores is worse than
no pin — it reads as reproducible and is not. The `--rebuild` habit is exactly the
kind of thing that survives in documentation and dies in practice.

### Decision

The stamp covers the toolchain layer: a digest of the profile file, every
`images/*/Dockerfile` and every `harnesses/*.sh`, alongside the payload sources, the
harness and the browser mode. The harness scripts are in it because the version pins
that matter — node, pi, playwright — live there, not in the image. `up` therefore rebuilds whenever the thing that builds the image changes, and
`--rebuild` remains available as a manual override rather than a required habit.

### Consequences

- A version bump, an added apt package or a changed install recipe is a one-line
  edit that rebuilds itself. The image cannot claim a stamp its content does not
  have.
- Editing any `images/*/Dockerfile` now rebuilds every profile that consumes it, not
  only the one being used. Builds are cached from the changed layer down, so the
  cost is the changed layer's own work.
- The stamp string gains one more term and keeps its shape (16 hex chars), so
  `devbox doctor`, the image label and the terminal-artifact citation (0004
  criterion 8/9) are unchanged in form.
- The plan `0005` build-time verification `RUN` — every tool of acceptance criterion
  2 invoked at build — is what makes a broken pin a build failure instead of a
  session failure. It is not optional polish: with the toolchain in the stamp, a
  broken pin means every box rebuilds into the same breakage.
- ADR 0002's accepted cost ("2.03 GB, ~2 min cold at the time of writing") is
  restated with `0005`'s measurement, since that record's whole point is that the
  cost is stated rather than discovered.

## Review log

(appended during review)

### 2026-11-27 — implemented, measured, verified

Delivered as specified: `images/default/Dockerfile` + `profiles/default.yaml` (SBCL
2.6.9 from source, slr, qlot, quicklisp, ocicl, Roswell, jq 1.8.2, python3, psql
client, make/gcc; `ENV PATH`; `.sbclrc`; `.slr` and `/root/.cache/qlot` volumes),
`sbcl` profile retired, `pi-slr-service` added to the box's package list, the
harness moved to node 26.13.1 / pi 1.6.1 / playwright 1.65.1, `libatomic1` added to
`images/base`, and the stamp extended to the profile, `images/*/Dockerfile` and
`harnesses/*.sh` (ADR 0003 filed).

**Measured on delivery:** `devbox/dev-default:local` is **2.89 GB**, build steps
total **563 s** (SBCL 118 s, qlot 56 s, ocicl 46 s); `devbox doctor default` ok;
`tests/doctor.test.sh` 26 ok / 0 failed; `tests/agent-image.test.sh` **105 ok / 0
failed**, including the new toolchain section. In a real box on
`devconsulting.pl`: `SBCL 2.6.9` at `/usr/local/bin/sbcl` (single SBCL), `slr
unknown 2026-11-27`, `Qlot 1.8.4`, `ocicl 2.21.0`, `roswell 26.10.119`,
`jq-1.8.2`, `node v26.13.1`, `playwright 1.65.1`, `pi 1.6.1`, `slr => 42` with
`status alive`.

**Two plan corrections found while implementing, both from the tool's own output:**

1. `(quicklisp-quickstart:install)` installs the *current* dist itself, so the
   follow-up `ql-dist:install-dist` of the pinned one fails with "A dist named
   QUICKLISP is already installed." The pin belongs in the install call:
   `:dist-url "…/quicklisp/${QUICKLISP_DIST}/distinfo.txt"`, then the build
   asserts `(ql-dist:version (ql-dist:find-dist "quicklisp"))` equals it.
2. The first version of the new test block aborted the suite at 61 checks with exit
   255: the `boxrun` helper propagated `qlot --version`'s status under `set -e`. It
   now swallows the status and the plan's F26 quirk is commented at the helper — the
   measurement recorded in the plan is what diagnosed it.

**Not run:** `tests/credentials.test.sh` and `tests/work.test.sh` (both renamed to
the `default` profile, both need a live model turn and a fresh ~10 min build each).
Neither covers a criterion this plan changed beyond the profile name.

**Open items resolved by the developer:** git folded in (D10, see the entry below);
`gcc`/`libc6-dev`/`libssl-dev` stay at run time — a sandbox that can compile its own
dependencies is the more useful one.

### 2026-11-27 — git folded in (D10), and two image bugs the fold-in exposed

The developer asked for the git bump to be part of this plan, so `images/base` now
builds **git 2.56.1** in its own stage and the name-list refusal guard is gone
(D10). Three things only the build could teach:

1. **git 2.56 needs four headers and a Rust switch.** `openssl/ssl.h`, `expat.h`,
   `zlib.h` and `libcurl` are all required at build time, and the default build tries
   to compile a Rust component (`cargo` missing → `Error 127`). The working recipe is
   `make … NO_TCLTK=1 NO_GETTEXT=1 NO_PERL=1 NO_PYTHON=1 NO_RUST=1 INSTALL_SYMLINKS=1
   prefix=/usr/local all install` — one invocation, because `install` re-triggers
   `all` and would otherwise build Rust.
2. **`INSTALL_SYMLINKS=1` is not cosmetic.** git's default install hardlinks ~200
   copies of itself into `libexec/git-core`; `COPY --from` stores every hardlink as a
   full copy, so the image grew **131 MB** that way (3.72 GB before, 3.02 GB after).
3. **A `none` box was never stamped.** `up` only computed a stamp when the harness was
   an agent, so `base` reused an image built before the git change and the box still
   answered `git version 2.43`. ADR 0003's rule ("the toolchain is a build input") now
   applies to every profile: `toolchain_fingerprint` is its own function and a `none`
   box's stamp is `none` + that digest.

**Re-verified after the fold-in:** `tests/doctor.test.sh` 26 ok / 0 failed;
`tests/worktree.test.sh` **46 ok / 0 failed**, including the inverted case — a
repository written with `git worktree add --relative-paths` now comes up in a `base`
box and `git status` succeeds there; `tests/agent-image.test.sh` 105 ok / 0 failed
(run before the symlink change; the final git re-verify is in-box — version, commit,
relative worktree, https clone). Image: **3.02 GB**, **718 s** of build steps.

**Surfaced:** `devconsulting.pl` tracks five `.slr/` files, and the `.slr` volume hides
them, so `git status` in-box shows them as deleted. Pre-existing (the volume was
already in the `sbcl` profile); it is a project-side decision — untrack `.slr/` or
exclude it.

### 2026-11-27 — retro amendment (post sign-off)

The session-end retro added six comment lines to `images/default/Dockerfile` (146 → 152)
recording *why* the compiler and dev headers stay in the shipped layer — the developer's
answer to open question 1, previously only in this log, was worth nothing to someone
editing the apt line and trimming for size. No behaviour change; the file's budget row
above keeps its original wording as history.

### 2026-11-27 — follow-up: the slr source's provenance, and the two unrun suites

The retro's last question ("which projects still need work?") turned up a **devbox** gap of
its own: `~/.cache/devbox/slr-src` was populated on 2026-09-26 and nothing refreshes or
reports it, so every `default` box was shipping a ten-week-old slr — visible only as
`slr version` saying `unknown`, because that snapshot predated the fix that names a
git-metadata-free tree instead. Now `doctor` reports the source (a git checkout's commit
when `SLR_SRC` points at one, otherwise the snapshot's age, or its absence) and `up` warns
once it is older than 30 days; README and AGENTS carry the refresh command and the fact
that nothing does it for you. `tests/doctor.test.sh` pins the absent case (28 ok).

**Suites not run at delivery now are:** `tests/credentials.test.sh` 23 passed / 0 failed
(live token, real box), `tests/work.test.sh` 7 passed / 0 failed (a detached workflow run
through the proxy).
