# devbox — agent orientation

Container runtime on macOS: a disposable dev environment scoped to **one** project
directory, from a canonical config the agent cannot write. Enabling condition for a
separate orchestrator; not the product.

**Spec:** `docs/plans/completed/0001-devbox-runtime.md` (delivered, signed off 2026-09-26;
its Review log holds three rounds) and `docs/plans/completed/0004-agent-workstation.md`
(delivered, signed off 2026-11-14; the agent payload, its stamp and the rebuild
rule) — binding, and what review checks against. Context only, do not start:
`docs/plans/completed/0002-devbox-orchestrator.md`, `docs/plans/backlog.md`.

## Why it exists

Two incidents on this machine: an agent modified host **global** state badly enough that the
environment had to be rebuilt, and an agent deleted a **production AWS stack**. Both are made
structurally impossible here, not prompt-gated — see `docs/decisions/0001-sandbox-trust-posture.md`.

## Invariants — violating one re-opens an incident class

- **I1** The only host paths mounted into a container are the worktree, its gitdir and the
  gitdir's hooks (read-only), each mounted at its own absolute host path — never a
  `/workspace` alias.
- **I2** Never mount `/var/run/docker.sock` — full host escape.
- **I3** No `privileged`, `cap_add`, `devices`, `pid/ipc/network_mode: host`.
- **I4** Never mount or export `~/.aws`, `~/.ssh`, `~/.config/gh`, `~/.docker`,
  `~/.npmrc`, `~/.pi`.
- **I5** No credential that reaches cloud infrastructure is present in the box. A model
  credential is host-resident behind a loopback proxy; what the box holds is a
  single-purpose token the provider rejects. See `docs/decisions/0001` (2026-11-16).
- **I6** Every host-trusted config resolves from this repo, never from a mounted
  workspace.

If a step seems to need an exception, **stop and ask** — never "temporarily to test".

## Working discipline

- **Gate:** not done until the criterion is verified **by running it**; never claim
  `DONE`/passing/green before the command passed.
- **Budget:** the file list and each file's line budget are binding — write to the budget
  and `wc -l` right after the file, trim comments before content, and amend the row rather
  than growing silently. Exceeding either needs approval first.
- **Builds:** a recipe earns its place in a plan or a profile only after it built once:
  keep the candidate `RUN` lines in a throwaway `.scratch/` Dockerfile, build, then copy in
  what passed. Documented flags are not measured flags — plan 0005 shipped four wrong
  recipes written from docs, and four more surfaced during implementation.
- **Comments:** `images/*` and `harnesses/*` carry decision comments by design — D-numbers,
  ADR references, the measured failure that motivated a flag. They are budgeted content
  here, not noise to trim.
- **Records:** live text follows a rename or move (`grep -rn` the old name in the same
  commit) while amendments keep their original wording as history. A "verified" claim
  names the states tested — running/stopped/removed, clean/dirty — not just the happy path.
- **Verification:** serialize commands that mutate or count the same containers, volumes or
  images; a surprising count is measurement interference until proven otherwise. Feed SQL and
  heredocs over stdin (`printf … | docker exec -i … psql -f -`), never nested `sh -c` quoting
  — empty output ⇒ suspect the harness before the code.
- **Long runs:** a suite takes minutes, not seconds (agent-image ~20). Run it in the
  foreground with an explicit long timeout and `> /tmp/<name>.log`, then read the summary —
  a `nohup`'d suite dies with the call that started it, and a truncated log reads like a
  pass that never happened.
- **Docs:** do not edit architecture or conventions docs — propose the change instead.

## Host hygiene

Never write to host-sensitive paths (`~/.zshrc`, `~/.config`, `~/.pi`, `/opt/homebrew`);
read-only checksums are permitted. Scratch projects live under `$HOME` — colima shares
only `~` and `/tmp/colima`, so `/tmp` and `/Volumes` binds fail. Never aim a write
redirection at a shared host path; if one could have been written, verify it wasn't.
`rm -rf *` is denied by the host permission system — clean up with `find … -delete`.

## Environment facts (verified) — do not re-derive

- colima 0.10.3 / lima 2.2.0; Docker server 28.4.0; socket `~/.colima/default/docker.sock`;
  `$DOCKER_HOST` points at the legacy path, so `bin/devbox` resolves the socket itself.
- No host path is visible outside a container's own mounts; a nested read-only `.git/hooks`
  mount yields EROFS on write.
- Docker CLI plugins are **not** on the CLI's search path (buildx/compose live in
  `/opt/homebrew/lib/docker/cli-plugins`; `bin/devbox` links them via `DOCKER_CONFIG`).
  Without buildx, `docker build` silently uses the legacy builder, which parses heredocs and
  writes **empty** files — an empty in-image file means the wrong builder, not a wrong
  Dockerfile.
- A hand-run build needs the two exports `bin/devbox` sets for itself:
  `DOCKER_HOST=unix://$HOME/.colima/default/docker.sock` and
  `DOCKER_CONFIG=$HOME/.local/state/devbox/docker` — the second is what puts buildx on
  the CLI's path, and picking a `DOCKER_CONFIG` from the air builds with the legacy builder.
- `slr`'s source is private while this repo is public, so `images/default` takes it as a
  build context from `~/.cache/devbox/slr-src` (`SLR_SRC`, defaulted in `bin/devbox`).
  Nothing refreshes it and `git archive` carries no `.git`, so the tree cannot name its
  commit: `doctor` reports a checkout or the snapshot's age and `up` warns past 30 days
  (found 2026-11-27 — ten weeks stale, and the box's `slr version` said `unknown` because
  the snapshot predated the fix for exactly that).
- `slr` runs in-container against **SBCL 2.6.9 built from source** (`./install.sh
  --prefix=/usr/local`); SBCL publishes no arm64 binary, so the image bootstraps 2.6.9
  with the distribution's 2.2.9 and purges it afterwards. virtiofs makes
  listing `.slr/` error `EINVAL` on the socket node, the host cannot reach the container's
  listener, and host-side and container `slr` on one project interfere via the shared
  `.slr/` markers. `.slr/` is a volume under the worktree's own path, named per worktree —
  and a project that *tracks* `.slr/` files shows them deleted in-box, because the volume
  hides them (devconsulting.pl tracks five). Untrack them; the volume is not going away.
- A worktree's `.git` is a file naming an absolute gitdir, and `<gitdir>/gitdir` points
  back absolutely; mounting only the worktree gives `fatal: not a git repository`. The
  box therefore mounts the worktree and the repository's gitdir at those same host paths.
- The agent payload is built from two host checkouts (`PIEXT_REPO`, `SKILLSET_REPO`) by
  git's include rule, `git ls-files --cached --others --exclude-standard`, and identified
  by a stamp — per source, commit plus a digest of that file set — written to the image
  label `devbox.agent.stamp` (and a `/opt/devbox/agent/SOURCES` record the CLI does not
  read back). `up` materialises into `~/.local/state/devbox/contexts/<name>.<digest>`, one
  directory per content digest so a concurrent run cannot rewrite what a build is reading;
  `doctor` materialises into a throwaway root instead. The stamp also covers the harness name, the browser mode
  and a digest of the toolchain layer — the profile, every `images/*/Dockerfile` and
  every `harnesses/*.sh` — so a version pin, an apt package or
  `DEVBOX_BROWSER=full` rebuilds (ADR 0003). `up` rebuilds exactly when it moves;
  `--rebuild` is the override for a build that must not be trusted.
- pi-extensions installs with `npm install`, never `npm ci`: an untracked workspace
  member added to the tree (ordinary dirty work, which D2 exists to ship) makes
  `npm ci` refuse it. skillset is a single package and still uses `npm ci`.
- The `default` image is **3.02 GB** with a **718 s** build-step total (measured
  2026-11-27, harness + toolchain from a cold cache): SBCL's source build is 118 s,
  git's 85 s, qlot 56 s and ocicl 46 s; the CL stack adds ~630 MB (apt 442, SBCL 68,
  slr 44, qlot 70, ocicl 53, Roswell 19, quicklisp 3) and git ~70 MB — it must be
  installed with `INSTALL_SYMLINKS=1`, since git's default hardlinks become full
  copies under `COPY --from` (131 MB measured). Every layer is cached
  until its own pin moves, and the pins are in the stamp (ADR 0003), so a routine
  `up` pays none of it. The browser is Playwright's `chromium-headless-shell`
  only, pinned at `/opt/devbox/browser/headless_shell` and exported to the container
  as `PI_PLAYWRIGHT_EXECUTABLE`; `DEVBOX_BROWSER=full` adds full chromium for headed
  work and is part of the stamp, so it rebuilds. `skillset sync` has no target filter, so the box
  also gets its claude-code and opencode artifacts under `/root` — noise inside the
  image, never a host write.
- Container git is **the upstream release, built from source** (`GIT_VERSION` in
  `images/base/Dockerfile`, 2.56.1 as of 2026-11-27, compiled in its own stage so no
  compiler or header reaches the shipping layer). It replaced the distribution's 2.43,
  which could not read `extensions.relativeworktrees` (written by `git worktree add
  --relative-paths`) or the reftable backend; the name-list guard that refused such
  repositories is gone with the gap it bridged — a host git ahead of `GIT_VERSION` is
  the one remaining mismatch, and bumping the pin is the fix. `up` appends `.devbox/` to
  `<gitdir>/info/exclude`, keeping the worktree home out of status.
