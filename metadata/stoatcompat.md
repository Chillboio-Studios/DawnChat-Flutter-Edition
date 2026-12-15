# Stoat compatibility baseline — DawnChat Flutter client

Upstream repo: https://github.com/stoatchat/for-web (web client whose
features are mirrored into this Flutter client)

- Fork point / last fully ported commit: `6425e83f54d6a87c10d023b696dc8d74a51621dc` (2026-09-24)
- Port target as of 2026-12-14: upstream `main` (2026-12-13)
- Port status: COMPLETE as of 2026-12-14 — voice integration, quick
  switcher, message sync/ack semantics, moderation UI with live timeout
  expiry, backend-synced notification settings with timed mutes all ported.
  Analyzer: 0 errors, 0 warnings. Integration commit 269711a.
- Fork extensions beyond upstream: timed mutes (muted_until) with
  exact-time client-side expiry re-evaluation

When finishing a port batch, update "last fully ported commit" and record
intentionally skipped commits in `port-status.md` with the reason.
