# Flutter port status — honest tracking (replaces the overclaimed COMPLETE)

The stoatcompat.md "COMPLETE" claim was inaccurate: it covered the cluster
waves that ran (voice, quick switcher, message sync, moderation,
notifications+timed mutes) but not the full upstream feature set. This file
is the real tracking.

## Verified gaps vs upstream main @ 2026-12-13 (as of 2026-12-15 audit)

Release blockers (owner decision: cannot release before these land): the
three blockers identified in the 2026-12-15 audit have landed and are listed
below. Add newly-verified gaps here only after checking that they really are
absent in source.

## Verified present (do not redo)

Multi-account switching (b321558 + 5a86857 + 635748c, upstream da8dd844/#1217
plus follow-up fixes): sessions are indexed by instance host and user id, the
legacy single-session store migrates, duplicate logins are rejected, accounts
can be added/stowed/switched/removed from the account switcher, and first
gateway Ready marks sessions durable. Account-local settings, layout, sync,
push, favourites and draft keys are physically isolated per account with orphan
cleanup; switching serializes auth operations, unbinds/rebinds push per token,
expires invalid sessions without reconnect loops, and rejects interrupted login
responses instead of applying them to the wrong account/host. Regression
coverage is in `project/test/account_storage_test.dart`.

Favourites sync (5a86857 + 635748c, upstream 5b677514/#1714):
`favourites.store` is account-scoped and participates in backend sync using the
web shape for GIF favourites, emoji favourites and decaying emoji usage. Sync
comparison is semantic rather than JSON key-order dependent, failed uploads
requeue into the producing account, and locally-carried GIF id/dimension/image
metadata is validated independently so malformed or forward-incompatible
entries do not poison the synced store.

Persistent drafts and queued sends (5a86857 + 635748c): composer text, reply
intents and attachment metadata persist per account/channel across restarts
and account switches; dead-channel drafts are pruned at Ready. Restored
attachment placeholders preserve their original size for accounting but are
visually marked as not uploaded and cannot be sent until the file is added
again. Message sending already uses idempotency nonces with pending/failed
queued rows plus retry/delete actions; regression coverage is in
`project/test/account_draft_store_test.dart`.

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
listings now come from the active instance's first-party `/discover/servers`
and `/discover/bots` endpoints through `ApiClient`; media is resolved through
the instance file service using each APIFile's tag. The former csinvite/stt.gg
scraping dependency, hardcoded Stoat CDN URLs, and external-directory copy are
removed, and the UI degrades to an explicit unavailable/refresh state when the
API payload is unavailable or malformed. Regression coverage is in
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

Desktop/mobile platform parity batch (a77d9e5, 8c48e98, fcf47f4, 34efb89,
12ac7de): role hierarchy is enforced for role editing, ordering, deletion,
assignment, and permission editing using upstream rank semantics; desktop
launches are single-instance with second-instance focus forwarding; unread
mentions/channels drive native Windows/Linux/macOS badges; the Discord RPC
settings toggle is backed by `dart_discord_presence` 1.2.2; and Android
SEND/SEND_MULTIPLE text/media shares open a permission-filtered channel
picker that stages content in the composer draft for explicit sending.
Regression coverage for the share picker is in
`project/test/share_target_test.dart`.

UX parity batch (692ec86, 46702a4, d45f8bf, 53a1195, f00d0e6, 69a7d4f,
8f0350c, 9c91ca1): the message list now exposes an off-screen unread/mention
jump callout tied to actually viewing the newest message; persistent drafts are
enumerable from a `/drafts` directory; phone-sized layouts have Android-style
Communities/Conversations/Overview bottom navigation with channel-view
immersion; unread channels can be triaged in a three-card catch-up deck that
marks read or keeps unread; desktop pointer hover over message avatars,
usernames, member rows, and mentions previews the rich user card while clicks
retain the existing persistent card/profile behaviour; and custom theme CSS is
scoped into validated Material colour-role overrides rather than arbitrary
CSS. Regression coverage is in `project/test/account_draft_store_test.dart`,
`project/test/hover_user_card_test.dart`, and
`project/test/theme_overrides_test.dart`.

Virtual microphone parity assessment: upstream's PipeWire virtual microphone
is an Electron-specific workaround, not a user-facing feature that needs a
separate Flutter device. The locked `flutter_webrtc` 1.6.3 implementation
captures system audio directly on Windows (WASAPI loopback) and Linux
(PulseAudio monitor loopback), and `VoiceManager` already passes
`captureScreenAudio` for screen shares. No additional virtual-microphone
implementation is therefore required for the supported desktop parity scope.

Voice incl. real PTT/PTM with desktop global keybind capture, voice
messages with waveform (ahead of web), quick switcher, timed mutes wired
to backend (muted_until), moderation with live timeout expiry, server
folders + drag/drop, full server settings (roles/emojis/webhooks/invites),
message search, rich embeds, desktop shell (tray/updater/autostart),
i18n+RTL, age/geo gate, embedded admin panel (20 pages — ahead of web),
keymap permissions (com.dawnchat.permissions.* — Go-backend compatible).

Polish/diagnostics parity batch (7a9771b, 1c18d89, e6c342b, 4c81bce,
ea66326): Advanced settings no longer contain dead experiment placeholders —
the Flutter codebase has no generic feature-flag store, its GIF picker is
already real, and plugins do not exist to gate — so the surface now exposes
only real toggles plus copyable non-secret diagnostics and image-cache
inspection/clearing. Phone-sized incoming calls use a full-screen in-app
accept/decline surface; the floating call PiP gains tap-to-expand/re-entry;
macOS custom frames reserve native traffic-light space instead of duplicating
caption controls; and live message windows are bounded at 250 messages per
open channel without breaking backwards paging. Text-field edit menus and
composer markdown syntax styling were existence-verified as already present
(`ImagePasteRegion`'s adaptive edit menu and `MarkdownEditingController`).
Remaining native Android call gaps are lockscreen full-screen intents and OS
notification answer/decline actions, which require SDK-verified native work.

Android mobile parity batch (ca2093b, 9039f17, d2b27cd, 58c3eed, 392bd85,
eef3e6b, 4a7a20a, b8da9e5): reaction chips expose Android-style per-emoji
reaction sheets with counts, metadata, reactor resolution and own-reaction
removal; custom/unicode emoji expose copy, attribution, origin and favourite
controls; non-desktop external links use the URL info sheet with deceptive
link warnings; profile mutual friends/servers/groups are fully fetched rather
than partial-cache only; compact/tablet member buttons open a modal member
list while webhook-authored messages open the correct webhook explanation
sheet; self server-identity editing follows owner/RemoveNickname/RemoveAvatar
capability rules and supports account-local discriminator/avatar display
preferences; and tablet/compact-height layouts use a combined modal
navigation drawer instead of either desktop split navigation or phone-only
bottom navigation.

Production-blocking correctness batch (ad98148, 59c74a8, 1c005eb, bd7f238,
195c10e, f8f9ffb, c013170, 2293594, b4fd31d, bd955e6): conversation-start is
now positive proof tracked by the store instead of a length heuristic, so
catch-up deck preview windows can no longer dead-end history paging; newest-end
window trimming exempts pending/failed rows so sent messages cannot vanish;
Android shares queue instead of discarding each other and oversized files are
refused up front against the server upload cap instead of OOMing; owners can
manage legacy unranked roles again; drafts typed during the account-switch
null-scope window are adopted instead of silently dropped; deceptive-link
warnings normalize both sides so honest autolinks no longer cry wolf; the
incoming-call overlay is suppressed when already in that call (any device);
individual session revocation collects the required MFA ticket (matches
canonical Rust); GET /auth/mfa and GET /auth/account drop trailing slashes and
discover submission uses the canonical PUT, aligning the client with the Go
backend's exact paths; and desktop second-instance launches forward deep-link
arguments into the running primary instance.

Voice moderation client support (7dec776): server-initiated voice moderation
now reaches the local client end-to-end. UserMoveVoiceChannel reconnects the
moved user with the server-issued url+token (no redundant probe/join_call)
and plays the previously dormant user_moved sound; a VoiceChannelLeave
targeting the local user fully resets the voice session instead of stranding
the UI in a stale disconnected state; the permission calculator applies
member can_publish/can_receive restrictions exactly like the backend
(administrators included, owners/privileged exempt), and VoiceManager mirrors
them onto the local publisher — losing a publish permission force-unpublishes
mic/camera/screenshare, a lifted mute resumes the mic when micOn intent
persists, and camera/screenshare toggles are permission-gated. Also fixed:
_clearKey mapped CanPublish/CanReceive to non-existent member keys so lifted
mutes never cleared locally, and the move-to-channel picker missed
VoiceChannel-type channels. Regression coverage is in
`project/test/voice_restrictions_permissions_test.dart`.

Phone navigation unification: the dual navigation on phones is retired in
favour of the single rail + sidebar system every platform shares. With no
channel open the navigation surface fills the screen (server channel browsing
at `/server/x`, home/DM browsing at `/conversations`); with a channel open the
identical surface slides in as the drawer over the chat. The phone-only
implementations are deleted: `ServerChannelsScreen` (full-screen channel list)
and the communities server-list page — `/communities` now forwards to the
last-viewed (tracked via `layout.lastServer`) or first joined server, rendering
only for zero-server accounts as the create-or-join empty state. The
communities bottom tab targets the same server-browsing surface, server
browsing is a tab root for system-back purposes, and the drawer closes on every
navigation. The shared `ServerSidebar` gains the mobile-only features it
lacked — collapsible category headers (same `layout.collapsedCats` keys) and
phone-sized 48px channel rows — so no functionality was lost with the deleted
pages. Admin panel access on phones is the rail's admin entry, now persistent
on every browsing screen exactly like desktop. Regression coverage is in
`project/test/mobile_nav_shell_test.dart`.

Realtime resilience batch (fcc0d3b, fee9395 + keepalive): the gateway
transport verifies ping/pong liveness — one full ping interval with zero
inbound frames proves the TCP connection dead and forces an immediate
reconnect, closing the half-open-socket hole where OS sleep blackholed
events while the app appeared connected; resuming after 30s+ in the
background forces the same reconnect instead of waiting for the watchdog;
and a re-Ready now backfills every live channel forward from its newest
known message id through the `after` cursor (multi-page gaps, merge-by-id,
detached/jumped windows skipped) so events missed during any disconnect
heal instead of staying invisible until restart. Unread badges everywhere
(server rail entries, folder pills, desktop app badge) apply catch-up
triage semantics: DM/Group unreads always count, server channels only when
pinged. On Android a dedicated foreground service (`RealtimeService`,
dataSync type) keeps the process — and with it the websocket — alive in
the background, controlled by the "Keep connection active" toggle in
notification settings (default on, silent ongoing notification; failures
are silent no-ops since the reconnect+backfill path stays correct without
it). Reconnects themselves are now resumable end-to-end (0d64ce2 with Go
events ff29f1c): connections opt in with `resumable=1` and present the
single-use resume token from the most recent Ready; when the pod still
holds the connection's zombie the server answers a minimal resumed Ready,
replays exactly what the dead socket missed in order, and adopts the
zombie's still-current topic set instead of rebuilding the full state.
Resumed Readys never replace in-memory state, fallback full Readys stay
authoritative, and legacy clients without the opt-in are byte-for-byte
unaffected. Regression coverage is in `project/test/reconnect_backfill_test.dart`,
`project/test/badge_triage_test.dart` and `project/test/resume_ready_test.dart`.

## Rules for agents

- Update this file when a gap lands: move it to present with the commit ref.
- NEVER claim completeness without existence-verification in source.
