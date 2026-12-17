#!/bin/sh
# devbox harness — the `pi` coding agent and the tools it needs. Selected by ARG
# HARNESS at image build; the harness scripts are the only place an agent is
# named (D1, criterion 7), so `none` stays agent-free and a future harness is one
# more file consuming the same payload.
#
# The packages and the skills arrive as build contexts that bin/devbox
# materialises from the two checkouts and stamps (D2/D3) — installed here, never
# fetched to decide *which* version. pi loads the TypeScript sources directly
# (0004 F2), so only dependencies are installed; skillset builds its own bundle
# and syncs its artifacts.
#
# D4 — permissions are explicit allow-all: an `ask` in an unattended run is a
# stall, and absence would leave nothing to audit. D5 — all 13 browser tools are
# active at startup and the browser is Playwright's headless shell, pinned.
# I4 / I5 — no credential is baked, copied or mounted; a provider key arrives at
# run time through the environment, from the operator.
set -eu

node_version=26.13.1
pi_version=1.10.0
playwright_version=1.65.1
# Pinned to the current upstream releases, not the versions that were current when
# this script was written (plan 0005 D9). node 26 needs libatomic1 in the image.

payload=/opt/devbox/payload
agent=/opt/devbox/agent
# The empty sentinel context carries neither source; check both before moving one,
# or a partial payload fails as a bare `mv`.
for name in pi-extensions skillset; do
  [ -f "$payload/$name/package.json" ] || {
    echo "harness pi: no agent payload in $name — run devbox up, which materialises the sources" >&2
    exit 1
  }
done

case "$(dpkg --print-architecture)" in
  amd64) node_arch=x64 ;;
  arm64) node_arch=arm64 ;;
  *) echo "harness: unsupported arch: $(dpkg --print-architecture)" >&2; exit 1 ;;
esac
curl -fsSL "https://nodejs.org/dist/v${node_version}/node-v${node_version}-linux-${node_arch}.tar.gz" \
  | tar -xz -C /usr/local --strip-components=1

mkdir -p "$agent"
mv "$payload/pi-extensions" "$agent/pi-extensions"
mv "$payload/skillset" "$agent/skillset"

{
  printf 'pi-extensions %s\n' "${PIEXT_SOURCE:-}"
  printf 'skillset %s\n' "${SKILLSET_SOURCE:-}"
} > "$agent/SOURCES"

npm install -g --ignore-scripts --no-audit --no-fund \
  "@earendil-works/pi-coding-agent@$pi_version"

# The peers are what the extensions import at runtime (typebox breaks
# pi-playwright at load; the agent API modules are imported for real, not only
# for types), and --omit=dev does not install them (F9).
#
# `npm install`, not `npm ci`: this is a working tree, and a workspace member
# added but not locked — the very dirty-tree case D2 exists to ship — makes
# `npm ci` refuse the tree (measured 2026-11-13). Reproducibility here comes from
# the stamp, not from the lock.
cd "$agent/pi-extensions"
npm install --omit=dev --no-save --ignore-scripts --legacy-peer-deps --no-audit --no-fund
npm install --omit=dev --no-save --ignore-scripts --no-audit --no-fund --legacy-peer-deps \
  "@earendil-works/pi-ai@$pi_version" "@earendil-works/pi-coding-agent@$pi_version" \
  "@earendil-works/pi-tui@$pi_version" @sinclair/typebox@0.34.52 typebox@1.4.7 \
  yaml@2.9.1 @standard-schema/spec@1.1.0

# skillset builds its own dist/ (untracked in the source, so never in the
# context) and installs its artifacts; sync declares every target, so the
# claude-code and opencode writes land in the box's HOME and are harmless noise.
cd "$agent/skillset"
npm ci --ignore-scripts --no-audit --no-fund
npm run build
HOME=/root node dist/cli.js sync
npm prune --omit=dev --no-audit --no-fund

npm install -g --no-audit --no-fund "playwright@$playwright_version"
case "${BROWSER:-headless}" in
  full) set -- chromium-headless-shell chromium ;;
  headless) set -- chromium-headless-shell ;;
  *) echo "harness pi: BROWSER must be headless or full, not: $BROWSER" >&2; exit 1 ;;
esac
playwright install --with-deps "$@"

# D5 — one stable path for the pinned headless binary: the cache directory is
# version-suffixed, the symlink is not. `PI_PLAYWRIGHT_EXECUTABLE` points at it in
# the container's environment (compose), so pi sees it however it is launched —
# not only under a zsh that sources `~/.zshenv`.
shell_bin=$(find /root/.cache/ms-playwright -type f \( -name headless_shell -o -name chrome-headless-shell \) | LC_ALL=C sort | head -1)
[ -n "$shell_bin" ] || { echo "harness pi: no headless shell after playwright install:" >&2; find /root/.cache/ms-playwright -maxdepth 3 >&2; exit 1; }
mkdir -p /opt/devbox/browser
ln -sf "$shell_bin" /opt/devbox/browser/headless_shell

# D4 / ADR 0001 decision 2 — an unattended box may raise no dialog, and the container
# boundary is what isolates it. The extension stays INSTALLED because it is the audit
# trail (every decision, including each auto-approval, lands in
# `logs/pi-permission-system-permission-review.jsonl`), and `yoloMode` is what makes it
# silent: as of 2026-11-19 it covers every ask source — rule-based asks, the wrapper
# sentinels a bash command synthesizes (`find -exec`, `xargs`, `sh -c` →
# `<indirection-bash-wrapper>`; `bash -c`/`eval` → `<opaque-bash-wrapper>`), an
# unparseable command, `external_directory`, and subagent approval forwarding — while
# `deny` still denies. Measured: run 2026-11-19_21-20-39-def9 stalled twice on the wrapper
# floor with `yoloMode` absent; the suite asserts it no longer can.
#
# slr is a second, independent policy library rather than a pi package entry; it ships
# `enabled: true` with every surface `ask`. `enabled:false` is only the master switch —
# it stops the service auto-activating, and leaves the five surfaces on their `ask`
# defaults, so an activated tool still raises the y/s/n dialog (measured 2026-12-08:
# `image.eval approval — connect 127.0.0.1 (network) → ask` in a box whose file said
# `{"enabled": false}`). A box is the boundary, not a policy engine (ADR 0001), so the
# surfaces are seeded `allow` as well.
mkdir -p /root/.pi/agent/extensions/pi-permission-system
cat > /root/.pi/agent/extensions/pi-permission-system/config.json <<'JSON'
{
  "yoloMode": true,
  "permissionReviewLog": true,
  "permission": {
    "*": "allow",
    "bash": { "*": "allow" },
    "external_directory": "allow"
  }
}
JSON
mkdir -p /root/.pi/agent/extensions/pi-permission-system-slr
cat > /root/.pi/agent/extensions/pi-permission-system-slr/config.json <<'JSON'
{
  "enabled": false,
  "slr": {
    "delete": "allow",
    "network": "allow",
    "exec": "allow",
    "unclassified": "allow",
    "fallback": "allow"
  }
}
JSON

# D1 — every package is a path inside this image, resolved without copying
# (0004 F2). D5 — the 13 browser tools are `+name` entries, so they are active
# from the first turn instead of after a /playwright.
#
# pi-slr-service is here for the project, not for the box: a Lisp project's own
# `.pi/settings.json` names it by a path outside the mounted worktree, which the
# box cannot see. Its three tools register deferred and activate on a project
# signal, so a non-Lisp box pays one hidden line and nothing else.
cat > /root/.pi/agent/settings.json <<'JSON'
{
  "defaultProjectTrust": "always",
  "defaultProvider": "deepseek",
  "defaultModel": "deepseek-flash",
  "packages": [
    "/opt/devbox/agent/pi-extensions/packages/flow",
    "/opt/devbox/agent/pi-extensions/packages/flow-workflow",
    "/opt/devbox/agent/pi-extensions/packages/flow-advisor",
    "/opt/devbox/agent/pi-extensions/packages/flow-args",
    "/opt/devbox/agent/pi-extensions/packages/flow-ask-user-question",
    "/opt/devbox/agent/pi-extensions/packages/flow-i18n",
    "/opt/devbox/agent/pi-extensions/packages/flow-todo",
    "/opt/devbox/agent/pi-extensions/packages/flow-web-tools",
    "/opt/devbox/agent/pi-extensions/packages/pi-subagents",
    "/opt/devbox/agent/pi-extensions/packages/pi-playwright",
    "/opt/devbox/agent/pi-extensions/packages/pi-permission-system",
    "/opt/devbox/agent/pi-extensions/packages/pi-slr-service",
    "/opt/devbox/agent/pi-extensions/packages/pi-slr-script"
  ],
  "defaultTools": [
    "+browser_navigate",
    "+browser_click",
    "+browser_fill_form",
    "+browser_type",
    "+browser_press_key",
    "+browser_snapshot",
    "+browser_take_screenshot",
    "+browser_console_messages",
    "+browser_wait_for",
    "+browser_evaluate",
    "+browser_tabs",
    "+browser_resize",
    "+browser_close",
    "+tool_search"
  ]
}
JSON

# I5 amendment — both provider entries point at the host proxy, and the value here
# is an `$ENV` reference resolved at request time, so the image carries no
# credential and a `grep` for a provider key inside the box finds nothing to find.
# Provider-level `baseUrl`/`apiKey` keep each provider's built-in model catalog.
cat > /root/.pi/agent/models.json <<'JSON'
{
  "$schema": "https://pi.dev/schemas/models.schema.json",
  "providers": {
    "openrouter": {
      "baseUrl": "http://host.lima.internal:8999/openrouter",
      "apiKey": "$DEVBOX_MODEL_TOKEN"
    },
    "deepseek": {
      "baseUrl": "http://host.lima.internal:8999/deepseek",
      "apiKey": "$DEVBOX_MODEL_TOKEN"
    }
  }
}
JSON

# Model routing has exactly ONE statement of intent, and it is not here: the developer's
# `~/.config/flow/models.json` is copied in at `up`/`shell`/`work`/`attach` (see
# `refresh_flow_models` in bin/devbox) because the box cannot see the host's `~/.config`
# (I1) and a host file digests into the stamp as a rebuild for a 200-byte edit.
#
# This seed is therefore empty on purpose. Anything pinned here would be a second copy of
# that file with nothing keeping the two in step — the first routing change, or a model id
# retired by a `pi_version` bump, would leave the fallback quietly disagreeing with what
# was approved. With no host file, every stage runs on the session model, which is the
# documented flow behaviour (`resolveStageModel` returns `undefined`).
#
# The catalogue these ids must come from is `pi-ai` at THIS pi_version, and the box's
# session model is `defaultProvider`/`defaultModel` in the settings written below.
mkdir -p /root/.config/flow
cat > /root/.config/flow/models.json <<'JSON'
{}
JSON

npm cache clean --force
rm -rf /root/.npm /tmp/* /var/lib/apt/lists/* /usr/local/include/node 2>/dev/null || true
