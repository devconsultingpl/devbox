# devbox

A disposable development environment on macOS, scoped to exactly **one**
repository checkout or worktree — that tree and its gitdir, nothing else — and
started from a canonical config the agent cannot write.

`devbox up <profile> <path>` starts a container whose only host paths are that
tree, its gitdir and the gitdir's hooks (read-only). Inside it an agentic harness
(`pi`) has full permissions, a toolchain, and nothing else: no host shell config,
no credentials, no sibling projects, no Docker socket. `devbox down` throws it
away.

## Why it exists

Two incidents on this machine: an agent deleted a production AWS stack, and an
agent damaged host global state badly enough that the environment had to be
rebuilt. Both were supposedly gated by a permission extension that prompted on bash
patterns — and both happened anyway. devbox makes those failure modes structurally
absent instead of prompt-gated; the reasoning is in
[`docs/decisions/0001-sandbox-trust-posture.md`](docs/decisions/0001-sandbox-trust-posture.md).

## Invariants

Violating any of these re-opens an incident class, so they are checked rather than
remembered.

- **I1** — the only host paths mounted into a container are the worktree, its
  gitdir and the gitdir's hooks (read-only), each at its own absolute host path
  (`docs/decisions/0001-sandbox-trust-posture.md`, amendment).
- **I2** — never `/var/run/docker.sock`: a socket mount is a full host escape.
- **I3** — no `privileged`, `cap_add`, `devices`, `pid`/`ipc`/`network_mode: host`.
- **I4** — never `~/.aws`, `~/.ssh`, `~/.config/gh`, `~/.docker`, `~/.npmrc`,
  `~/.pi`.
- **I5** — no credential that reaches cloud infrastructure is present in the box; the
  model credential is host-resident behind a loopback proxy, and the box holds only a
  single-purpose token the provider rejects (amendment).
- **I6** — every host-trusted config resolves from this repo, never from a mounted
  workspace.

## Usage

```console
$ devbox up default ~/source/priv/myapp      # build if needed, start detached
$ devbox up --rebuild default ~/source/priv/myapp   # force the build after editing this repo
$ devbox shell default ~/source/priv/myapp   # shell into the box
$ devbox doctor default ~/source/priv/myapp  # validate the effective config
$ devbox down default ~/source/priv/myapp    # stop, remove, drop slr's volume
$ devbox down --purge default ~/source/priv/myapp   # also drop service data

$ devbox policy review-only ~/source/priv/myapp   # no commits inside; propose instead
$ devbox policy --list
```

`<path>` is a repository root or a git worktree root. There is no `/workspace`:
the working directory is the tree's own host path.

Nothing installs `devbox`; a symlink on `PATH` is enough, and the CLI resolves it to
the checkout before it reads anything else (`tests/cli.test.sh` holds that):

```console
$ ln -s ~/source/priv/devbox/bin/devbox ~/bin/devbox
```

Profiles live in `profiles/`:

| Profile | Toolchain | Agent |
|---|---|---|
| `default` | SBCL + slr, qlot, quicklisp, ocicl, Roswell, python3, jq, make/gcc, psql client | pi, the `@joozik/*` packages, skillset, browser |
| `base` | bare Ubuntu shell (git, zsh, rg, tmux, curl, wget, …) | none |
| `go-postgres` | Go + a postgres 17 service | the same agent |

`default` is the box for ordinary work: one image with what you reach for without
thinking, so a project-specific layer is the exception rather than the starting
point. Every tool in it is a **current upstream release pinned by `ARG`**, not
whatever the Ubuntu freeze left behind — SBCL is built from source (upstream ships
no arm64 binary) rather than accepting the distribution's 2.2.9, `jq` is the
upstream static binary rather than 1.7, and the harness carries the current node LTS
with its matching pi and playwright.

The toolchain layer is `images/<name>/Dockerfile`, built `FROM base`; the **agent
arrives with the harness**, not with the toolchain, which is why `base` is a bare
shell and the others carry the full payload. A profile is a compose override
merged onto `compose/devbox.compose.yaml`, and its harness is chosen with
`ARG HARNESS` at the base layer.

**When a project needs more** (a language runtime, a database, a service), add a
profile: `images/<name>/Dockerfile` with `FROM base`, and `profiles/<name>.yaml`
with `HARNESS: pi` when the box should also carry the agent. `go-postgres` is the
worked example. Reaching for that is a decision made after a real gap shows up in a
session, not a default.

A project with no repository gets one initialised; a path *inside* another
repository is refused rather than nested.

## Working in a box

`devbox shell <profile> <path>` drops you into the box. `pi` is on `PATH` there
with the skills, agents and browser tools already installed, and the box carries no
credential (I5): authenticate in the session (`/login`) or give pi its own environment
for that run only, never bake a key into the image. The durable route for an unattended
box — a host-resident credential and a proxy, so the box never holds one — is
[Model credentials](#model-credentials-the-keychain) below.

```console
$ devbox up default ~/source/priv/myapp      # shell needs a running box
$ devbox shell default ~/source/priv/myapp
box$ pi                      # then /login, or: API key in pi's env for this run only
```

Nothing else is needed to *use* the box interactively: plan, implement, test and
review there exactly as on the host, answering the agent's questions in the TUI.
Everything a session writes — a plan, code, a commit — lands on the mounted worktree
at its own host path, so the host sees it immediately and `devbox down` cannot take
it with it. `devbox policy review-only <path>` is the "propose, do not commit"
variant.

Two things to know before you rely on it. A session sees the payload **as built**:
edits to your `pi-extensions`/`skillset` checkouts reach the box at the next `up`
(which rebuilds itself when their content changed), never mid-session. And the box
is fenced, not minimal: it carries a working toolchain, and what it does *not* have
is by boundary rather than by size — no Docker socket (I2), no host credentials
(I4, I5), no sibling projects on disk (I1). *This* repo's own test suite still runs
on the host, because it drives the container runtime that the box deliberately does
not have.

## The agent payload

A profile whose harness is an agent (`default`, `go-postgres`) builds that agent from
**your checkouts**, never from whatever npm published: `PIEXT_REPO` (default
`~/source/priv/pi-extensions`) and `SKILLSET_REPO` (default
`~/source/priv/skillset`). `up` copies each into a build context under
`$XDG_STATE_HOME/devbox/contexts/<name>.<digest>/` (the state directory defaults to
`~/.local/state`) by git's own include rule —
`git ls-files --cached --others --exclude-standard`, working-tree content — so
unreleased and uncommitted work ships while `node_modules`, `.env` and anything
else git ignores never enters the image. A credential-shaped filename (`.env*`,
`*.npmrc`, `*.pem`, `*.key`, `*.p12`, `id_rsa*`, …) refuses the build outright, and
so does a file whose *content* looks like a secret (an AWS key, a private-key
block, a GitHub token) — reported by filename, never by value, because the image
layer is shared by every box built from the profile.

The result is identified by a **stamp**: per source, its commit plus a digest of
the materialised file set, plus the build inputs the sources do not describe — the
profile, every `images/*/Dockerfile`, every `harnesses/*.sh`, and the browser mode —
so a version pin, an added apt package or `DEVBOX_BROWSER=full` rebuilds instead of
reusing a stale image. `up` builds when the image's stamp
(`devbox.agent.stamp`) differs from the current one and reuses the image
otherwise, so a dirty edit, a new untracked file and a deletion each rebuild,
while an ignored file never does. `devbox doctor` prints the stamp it would
build, and the image keeps a `/opt/devbox/agent/SOURCES` record beside the label.
Editing this repo's own Dockerfiles or harness scripts moves the stamp like any
other build input, so `--rebuild` is an override for a build that must not be
trusted, not a habit the stamp depends on (ADR `0003`).

Inside the box the payload lands under `/opt/devbox/agent/`: eleven `@joozik/*`
workspace packages as local paths — flow, flow-workflow and flow's six sibling
extensions, plus pi-subagents, pi-playwright and pi-permission-system (pi loads
their TypeScript sources; nothing is fetched from a registry) — skillset's skills,
agents and prompts installed by `skillset sync`, and Playwright's headless
chromium shell pinned at `/opt/devbox/browser/headless_shell` and exported as
`PI_PLAYWRIGHT_EXECUTABLE` in the container's environment. `DEVBOX_BROWSER=full`
adds full chromium for headed work (+~0.6 GB); it is part of the stamp, so
switching rebuilds. Permissions are **allow-all with `yoloMode` on**
(`/root/.pi/agent/extensions/pi-permission-system/config.json`): a dialog in an unattended
run is a stall, and yolo mode now covers **every** ask source — rule-based asks, the wrapper
sentinels a bash command synthesizes (`find -exec`, `xargs`, `sh -c` →
`<indirection-bash-wrapper>`; `bash -c`/`eval` → `<opaque-bash-wrapper>`), an unparseable
command, `external_directory`, and subagent approval forwarding — while `deny` still
denies. Every auto-approval is written to
`logs/pi-permission-system-permission-review.jsonl` with its surface, command, matched
pattern and reason, so removing the dialog does not remove the record. slr ships its own
policy library (`enabled: true`, every surface `ask`); the image seeds it
`{"enabled": false}`. All thirteen `browser_*` tools are active from the first turn.

**Adding a tool** is a source change: a package goes into `settings.json` and a
setting beside it, both in `harnesses/pi.sh`, and the next `up` carries it.
**Adding a harness** (another agent) is one new `harnesses/<name>.sh` consuming
the same `/opt/devbox/payload`, selected by `HARNESS` in the profile;
`harnesses/none.sh` stays bare, so `base` carries no agent at all.

## Model credentials (the Keychain)

An agent needs a model credential, and it never enters the box: the agent there runs as
root with allow-all permissions, so anything inside the container — an environment
variable, a tmpfs file, a mount, an image layer — is readable by the very process it is
meant to be kept from. So the credential lives in the macOS **login Keychain**, and a
host-side proxy (plan `0002`) reads it once at start and gives the box a host-gateway
URL plus a throwaway token the provider rejects. That proxy is
`bin/devbox-model-proxy`: `devbox up` starts it, and no box authenticates with `/login`.

| Keychain item (`-s`) | Account (`-a`) | Provider |
|---|---|---|
| `devbox-openrouter` | `devbox` | OpenRouter |
| `devbox-deepseek` | `devbox` | DeepSeek |

### On a new machine

Run these **in your own terminal**, not through an agent session. `-w` comes last and
takes no value, which is what makes `security` prompt: the secret then lands in neither
shell history nor `ps` nor a transcript.

```console
$ security add-generic-password -s devbox-openrouter -a devbox -w
password data for new item:            # paste the key
retype password for new item:          # and again
$ security add-generic-password -s devbox-deepseek -a devbox -w

$ security find-generic-password -s devbox-openrouter -a devbox >/dev/null && echo present
present
```

The first read by the proxy raises *“security wants to access key `devbox-openrouter`”*
— click **Always Allow**, once per item. To pre-authorise instead (no prompt ever, and
no alert when something else reads it):

```console
$ security add-generic-password -U -T /usr/bin/security -s devbox-openrouter -a devbox -w
```

### Rotate, and remove

```console
$ security add-generic-password -U -s devbox-openrouter -a devbox -w   # replace in place
$ security delete-generic-password -s devbox-openrouter -a devbox      # remove
```

Rotate when a key has ever been typed as a command argument, written into a file or a
dotfile export, pasted into a session, or when a machine changes hands. **Rotate at the
provider first, then update the Keychain item** — updating first leaves a live stale key
behind. After rotating, the running proxy holds the old value until it restarts, so
`devbox down`/`up` (or a proxy restart) is part of the rotation.

### Never

- `… -w "<key>"`, or the legacy `-p "<key>"`: the value lands in shell history and
  briefly in `ps`. `-A` (“any application, no warning”) makes that mistake permanent.
- A `.env`, a dotfile export, a repo file, an image layer. `harnesses/lib/agent-payload.sh`
  refuses a credential-shaped filename at build time — a backstop, not the plan.
- Reading the item with `-w` “to check it”: that prints the key. `>/dev/null && echo
  present` is the check.
- A model key with no **spend cap**. Give each one a limit (OpenRouter per-key credit,
  DeepSeek balance) so a leak costs a bounded amount and rotation stays cheap.

The login Keychain is locked until you log in, so `up` must refuse to proceed without a
readable item rather than start a box that cannot think.

### The proxy and the box token

- `devbox up` starts `bin/devbox-model-proxy` on `127.0.0.1:8999` if it is not already
  listening, and mints one token per box under
  `~/.local/state/devbox/model-proxy/tokens/<compose project>`. One proxy serves every
  box; that file name is what attributes a request to a project.
- It binds loopback only. The box reaches it as `host.lima.internal:8999`, which colima
  forwards; nothing on the LAN can.
- The box's `/root/.pi/agent/models.json` points `openrouter` and `deepseek` at
  `http://host.lima.internal:8999/<provider>` with `apiKey: "$DEVBOX_MODEL_TOKEN"`. A
  provider-level `baseUrl`/`apiKey` keeps each built-in model catalog and changes only
  the endpoint and the credential.
- **Which model, and on whose budget.** A session starts on `deepseek-flash`
  (`defaultProvider`/`defaultModel` in the harness's `settings.json`) instead of pi's
  automatic pick, and everything downstream inherits it: flow resolves a stage with no
  routing entry to `undefined` and runs it on the session's model, and the agent
  definitions name no model. Both ids are the ones `pi-ai` ships at the pinned
  `pi_version`; a bump moves the catalogue and can retire an id, which the stamp turns
  into a rebuild rather than a silent no-op (measured 2026-12-08: both answer 200
  through the proxy).
- **Routing is copied, never second-guessed.** `up`, `shell`, `work` and `attach` copy
  `~/.config/flow/models.json` (`FLOW_MODELS_FILE` overrides the path) into the box, so
  the model choices you accepted with `/flow-models` are the ones `wf deliver` uses.
  Copied rather than baked on purpose — a host file digested into the stamp would
  rebuild an image for a 200-byte edit. The box's own `/root/.config/flow/models.json`
  is seeded `{}`: with no host file every stage runs on the session model, and an empty
  seed means there is no second copy of the policy to drift from the one you keep. A
  path that is a link into a checkout works (one copy, one statement of intent); a link
  whose target is gone, and a file that is not valid JSON, are both refused — flow
  degrades bad JSON to *no overrides at all*, and a dangling link would leave the box on
  a stale copy. `jq` is therefore needed by `up` as well as `doctor` when the file
  exists.
- `devbox down` deletes that one token file, so the token dies with the box while the
  proxy and the Keychain item stand. `bin/devbox-model-proxy stop` stops the listener;
  `up` starts it again.
- **Proxy down** → the box fails as a transport error naming the gateway, never as a
  provider 401. `doctor` reports it rather than letting `up` imply a box that can think.
- Verify without printing anything: `bin/devbox-model-proxy verify <box>` prints `clean`
  per provider. It reads the Keychain in its own memory and pipes the key to `grep -f -`,
  so the value never reaches a shell argument or a transcript.
- A box's `models.json` and `docker inspect` show the **token**, never a provider key.
  `tests/credentials.test.sh` asserts exactly that, and that the provider itself answers
  `401` for the token.

> **Filed:** the rule behind this section is amendment 2026-11-16 of
> `docs/decisions/0001-sandbox-trust-posture.md`, and `AGENTS.md`'s I5 carries the restated
> form — no credential that reaches cloud infrastructure is present in the box; the model
> credential is host-resident behind a loopback proxy, and what the box holds is a
> single-purpose token the provider rejects.

## The walk-away loop

A brief in, a review-ready artifact out, nobody watching:

```console
$ devbox work default ~/source/priv/myapp docs/plans/0007-thing.md   # up, then run it detached
$ devbox watch ~/source/priv/myapp                                # notify, then exit
# …walk away…
$ devbox attach default ~/source/priv/myapp                          # look in whenever you like
```

`work` brings the box up, starts an interactive `pi` in a detached tmux session, waits for
its prompt and submits `/wf <workflow> <brief>` (`DEVBOX_WORKFLOW`, default `deliver`). No
keypress is needed after that: the box raises no permission dialog by design.

**The one artifact.** A run ends by writing exactly one of these at the project root:

| Artifact | Means | What you do |
|---|---|---|
| `READY-FOR-REVIEW.md` | every task reached `done`, the lenses are clean | review the diff, then commit on the host |
| `BLOCKED.md` | at least one task hit its round cap, or a lens found blockers | read the blocked task's last verdict — it names what could not be satisfied — fix the brief, then re-run |

Never both, never neither; `devbox watch` fires on either and stays silent for everything
else.

**Inspect and resume.** Every run leaves `.flow/workflows/runs/<run-id>.jsonl` plus a
session directory per stage under `runs/<run-id>/sessions/`, and the task lane keeps
`.flow/tasks/task-<n>.json` and `.flow/artifacts/verdicts/`. Re-enter a finished run with
`/wf @<run-id>` inside the box (`devbox attach` first): a run that stopped on a transient
failure resumes from the stage it reached, and a `BLOCKED.md` run resumes the tasks that are
not yet `done`.

**When a task cannot be satisfied**, `BLOCKED.md` is the correct outcome, not a bug: the
supervisor stops that task at its round cap and spends no other task's rounds. Fix the
criterion (or the code), then re-run; nothing retries forever.

## `devbox doctor`

`doctor` resolves the effective config through compose and refuses any that breaks
the invariants above: a bind mount outside the worktree/gitdir allow-list, a
hooks mount that is writable or missing, a Docker socket, `privileged`, added
capabilities, host namespaces, a top-level volume that is really a host path, or
canonical config that resolves inside the worktree. Docker-managed `type=volume`
mounts are storage rather than host paths, so they
pass. It exits non-zero naming every violation; `tests/doctor.test.sh` runs one
violating config per invariant alongside the clean profiles.

## Worktrees

```console
$ git -C ~/source/priv/myapp worktree add .devbox/wt/feat-a -b feat-a
$ devbox up default ~/source/priv/myapp/.devbox/wt/feat-a
$ devbox up base ~/source/priv/myapp/.devbox/wt/feat-b   # same repo, at the same time
```

Each worktree gets its own container, compose project and slr volume, so several
features proceed in parallel on one repository. A worktree's `.git` is a file
whose pointer, and the gitdir's backlink, are absolute host paths — so the box
mounts the worktree *and* the repository's gitdir at those same host paths and no
metadata is rewritten. `up` appends `.devbox/` to the gitdir's `info/exclude` when the tree
hosts the worktree home, so it never appears as untracked; other repositories are
left untouched.

One limit. A subdirectory of a worktree is refused — point devbox at the worktree
root. A repository written by a *newer* git than the image's is not: the image
builds the current upstream git (2.56.1) rather than the distribution's, so
`git worktree add --relative-paths` and the reftable backend are readable from the
first command. Raising `GIT_VERSION` in `images/base/Dockerfile` is how the box
follows a host that has moved ahead.

## Commit policy

`devbox policy review-only <path>` mounts the container's gitdir read-only: the
agent reads history and runs `git status`, but cannot stage or commit, and writes
`COMMIT_PROPOSAL.md` at the worktree root instead. You review it in the host
checkout and commit there. `devbox policy commits-allowed <path>` restores
committing; `devbox policy --list` shows every recorded path. The state is
machine-local under `~/.local/state/devbox/policy/`, keyed by absolute path, and
is never read from the workspace — a project cannot rewrite its own restriction.

## What this runtime does not do

**Remote effects (T3).** The AWS incident was not a filesystem problem, so no amount
of mount discipline addresses it. The control here is *credential absence*: this
runtime is for local work — toolchains, services, local databases — until an egress
allowlist exists (the Gondolin entry in `docs/plans/backlog.md`). A project that
genuinely needs cloud access needs a scoped identity plus that egress layer, not a
smarter prompt.

**Questions inside a run.** [The walk-away loop](#the-walk-away-loop) asks nothing:
`supervise` decomposes a plan that already carries acceptance criteria and stops after
one line on a plan that does not, and `work` submits the run with no client attached.
Settling a plan that is still short of a spec is `/sk-architect`'s job — inside the box,
in the same session, before `/wf deliver` sees it — and a question the run raises after
it has started is answered through `devbox attach`, never by the loop waiting.

## Host prerequisites

Docker on colima, plus the `compose` and `buildx` CLI plugins — devbox points
`DOCKER_CONFIG` at a devbox-managed directory linking the Homebrew plugins, because
the Apple-Silicon CLI does not search that path — `jq` for `doctor`, `git` (≥ 2.31)
at the project (a repository is initialised when missing), the worktree's repository
on the same filesystem, and the two agent sources (see
[The agent payload](#the-agent-payload); `PIEXT_REPO` and `SKILLSET_REPO` override
their locations). Every agent profile also needs slr's source tree as a build
context, since that repo is private and this one is public — `default` builds SBCL
and slr from it on the first `up` after a pin moves:

```console
$ git -C <slr checkout> archive HEAD | tar -x -C ~/.cache/devbox/slr-src
```

Nothing refreshes that tree for you, and a `git archive` export carries no `.git`, so
the snapshot cannot say which commit it holds. `devbox doctor` reports it — a git
checkout when `SLR_SRC` points at one, otherwise its age — and `up` warns once it is
older than 30 days. A silently stale cache means every box ships an old slr.

## Layout

| Path | What it is |
|---|---|
| `bin/devbox` | the CLI: `up`, `shell`, `down`, `doctor`, `policy` |
| `compose/devbox.compose.yaml` | the canonical compose skeleton |
| `profiles/*.yaml` | per-profile overrides: toolchain, harness, services |
| `images/*/Dockerfile` | toolchain layers (`base` → `default`, `go`, …) |
| `harnesses/*.sh` | the harness seam: exactly one applied per image |
| `harnesses/lib/agent-payload.sh` | materialising, guarding and stamping the agent's sources |
| `images/payload-empty/` | the empty context a `none` build receives instead of them |
| `tests/doctor.test.sh` | invariant tests, one per I1–I4 |
| `tests/cli.test.sh` | the CLI resolves its own repo through a `PATH` symlink |
| `tests/worktree.test.sh` | the worktree boundary end to end |
| `tests/agent-image.test.sh` | the agent layer inside a real box |
| `docs/plans/completed/` | the delivered specifications: `0001` runtime, `0003` worktrees, `0004` agent workstation |
| `docs/plans/completed/0002-*`, `backlog.md` | the supervisor `0002` (delivered) and the backlog behind it |
| `docs/decisions/` | the durable *why*: trust posture, payload-from-source-content |
