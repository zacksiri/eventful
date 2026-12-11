# Changelog

Each release has a dated section, `## <version> — YYYY-MM-DD`, that becomes the
notes of its GitHub Release (see `.github/release-runbook.md`). Releases up to
3.3.0 are described in their GitHub Releases.

## Unreleased

- CI runs format, warnings-as-errors compile, strict Credo and the test suite on
  Elixir 1.19 / OTP 27, with tool versions pinned in `mise.toml`.
- Hex releases are published from GitHub Actions through Hex workload identity
  when a `release/<version>` pull request is merged into `master`; no Hex API
  key is stored.

## 3.3.0 — 2025-12-14

- Now handles State updates as changeset error.
