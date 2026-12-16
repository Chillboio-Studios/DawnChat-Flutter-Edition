# Flutter port status — honest tracking (replaces the overclaimed COMPLETE)

The stoatcompat.md "COMPLETE" claim was inaccurate: it covered the cluster
waves that ran (voice, quick switcher, message sync, moderation,
notifications+timed mutes) but not the full upstream feature set. This file
is the real tracking.

## Verified gaps vs upstream main @ 2026-12-13 (as of 2026-12-15 audit)

Release blockers (owner decision: cannot release before these land):

1. **Multi-account switching** — nothing exists: no multi-session storage,
   no switcher UI, no per-account storage isolation (drafts/settings/
   favourites are global keys), no per-account push isolation.
   Upstream: da8dd844 (#1217) + four fix rounds.
2. **Favourites don't sync** — GIF/emoji favourites are local-only
   (`favourites.store` not in syncKeys). Upstream: 5b677514 (#1714).
3. **Drafts memory-only** — no persistence, no queued-message UI.

## Verified present (do not redo)

Configurable general keybinds (0cedcb1 + 817e88c + a25b8cc, upstream d5c36254/#1857):
shared general/voice keybind engine, upstream default navigation/chat/
quick-switch/voice sequences, conflict and hold-action semantics, composer
Escape priority, configurable Settings > Keybinds UI, and channel navigation
driven through the keybind layer rather than hardcoded shortcuts. Overrides use
the existing device-global `keybinds.*` settings keys; regression coverage is in
`project/test/keybinds_test.dart`.

Native Discover directory (1e2c1ba + b9f9de9): the old native stub/iframe path is
replaced with a native servers/bots directory, search/tag filtering, server
cards, bot cards, and in-app invite/bot add flows using the Go API. Directory
listings are parsed from stt.gg's public embedded Next.js data because neither
the Go API nor upstream web expose a documented public Discover JSON endpoint;
this is an external service dependency and the UI degrades to an explicit
unavailable/refresh state when that payload is absent. Regression coverage is in
`project/test/discover_directory_test.dart`.

Onboarding completion (6b37df9): post-login `/onboard/hello` gating now works
for every login transition, username completion stores the authoritative
`APIUser` response, cancel signs out instead of looping, and first-run
early-access plus notification-rationale sheets are shown before entering the
app. The web upstream currently implements only the username modal; the two
sheets are Flutter-native completions of the release requirement rather than
copied upstream UI.

View-as-role preview (e7c634a, upstream 7f852e70/#1733 + 1719a68b/#202):
stand-in permission calculation suspends owner/privileged grant-all, hidden
channels drop out of channel lists/unreads/navigation, history+search+pins
gate behind ReadMessageHistory, previewed servers are read-only with a
pre-network ViewingAsRole API guard (ack/search exempt), persistent banner
with change/stop actions, and entry points in server menus, the roles
overview, the everyone row and the role editor. Mirrored upstream
viewAs.test.ts matrix in project/test/view_as_role_test.dart.

Small-items parity batch (e9dd621): managed roles are identified and cannot
be deleted in the role editor, bot default permissions use the keymap
permission editor, group ownership can be transferred from group settings,
unread server folders expose mark-as-read, and accessibility font scaling is
implemented as a composable MediaQuery scaler. `project/lib/src/ui/font_scale.dart`
documents the one-line root `app.dart` integration point because that file is
owned by parallel work.

Voice incl. real PTT/PTM with desktop global keybind capture, voice
messages with waveform (ahead of web), quick switcher, timed mutes wired
to backend (muted_until), moderation with live timeout expiry, server
folders + drag/drop, full server settings (roles/emojis/webhooks/invites),
message search, rich embeds, desktop shell (tray/updater/autostart),
i18n+RTL, age/geo gate, embedded admin panel (20 pages — ahead of web),
keymap permissions (com.dawnchat.permissions.* — Go-backend compatible).

## Rules for agents

- Update this file when a gap lands: move it to present with the commit ref.
- NEVER claim completeness without existence-verification in source.
