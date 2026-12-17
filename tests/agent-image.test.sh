#!/bin/sh
# tests/agent-image.test.sh — the agent layer inside a real box (0004: criteria
# 1–5 and 7, plus the stamp half of 6).
#
# Every assertion runs the real CLI or the real container: the packages pi loads,
# the artifacts skillset installed, the tools active before any /playwright, a
# headless screenshot, an unattended `rm -rf` that must not stall on an ask, and
# a `none` box that carries no agent at all.
#
# Scratch state lives under $HOME (colima shares ~ and /tmp/colima only) and is
# removed with `find -delete`; containers are asserted by compose label, never by
# a global count. Needs the same prerequisites as the runtime: colima, jq, and
# slr's source tree (`SLR_SRC`) for the `default` profile.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
devbox="$root/bin/devbox"
work=$(mktemp -d "$HOME/.devbox-agent.XXXXXX")
export XDG_STATE_HOME="$work/state"
sock="$HOME/.colima/default/docker.sock"
[ -S "$sock" ] || sock="$HOME/.colima/docker.sock"
export DOCKER_HOST="unix://$sock" DOCKER_CONFIG="$XDG_STATE_HOME/devbox/docker"
skillset_repo=${SKILLSET_REPO:-$HOME/source/priv/skillset}
pi_ext_repo=${PIEXT_REPO:-$HOME/source/priv/pi-extensions}

cleanup() {
  [ -n "${project:-}" ] && "$devbox" down default "$project" >/dev/null 2>&1 || true
  [ -n "${project:-}" ] && "$devbox" down base "$project" >/dev/null 2>&1 || true
  find "$work" -depth -delete 2>/dev/null || true
}
trap cleanup EXIT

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
says() { # says <pattern> <label> — assert what the last command printed
  if grep -qF -- "$1" "$work/out"; then
    pass=$((pass + 1)); printf 'ok    %s\n' "$2"
  else
    fail=$((fail + 1)); printf 'FAIL  %s: no %s\n' "$2" "$1"; sed 's/^/      /' "$work/out"
  fi
}
refute() { # refute <label> <command ...> — the command must fail
  label=$1; shift
  if "$@" > "$work/out" 2>&1; then
    fail=$((fail + 1)); printf 'FAIL  %s (unexpectedly succeeded)\n' "$label"
  else
    pass=$((pass + 1)); printf 'ok    %s\n' "$label"
  fi
}
absent() { # absent <pattern> <label> — the pattern must not appear in $work/out
  if grep -qE -- "$1" "$work/out"; then
    fail=$((fail + 1)); printf 'FAIL  %s: found %s\n' "$2" "$1"; sed 's/^/      /' "$work/out"
  else
    pass=$((pass + 1)); printf 'ok    %s\n' "$2"
  fi
}
container() { # container <worktree> — the box's container name, empty if none
  slug=$(basename "$1" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9' '-' | sed 's/-\{1,\}$//')
  docker ps --format '{{.Names}} {{.Label "com.docker.compose.project"}}' |
    awk -v b="devbox-$slug" 'index($2, b "-") == 1 { print $1; exit }'
}
stamp() { # stamp <profile> — the stamp doctor reports for this machine
  "$devbox" doctor "$1" "$project" | sed -n 's/^devbox doctor: agent stamp //p'
}
derived() { # derived <mode> [slug] — the names skillset derives for pi, from
            # its own declarations: skill name for auto mode, frontmatter slug
            # for slash mode (which becomes the prompt filename).
  for name in $(jq -r --arg m "$1" \
      '.installs | to_entries[] | .key as $k | .value[] | select(.agent == "pi" and .mode == $m) | $k' \
      "$skillset_repo/skillset.config.json"); do
    if [ "${2:-}" = slug ]; then
      awk 'NR == 1 && /^---$/{ fm = 1; next } fm && /^---$/{ exit }
           fm && /^slug:/{ sub(/^slug:[[:space:]]*/, ""); print; exit }' \
        "$skillset_repo/dist/skills/$name/SKILL.md"
    else
      echo "$name"
    fi
  done | sort
}

project="$work/project"
mkdir -p "$project"
git init -q "$project"
git -C "$project" config user.email devbox@test
git -C "$project" config user.name devbox
printf 'hello\n' > "$project/README"
git -C "$project" add README
git -C "$project" commit -qm init

echo "--- the stamp is content, not a clock (0004 D3)"
git clone -q "$pi_ext_repo" "$work/piext"
git clone -q "$skillset_repo" "$work/skillset"
copy_stamp() { # the stamp of the copies, computed through the real CLI
  "$devbox" doctor default "$project" | sed -n 's/^devbox doctor: agent stamp //p'
}
# The box below is built from these clones, not from the live checkouts: the
# payload is whatever content it is handed, and pinning it here keeps the
# "second up reuses the image" assertion from racing a checkout someone is
# editing. The clone carries no ignored file, so the dirty edit made below is
# exactly the working-tree content D2 promises to ship.
export PIEXT_REPO="$work/piext" SKILLSET_REPO="$work/skillset"
base_stamp=$(copy_stamp)
check "the same content yields the same stamp" test "$base_stamp" = "$(copy_stamp)"
printf 'dirty\n' >> "$work/piext/AGENTS.md"
check "a dirty edit moves the stamp" test "$base_stamp" != "$(copy_stamp)"
dirty_stamp=$(copy_stamp)
printf 'new\n' > "$work/piext/untracked-new.md"
check "a new untracked file moves the stamp" test "$dirty_stamp" != "$(copy_stamp)"
new_stamp=$(copy_stamp)
rm "$work/piext/untracked-new.md"
check "a deleted file moves it back" test "$new_stamp" != "$(copy_stamp)"
restored=$(copy_stamp)
check "the stamp is back to the dirty tree's" test "$restored" = "$dirty_stamp"
mkdir -p "$work/piext/node_modules"
printf 'ignored\n' > "$work/piext/node_modules/ignored.js"
check "an ignored file moves nothing" test "$restored" = "$(copy_stamp)"

# ADR 0003 — the toolchain layer is a build input too: the profile that selects it,
# every image, and every harness script (the node/pi/playwright pins live there).
# Proven on a scratch copy of this repo, so the real one is never edited by a test.
cp -R "$root" "$work/repo-copy"
repo_stamp() { "$work/repo-copy/bin/devbox" doctor default "$project" |
  sed -n 's/^devbox doctor: agent stamp //p'; }
check "the copy's stamp matches the real repo's" test "$(repo_stamp)" = "$(copy_stamp)"
same_repo=$(repo_stamp)
printf '\n# stamp probe\n' >> "$work/repo-copy/images/default/Dockerfile"
check "an edited Dockerfile moves the stamp" test "$same_repo" != "$(repo_stamp)"
edited_image=$(repo_stamp)
printf '\n# stamp probe\n' >> "$work/repo-copy/harnesses/pi.sh"
check "an edited harness moves the stamp" test "$edited_image" != "$(repo_stamp)"

# The payload guard refuses a credential-shaped name before a context exists.
git init -q "$work/dirty-source"
printf 'not a key\n' > "$work/dirty-source/server.pem"
refute "a credential-shaped payload file refuses up" \
  env PIEXT_REPO="$work/dirty-source" "$devbox" up default "$project"
says "credential-shaped" "the refusal names the rule"

# A missing checkout must not fail doctor — it breaks the build, not an invariant
# — and a quoted HARNESS value must still select the agent.
if PIEXT_REPO="$work/absent" "$devbox" doctor default "$project" > "$work/out" 2>&1; then
  pass=$((pass + 1)); printf 'ok    %s\n' "doctor passes with a missing source"
else
  fail=$((fail + 1)); printf 'FAIL  %s\n' "doctor passes with a missing source"; sed 's/^/      /' "$work/out"
fi
says "agent sources unavailable" "doctor says why the build would refuse"
mkdir -p "$work/profiles"
printf 'services:\n  devbox-base:\n    build:\n      args:\n        HARNESS: "pi"\n' > "$work/profiles/quoted.yaml"
DEVBOX_PROFILES_DIR="$work/profiles" "$devbox" doctor quoted "$project" > "$work/out" 2>&1 || true
says "harness pi" "a quoted HARNESS still selects the agent"
XDG_STATE_HOME="$work/doctor-state" "$devbox" doctor default "$project" > "$work/out" 2>&1 || true
check "doctor writes no payload state" test ! -e "$work/doctor-state/devbox/contexts"

echo "--- an agent box (criteria 1, 2)"
# Dropping the tag forces the "no image yet" branch; the layers stay cached, so this
# also picks up a change to this repo's own Dockerfile or harness — which the stamp
# now covers on its own (ADR 0003), so the drop is belt-and-braces here.
docker rmi devbox/dev-default:local >/dev/null 2>&1 || true
check "up default materialises the payload and builds" "$devbox" up default "$project"
says "agent stamp" "up reports the stamp it built"
box=$(container "$project")
check "the box is running" test -n "$box"
check "pi lists the local packages" docker exec "$box" pi list
for pkg in flow flow-workflow pi-subagents pi-playwright pi-permission-system; do
  check "package $pkg resolves inside /opt/devbox/agent" \
    sh -c "docker exec '$box' pi list | grep -qx '    /opt/devbox/agent/pi-extensions/packages/$pkg'"
done
check "the dirty working-tree edit is in the payload" \
  sh -c "docker exec '$box' grep -qx dirty /opt/devbox/agent/pi-extensions/AGENTS.md"
check "an ignored file is not in the payload" \
  sh -c "! docker exec '$box' test -e /opt/devbox/agent/pi-extensions/node_modules/ignored.js"
check "no package comes from a registry" \
  sh -c "! docker exec '$box' pi list | grep '^    ' | grep -qv '^    /opt/devbox/agent/'"
check "no credential-shaped filename under /opt/devbox/agent" \
  sh -c "! docker exec '$box' find /opt/devbox/agent \\( -name .env -o -name '.env.*' -o -name '*.pem' -o -name '*.key' -o -name '*.p12' -o -name 'id_rsa*' -o -name 'id_ed25519*' \\) -print | grep ."
docker run --rm --network none --entrypoint pi devbox/dev-default:local --offline -p hi > "$work/out" 2>&1 || true
says "No API key" "pi starts offline and stops at the missing key"
absent 'failed to (load|install)|extension error' "no package or extension load error"

echo "--- skillset artifacts (criterion 3)"
docker exec "$box" ls /root/.pi/agent/skills 2>/dev/null | sort > "$work/box.skills"
docker exec "$box" ls /root/.pi/agent/agents 2>/dev/null | sort > "$work/box.agents"
docker exec "$box" ls /root/.pi/agent/prompts 2>/dev/null | sort > "$work/box.prompts"
derived auto > "$work/ref.skills"
derived slash slug | sed 's/$/.md/' > "$work/ref.prompts"
ls "$skillset_repo/dist/agents" | sort > "$work/ref.agents"
check "the box's skills are the source's auto-mode skills" diff "$work/ref.skills" "$work/box.skills"
check "the box's agents are the source's agents" diff "$work/ref.agents" "$work/box.agents"
check "the box's prompts are the source's slash slugs" diff "$work/ref.prompts" "$work/box.prompts"
check "the set is not empty" test -s "$work/box.skills"

echo "--- browser (criteria 4, 5)"
cat > "$work/active-tools.ts" <<'TS'
import { writeFileSync } from "node:fs";
export default function (pi: any) {
  pi.on("session_start", () => writeFileSync("/tmp/active-tools.json", JSON.stringify(pi.getActiveTools())));
}
TS
docker cp "$work/active-tools.ts" "$box:/tmp/active-tools.ts" >/dev/null
docker exec "$box" pi --offline --no-session -e /tmp/active-tools.ts -p hi >/dev/null 2>&1 || true
docker exec "$box" cat /tmp/active-tools.json > "$work/tools" 2>/dev/null || true
for tool in browser_navigate browser_click browser_fill_form browser_type browser_press_key \
            browser_snapshot browser_take_screenshot browser_console_messages browser_wait_for \
            browser_evaluate browser_tabs browser_resize browser_close; do
  check "$tool is active before any /playwright" grep -q "\"$tool\"" "$work/tools"
done
check "the default tools are still active" grep -q '"bash"' "$work/tools"
check "tool_search is active before any search" grep -q '"tool_search"' "$work/tools"
docker exec "$box" pi --offline -e /tmp/active-tools.ts -p hi >/dev/null 2>&1 || true
check "the slr_script awareness line is present at session start" \
  sh -c "docker exec '$box' grep -rq 'slr-script-index' /root/.pi/agent/sessions"
check "a headless browser screenshots a data: URL" \
  docker exec "$box" node -e '
    const { chromium } = require("/opt/devbox/agent/pi-extensions/node_modules/playwright-core");
    (async () => {
      const b = await chromium.launch({ executablePath: process.env.PI_PLAYWRIGHT_EXECUTABLE, headless: true });
      const p = await b.newPage();
      await p.setContent("<h1>devbox</h1>");
      const shot = await p.screenshot();
      await b.close();
      if (shot.subarray(1, 4).toString() !== "PNG") { console.error("not a png"); process.exit(1); }
      console.log("screenshot", shot.length, "bytes");
    })().catch((e) => { console.error("browser smoke failed:", e.message); process.exit(1); });'
check "the pinned browser is exported in the container's environment" \
  sh -c "docker exec '$box' sh -c 'test -x \"\$PI_PLAYWRIGHT_EXECUTABLE\"'"
check "the default build carries the headless shell only" \
  sh -c "docker exec '$box' ls /root/.cache/ms-playwright | grep -q '^chromium_headless_shell'"
check "the default build carries no full chromium" \
  sh -c "! docker exec '$box' ls /root/.cache/ms-playwright | grep -q '^chromium-[0-9]'"

echo "--- no permission dialog can be raised (criterion 4, ADR 0001 decision 2)"
check "the permission extension is loaded" \
  sh -c "docker exec '$box' pi list | grep -q pi-permission-system"
check "the box config turns yoloMode on" \
  sh -c "docker exec '$box' grep -q yoloMode /root/.pi/agent/extensions/pi-permission-system/config.json"
check "the box config turns the review log on" \
  sh -c "docker exec '$box' grep -q permissionReviewLog /root/.pi/agent/extensions/pi-permission-system/config.json"
check "slr's policy library is seeded without auto-activation" \
  sh -c "docker exec '$box' grep -q '\"enabled\": false' /root/.pi/agent/extensions/pi-permission-system-slr/config.json"
# The seed above stops auto-activation only; its five surfaces still default to `ask`,
# which is a y/s/n dialog the moment the tool is used (measured 2026-12-08). Asserting
# the file's text would pass with the dialog live, so the merged policy the gate itself
# computes is what runs here.
cat > "$project/slr-policy-probe.mjs" <<'JS'
import { loadConfig } from "/opt/devbox/agent/pi-extensions/packages/pi-permission-system-slr/extensions/config.ts";
const { slr } = loadConfig(process.cwd());
const asks = Object.entries(slr).filter(([, v]) => v !== "allow").map(([k]) => k);
console.log(asks.length ? `ASK ${asks.join(",")}` : "ALLOW");
JS
check "slr's merged policy allows every surface, so no dialog can be raised" \
  docker exec "$box" sh -c "cd '$project' && node slr-policy-probe.mjs | grep -qx ALLOW"
( printf '{"id":"1","type":"bash","command":"rm -rf /tmp/devbox-probe && printf ok > /root/probe && echo DONE"}\n'; sleep 10 ) |
  docker exec -i "$box" pi --offline --mode rpc --no-session > "$work/rpc" 2>&1 || true
check "an unattended rm -rf and an out-of-cwd write complete" \
  grep -q '"command":"bash".*"success":true' "$work/rpc"
check "the write landed" sh -c "docker exec '$box' cat /root/probe | grep -qx ok"
# A wrong model id, a typo'd key or a bad thinking level in the routing file is a
# warning flow prints at load, not a failed stage: assert the load is clean rather than
# asserting the file's text, which parses fine either way.
check "the box starts on the cheap model" \
  sh -c "docker exec '$box' grep -q '\"defaultModel\": \"deepseek-flash\"' /root/.pi/agent/settings.json"
check "flow's routing file loads without a warning" \
  sh -c "! grep -q '\[flow\] models' '$work/rpc'"

# Model routing is the developer's, copied at start-up rather than baked, so the copy is
# the behaviour under test — not the seed the image ships.
printf '%s\n' '{"defaults":{"model":"deepseek/deepseek-v4-pro"}}' > "$work/flow-models.json"
check "up copies the host's routing file" \
  env FLOW_MODELS_FILE="$work/flow-models.json" "$devbox" up default "$project"
check "it lands verbatim" \
  sh -c "docker exec '$box' grep -q 'deepseek/deepseek-v4-pro' /root/.config/flow/models.json"
printf '%s\n' 'not json at all' > "$work/flow-models-bad.json"
refute "a malformed routing file refuses the copy" \
  env FLOW_MODELS_FILE="$work/flow-models-bad.json" "$devbox" up default "$project"
says "is not valid JSON" "the refusal says what is wrong with it"
check "a refused file leaves the previous routing in place" \
  sh -c "docker exec '$box' grep -q 'deepseek/deepseek-v4-pro' /root/.config/flow/models.json"

# …and through a link, because keeping ONE copy of the policy means the host path is a
# symlink into a checkout (`~/.config/flow/models.json` → `pi-extensions/config/flow/`).
# `[ -f ]` and `< "$file"` dereference, so this must behave exactly like the plain file —
# and a link whose target vanished must fail rather than leave the box on a stale copy.
printf '%s\n' '{"defaults":{"model":"deepseek/deepseek-v4-flash"}}' > "$work/tracked-models.json"
ln -s "$work/tracked-models.json" "$work/linked-models.json"
check "up copies a symlinked routing file" \
  env FLOW_MODELS_FILE="$work/linked-models.json" "$devbox" up default "$project"
check "the link's content lands verbatim" \
  sh -c "docker exec '$box' grep -q 'deepseek/deepseek-v4-flash' /root/.config/flow/models.json"
mkdir -p "$work/tracked-dir"
printf '%s\n' '{"defaults":{"model":"deepseek/deepseek-v4-pro"}}' > "$work/tracked-dir/models.json"
ln -s "$work/tracked-dir" "$work/dir-link"
check "up follows a symlinked directory" \
  env FLOW_MODELS_FILE="$work/dir-link/models.json" "$devbox" up default "$project"
check "the symlinked directory's file lands" \
  sh -c "docker exec '$box' grep -q 'deepseek/deepseek-v4-pro' /root/.config/flow/models.json"
ln -s "$work/flow-models-bad.json" "$work/linked-bad.json"
refute "a malformed file is refused through the link too" \
  env FLOW_MODELS_FILE="$work/linked-bad.json" "$devbox" up default "$project"
says "is not valid JSON" "the refusal reads through the link"
ln -s "$work/no-such-target.json" "$work/dangling-models.json"
refute "a dangling link is refused, not skipped" \
  env FLOW_MODELS_FILE="$work/dangling-models.json" "$devbox" up default "$project"
says "dangling symlink" "the refusal names the link"

# The second file of the same policy: pi-subagents' model rules decide what a spawned
# agent may run on, and a malformed one reads as "nothing is implicitly allowed" — a
# stall dressed as a config file.
mkdir -p "$work/tracked-pi"
printf '%s\n' '{"defaultModel":"deepseek/deepseek-flash","allowedModels":["deepseek/deepseek-flash"]}' \
  > "$work/tracked-pi/subagents.json"
ln -s "$work/tracked-pi" "$work/pi-link"
check "up copies the subagent model policy" \
  env PI_SUBAGENTS_FILE="$work/pi-link/subagents.json" "$devbox" up default "$project"
check "it lands where pi-subagents reads it" \
  sh -c "docker exec '$box' grep -q 'deepseek/deepseek-flash' /root/.pi/agent/subagents.json"
printf '%s\n' 'nope' > "$work/bad-subagents.json"
refute "a malformed subagent policy refuses the copy" \
  env PI_SUBAGENTS_FILE="$work/bad-subagents.json" "$devbox" up default "$project"
says "is not valid JSON" "the refusal names its problem too"

# The behavioural half of this — a wrapper command (`find -exec`, `xargs`) raising no
# dialog and landing a review row — is proven by a real unattended run and recorded in
# `docs/plans/0002-devbox-orchestrator.md` (Measurement: run 2026-11-20, zero dialogs,
# `READY-FOR-REVIEW.md`). It is deliberately NOT asserted here: driving it needs a live
# model turn, which made this suite flaky rather than stronger — the same probe passed in
# one container and not in another purely on first-session startup timing. What the image
# can pin is the configuration that makes it possible, and the extension's own suite pins
# the gate behaviour (`pi-permissions-system/test/yolo-unattended.test.ts`).

echo "--- the toolchain (plan 0005: criteria 2, 3, 5, 6, 7, 9)"
# Everything here runs on a non-login shell: ~/.zshenv is zsh-only and pi's bash
# tool is not zsh, so a tool that answers only under zsh is not in the box.
# `|| true`: under `set -e` this helper must not abort the suite — qlot --version
# exits 255 on SBCL 2.6.9 while printing the right answer (plan 0005 F26).
boxrun() { docker exec "$box" sh -c "$1" > "$work/out" 2>&1 || true; }

boxrun 'sbcl --version'
says "SBCL 2.6" "sbcl is the current upstream release, not the distribution's 2.2.9"
check "exactly one SBCL, and it is the one built into the image" \
  sh -c "docker exec '$box' sh -c 'test \"\$(command -v sbcl)\" = /usr/local/bin/sbcl'"
boxrun 'slr version'; says "slr" "slr answers"
# qlot 1.8.4 on SBCL 2.6.9 prints its version and then exits 255; the status is
# cosmetic, so this reads the output and the functional check below proves it works.
boxrun 'qlot --version'; says "Qlot 1.8.4" "qlot is the pinned release"
boxrun 'ocicl version'; says "ocicl version:   2.21.0" "ocicl is the pinned release"
boxrun 'ros --version'; says "roswell 26" "roswell is the pinned release"
boxrun 'node --version'; says "v26." "node is the current LTS"
boxrun 'playwright --version'; says "1.65.1" "playwright is the pinned release"
boxrun 'jq --version'; says "jq-1.8.2" "jq is the upstream binary, not the distribution's 1.7"
for probe in 'python3 --version' 'make --version' 'cc --version' 'psql --version' 'rg --version'; do
  check "$probe" docker exec "$box" sh -c "$probe"
done

# Criterion 3, with its falsifier: the load is project-local, so moving `.qlot/`
# away must break it. The global quicklisp is what would otherwise mask a failure.
mkdir -p "$project/qlprobe"
printf 'ql alexandria\n' > "$project/qlprobe/qlfile"
check "qlot installs project-locally" \
  docker exec "$box" sh -c "cd '$project/qlprobe' && qlot install"
check ".qlot lands on the host" test -d "$project/qlprobe/.qlot"
check "the project-local dist resolves the library" \
  docker exec "$box" sh -c "cd '$project/qlprobe' && qlot exec sbcl --non-interactive \
    --no-userinit --no-sysinit --eval '(ql:quickload :alexandria)' --eval '(princ \"project-local-ok\")'"
says "project-local-ok" "the dependency came from .qlot, with the global quicklisp suppressed"
docker exec "$box" sh -c "cd '$project/qlprobe' && mv .qlot /tmp/qlot-away"
refute "without .qlot the same load fails" \
  docker exec "$box" sh -c "cd '$project/qlprobe' && qlot exec sbcl --non-interactive \
    --no-userinit --no-sysinit --eval '(ql:quickload :alexandria)'"
docker exec "$box" sh -c "cd '$project/qlprobe' && mv /tmp/qlot-away .qlot"

# Criterion 9 — the shared cache is a volume, so the symlinks `.qlot/` holds into
# /root/.cache/qlot resolve again after the container is recreated. `down` keeps
# that volume: only the slr one is removed without --purge.
check "the qlot cache is a volume" \
  sh -c "docker inspect '$box' --format '{{range .Mounts}}{{.Destination}} {{end}}' | grep -q /root/.cache/qlot"
cat > "$project/cache-probe.sh" <<'PROBE'
t=$(readlink "$(find .qlot -type l | head -1)")
case "$t" in /root/.cache/qlot/*) test -d "$t" ;; *) exit 1 ;; esac
PROBE
check "a .qlot entry links into the cache and the target resolves" \
  docker exec "$box" sh -c "cd '$project/qlprobe' && sh '$project/cache-probe.sh'"
find "$project" -maxdepth 1 -name 'cache-probe.sh' -delete

# Criterion 5 — ocicl installs into the project and its runtime loads it; the
# auto-download gate is what makes the second half pass and the third fail.
mkdir -p "$project/ocproj"
touch "$project/ocproj/ocicl.csv"
check "ocicl installs into the project" \
  docker exec "$box" sh -c "cd '$project/ocproj' && ocicl install str >/dev/null 2>&1"
check "the installed system loads" \
  docker exec "$box" sh -c "cd '$project/ocproj' && sbcl --non-interactive \
    --eval '(asdf:load-system :str)' --eval '(princ \"ocicl-ok\")'"
says "ocicl-ok" "a project with ocicl.csv resolves a missing dependency"
refute "a directory without ocicl.csv does not auto-download" \
  docker exec "$box" sh -c "cd '$project' && sbcl --non-interactive \
    --eval '(asdf:load-system :str)'"

# Criterion 6 — Roswell runs Lisp through the system SBCL, never a second impl.
printf '(format t "ros-ok~%%")\n' > "$project/ros-probe.lisp"
check "roswell runs a Lisp file" docker exec "$box" sh -c "cd '$project' && ros -L sbcl --load ros-probe.lisp"
says "ros-ok" "roswell drives the system SBCL"
check "roswell installed no implementation store of its own" \
  sh -c "! docker exec '$box' sh -c 'ls /root/.roswell/impls/*/*/*/sbcl-bin 2>/dev/null'"

# Criterion 7 — slr is unrestricted: an unattended exec runs, and no policy surface
# can interrupt it — `enabled:false` only removes auto-activation, so the `allow` seed
# asserted above is what makes this silent.
check "slr evaluates in the box" \
  docker exec "$box" sh -c "cd '$project' && slr '(princ (+ 1 1))'"

find "$project/qlprobe" "$project/ocproj" -depth -delete 2>/dev/null || true
find "$project" -maxdepth 1 -name 'ros-probe.lisp' -delete

image_stamp=$(docker image inspect devbox/dev-default:local --format '{{ index .Config.Labels "devbox.agent.stamp" }}')
check "the image carries the stamp as a label" test -n "$image_stamp"
check "doctor reports the stamp the image carries" test "$image_stamp" = "$(stamp default)"
check "up reuses the image when the stamp has not moved" "$devbox" up default "$project"
says "image reused" "the second up builds nothing"

# Criterion 4's second half and the stamp's two other inputs, through the real
# product path: a dirty source and DEVBOX_BROWSER=full must both reach the image,
# and neither may be lost to a reuse decision.
printf 'stamp-move-probe\n' >> "$work/piext/AGENTS.md"
check "a moved stamp rebuilds the box" env DEVBOX_BROWSER=full "$devbox" up default "$project"
says "devbox: building" "the rebuild is announced, not silent"
box=$(container "$project")
check "DEVBOX_BROWSER=full carries full chromium as well" \
  sh -c "docker exec '$box' ls /root/.cache/ms-playwright | grep -q '^chromium-[0-9]'"
check "the dirty edit of the second build is in the payload" \
  sh -c "docker exec '$box' grep -qx stamp-move-probe /opt/devbox/agent/pi-extensions/AGENTS.md"
sed -i '' '/^stamp-move-probe$/d' "$work/piext/AGENTS.md"
check "down removes the agent box" "$devbox" down default "$project"
check "no container left" test -z "$(container "$project")"

echo "--- a none box carries no agent (criterion 7)"
check "up base on the same project" "$devbox" up base "$project"
none_box=$(container "$project")
check "the none box is running" test -n "$none_box"
check "no agent payload" sh -c "! docker exec '$none_box' test -e /opt/devbox/agent"
check "no /root/.pi" sh -c "! docker exec '$none_box' test -e /root/.pi"
check "no browser" sh -c "! docker exec '$none_box' test -e /opt/devbox/browser"
check "no chromium in the cache" sh -c "! docker exec '$none_box' test -e /root/.cache/ms-playwright"
check "doctor names the harness" "$devbox" doctor base "$project"
says "harness none" "the hierarchy is visible in doctor"
"$devbox" down base "$project" >/dev/null

printf '\n%s ok, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
