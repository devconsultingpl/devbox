# 0003 — the toolchain layer is part of the stamp

**Status:** accepted (2026-11-26). Amends
`docs/decisions/0002-agent-payload-by-source-content.md`; filed from
`docs/plans/completed/0005-default-image.md` (Appendix A).

## Context

ADR 0002 identifies what a box carries by a content stamp: the two payload
sources, the harness name and the browser mode. Everything else that shapes the
image — `images/*/Dockerfile`, `harnesses/*.sh`, the profile that selects them —
was outside it, and consequence 4 stated the discipline that created: *a change to
this repo's own Dockerfiles or harnesses is outside the stamp and needs
`--rebuild`*. While the image was one Ubuntu layer with a harness on top, that was
a small, rarely-taken risk.

Plan `0005` changes the premise. The default image carries four third-party
toolchains and a pinned Quicklisp dist, and the harness carries pinned node, pi and
playwright versions. Every one of those pins exists so the box is reproducible, and
a pin a stale image silently ignores is worse than no pin: it reads as reproducible
and is not. `--rebuild` is exactly the habit that survives in documentation and
dies in practice.

## Decision

The stamp covers the toolchain layer: a digest of the profile file, every
`images/*/Dockerfile` and every `harnesses/*.sh`, alongside the payload sources,
the harness name and the browser mode. `up` therefore rebuilds whenever the thing
that builds the image changes, and `--rebuild` remains available as an override
rather than a required habit.

## Consequences

- A version bump, an added apt package or a changed install recipe is a one-line
  edit that rebuilds itself. The image cannot claim a stamp its content does not
  have.
- Editing any `images/*/Dockerfile` now rebuilds every profile that consumes it,
  not only the one in use. Builds are cached from the changed layer down, so the
  cost is that layer's own work — an apt-line edit rebuilds the harness layer above
  it, a version pin rebuilds only its own step.
- The stamp string keeps its shape (16 hex characters), so `devbox doctor`, the
  image label and the terminal-artifact citation (`0004` criterion 8/9) are
  unchanged in form.
- The build-time verification `RUN` in `images/default/Dockerfile` — every tool
  invoked on a non-login shell at build — is part of this decision, not polish:
  with the toolchain in the stamp, a broken pin means every box rebuilds into the
  same breakage, so the failure has to land in `docker build`.
- ADR 0002's accepted cost is restated with plan `0005`'s measurement, since that
  record's point is that the cost is stated rather than discovered.
