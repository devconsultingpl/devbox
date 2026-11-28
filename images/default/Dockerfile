# syntax=docker/dockerfile:1
# devbox default — the working toolchain. One image carrying what ordinary work
# needs (SBCL, slr, qlot, quicklisp, ocicl, Roswell, python3, node/playwright,
# jq, make/gcc, psql client) so a project-specific layer is the exception rather
# than the starting point (plan 0005 D1).
#
# Toolchain only: this file names no agent and no harness — the harness slot is
# filled by images/base, which runs one script selected through ARG HARNESS
# (0001 D2/D3), so `none` stays agent-free and a new harness is one more file.
#
# D9 — every tool is the current upstream release, pinned by ARG, not whatever
# the Ubuntu freeze left behind. SBCL is built from source because upstream
# publishes no arm64 binary; the distribution's sbcl is only the bootstrap host.
#
# The base layer arrives as the named build context `base`, and slr's private
# source as `slr` — never vendored here, never fetched with a credential (I4, I5),
# never mounted from the host (I1).
FROM base

ARG DEBIAN_FRONTEND=noninteractive

# libc6-dev is explicit: under --no-install-recommends `gcc` alone ships no libc
# headers, and the SBCL build fails on `stdio.h` (measured 2026-11-26).
#
# The compiler and the dev headers stay in the shipped layer on purpose (decided
# 2026-11-27): they cost ~250 MB and buy `npm rebuild`, CFFI-based Lisp libraries and
# `pip install` of anything with a C extension. Removing them turns the first such
# build into a mid-session stall plus an image rebuild, which is the trade this box
# refuses. libssl-dev and libpq-dev are here for the same reason.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      sbcl python3 python3-pip python3-venv \
      make gcc libc6-dev libssl-dev libpq-dev postgresql-client \
      zip bzip2 automake texinfo \
 && rm -rf /var/lib/apt/lists/*

# D2a — the tools below install into /root/.local/bin and /root/.roswell/bin, and
# ~/.zshenv is zsh-only while pi's bash tool is not zsh. Without this they exist
# and are unreachable (measured: `ocicl version` → `not found`).
ENV PATH=/root/.local/bin:/root/.roswell/bin:/usr/local/bin:/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin

# D9 — the newest SBCL. `make.sh` bootstraps it from the distribution's own
# (`--xc-host`), `install.sh` puts it in /usr/local, and the bootstrap package is
# then purged so exactly one SBCL answers to `sbcl`. Measured 2026-11-26: 118 s.
ARG SBCL_VERSION=2.6.9
RUN mkdir -p /usr/local/src \
 && curl -fsSL "https://downloads.sourceforge.net/project/sbcl/sbcl/${SBCL_VERSION}/sbcl-${SBCL_VERSION}-source.tar.bz2" \
      | tar -xj -C /usr/local/src \
 && cd "/usr/local/src/sbcl-${SBCL_VERSION}" \
 && sh make.sh --prefix=/usr/local --xc-host='sbcl --dynamic-space-size 4096' \
 && sh install.sh \
 && cd / \
 && find "/usr/local/src/sbcl-${SBCL_VERSION}" -depth -delete \
 && apt-get purge -y sbcl \
 && [ "$(command -v sbcl)" = /usr/local/bin/sbcl ] \
 && sbcl --version | grep -qF "${SBCL_VERSION}"

# slr is installed *after* SBCL: its core is compiled against this image's SBCL,
# and a core built by another version is stale. The source tree stays where
# install.sh left it — it is slr's own reference copy, not build residue.
COPY --from=slr / /usr/local/src/slr
RUN sh /usr/local/src/slr/install.sh --prefix=/usr/local \
 && slr version

# qlot is a project-local Quicklisp; its launcher symlinks /usr/local/bin/qlot
# into this tree and every project's .qlot/qlot.conf names it, so /opt/qlot is
# durable, not scratch space (measured: removing the tree breaks the command).
# `qlot --version` prints and then exits 255 on SBCL 2.6.9 while install/exec
# exit 0, so the check reads the output and never the status.
ARG QLOT_VERSION=1.8.4
RUN curl -fsSL "https://github.com/fukamachi/qlot/releases/download/${QLOT_VERSION}/qlot-${QLOT_VERSION}.tar.gz" \
      | tar -xz -C /opt \
 && ( cd /opt/qlot && sh scripts/setup.sh && sh scripts/install.sh ) \
 && qlot --version 2>&1 | grep -qF "Qlot ${QLOT_VERSION}"

# ocicl has no arm64 package — upstream's deb/rpm repository is x86_64 only — so it
# is built here with the SBCL that ships in this image. `ocicl setup` installs the
# runtime that ~/.sbclrc loads.
ARG OCICL_VERSION=v2.21.0
RUN curl -fsSL "https://github.com/ocicl/ocicl/archive/refs/tags/${OCICL_VERSION}.tar.gz" \
      | tar -xz -C /tmp \
 && ( cd "/tmp/ocicl-${OCICL_VERSION#v}" && sbcl --load setup.lisp ) \
 && find /tmp/ocicl-* -depth -delete \
 && ocicl version | grep -qF "${OCICL_VERSION#v}" \
 && ocicl setup

# Roswell ships a prebuilt per-platform release; that archive is source-shaped
# (roswell/ros, roswell/lisp, Makefile), so `make install` is what places the
# binary and its Lisp files. It uses the system SBCL — never `ros install sbcl`,
# which would put a second implementation store on PATH.
ARG ROSWELL_VERSION=v26.10.119
RUN case "$(dpkg --print-architecture)" in \
      arm64) ros_arch=arm64 ;; \
      amd64) ros_arch=x86_64 ;; \
      *) echo "unsupported arch: $(dpkg --print-architecture)" >&2; exit 1 ;; \
    esac \
 && mkdir -p /usr/local/src \
 && curl -fsSL "https://github.com/roswell/roswell/releases/download/${ROSWELL_VERSION}/roswell-${ROSWELL_VERSION#v}-linux-${ros_arch}.tar.bz2" \
      | tar -xj -C /usr/local/src \
 && make -C /usr/local/src/roswell install prefix=/usr/local \
 && find /usr/local/src/roswell -depth -delete \
 && ros --version

# jq is two minor versions ahead of the distribution's 1.7; upstream publishes a
# static per-arch binary, which is the whole installation.
ARG JQ_VERSION=1.8.2
RUN case "$(dpkg --print-architecture)" in \
      arm64) jq_arch=arm64 ;; \
      amd64) jq_arch=amd64 ;; \
      *) echo "unsupported arch: $(dpkg --print-architecture)" >&2; exit 1 ;; \
    esac \
 && curl -fsSL -o /usr/local/bin/jq \
      "https://github.com/jqlang/jq/releases/download/jq-${JQ_VERSION}/jq-linux-${jq_arch}" \
 && chmod 0755 /usr/local/bin/jq \
 && jq --version | grep -qF "${JQ_VERSION}"

# The dist is pinned by date rather than accepting whatever beta.quicklisp serves
# today, so two images of the same Dockerfile carry the same library versions.
ARG QUICKLISP_DIST=2026-01-01
RUN curl -fsS http://beta.quicklisp.org/quicklisp.lisp -o /tmp/quicklisp.lisp \
 && sbcl --non-interactive --load /tmp/quicklisp.lisp \
      --eval "(quicklisp-quickstart:install :dist-url \"http://beta.quicklisp.org/dist/quicklisp/${QUICKLISP_DIST}/distinfo.txt\")" \
 && rm -f /tmp/quicklisp.lisp \
 && sbcl --non-interactive --load /root/quicklisp/setup.lisp \
      --eval '(princ (ql-dist:version (ql-dist:find-dist "quicklisp")))' \
      | grep -qF "${QUICKLISP_DIST}"

# D3 — written at build, like ~/.zshenv: never mounted, never copied from the host
# (0001 D9). ocicl's auto-download is gated on the project marker, so an ocicl
# project can resolve a missing transitive dependency while any other directory
# keeps an ASDF miss as the error the agent should read.
COPY <<'SBCLRC' /root/.sbclrc
#-quicklisp
(let ((quicklisp-init (merge-pathnames "quicklisp/setup.lisp" (user-homedir-pathname))))
  (when (probe-file quicklisp-init) (load quicklisp-init)))

#-ocicl
(when (probe-file #P"/root/.local/share/ocicl/ocicl-runtime.lisp")
  (load #P"/root/.local/share/ocicl/ocicl-runtime.lisp"))
#+ocicl (setf ocicl-runtime:*download* (and (probe-file "ocicl.csv") t))

(require 'asdf)
(push ".qlot" asdf::*default-source-registry-exclusions*)
(asdf:initialize-source-registry)
SBCLRC

# The toolchain proves itself here, on a non-login shell — the shell pi's bash
# tool gets. A pin that cannot answer is a build failure, not a session failure.
RUN set -eu; for probe in "sbcl --version" "slr version" "qlot --version" \
      "ocicl version" "ros --version" "python3 --version" "jq --version" \
      "make --version" "cc --version" "psql --version" "rg --version"; do \
      printf '%-22s ' "$probe"; $probe 2>&1 | head -1; done
