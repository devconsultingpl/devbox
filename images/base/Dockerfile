# syntax=docker/dockerfile:1
# devbox base — the container's own shell environment and nothing else.
#
# Toolchain layer, harness-free (D2, criterion 7): this file names no agent and
# no harness script. The harness slot is filled by exactly one script selected
# through ARG HARNESS (D3), so adding a harness is adding one file under
# harnesses/ and no edit here. It mounts nothing host-side and copies no host
# file (I1, I4, I6).
#
# Builds with BuildKit: the COPY heredocs below are the canary, since the legacy
# builder parses them but writes empty files — so it fails loudly here.

# Inputs to the base image that are not the distribution's: the git that the
# project's repository has to be readable by. It is one stage of its own so no
# compiler or header reaches the shipping layer — the runtime needs only the
# libcurl/zlib the image already carries for `curl`.
ARG GIT_VERSION=2.56.1
FROM ubuntu:24.04 AS git
ARG GIT_VERSION
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl build-essential zlib1g-dev libcurl4-openssl-dev libssl-dev libexpat1-dev \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /usr/local/src \
 && curl -fsSL "https://mirrors.edge.kernel.org/pub/software/scm/git/git-${GIT_VERSION}.tar.gz" \
      | tar -xz -C /usr/local/src \
 && make -C "/usr/local/src/git-${GIT_VERSION}" -j"$(nproc)" \
      NO_TCLTK=1 NO_GETTEXT=1 NO_PERL=1 NO_PYTHON=1 NO_RUST=1 INSTALL_SYMLINKS=1 \
      prefix=/usr/local all install

FROM ubuntu:24.04
# D9 of 0005 — git is the current upstream release, not the distribution's 2.43:
# the host's git writes repository extensions (relative worktrees, reftable) that
# an old one cannot read, and a box that cannot read its own repository is not a
# box. Copied from the stage above, never fetched at run time.
ARG GIT_VERSION=2.56.1
COPY --from=git /usr/local/bin/git /usr/local/bin/git
COPY --from=git /usr/local/libexec/git-core /usr/local/libexec/git-core
COPY --from=git /usr/local/share/git-core /usr/local/share/git-core

# What a harness may reasonably expect to find; zsh is the interactive shell.
# libatomic1 is not optional: node 26 from the harness cannot start without it
# (measured 2026-11-26 — every node and npm call is `libatomic.so.1: No such file`).
RUN DEBIAN_FRONTEND=noninteractive apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl findutils gnupg less procps ripgrep \
      tmux unzip vim-tiny wget zsh libatomic1 libexpat1 \
 && rm -rf /var/lib/apt/lists/* \
 && git --version | grep -qF "${GIT_VERSION}"

# D9 / criterion 11 — the shell config is written here, at image build, and is
# never mounted or copied from the host. `~/.zshenv` is the non-login rc (zsh
# sources it for every shell), `~/.zshrc` the interactive one. No plugins, no
# network fetch at shell start, no host content.
COPY <<'ZSHENV' /root/.zshenv
export LANG=C.UTF-8
export EDITOR=vim
export PAGER=less
typeset -U path PATH
path=(/root/.local/bin /root/.roswell/bin $path)
ZSHENV

COPY <<'ZSHRC' /root/.zshrc
HISTFILE=/root/.zsh_history
HISTSIZE=10000
SAVEHIST=10000
setopt HIST_IGNORE_DUPS SHARE_HISTORY INTERACTIVE_COMMENTS

autoload -Uz colors && colors
PROMPT='%F{cyan}%m%f:%F{blue}%~%f%# '

alias ll='ls -alF'
alias la='ls -A'
ZSHRC

RUN chsh -s /usr/bin/zsh root

WORKDIR /root
CMD ["/bin/zsh", "-l"]

# The harness seam (D3). HARNESS has no default on purpose: an image with no
# harness chosen is a build error, not a silent no-op. The payload contexts are
# materialised by bin/devbox from the agent's own checkouts and stamped here, so
# the image names no version (0004 D2/D3); a harness that needs none of it —
# `none` — is handed the empty sentinel context instead. The stamp default is a
# word, not empty: "built by hand, never stamped" must not equal a `none` box's
# label, or a stale image would be reused as if it were current.
ARG HARNESS
ARG AGENT_STAMP=unstamped
ARG PIEXT_SOURCE=
ARG SKILLSET_SOURCE=
ARG BROWSER=headless
LABEL devbox.agent.stamp=$AGENT_STAMP
COPY --from=piextensions / /opt/devbox/payload/pi-extensions
COPY --from=skillset / /opt/devbox/payload/skillset
COPY harnesses/${HARNESS}.sh /opt/devbox/harness.sh
RUN sh /opt/devbox/harness.sh
