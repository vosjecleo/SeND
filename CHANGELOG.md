# Changelog

Changes are listed newest first. Each entry describes that release, including
its known limitations at the time. For current issues, see [Known issues](KNOWN_ISSUES.md).

## SeND 0.9.45 build 149 - Audio and VC update (2026-12-10)

- Bring audio processing and microphone gate controls into the call settings.
- Start screen sharing from the bottom controls and choose whether to include
  audio before opening the source picker. Request a separate audio track on
  Linux, Windows and supported browsers. Native mobile screen sharing remains
  video-only.
- Right-click a call tile to adjust voice and stream audio separately, even
  while the video is pinned or fullscreen.
- Show muted microphones and draw the speaking outline above the tile content.
- Centre member names beside their avatars when there is no status to show.
- Exclude SeND playback from Linux screen-share audio. Set screen-share
  resolution and frame rate before sharing, and adjust the target while live.
- List people under their voice channel. On supported Linux desktops, show
  a click-through voice overlay with speaking and microphone-mute indicators.

## SeND 0.9.44 build 148 (2026-12-10)

- Show the notes for every skipped build when updating, newest first in
  one scrollable list.
- Keep the selected Steam or Proton game while it is still running when
  focus moves away. Ignore SeND's own window in Hyprland activity detection.

Latest only; Stable is unchanged. No client database migration or homeserver
update is required.

## SeND 0.9.44 build 147 - Hotfix (2026-12-10)

- Give Deltie signup its own screen, with more room for the Yivi and
  invitation forms and a clear way back to sign-in.
- Remove the extra scrollbar from web sign-in and fix its password
  visibility icon. Keep browser autofill working.

Latest only; Stable is unchanged. No client database migration or homeserver
update is required.

## SeND 0.9.44 build 146 (2026-12-09)

- Add Yivi verification, invitation signup and recovery by verified email for
  Deltie accounts. Availability follows Deltie's server policy. Existing
  accounts can still sign in without verification, and other homeservers
  keep their own registration and recovery flows.
- Show GIF favourites from newest to oldest.
- Keep media attached when editing a caption.
- Show in-app join and leave alerts when enabled in room event settings.
- Keep sharing a running game when switching focus back to SeND.

Latest only; Stable is unchanged. No client database migration is required.

## SeND 0.9.43 build 145 (2026-12-05)

- Recognize more standalone games on Windows and Linux. Prefer active games
  and apps for sharing without letting background utilities take over.
- Prefer the running game's icon when available and keep the old lookup as
  a fallback. Keep native music activity available through short player
  lookup failures and refresh visible activity without reopening a chat.
- Keep small inline images and videos at their source size, within timeline
  limits, and preserve their aspect ratio. Keep desktop file and audio cards
  compact on wide screens.
- Let Arch previews install the signed release even at the same build number.
- Add the hosted-service [Privacy Notice](PRIVACY.md) and [Terms of Use](TERMS.md)
  to the repository. Deltie's default media allowance is 5 GiB per account.
  In-app acknowledgement is not part of this release.

Latest only; Stable is unchanged. No client database migration or homeserver
update is required. Legacy media deletion remains unresolved.

## SeND 0.9.43 build 144 (2026-11-28)

- Click or tap your own profile status to edit it directly. Add one Unicode
  or custom pack emoji, with or without status text.
- Show a live game or app before music in compact status lines, and fall back
  to custom text when there is no live activity. Keep the status emoji next
  to the activity. Full profiles still show status and activity separately.
- Keep saved status text when a presence update omits it, and prevent older
  presence writes from overtaking an explicit status edit.
- Show the Offline badge on full profiles even when a status is saved. Center
  the presence badge on the banner edge and separate the thought bubble dots.

Latest only; Stable is unchanged. No client database migration or homeserver
update is required.

## SeND 0.9.43 build 143 - Hotfix (2026-11-27)

- Keep mobile presence while SeND is still visible but briefly loses focus.
  Restore online status when returning to the app without requiring a message
  or typing. Read receipts still require app focus.
- Restore the local phone badge while its server update is pending. An online
  desktop still takes precedence.
- Improve Windows detection when a running game's executable path is hard to
  read or Steam uses an alternate library path.

Latest only; Stable is unchanged. No client database migration or homeserver
update is required. The Pixel gesture and WARDOGS still need device checks.

## SeND 0.9.43 build 142 (2026-11-26)

- Refresh activity on visible surfaces even when the desktop window is
  unfocused. Refresh Home when it comes back into view, without changing
  when messages are marked read.
- Prefer a regular desktop badge when desktop and phone are both online. If
  desktop is away and the phone is online, show the phone badge. Show custom
  statuses in the user island and keep activity labels short outside profiles.
- Group mobile server members by role and presence, keep admin badges visible,
  and keep row spacing consistent as members come online or go offline.
- Recognize Minecraft Java and Bedrock on Windows, and match running games
  from local Steam, Epic, GOG, Xbox, Battle.net, EA and Ubisoft install records.
  Load optional icons separately, explain sharing blocks in Settings, and
  keep Spotify playback separate from game activity.
- Count controller movement and button changes toward the desktop Away timer.
  A connected controller with no input does not keep you online. This covers
  Linux joystick devices and Windows XInput-compatible controllers.

Latest only; Stable is unchanged. No client database migration or homeserver
update is required. Physical controller and launcher checks remain open.

## SeND 0.9.43 build 141 (2026-11-25)

- Add editable caption bars and free text to photos and videos, with separate
  text and outline colours. Start cropping unlocked, add a markup eraser,
  and allow pinch or scroll zoom anywhere in the preview without drawing.
- Show 50 items per Media page, keep viewed pages in order as older results
  load, and show the page total once known. Recover missing image thumbnails
  on demand without downloading full videos.
- Let users enter an age cutoff and review individual uploads before pruning.
  Reuse chat thumbnails and locally available attachment metadata. Selective
  deletion requires the updated storage module; encrypted previews still
  require the local message and its keys.
- Update presence as soon as Matrix delivers it. Use typing, messages and
  public read receipts to prompt bounded recovery checks without guessing that
  someone is Online. Refresh phone badges from visible chat headers.
- Give the desktop user island the same status and activity subtitle as DMs.
  Prefer Wayland session idle reporting on Linux and avoid treating time away
  from SeND's own window as proof of inactivity.
- Open notification targets over Settings and forum posts, use server avatars
  for forum notifications, and retain recovered replies across proven timeline
  overlap. Keep real history gaps separate.
- Recover X GIF clips through Deltie's preview relay for Deltie accounts when
  the ordinary preview lacks the clip. Keep GIF autoplay and reduced-motion
  preferences, and hide inline playback controls while videos are playing.
- Mirror installable Android APKs on Deltie, with a signed checksum list that
  matches the mirrored files. Android App Bundles remain on GitHub.

Latest only; Stable is unchanged. The Android AudioTrack experiment remains
preview-only. No client database migration is required.

## SeND 0.9.42 build 140 - Hotfix (2026-11-11)

- Repair contacts remaining Online indefinitely after a missed presence update.
  Read the homeserver's presence endpoint rather than treating SDK/database
  cache entries as fresh. Keep immediate sync updates, reconcile visible contacts
  at most once a minute and refresh after resume/reconnect. Presence reads do not
  reload profile images or delay profile rendering.
- Bound and coalesce presence requests. Reject late responses after newer sync
  updates, account changes or disposal; stop queued work in the background.
  Network errors retain last-known presence with backoff, unsupported endpoints
  remain compatible, and explicit loss of presence visibility hides stale status.
- Remove the hidden 12/24 MiB video-preset ceilings and the duration-based size
  rejections on Android, desktop and PWA. Smaller now targets 1.5 Mbps and
  Balanced 4 Mbps without reducing bitrate merely because the clip is longer.
  Keep the 512 MiB file allowance and native pre-allocation guard. Browser export
  retains its separate 128 MiB memory guard with a browser-specific explanation;
  input, decoded-resolution, duration and cancellation safeguards remain.
- Rebuild the browser video worker and add its bitrate-policy tests to web CI.

Latest only; Stable is unchanged. No database migration or homeserver update is
required. Existing accounts, sessions and encryption keys are retained.

## SeND 0.9.42 build 139 (2026-11-09)

Latest only. Stable remains unchanged; existing accounts, sessions and encryption
keys are retained.

- Refine DM and profile status sizes and phone-shaped cutouts, keeping member
  sizes and the offline ring. Use consistent 680:240 profile banners aligned through
  avatar centres, and continue the profile gradient behind transparent avatars.
- Resolve new reply previews and acknowledge read markers after timeline rows
  are admitted. Let cached quotes bypass older blocked lookups and recover
  missing keys for out-of-window originals without restoring an entire backup.
  Preserve timeline gaps, loaded history, scroll anchors and receipt privacy.
- Keep successfully left channels out of navigation while membership sync
  catches up, preventing them appearing in Home after their server disappears.
  Failed leaves remain retryable.
- Use one image/text Paste action, including image-only screenshot clipboards,
  and accept browser clipboard files with missing MIME metadata. Keep room-switch
  guards and ordinary text paste. Physical iOS confirmation is still needed.
- Name the conversation in search hints. Recover media-grid previews from
  cached images, accept incomplete optional thumbnail metadata safely and retry
  transient failures a bounded number of times. Browsing does not download
  originals; encrypted legacy media without thumbnails may need opening first.
- Share elapsed/total time displays and ten-second left/right double-tap seeks
  across video players. Keep scrubbing local until release, serialize queued
  seeks and preserve the chosen position through delayed decoder updates.
  Fullscreen reuses the existing player rather than restarting it at zero.
- Allow uploads up to 512 MiB per file after compression, with confirmation
  above 128 MiB. Keep separate batch-memory and homeserver limits, retain drafts
  when cancelled and mark only files that exceed the per-file allowance.
  Explicit file downloads accept the larger allowance; automatic preview and
  browser-playback limits remain unchanged.
- Add a shared room-details screen with Members, Media, Pins, Threads, Links
  and Files, plus search, notifications and room settings. Media/files/links
  reuse existing paginated search. Threads currently lists loaded-history roots.
- Resize and compress profile/room avatars to a 512-pixel longest edge,
  banners to 1920, call backgrounds to 1600, activity icons to 256 and stickers
  to 512. Preserve transparency and animation timing. Enforce chat-image preset
  limits after editing and even when resizing increases encoded size; explicit
  Original quality remains unchanged.
- Recognize Twitter GIF-as-MP4 media and loop it according to GIF autoplay and
  reduced-motion preferences. Recover missing FxTwitter media through its
  bounded status API without bypassing preview consent or network validation.
- Retire stale native video read-ahead transfers when seeking. Previously, two
  open transfers could fill the local proxy and make the next seek return HTTP
  503, which the decoder treated as EOF. Keep two active upstream transfers and
  bounded admission, reject malformed ranges before eviction and cancel streams
  when playback closes. Live forward/backward seeking now continues playback.
- Refresh the fresh-host installer with 512 MiB upload limits, custom profiles,
  MatrixRTC delayed cleanup, current media/push helpers, signed PWA deployment,
  read-only HTTPS checks and legacy Compose compatibility. Retain the optional
  12 GiB account allowance and confirmed pruning. Custom native builds can use
  their own Sunup gateway; official defaults are unchanged.
- Reject mismatched seek responses while retaining video-network safeguards.
  The matching PWA range/FxTwitter correction requires deployment of the updated
  preview bridge, separately from the web archive. Physical iOS screenshot paste,
  Android seek acceptance and a fresh-host installer run remain device/host checks.

## SeND 0.9.42 build 138 (2026-11-06)

- Shrink circular status indicators slightly without changing their avatar
  cutouts, leaving a wider outline. Retain the offline ring design and leave
  the approved mobile phone indicator unchanged.
- Place reply-preview avatars before the quoted sender's name and message on
  desktop and mobile. Keep their size, static rendering and reply-row height.
- Refresh reply previews as originals become available, without requiring a
  new message or reload. Cached quotes no longer wait for unrelated key-backup
  work. Retry temporary lookup failures a limited number of times and refresh
  encrypted originals when their keys arrive. Cancel pending work on navigation
  or account changes.

UI hotfix, Latest only. Stable, accounts, encryption sessions and server services
are unchanged.

## SeND 0.9.42 build 137 (2026-11-06)

- Forward text, files and whole photo galleries to another conversation.
  Reuse uploaded media and its encryption metadata without uploading it again.
  Keep gallery order and offer Forward directly below React.
- Give each new photo selection its own gallery identity. Separate uploads no
  longer merge accidentally, and messages arriving during an upload do not
  split the gallery. Deleting a gallery deletes all its message events, not the
  underlying server files. Keep pending-media sizing, alignment and corners
  consistent with delivered media.
- Add masonry GIF results, infinite scrolling and more categories. Favourite
  uploaded GIFs as well as KLIPY results, synchronize favourites and reuse saved
  media when sending them again. Show favourite stars in the picker and viewer.
  Cache only the first five category-result links locally for 12 hours, not GIF
  files or a searchable server-side index.
- Keep expression pickers above the mobile keyboard and below the status bar.
  Use arrows and Tab for mention completion as well as emoji completion. Remove
  duplicate expression options from the attachment menu.
- Stop hidden mobile chat fields taking keyboard focus. Cancel stale keyboard
  restoration when opening room or member lists, while keeping drafts and
  allowing deliberate search input. Dismiss profile-editor selection overlays
  when scrolling without changing the selection or closing the keyboard.
- Load small, static avatar thumbnails first, then upgrade cached images in
  the background. Fetch independent profile images concurrently. Keep reply
  previews visible while their original messages load, including sticker and
  out-of-window replies; one failed lookup no longer hides other quotes.
- Keep queued and delivered reply heights consistent, including Matrix's HTML
  reply fallback. Add small, static avatars after quoted names, preserve space
  between reply connectors and avatars, and align chat headers, gutters and
  typing indicators. Desktop retains its extra message spacing; mobile keeps
  its previous spacing.
- Replace Archive's back button with a slim Home row. Align both shortcut rows
  with DM avatars and labels. Make desktop history loading respond to scrolling
  without requiring the older-messages button for each page.
- Reorder settings around common tasks and expand server settings. Join
  accessible server rooms automatically, with a per-server opt-out and progress
  feedback. Mark unjoined channels without changing row spacing, hide creation
  controls when permissions prohibit the action, and preserve invite-only
  defaults. Correct directory visibility saving and server-room classification.
- Fix notification navigation opening the wrong room list, resolve inviter
  avatars, and label sticker notifications correctly. Restore sticker packs on
  resume and preserve local data when SDK initialization fails; genuine revoked
  sessions still require sign-in.
- Fit mobile call tiles without excess empty space. Preserve call membership
  through transient updates and retain interoperability with older clients.
  Fix native X/FxTwitter playback without relaxing video-network restrictions.
- Add green phone-shaped online indicators, enabled by default with a Privacy
  opt-out. Publish short-lived, device-owned signals only while the mobile app
  is active and online. Keep badges inside avatar bounds, cut out the avatar
  behind them, and use a gray ring for offline status.
- Set the Linux window title to SeND's version and the current room, including
  its server when applicable. Update GTK's actual window title as well as its
  header label; keep the application ID unchanged for desktop integration.
- Respect cross-signing trust when sharing message and MatrixRTC keys. Rotate
  legacy outbound sessions before sending, without deleting inbound sessions or
  recovery keys. Bound automatic media downloads and image decoding before
  cache limits apply. Pin and revalidate external native-video connections,
  including seeks and redirects, and block external playlist references.
- Move Sunup forwarding out of gateway request threads into a bounded, durable
  queue. Limit provider concurrency and admission for signup/test requests, and
  retain retries, expiry and endpoint cleanup. This requires the matching push
  worker update on self-hosted installations.

Latest only; Stable remains unchanged. Existing accounts, sessions and
encryption keys are retained. Forwarded media remains dependent on the original
upload, so deleting that file from server storage also affects its forwards.

## SeND 0.9.42 build 136 (2026-11-02)

- Keep disconnected history in separate timeline ranges with their own cursors
  and pending requests. Join ranges only after pagination proves overlap.
  Preserve loaded messages and scroll anchors without reintroducing trimming.
- Reject stale history responses after navigation or limited sync. Do not count
  pending local sends as stored history rows. Obtain pagination tokens for the
  retained range rather than borrowing a newer live range's token.
- Make Present resolve the live timeline and finish at the actual bottom after
  layout. Cancel older scroll restores that could pull the view back up. Load
  history through scrolling rather than exposing a manual gap button.
- Continue applying edits, reactions and redactions to retained older messages
  without inserting unrelated new rows. Assign decrypted events by identity,
  not by a list position that may have moved while awaiting a key.
- Highlight the source message while replying or editing. Clicking reply
  previews in the composer or timeline jumps to the target and briefly pulses
  its neutral hover background twice, temporarily overriding mention colours.
- Preserve reply-recipient highlighting after edits and allow self-reply
  highlights without self-notifications. Preview member, everyone and all
  mentions in blue while composing.
- Keep URLs clickable and underlined in plain and formatted messages, including
  reply bodies. Use conventional link colours separately from draft highlights.
- Place receipts after complete Unicode emoji characters and fixed-width custom
  emoji. Keep receipt, pin, bookmark and edit markers from adding another row.
- Remove mobile server-channel avatar placeholders. Align channel names beside
  the hamburger, add bottom safe-area padding to member lists and match desktop
  message-group spacing outside highlight backgrounds. Wrap long date labels
  safely at larger text sizes.
- Centre Archive's icon, label and count together and use a compact mobile row.
- Replace the composer with a short notice when room permissions prohibit
  posting. Reading and public/private read-receipt preferences are unchanged.
- Block RAW image editing before decoding and show an external-editor notice.
  Use file tiles, skip image/video preparation for RAW files and send their
  original bytes and MIME type as downloadable files.

Cleo tested the Linux and Android previews and approved publication. Final
Present, editing and colour refinements have regression coverage. Existing
accounts, sessions and encryption keys are retained; no database migration is
required. This release targets Latest only, leaving Stable unchanged.

## SeND 0.9.42 build 135 (2026-10-31)

- Keep pending messages visible until the matching Matrix event is mapped and
  decrypted. Preserve media previews during upload, prevent duplicate echoes,
  retain failed-send recovery and remove queued labels and message spinners.
  Bound the temporary handoff cache and release uploaded video bytes.
- Show image/video compression and attachment uploads in the same top progress
  panel, without another bar beneath the message. Reuse cached uploaded images
  and posters instead of briefly blanking or downloading them again.
- Size the desktop composer from the actual editor, including soft wraps and
  emoji. Keep multiline padding on desktop and mobile. Editing puts the caret
  at the end; Escape cancels an edit without sending it.
- Use arrow keys to choose emoji suggestions and Tab to insert. Enter follows
  the normal send/newline setting, including desktop voice-channel text chat.
  Composer and search emoji use the timeline's colour-emoji font selection.
- Align reply authors and one-line avatars with the rendered message. Keep
  receipts, pin icons and bookmark icons from changing message height. Show
  chat pins beside their activity time, and align typing names with message
  text while spacing the dots across the avatar gutter.
- Fix Archive pulls losing their drag when the hint appears. Preserve GIF
  decoder state while revealing/hiding the row. Archive scrolls inside the
  desktop DM list, and the DM sidebar now has a fixed width.
- Collapse desktop navigation into slide-out panels at narrow widths. Keep
  drafts while resizing and show a clear minimum-window-size notice. Anchor
  message menus to the cursor correctly with interface scaling.
- Add threshold haptics and brief icon feedback for Archive and swipe-to-reply.
  Keep one presence dot on DM header avatars and animate the active avatar.
- Reuse ordinary message rendering, composers, actions, history and read state
  for discussions, forums and voice-channel text. Add category rename/delete
  menus; deleting a category keeps its channels.
- Fit compact DM call tiles without excess space and expose mute, deafen,
  camera and disconnect controls. Keep thread/forum messages above the typing
  fade without showing internal loaded-message counts.
- Fade short sound cues when replacing them, skip superseded rapid toggles and
  keep overlapping cue gains within the mix's headroom. Test ringtone now plays
  the incoming-call ringtone once, not the voice-join cue.
- Make browser database exports non-destructive. Validate imports before
  replacing data, restore all exported collections and keep failed imports
  atomic. Enumerate encrypted keys without decrypting entire collections and
  bound plaintext caches. Existing accounts and encryption sessions are retained.
- Verify release metadata and checksums with the embedded Ed25519 publisher
  key, retaining artifact hashes and package-manager checks. Reject invalid or
  replayed metadata and do not offer older builds as upgrades. Previews remain
  eligible for release updates. Signing-key rotation and recovery are documented.
- Separate account, comparable-platform and device-local settings without
  discarding existing choices. Keep hardware IDs and device choices from
  overwriting another installation; preserve appearance-sync controls.
- Preserve authored Twitter/X links in sent events while allowing FxTwitter
  to supply alternative previews. Tighten asynchronous lifecycle ownership for
  settings, session work and conversation history.
- Consolidate historical tests into feature suites, share fixtures and remove
  only redundant/obsolete coverage. Run common validation once in CI, retain
  platform-specific checks and gate publication on the exact tested commit.

Linux desktop previews were approved for publication. Local preflight recorded
975 passing native tests, four existing skips and clean static analysis. Physical
Android GIF/composer checks and native-audio acceptance remain device checks;
Android system scrolling screenshots are not implemented in this release.
Publish to Latest only; Stable is unchanged.

## SeND 0.9.42 build 134 (2026-10-29)

- Show a one-time changelog popup after updating, with a link to the full log.
  Keep fresh-install onboarding separate.
- Check the 64 MiB attachment-batch limit after compression, when sending.
  Retain the draft and highlight oversized attachments rather than dropping them.
- Show queued text and media immediately in the timeline, with subdued pending
  contents and image/video preparation progress. Keep sends ordered, allow the
  next draft, reconcile Matrix echoes and restore only unsent attachments after
  a partial batch failure. Do not give unsent messages delivery/read markers.
- Fix PWA image dimension detection, which rejected ordinary images as too large
  and disabled image-editor controls. Use the same web-compatible dimension
  reader for markup export; keep the working video path unchanged.
- Recover search-index gaps after a device has been offline. Fetch event pages,
  not media, within the selected scope and budget. Foreground recovery yields
  to manual downloads/decryption retries and keeps its own saved cursor.
  Redacted encrypted messages no longer count as failed decryptions.
- Encrypt desktop Matrix/search databases with SQLCipher and protect private
  drafts, scheduled messages, favourites, proxy settings and avatar caches.
  Preserve existing Android SQLCipher storage. Verify migrations, recover
  interrupted replacements and retain data when keys or decryption fail.
  Run larger native file-encryption jobs away from the UI thread.
- Encrypt PWA Matrix records and search storage, with automatic browser-key
  unlock. Keep lookup identities opaque, migrate existing sessions/history and
  preserve transaction rollback. Browser-held keys do not protect against
  compromised site code or a copied browser profile.
- Show estimated browser storage usage, allowance and persistence status in
  Local storage, with a persistent-storage request action.
- Ignore foreground timeline refreshes until the Matrix client is ready, and
  tolerate short-lived SQLite lock contention during startup.
- Simplify Home chat menus to Mark as read, Mute, Pin, Archive and Leave. Grey
  both muted avatars and names. Move Copy room link to Members and remove DM
  renaming from this menu. Keep server-channel editing controls separate.
- Reveal Archive by pulling down at the top of Home. Open archived chats on a
  Home-style Archive view with the same chat rows, search, server rail and user
  island. Show pull/release guidance, snap to a single-row shortcut and hide it
  again when scrolled away. Support mouse-wheel reveal and hide DM scrollbars.
- Reorder message actions to Reply, React, Copy, Mark unread, Pin, Bookmark,
  Edit, Delete and Copy event link. Keep edit/delete author-only and preserve
  failed-send recovery. Triple-tap your own eligible message to edit it.
- Remove duplicate media, inbox, invitation, alias and read-state actions from
  the timeline menu. Keep invitations and aliases in Members and hide shared
  room-access controls for DMs. Match discussion message actions to the timeline.
- Record DM/group-call starts and ends, including duration, in chat history.
  Exclude server voice channels and reconnect noise. History writes do not
  delay disconnecting the call.
- Keep server channels out of Home despite stale direct-chat annotations. Stop
  channels inheriting another user's status/activity and remove their DM switch.
  Correct the mobile warning that leaving a server also leaves its rooms.
- Keep cached own-avatar media when a startup profile request finishes, and
  preserve that profile while other profiles load. Show custom statuses in DM
  headers, with coloured presence dots and activity taking priority.
- Highlight individual desktop storage-chart segments on hover, showing their
  category and size beside the cursor. Compact the mobile legend and remove
  Legacy-specific implementation notes. Keep irreversible-deletion warnings.
  Correct the in-app update notes to describe this build.
- Add explicit Legacy-upload pruning, with owner-bound previews and separate
  confirmation. Recheck protected profiles, current packs and server assets
  before deletion. This needs the updated optional homeserver storage module.
- Refresh the README and screenshot gallery and add channel-specific version/
  build labels to the download site. Publish to Latest only; Stable promotion
  follows further testing.

## SeND 0.9.42 build 133 (2026-10-28)

- Fix Android clipboard-toolbar taps and search-storage opening with SQLCipher.
  Keep mobile navigation and timeline widgets mounted during drawer gestures;
  avoid repeated keyboard-geometry work. Further mobile performance and keyboard
  language-switch/resume checks remain open.
- Add bounded history downloads for local search, with pause/resume, saved
  progress and a larger-limit choice when full. Apply DMs-only, DM/group-chat or
  all-chat scope to downloads and incoming indexing. Download events, not media.
- Search for a contiguous, case-insensitive phrase after filters. Give Messages,
  Files, Links and Media explicit ten-item pages, page-number navigation and
  current/total counters; mark incomplete totals while history remains. Files
  and Links use independent history cursors, and From offers room members.
- Keep references to encrypted events missing from downloaded search history.
  Review their room, sender, timestamp and event ID, then retry only those
  events. Preserve failures across restarts and quota pauses. Older downloads
  need a new scan to collect references they did not originally save.
- Add fullscreen attachment editing. Images have crop/aspect locks, rotation,
  marker/highlighter, undo/redo, quality and spoiler controls. Videos have trim,
  crop, rotation, mute, quality and spoilers. Desktop sections stay open; mobile
  has a large fixed preview and bottom tool controls. Preview/export use the
  same rounded marker paths. Keep animated image frames and timing.
- Match editor quality to settings, with Balanced defaults and saved choices
  preserved. Export edited native videos through FFmpeg or Android Media3 without
  recompressing the result again during send. Preserve captions and spoilers.
- Add browser-local WebCodecs video editing/compression with a self-hosted
  worker and fast-start H.264/AAC MP4 output. Preserve compatible audio and reject
  unsupported tracks instead of silently dropping sound. Offer explicit original
  upload on failure. Cancel work on request or backgrounding. Real iOS PWA codec
  and memory validation is still needed.
- Split Local storage from Server storage. Add an authenticated Synapse module
  for uploaded-media usage, category graphs, a 12 GiB default allowance and
  owner-confirmed pruning with protected-asset checks. Existing over-quota media
  is retained. Older unclassified uploads appear as Legacy; new categorization
  defaults on while saved opt-outs remain respected. Other homeservers need the
  module installed separately.
- Support Compose v1/v2 storage setup, cached-image checks, explicit module
  permissions under restrictive umasks and Synapse-only recreation. Back up code,
  configuration and quota policy for upgrades/rollback. Production activation
  enables enforcement and real confirmed deletion; preview mode remains explicit.
- Refresh visible profile metadata in tiers and reuse unchanged media. Bound
  profile/preview caches, avoid eager offscreen avatar downloads and open profile
  banners/avatars fullscreen on request.
- Fix outgoing replies being highlighted as though they pinged their own author;
  keep quoted fallback links separate from actual mentions. Centre mobile avatars
  against single-line messages. Tighten Android notification-worker cleanup.
- Apply Cleo's UI-copy review: 174 rewrites, 43 prose removals and 233 retained
  entries. Preserve controls, accessibility, privacy/deletion/recovery warnings
  and platform gating. Keep credits and licences accessible from About.

Automatic recovery of history omitted by a limited reconnect sync is designed
but not included. Sunup closed-app delivery, long-session avatar flicker and the
remaining mobile performance reports still need device checks. See
[Known issues](KNOWN_ISSUES.md).

## SeND 0.9.41 build 132 (2026-10-26)

- Highlight whole mention messages, including your own messages and self-chats,
  without generating self-notifications. Ignore malformed recipient lists.
- Keep queued sends silent and retain the normal Send button during uploads.
- Raise the default text-index budget to 100 MiB. Warn at 80% capacity before
  oldest-first pruning; pruning removes search context, not homeserver messages.
  Storage controls now report index-opening failures and offer a retry.
- Batch index writes and maintain incremental size/count totals instead of
  repeatedly scanning the index. Avoid rebuilding the chat UI for every indexed
  event. This removes unnecessary work, not a confirmed fix for all mobile lag.
- Organise the server rail by dragging. Hold for one second, then move; drop
  over another server to create a folder, or at its edge to reorder. Stationary
  holds still open the menu. Remove the separate folder-management rail button.
- Restore swipe-to-Home after closing the keyboard. Keep composer selection
  drags separate from navigation and server dragging.
- Open emoji and sticker details from messages: a large preview, emoji alias,
  pack name and an Add to my account action for available server packs. Unicode
  emoji show their alias and “Stock emoji”. Picker selection is unchanged.
- Allow approved local Android shell profiling without enabling app debugging.

## SeND 0.9.41 build 131 (2026-10-26)

- Start emoji autocomplete after one character following `:`. Rank all matching
  custom and Unicode emoji by usage before shortening the list; matching later
  in an alias still counts. Equal usage falls back to match relevance and name.
- Use the Space avatar for server-channel notifications, including Android
  background delivery. Standalone groups keep their room icon; DMs retain
  sender pictures. A missing Space picture does not fall back to the sender.
- Allow another message to be submitted while an upload or send is pending.
  Preserve each submitted draft and target room, send in order within that room,
  and let other rooms send independently. Logout cancels pending queued sends.
- Highlight `@everyone` and `@room` like user mentions, including punctuation
  after the name. Highlight messages that ping the recipient, including captioned
  collages. Preserve explicit mention metadata and room-notification permissions.
- Add optional local text indexing, off by default, with an onboarding choice,
  a 50 MiB default budget, a 100,000-event ceiling and Storage controls. Media
  indexing keeps event references and types, not media files. Turning text
  indexing off removes indexed text without deleting normal chat history.
- Give media browsing its own history cursor and paged fullscreen viewers.
  Reuse thumbnail requests, limit full-image viewer references to nearby items,
  and match separate search words without the old phrase-only prefilter.
- Add chat archiving, pinned chats, personal space folders and space ordering.
  Sync these preferences, favourites and emoji/sticker/GIF usage across devices.
  Old device favourites can be imported explicitly. Synced account data is
  visible to the homeserver; it is not end-to-end encrypted.
- Fetch profile activity independently of local detection and publication.
  Remove the initial read delay, prioritize open profiles, and keep offline
  listening-history subscriptions from being blocked by DM-row visibility.
  Live activity still respects presence; completed listening history stays
  visible offline.
- Retain Libre.fm artwork and offer an optional MusicBrainz/Cover Art Archive
  lookup for missing covers. The setting explains which metadata is sent.
- Read Windows music-session metadata for track, artist, progress and artwork.
  Treat Spotify IPC as music and its process fallback as an application, not a
  game. Detection remains optional and respects per-program rules.
- Add a Notifications Diagnostics tab with push delivery and local notification
  tests, safe stage reports and Android permission status. Reuse valid existing
  UnifiedPush registrations instead of registering again on restore.
- Add a SOCKS5 connection test using unsaved settings, without direct fallback.
- Preserve text-selection toolbar focus and keep selection drags out of mobile
  navigation. Backspace on a rendered custom emoji removes its closing colon
  without jumping to the start. Restore an editor once if an Android keyboard
  language change dismisses its input connection.
- Mark pending mobile spoilers visibly, put captions above collages, and measure
  receipt/edited-marker placement from rendered content rather than estimates.
  Keep media width intact. Correct mobile Yesterday labels across daylight saving.
- Offer AppImage desktop integration in About so KDE can associate the window
  with its installed icon and launcher.

Sunup phone delivery, physical Gboard behaviour, Windows Spotify playback and
KDE integration still need confirmation on the reporting devices. See the
[bugfix notes](docs/next-bugfix-pass.md#intake-2026-10-26) for causes and checks.

## SeND 0.9.40 build 130 (2026-10-15)

- Fix Android calls failing before connection. WebRTC's public debug-logging
  setter rejects the logger already installed by its Flutter plugin. Disable
  the native debug sink through the pinned JNI setter instead, preserving the
  injected silent logger and failing closed if suppression cannot be applied.
- Show call errors on the mobile voice-channel page instead of silently
  returning to Join voice. Show progress during the initial connection too.
- Add a host-JVM Android regression check for the installed-logger conflict,
  the pinned native API, silent severity and failure handling. Run it in Android
  CI before publishing packages. No media keys or microphone access are needed.
- Correct the release version to 0.9.40. Build 129's MatrixRTC, keyboard,
  Libre.fm, proxy and Linux updater changes are included; the published
  0.9.39+129 release remains unchanged.

## SeND 0.9.39 build 129 (2026-10-15)

- Replace peer-to-peer calls with encrypted MatrixRTC calls through LiveKit
  SFUs. Discover call services through the homeserver, renew membership during
  long calls, reconnect after transport failures and rotate device-owned media
  keys as membership changes. There is no plaintext media fallback. Callers
  need SFU-capable clients and configured MatrixRTC infrastructure; old SeND
  mesh clients cannot join the same call.
- Pin the desktop WebRTC runtime with its media-key logging fix and bundle a
  patched browser encryption worker. Preserve existing sessions and call UI.
- Preserve the mobile composer through keyboard-language focus changes without
  repeated show/hide commands. Refresh Android IME and PWA viewport geometry on
  resume so a missing keyboard does not leave a floating composer. Repeated
  physical-device language-switching and resume checks remain necessary.
- Add optional username-based Libre.fm activity sharing alongside Last.fm.
- Add device-local SOCKS5 settings in Privacy and before login, including
  optional authentication, secure password storage and proxy-side target DNS.
  Messaging and media downloads do not fall back directly if the proxy fails.
  Unsupported traffic is allowed directly with a warning by default; a stricter
  mode blocks it. Changes require restart. PWAs use browser/system proxy settings.
- Add in-app AppImage delta updates, verified full-download fallback, explicit
  restart and a previous-image rollback copy. Publish zsync metadata on GitHub
  and the download mirror. Downloads use SeND's SOCKS-aware HTTP transport.
- Offer verified Debian and Arch package downloads followed by the desktop's
  administrator prompt through pkexec. APT/pacman retain their signature policy;
  no whole-system upgrade or passwordless authorization is added. Dependencies
  may use direct connections, so strict proxy mode blocks package installation.

## SeND 0.9.39 build 128 (2026-10-11)

- Size profile status thought bubbles to their text instead of stretching short
  statuses across the remaining header width. Longer statuses still wrap.
- Classify Simple Sight's Steam entry as an application, not a game. Manual
  activity overrides remain available.
- Keep visible online DM rows subscribed to activity refreshes, including rows
  with no current activity. Opening the DM is no longer needed to keep polling.
- Split the large widget test file by feature and move shared fixtures into
  `test/support/`, retaining existing test bodies and assertions.
- Run native CI tests with two workers and reuse compatible dependency caches
  after lockfile changes. Keep platform build and packaging checks.
- Move old build plans and investigations to `docs/archive/`, repair references
  and add test-layout and CI-timing guides.

## SeND 0.9.39 build 127 (2026-10-11)

- Use channel-type icons for server rooms in mobile headers and details. Room
  identity now follows server membership rather than the selected navigation
  panel. DM and group-chat avatars remain available.
- Keep mobile settings, including Log out, above system navigation buttons.
- Continue clearing unread counts when public read receipts are disabled. Send
  private read markers and keep public receipts off, including notification
  actions and rooms with threads.
- Remember focused input through keyboard-language and app-resume transitions.
  Try to restore the keyboard before dismissing input; clear stale layout space
  if restoration fails. Defer while the language chooser owns the window and
  detect keyboard visibility on older Android versions too.
- Render double-underscore text as underline in the composer, matching the
  sent message. Keep delimiters visible and preserve plain-text editing.
- Set headless Android notification sync to Offline before initialization,
  preventing incoming notifications from briefly advertising user activity.
- Publish Offline when the PWA backgrounds or closes, using a browser keepalive
  request. Keep background sync from restoring Online and restore the selected
  presence mode when the app returns. Other active devices can still keep the
  account online; abrupt termination without a lifecycle event relies on the
  homeserver timeout.

## SeND 0.9.39 build 126 (2026-10-10)

- Prepare and verify encrypted video downloads before opening the native player,
  preventing its five-second HTTP timeout from interrupting larger downloads.
  Both reported clips passed playback checks, including a throttled transfer.
- Show uploaded video posters immediately on mobile and download the full video
  after Play. Browser uploads now include dimensions, duration and a small poster
  while retaining the original video. Sample a later frame for posters to avoid
  black openings. Existing message metadata is unchanged.
- Preserve composer focus through keyboard-language picker transitions. Android
  11+ checks native keyboard visibility on resume before clearing stale layout
  insets. Older Android and PWA keyboard behaviour still need device checks.
- Isolate circular avatar clips to contain frame fragments. The reported
  long-session GPU flicker remains under investigation.
- Retry missing RTC peers and restart failed peer connections. Request up to
  1080p/30 and 6 Mbps for screen sharing. Hide connectivity indicators when fully
  disconnected. Multi-peer churn and negotiated sharing quality need call tests.
- Notify users of new room and server invitations. Put Mark as read first in
  room/server menus and acknowledge forum unread state when its index opens.
- Carry channel types in server child metadata so unjoined voice and forum
  channels use the correct icons. Existing servers need an admin refresh.
- Refresh decryption after key recovery. Collapse consecutive undecryptable
  opening history into one notice and fetch older history when visible recent
  events are empty or filtered out.
- Expose server access/discovery settings and ask for an encryption default
  when creating a server. Apply it to new channels and offer encryption choice
  in mobile room creation. Existing encrypted rooms stay encrypted.
- Page room search automatically, retain results and pagination tokens, and
  discard responses from cancelled or replaced searches. Stop is available
  during loading. Forum tags remain searchable without a crowded tag strip.
- Keep the desktop composer editable during sends. Measure wrapping with its
  actual text styles and whitespace; enlarge the mobile Send touch target.
- Preview inline formatting in the composer while retaining muted delimiters.
  A backslash cancels the matching formatting pair wherever it appears inside.
- Add role mentions for assigned room members. Display Matrix user mentions as
  short names with a light-blue highlight, preserving their full link targets.
  Invitations without a homeserver suffix use the account's homeserver.
- Load missing profile banners during preview refresh, hide offline profile
  thought bubbles, show elapsed game/program activity time and add Set to current
  for the profile timezone.
- Improve Linux Minecraft detection and installed application icon lookup.
  Wallpaper Engine defaults to an application; explicit activity overrides win.
  Missing icons still use the fallback.
- Reject author-avatar images as full-size media in direct text-only FxTwitter
  previews. Homeserver-only images can still lack enough origin information.
- Remove the bundled Aero theme. Existing selections fall back to built-in
  appearance; imported JSON themes remain supported.
- Default desktop notification volume to 20%, resetting existing desktop
  accounts once while keeping later adjustments. Clarify Android notification
  setup and add a Deltie gateway route for Mozilla's Sunup distributor.
- Add a guided installer for fresh dedicated Linux servers, covering Matrix,
  HTTPS, RTC, media imports, GIF search, Web Push and optional OIDC/email setup.
  Existing servers require their own upgrade or migration procedure.

## SeND 0.9.38 build 125 (2026-10-08)

- Display rooms within categories in their saved order on desktop, mobile and
  in channel settings, rather than category-assignment order.
- Save room ordering on the parent server without rewriting child-room parent
  links. Preserve routing, suggested-room flags and custom child metadata.
- Check channel-management permission before reordering and keep the saved
  order visible until sync catches up, including successive moves.

## SeND 0.9.38 build 124 (2026-10-07)

- Leaving a server also leaves its joined channels and nested servers. Shared
  channels are included. The confirmation explains this, and a failed leave
  stops before leaving the parent so it can be retried.
- Stop category creation from automatically rewriting server permissions. With
  permissions still loading, that write could remove existing admin entries.
  Explicit channel-management permission changes now fetch the current server
  state and preserve other permissions. This fix does not restore permissions
  already lost on an affected server.
- Keep the category dialog open after a failed save, show an error and preserve
  the entered name for retry.
- Load member-list avatars independently of timeline messages and refresh the
  user island and matching inline avatars when profile media arrives.
- Keep still profile previews out of the original-image cache so they do not
  prevent animated originals from loading.

## SeND 0.9.38 build 123 (2026-10-07)

- Add Invite to server to server menus on desktop and mobile. Channel invites
  also invite new members to the parent server when permitted. Accepting a
  channel joins its single matching pending server invitation and selects the
  server after sync. Other private channels may still need separate invitations.
- Open the shared room menu by holding a mobile Home-list entry, including
  permission-aware room settings and renaming.
- Add mobile category creation and show empty categories on desktop. Keep new
  category layouts visible while waiting for their state event to arrive.
- Reject browser-page drags as attachments and clear the drop overlay when a
  drag ends, is cancelled, or the room changes.
- Explain why screen sharing needs a connected participant before starting
  capture. Add Android's screen-capture foreground service, fresh capture
  consent and cleanup when sharing stops or the call ends. Physical-device
  screen-sharing confirmation remains pending.
- Delete selected custom emoji as whole items on backspace, while keeping
  ordinary typed shortcodes editable as text.

## SeND 0.9.38 build 122 (2026-10-07)

- Show selected mobile DMs and channels with the same rounded highlight as
  desktop, while preserving row identity when rooms reorder.
- Show Play when a video ends, including players that still report playing at
  EOF. Pressing it starts the video again.
- Reject expired cached streaming URLs and resolve edited attachments before
  playback. Recover failed desktop streams up to 64 MiB through a verified
  Matrix download, with private temporary files removed when the player closes. Initialize the
  fullscreen video output before opening media and retain a decoded poster when
  available. The reported clip passed standalone, range-proxy and Flutter video
  tests; its original logged-in timeline failure was not reproduced.
- Load profile metadata and presence concurrently. Display the card before its
  media, load images independently, and show small still thumbnails before
  animated originals. Late responses cannot restore an evicted or logged-out
  profile, and profile media remains bounded.
- Load link previews alongside other timeline metadata and publish each card
  as it becomes available. Show text and dimensions before waiting for images
  and optional provider lookups, using black placeholders for pending media.
- Include dimensions in new image uploads, including GIFs, using standard
  Matrix metadata inside the room's existing encryption. Use homeserver and
  provider dimensions for previews. Old messages and external sites without
  dimensions still require media loading; other authors' events are not rewritten.

## SeND 0.9.38 build 121 (2026-10-07)

- Add optional built-in Android background notifications, alongside UnifiedPush
  and Off, in onboarding and Notifications settings. No separate app is needed.
  The listener uses a quiet ongoing notification and decrypts messages locally.
  Screen-off delivery and battery use still need physical-device testing.
- Add author-only forum post editing for title, body, tags and cover. Open post
  actions with right-click or long-press; deletion requires confirmation and
  remains available to creators and moderators with permission.
- Improve the forum editor's spacing and replace comma-separated tags with
  removable tags added by pressing Enter.
- Preserve composer focus after keyboard-language changes and tighten mobile DM
  avatar spacing. Physical keyboard-switching confirmation remains pending.
- Fix colours becoming black when cropping animated GIF banners by converting
  frame palettes before animation assembly. Verify against the reported GIF.
- Fill audio progress to the end when playback completes, even when the final
  playback position falls slightly short of the reported duration.
- Improve YouTube video discovery and FxTwitter preview dimensions. Use video
  dimensions rather than poster dimensions, and repair upload metadata and
  thumbnails where possible. Provider and browser playback restrictions remain.
- Update testing notes to reflect cross-platform use, with Linux, Windows and
  Android receiving the most day-to-day testing.

## SeND 0.9.37 build 120 (2026-10-06)

- Load voice-channel chat history and acknowledge messages when its chat is
  visible, without marking messages read from the voice overview alone.
- Preserve composer focus through keyboard language-switch lifecycle changes.
  Real-device confirmation is still needed for the reported keyboard behaviour.
- Keep timeline avatars static by default, with an Accessibility setting for
  autoplay. Animate room and space avatars when selected, and avatars on
  desktop room, space and message hover. Reduce motion overrides playback.
- Recognize cropped APNG avatars so the same animation controls apply to them.
- Balance desktop message padding and separate sender groups with a gap outside
  the message highlight.
- Investigate animated banner colour corruption. Individual GIF frames decode
  correctly, but animation assembly corrupts colours before cropping. The
  banner conversion fix is not included in this release.

## SeND 0.9.37 build 119 (2026-10-06)

- Fix mobile DM rows compressing around avatars when an online contact has no
  status text. Keep desktop row identity stable across reordering so hover and
  avatar state cannot migrate to another contact.
- Preserve composer focus while the system keyboard/language chooser makes the
  app temporarily inactive; actual backgrounding still dismisses input.
- Give forum channels their own icon on mobile and desktop. Opening the forum
  index acknowledges new posts without marking unopened thread replies read.
- Show forum replies oldest-to-newest down the screen, acknowledge the newest
  visible reply, restore message grouping/day separators, and remove the extra
  action-button row above every message.
- Keep the discussion keyboard open while sending; preserve a new draft typed
  during an in-flight send and retain failed drafts for retry.
- Allow creators/moderators with redaction permission to delete forum posts,
  with confirmation and visible failure messages. Replies are not bulk-deleted.
- Preserve animated avatar originals in the shared bounded media cache, retire
  cached still thumbnails, and use lifecycle-aware GIF playback in desktop,
  mobile and profile avatars. Reduced-motion preferences remain respected.
- Carry forward the build 118 opt-in encrypted PWA notification preview support.

## SeND 0.9.37 build 118 (2026-10-05)

### PWA-only follow-up: notification previews

- Add a Declarative Web Push visible fallback for supporting WebKit versions,
  while keeping existing worker subscriptions compatible.
- Add optional device-local encrypted notification previews using a small
  Vodozemac worker module, separate encrypted key snapshots, bounded direct
  homeserver event fetches, and generic fallback when previews cannot be made.
- Keep preview opt-in local to each browser; clear snapshots on logout/disable.
  No keys or plaintext are shared with the push gateway. New encryption sessions
  may require reopening the app before previews work.
- Preserve 0.9.37+118 and native packages. Add browser worker crypto/storage tests
  and rollback-safe same-version PWA deployment revisions.

### Initial release

- Restrict outgoing text formatting to inline italic (`*text*` or `_text_`),
  bold (`**text**`), underline (`__text__`), strikethrough (`~~text~~`) and
  spoilers (`||text||`). Quotes, headings, lists, code blocks and raw HTML stay
  literal. Existing received Matrix formatting remains readable.
- Emit explicit line breaks without Markdown paragraph wrappers or renderer
  whitespace, preventing extra rows and leading spaces in sent messages.
- Remove the separate Apple-browser HTML-image playback path. GIFs and animated
  WebP now use the same timed multi-frame codec as other platforms, including
  CanvasKit's fallback when ImageDecoder is unavailable. Retain pause/resume,
  autoplay preferences and reuse of downloaded/decrypted bytes.
- Browser animation coverage now checks changing frame pixels and resume,
  rather than merely verifying that an HTML image received animated bytes.
  Physical iOS/PWA playback confirmation remains required.

## SeND 0.9.37 build 117 (2026-10-05)

- Replace the desktop WYSIWYG editor with plain text. Keep emoji completion,
  selected custom emoji, mentions, drafts, attachments and send shortcuts.
  Remove HTML paste and invisible formatting; explicitly typed Markdown still
  renders on send, and received formatted messages remain readable. Legacy
  formatted edits start from their plain-text fallback rather than hidden styles.
- Preserve typed line and paragraph breaks and ignore HTML formatting whitespace
  between blocks so it cannot indent the next timeline paragraph.
- Share an audio player across mobile and desktop, with waveform progress,
  seeking, elapsed/total time and download. Hide the filename for voice messages;
  retain it for ordinary audio. Use supplied waveform metadata or neutral bars;
  unknown duration displays `--:--` until playback metadata is available.
- Separate collapsed homeserver configuration from the web credential form,
  mark the server field as a URL, and add password show/hide controls on web and
  native login. Read silently autofilled values directly at submission.
- Keep mobile DM row identity and density stable when messages reorder rooms;
  tighten desktop DM row padding. Extend mobile reply-highlight bars to the
  timeline edge without moving the message content inward.
- Expose an explicit download button on mobile file cards. Supply downloaded
  bytes to the browser save API instead of attempting filesystem writes.

## SeND 0.9.37 build 116 (2026-10-03)

- Fix Android video sends failing immediately during preparation. Stage clips
  in Android's app-private cache via path_provider, matching the native media
  bridge's canonical-path allowlist. Flutter's Dart system temporary directory
  can instead resolve to code_cache; no allowlist widening is needed.
- Keep compression failures visible with Retry compression, Send original and
  Cancel controls. Original-quality upload requires an explicit choice; normal
  upload checks and room encryption still apply. Cancellation never silently
  uploads the original. Restore drafts and show send errors on mobile/desktop.
- Add cache-location, metadata preservation, cleanup and recovery regressions.
  Hardware-specific Android codec support still needs physical-device testing.
- Refresh Markdown documentation, separate current guides from historical
  investigations, and update installation/packaging examples and release gates.

## SeND 0.9.37 build 115 (2026-10-02)

- Fix the local green speaking outline remaining active while muted or silent:
  cached SDK active-speaker state no longer overrides the live microphone meter.
- Apply microphone mute directly to audio tracks before asynchronous Matrix
  signalling, including pre-muted joins and replacement streams; keep the latest
  requested state when older SDK acknowledgements arrive. App sound cues and
  outgoing screen-share audio remain separate from microphone mute.
- Enforce deafen/local participant mute using audio-track enablement as well as
  volume. Cover incoming screen-share audio too, including native backends that
  do not implement per-track volume. Undeafen restores configured volume.
- Load current/recent Last.fm cover art through CORS-enabled image decoding on
  web instead of HTML images blocked by the PWA's cross-origin isolation policy.
  Preserve existing security headers and native artwork behaviour.
- Add regression tests for mute/deafen track gates, unsupported native volume,
  stale speaking state, and both Last.fm artwork widgets. Physical two-client
  audio verification remains a separate device test.

## SeND 0.9.37 build 114 (2026-10-02)

- Replace the original sound assets with all nine sound pack v3 cues:
  notification, ringtone, voice join/leave/disconnect, mute/unmute and
  deafen/undeafen. Android notification channels adopt the new default while
  retaining previous custom/silent sounds and importance/vibration settings.
- Ring DM/group-chat call invitations for at most 30 seconds, with Answer and
  Decline controls. Stop on answer, hangup, timeout or another account device
  answering. Voice channels and server-room membership never trigger ringing.
  Ringing requires a running client; browsers/OS background restrictions still
  apply and this does not introduce native background CallKit integration.
- Play voice join/disconnect cues for direct calls as well as voice channels,
  plus cues when remote participants join/leave. Reconnecting does not replay
  join/control sounds.
- Keep the conversation below a bounded call area instead of replacing the
  desktop DM. Use the same split on mobile, preserving drafts and reserving
  full-screen display for explicitly opened video/streams. Prioritize chat
  when the keyboard leaves insufficient vertical room for the call stage.
- Add Open chat to voice channels: text appears in the desktop members/profile
  panel or the mobile details panel, with the call kept connected.
- Long-press mobile channels to open the same channel menu as desktop
  secondary-click. Editing uses per-field room power levels, and layout actions
  remain gated by Space permissions. The editor scrolls on small screens.

## SeND 0.9.36 build 113 (2026-10-02)

- Retain Windows Discord-IPC pipe ownership continuously when clients disconnect
  or a transient pipe error occurs, rather than allowing another listener to
  bind between polling iterations. Exercise repeated disconnects in Windows CI.
- Fix fresh AppImage packaging's missing media-licence directory; preserve the
  dependency/source audit and runtime size limit.

- Refresh TURN relay credentials before their server-advertised expiry instead
  of reusing them for the entire login session. Coalesce concurrent requests
  and never fall back to expired credentials after a failed refresh.
- Fix a MatrixRTC join race: reserve the joining group before announcing
  membership and defer early matching peer invites until its media listeners
  are installed. Report the web platform correctly to the WebRTC delegate.
- Keep browser remote-audio playback attached to the call, including audio-only
  streams and while navigating away from its video tiles. Video/fullscreen
  renderers no longer create duplicate browser audio; deafen and participant
  volume apply to the call-owned playback elements.
- Add a floating desktop mute/deafen/disconnect island. Connection diagnostics
  distinguish failed RTC (red), room joined but incomplete/no RTC (orange),
  and connected peers (green), with measured media-path round-trip latency.
  Hover for details, or click/tap for a live diagnostic panel. Mobile uses
  the same diagnostics rather than equating room membership with connectivity.
- Add explicit room-targeted invitations to voice channels and forums; changing
  the selected room while an invite dialog is open no longer changes its target.
- Desktop automatic away status now uses session-wide keyboard/mouse inactivity
  with a ten-minute timeout on Windows, X11, supported Wayland compositors and
  GNOME. Switching focus to another application no longer means away. Browsers
  and unsupported sessions retain an app-input-only fallback; manual presence
  and presence-sharing preferences still take precedence. No input contents
  are captured or published.

## SeND 0.9.36 build 112 (2026-10-01)

- Add an optional x86-64 Flatpak bundle of the same application build, using
  GNOME's runtime and SDK-built media libraries. Include a separate sources
  bundle, CI sandbox launch validation and an automated download-mirror update.
  Host game detection/Discord IPC are not yet integrated through the sandbox.
- AppImage-only SVG-loader correction: keep librsvg host-owned alongside GTK
  and its icon loaders, rather than loading an older bundled copy via FFmpeg.
  Regression CI reproduces the missing `rsvg_handle_get_pixbuf_and_error`
  symbol with the previous package and decodes a real SVG after loading mpv
  with the replacement. No application version/build change.
- Further AppImage-only correction: keep PipeWire/SPA client libraries host-owned
  so newer PipeWire-JACK adapters do not resolve against a bundled older client.
  Keep standalone JACK fallback for systems without JACK. Regression CI must
  reproduce the previous `pw_log_topic_register` failure and verify both Nix
  JACK configurations before replacing the same-version/build download.
- AppImage packaging correction (same application binaries/version): audit
  Flutter and plugin dependencies as well as mpv, including libepoxy; move native
  dependency sources into a separate optional release download. Add a 160 MiB
  runtime size budget and standard Nix appimage-run validation. Other platform
  packages and the build-112 release tag remain unchanged.
- Bundle libmpv and its media dependency closure in the Linux AppImage, with
  private library paths and licence notices, with corresponding Debian sources
  provided separately.
  Keep the host desktop and graphics-driver stack native. Add a clean Ubuntu
  launch test without host mpv or FFmpeg installed.
- Strip Matrix reply fallback text before determining attachment captions.
  Captionless images, videos, audio and files no longer gain filename captions
  when sent as replies; deliberately written captions remain intact.
- Gate automated publication on all platform CI results before creating a
  release tag. Bound network requests and retry artifact downloads, then verify
  checksums and deploy the downloads/PWA through the existing release script.

## SeND 0.9.36 build 111 (2026-10-01)

- Keep GIF decoding active in visible, unfocused desktop windows, covering the
  shared picker, timeline and fullscreen playback path. Hidden windows still
  pause decoding; autoplay and reduced-motion preferences remain respected.
- Consume clipboard images before desktop rich-HTML paste can import a white
  background into the composer. Capture browser paste image files during the
  paste gesture for iOS, without interfering with ordinary text paste.
- Collapse HTML source whitespace outside preformatted blocks so desktop rich
  messages do not gain extra blank lines from formatting markup.
- Add Windows Discord-compatible local named-pipe IPC with bounded clients and
  packets, owner-restricted access and clean shutdown. Never steal a live pipe.
- Match Proton processes using local Steam identity and executable arguments;
  improve Windows Steam matching and prefer the foreground game window over
  sibling/helper processes. Search newer per-game Steam artwork caches too.
- Prepare Android camera videos locally as bounded H.264/AAC MP4, with a
  1280-pixel longest side, 30 fps, rotated dimensions and a thumbnail. Preserve
  captions/spoilers; original-quality uploads still probe camera metadata.
  Native desktop FFmpeg preparation remains available; PWA uploads stay original.
- Use decoded video dimensions during desktop playback. Raise bounded PWA video
  playback from 25 to 64 MiB without removing encrypted-media integrity checks.
- Register the Windows notification app identity consistently with installer
  shortcuts, retry initialization, expose delivery failures and add a system
  notification test button. A backgrounded selected room no longer suppresses alerts.
- Reconcile existing authorized Web Push subscriptions and Matrix pushers on
  startup/resume. iOS requires the Home Screen PWA and notification permission,
  not ntfy; physical-device delivery still needs acceptance testing.
- Coalesce rapid resume/focus refreshes and restart sync even without an open
  timeline, while retaining existing timeline objects and scroll positions.
- Add a per-account DM/general-room override in room access settings using
  Matrix `m.direct`; it does not change membership, permissions or encryption.
- Add spacing between the administration Rules description and channel selector.

See [build 111 validation and limitations](docs/archive/build-111-reliability.md).

## SeND 0.9.35 build 110 (2026-09-26)

- Recheck updates in long-lived mobile sessions and on resume, and offer PWA
  users an explicit reload action. Compare the running compiled PWA build,
  not a version file that may already belong to the newly hosted app.
- Keep opted-in Last.fm last-listened history in durable, device-owned public
  profile fields. It survives closing the app and remains visible offline;
  live games and music still respect online visibility. Turning history off
  removes that device's contribution without deleting another device's data.
- Fix the Last.fm artwork CDN allowlist for both currently playing and completed
  tracks. Add square album artwork to a full-width last-listened footer.
- Keep desktop profile outlines, gradients and rounded masks stationary while
  the profile contents scroll; hide the internal scrollbar.
- Merge another accessible sticker/emoji pack into an editable pack, resolving
  duplicate aliases automatically. Originals remain available until separately
  removed. Split selected items into a new personal pack, saving that pack before
  removing them from the source; a failed second save preserves both copies.
- Increase sticker/emoji pack capacity from 120 to 150, including Telegram
  import/conversion bounds. Existing media references preserve animations and
  avoid reuploads during reorganisation. Byte and rate limits remain in place.
- Favourite/unfavourite stickers and fullscreen GIFs by long tap or mouse
  click-and-hold. Remove easy-to-misclick star buttons; sticker stars are passive
  indicators only. Normal taps and swipes do not change favourites.
- Move the DM timeline's activity into its header status line: controller icon
  and game name replace the generic presence text while playing. Remove the
  separate timeline activity banner; profile cards and DM/member lists keep
  their existing layouts. No activity restores the usual presence label.
- Double-tap mobile fullscreen images to zoom toward the tapped point; repeat
  to reset. Pinch/pan remain available, and gallery swiping resumes when reset.

## SeND 0.9.35 build 109 (2026-09-25)

- Separate live game/program activity, live music, and Last.fm last-played
  history. Profiles and DM activity blocks can show game and music together;
  completed Last.fm tracks stay in their own optional footer.
- Publish to device-owned profile fields so one device cannot overwrite or
  clear another device's contribution. Combine unexpired contributions for
  everyone, including the account's own other clients. Native music takes
  priority over Last.fm now-playing; offline/invisible visibility rules remain.
- Reduce profile presence-dot size proportionally to the avatar, preserving
  its diagonal alignment in the desktop sidebar and other profile layouts.
- Raise mobile profile sheets slightly and keep their rounded frame/gradient
  stationary while contents scroll. Scrolling back through a long profile no
  longer dismisses it accidentally.
- Retain fresh Last.fm responses across quick background/resume cycles without
  bypassing cache directives or rate limits. Display the largest supplied,
  approved Last.fm album artwork without blocking the activity text.
- Treat visible-but-unfocused PWA pages as foregrounded, so browser/input focus
  changes do not stop activity fetching. Hidden pages still stop polling and
  native desktop focus behaviour is unchanged.
- Use browser-native animated image playback on WebKit (including iOS PWA),
  backed by the already downloaded/decrypted GIF/WebP bytes. Preserve full
  animation, pause on backgrounding, release Blob URLs on disposal, and retain
  autoplay/reduced-motion controls. Visible web focus changes and identical
  byte copies no longer stop/restart animations.

Protocol, validation and limitations: [build 109 notes](docs/archive/build-109-activity.md).

## SeND 0.9.35 build 108 (2026-09-25)

- Rename visible application branding, notifications, installers, web metadata,
  documentation and release assets to SeND: “SeND is Not Discord.” Update GitHub
  references to `vosjecleo/SeND` and downloads to `deltie.net/SeND/`.
- Preserve compatibility IDs, Matrix client identity, database/keychain paths,
  installer identity and legacy update URLs so existing accounts survive upgrades.
- Update prompts select the installed Android ABI or desktop package format.
  Unknown/local builds retain a download chooser rather than guessing a package.
- Windows installer builds offer an explicit download/verify/install action.
  Verify size and SHA-256 before opening interactive Inno Setup; portable Windows
  installations retain ZIP downloads. No silent elevation or forced termination.
- Compact DM/member lists with online status/activity, quieter Admin/Mod badges,
  muted navigation names, smaller DM avatars and refined message header spacing.
- Optional native desktop process/game discovery and Linux music/Discord IPC
  integration, with local allow/block/classification controls and no telemetry.
- Dedicated Activity settings, online-only activity profile blocks, music artwork
  and playback progress. Last.fm browser linking works in foreground on desktop,
  Android and PWA; approved public sharing and optional last-listened profile footer.
- Restore generated accent palettes; animate unread/selection indicators and add
  desktop notification/call volume controls. Correct modal idle detection, square
  music covers, media-album padding and duplicate local-time text.
- Desktop video optimization preserves media metadata and encrypted uploads.
  Android encoding, Windows Discord IPC and Steam library linking remain pending;
  see `docs/archive/activity-local-preview.md` for implementation limits and test status.
- Replace pack re-import editing with a dedicated editor: add/remove items,
  rename aliases, select individual or multiple items for crop/resize, preview,
  and undo removal/crop operations. Unchanged items retain their MXC URLs.
- Preserve animation and transparent padding during emoji/sticker resizing;
  keep valid untouched GIF/WebP assets byte-identical. Reject oversized edits
  explicitly rather than silently flattening them into still images.
- Correct the web-push gateway URL to the standard path required by Synapse.
  Fix foreground-lease delivery loss with a bounded, durable notification queue
  instead of discarding alerts or forcing homeserver backoff. Cancel queued
  alerts when reading the room. Release leases on page hide,
  renew subscriptions after VAPID-key rotation, and add browser setup diagnostics
  and a capability-protected test-push action. Physical iPhone delivery still
  needs device testing.

## SeND 0.9.34 build 107 (2026-09-25)

- Expose channel access, history visibility, directory listing and Space defaults;
  discover accessible unjoined channels and join them when opened.
- Add shared Space timeline-event defaults and room overrides, retaining
  protected security/moderation events. These display policies apply in SeND.
- Improve permission editor readability, live role refresh, stale-draft detection,
  member role assignment and banned-member management. Report inaccessible child
  rooms individually during administration operations.
- Resolve role colours from room membership, including reply authors and profiles.
- Restore author headers on media albums and add mobile fullscreen media paging.
- Merge read-receipt streams without losing newer positions; retry read markers
  after sync and foreground updates while preserving visibility/privacy guards.
- Thin profile-avatar borders, align presence indicators diagonally and curve
  thought-bubble trails toward the avatar. Respect mobile forum safe areas.
- Use exact chosen accents for controls and neutral message hover backgrounds,
  including high-contrast themes.
- Check the Latest release channel at startup and retry failed discovery.

Validation and remaining device checks: `docs/archive/build-107-plan.md`.

## SeND 0.9.34 build 106 (2026-09-24)

- Keep onboarding text scrollable with navigation outside the content viewport.
- Share the profile layout across desktop/mobile cards and editors, use a
  consistent banner ratio, and position crop drafts behind the real card masks.
- Use connected thought-bubble outlines and limit pronouns to 16 graphemes.
- Start a fresh rich-text document after sending to discard pasted styles.
- Merge PWA safe-area insets without double padding; scale all layout insets
  with the interface rather than shifting every device by a fixed amount.
- Add personal account-synced room event filters, with global defaults and
  room overrides. Encryption notices and moderation actions remain visible.
- Administration: named multi-role assignments, ordered name
  colours, server-profile badges, and explicit room permission propagation with
  manual-power preservation and partial-failure reporting.
- Split Administration into Roles and Rules. Roles have stable IDs, names,
  colours and numeric power levels; highest assigned power wins, while the first
  ordered coloured role supplies the displayed colour. Saving definitions does
  not silently rewrite child-room permissions.
- Expose applicable Matrix thresholds for membership/moderation, message/state
  events, encryption, room access/history/metadata, channel/category ordering,
  server packs, role definitions, pages, voice membership and notifications.
  Preserve manual powers and contributions from multiple Spaces during explicit
  propagation; report authority violations and partial failures.
- Add standard Matrix discussions in a desktop side pane or mobile page, with
  paginated replies, shared media rendering, attachments, edits, reactions,
  thread-specific receipts and notification navigation. Collapse replies in the
  main timeline without changing its pagination/scroll machinery.
- Add forum room presentation, readable Matrix post bodies plus declarative
  title/tag metadata, image covers, search/filtering, recent-activity sorting,
  unread indicators and an account-synced Following list. Failed posts retain
  their drafts for retry. Following organises posts; room rules control alerts.
- Discover active older forum roots through the server thread index, with an
  ordinary-history fallback for unsupported homeservers. Titles allow 120
  graphemes; posts support up to five tags and optional image covers.
- Discover homeserver browser-login methods and support Matrix SSO / SDK OIDC
  with PKCE, state-bound callbacks, cancellation and SDK token persistence.
  Device encryption verification/recovery remains a separate step.
- Use external browsers with random loopback callbacks on native platforms and
  same-origin validated callbacks on web. The Android return link carries no
  login credentials. Prepare a narrow nginx callback rule that disables access
  logging/caching; operator application remains required on Deltie.
- Keep data in existing Matrix events/state/account data; no new SQL migration.
  Preserve standard message/media fallbacks for clients without forum/role UI.
- Validation: 366 tests passed with one existing skip; static analysis clean.
  All four platform CI builds passed, including Linux package smoke tests and
  the web autofill regression. Stabilize the browser test's semantic-layout
  timing and retain diagnostic screenshots on failure.

Published as Latest on GitHub and deltie.net; PWA deployment verified at build
106. Stable was not promoted. Documentation was subsequently reconciled with
this milestone, with current guides separated from historical investigations.

Hardware/cross-client authentication validation remains outstanding. Hosted
browser SSO requires the narrowly scoped auth callback hosting rule.
See `docs/archive/build-106-plan.md` for details and implementation boundaries.

## SeND 0.9.33 build 105 (2026-09-24)

- Fix web attachment selection by reading browser File objects directly while
  preserving Safari's user activation for camera/photo/file pickers. Avoid
  CSP-blocked blob fetches and bound mobile selections to 20 files / 64 MiB.
- Use same-origin Telegram import requests on web and leave the browser's
  User-Agent alone. Close the expression picker before pack management/import,
  surface import failures and refresh the catalogue afterwards.
- Resolve shared sticker/emoji packs across joined servers, not just the
  currently selected room. Non-admin members can subscribe; subscribed packs
  refresh when their server state changes. Report subscription failures.
- Add a web-only preview bridge for supported public providers, with validated
  DNS-pinned HTTPS connections, redirect/type/size/range checks and request
  limits. Keep native preview networking unchanged and existing opt-in policy.
- Repair stale iOS viewport pan after keyboard dismissal without interfering
  with active typing or pinch zoom. Safari's native accessory bar remains;
  real-device hit-testing confirmation is still needed.
- Refresh the timeline when foreground focus actually returns, including quick
  resume/focus races. Sort confirmed messages by server timestamp with stable
  event-ID ties, keeping pending local echoes provisional.
- Keep rich spoiler-text receipts on the content row and expose uncategorised
  channel reorder controls in server settings.

- Review iteration 5: full-width centred date separators; compact two-line
  profile speech bubbles alongside avatars, pronouns beside Matrix IDs, plain
  biographies and local time underneath. Apply themes without transitions on
  desktop too, avoid stale preferences in settings callbacks, and report
  theme-application failures rather than silently ignoring them.

- Review iteration 4: match the profile-column underlayer to the bottom panels;
  opaque, aspect-correct spoilers with session-only reveal state; visible desktop
  call disconnect and day separators. Crowded receipts move to sender headers
  without squeezing media. Anchor messages independently of date labels, and
  apply mobile theme changes immediately rather than through a theme animation.
  The intermittent mobile appearance issue still needs on-device confirmation.

- Review iteration 3: selected/unread rail indicators, tighter Aero corners,
  glass rounded-square avatars, clearer translucent expression/pack popups,
  and public-domain Tango icons. JSON themes may override supported semantic
  icons with bounded embedded PNGs; unknown/invalid entries use stock icons.

- Review iteration 2: move the profile card to the top inset and separate its
  footer into the bottom island row. Expand declarative themes with component
  gradients, border/highlight layers, bounded static texture, shadows, glass
  expression popups, hover transitions and an optional classic icon treatment.
  Restyle Aero light/dark chrome with stronger dimensional contrast. No custom
  executable shader, remote texture loader or idle animation loop is introduced.

- Inset the desktop profile preview as a floating outlined card, aligned with
  the composer bottom margin. Strengthen profile gradients and refine banner,
  avatar, headings, sections and footer spacing. The primary profile colour
  controls both the outline and the top of the gradient.
- Subtly refine selected conversations, panel boundaries and sender spacing
  without changing column widths or message/composer horizontal alignment.
- Add versioned declarative JSON themes, semantic tokens, built-in inheritance,
  safe fallbacks and dynamically generated Appearance controls. Respect the
  existing account-sync/local-only appearance preference.
- Bundle Aero Glass with blue-grey surfaces, restrained gloss, bounded blur,
  borders, light/dark variants and configurable accents. Accessibility settings
  override decorative effects. No scripts or remote theme assets are executed.

## SeND 0.9.32 build 104 (2026-09-24)

- Add composer voice messages: microphone when empty, live waveform and timer,
  pause/resume, stop-to-review, local playback, delete and explicit send. Reuse
  Matrix voice-message attachments and encryption; retain recordings on send
  failure. Limit recording to ten active minutes and reject uploads over 16 MiB.
- Make receipt/edited markers smaller and subdued; keep media-only and sticker
  receipts alongside their media and preserve album receipt frontiers.
- Reconcile the visible room's notification on every foreground/resume, including
  unchanged room selection; serialize native dismissal against publication and
  reject publication in the foreground. Dismissal does not advance read markers.
- Replace the fixed theme-button grid with a compact selector and theme dialog.
  Serialize preference writes, reject known stale settings echoes, and cache
  theme data rather than app widgets so live scale/theme changes reach builders.
- Bound mobile send feedback to the button and theme its ink colours. Remove
  the separate GIF favourites background while retaining its category heading.
- Apply colour-emoji font selection to picker and message emoji spans. Prefer
  familiar Discord-style shortcodes, preserve older search aliases, and add
  `sobbing` for the loudly crying face (`sob`).
- Speech-to-text remains a proposal, not an enabled upload service. Platform
  recording, Linux emoji appearance and notification races need device checks
  across real hardware, particularly Safari/PWA microphone codecs.

## SeND 0.9.31 build 103 (2026-09-24)

- Move sent/read progress markers and edited labels after message content.
  Show receipt frontiers rather than repeating acknowledgement on every message;
  edit acknowledgements use the actual replacement event's receipt state.
- Grow the desktop composer for wrapped drafts, center its text, and keep the
  user/profile islands independently sized. Center desktop timeline avatars on
  the first sender-and-message line. Align mobile channel icons with categories.
- Stop outgoing settings pages overlapping the incoming page; correct the space
  menu return direction and respect reduced motion. Refresh inherited theme
  configuration on resume without resetting the session or room selection.
- Group settings into Account, Preferences and App, with larger entry labels.
  Security includes existing encryption controls and a password-change dialog.
  Theme choices wrap into fewer columns on narrow screens. The mobile colour
  picker is centered and has an explicit Apply/dismiss button.
- Confirm logout, dismiss account overlays and clear in-memory image/draft UI
  state after successful logout. Preserve the current screen when cancelled.
- Preserve existing rich formatting when editing messages, including mobile
  range edits; custom emoji insertion no longer disables typed Markdown.
- Keep Search and Call outside the room menu on desktop and mobile, and move
  secondary actions into the menu with clearer notification controls.
- Count emoji/sticker usage after successful sends, not picker clicks or draft
  deletion. Add a frequently-used sticker section and visible favourite controls.
  Order favourites before frequent items and packs; show GIF favourites in their
  own category before Trending. GIF favourite controls appear only fullscreen.
- Replace placeholder notification/call cues with VosjeCleo's original sounds
  and remove the old sound attribution.
- Protect Android's Matrix database with SQLCipher and a securely stored random
  key, with a verified atomic migration that never resets data on failure.
  Confirm formatted-link destinations before opening them. Verify declared
  ciphertext SHA-256 before decrypting encrypted video, with bounded downloads.
- iOS/PWA-specific camera, picker and lifecycle investigations are deferred to
  the following build. Native SQLCipher migration and physical-device lifecycle
  checks still need device validation. Packages are built by CI; this release is
  published to latest, not stable.

## SeND 0.9.30 build 102 (2026-09-23)

- PWA-only password autofill fix: use persistent, labelled browser-native
  username/password fields with standard autocomplete hints on login/signup.
  Read autofilled values directly on submit, including managers that do not
  dispatch input events. Keep Matrix authentication and native apps unchanged.
- Preserve registration validation and clear password fields on mode changes
  and disposal. Credentials are never submitted as a URL or native HTTP form.
- Add browser regression tests and web-only release automation. Android,
  Linux and Windows remain on build 101; stable is unchanged.

## SeND 0.9.30 build 101 (2026-09-23)

- Keep build 100's complete Flutter application; do not ship the experimental
  HTML adapter or replace the Matrix SDK/cryptography implementation.
- Coalesce web backend notification bursts and yield during room metadata/key
  processing. Stop treating unchanged absent avatars as metadata changes, and
  reuse locally stored last-message session keys before requesting backups.
- Restore backup sessions needed by the loaded timeline instead of importing
  every historical key in the room on entry. Older history retains SDK key requests.
- Add an always-visible desktop room search bar, a smaller Home/Space heading,
  and inbox access beside search. Both layouts show a red pending-invite dot and
  explicit accept/ignore actions; the inbox updates while open.
- Resolve Android invitation pushes from authenticated pending membership,
  without requiring joined-room history access or message unread counters.
  Tapping an invite notification opens the inbox; handling it clears the alert.
- Subscribe room panels directly to backend updates so category visibility and
  voice participant changes no longer require navigating away and back.
- Open the voice-channel overview before joining on mobile, matching desktop.
  Opening a channel alone does not join or start microphone capture.
- Show Recent photos/videos from the accessible device library, ordered by
  modification time, rather than relying on an album. Surface limited access
  with a control for selecting more photos.
- Add focused navigation, invite and notification-batching regression tests.
  Real iOS performance, large-account recovery and physical-device push delivery
  still need validation; browser performance issues may remain.

## SeND 0.9.30 build 100 (2026-09-23)

- Reuse the application theme/navigation configuration for ordinary backend
  updates instead of regenerating it for every sync, typing, and receipt event.
  Suppress redundant connection-status notifications; chat updates still flow.
- Wait for initial account settings before completing a fresh login or saving
  preferences, protecting synced appearance from premature default writes.
  Cancel pending preference-save timers when replacing or ending a session.
- Show encryption-recovery stages and add credential-free profiling markers.
  Coalesce concurrent recovery requests; Matrix SDK cryptography is unchanged.
- Stop Space settings pages overlapping during navigation. Reduce Motion
  skips these transitions and disables page transitions on iOS/macOS/Windows
  as well as Android/Linux.
- Remove the obsolete GIPHY footer, retain Search KLIPY attribution, and update
  About credits. Move README web-install instructions below the introduction.
- Exclude the homeserver configuration field from login credential autofill
  and disable credential autocorrection. Password-manager compatibility still
  requires real-browser/manager validation.
- Defer timeline scrolling/media-height changes. Interaction lag and the reported
  two-minute recovery delay still need verification; see the build-100 investigation report.

## SeND 0.9.30 build 99 (2026-09-23)

- Add a shared-code Web/PWA target with mobile and desktop layouts, SDK-owned
  IndexedDB session/crypto persistence, single-tab session ownership, and
  install guidance for iPhone/iPad, Android, and desktop browsers.
- Add Web Push registration, a generic-message service worker, notification
  navigation/clearing, and a bounded gateway authenticated by short-lived Matrix
  OpenID proofs. iOS delivery requires Home Screen installation and real-device
  validation; the gateway never receives Matrix session tokens or message text.
- Replace GIF search/trending with KLIPY through a server-held key. Preserve
  existing favourites, resolve KLIPY GIF links under the chosen preview policy,
  and allow inline/fullscreen favouriting of source-tagged GIFs.
- Share bounded GIF byte caching and lifecycle-aware rendering between search,
  favourites, inline media, and fullscreen viewing.
- Canceling an edit clears its composer text and custom-emoji formatting on
  both desktop and mobile; canceling a reply still preserves the draft.
- Resume synchronization invalidates a suspended long poll through the SDK
  before issuing a fresh sync, retaining the existing timeline and scroll anchor.
- Add a cached Web/PWA CI job and include the web archive in release verification.
- Document the image-heavy scroll investigation without changing scrolling code.

- Prefer original GIF/WebP clipboard data over flattened PNG alternatives on
  desktop and mobile, including desktop rich-editor paste callbacks.
- Use animated source URLs for older favourites saved with still previews.
- Render selected custom emojis inside the desktop composer while preserving
  alias text, stable references, and editing offsets. Plain aliases stay text.
- Left-align stickers with message content on desktop and mobile.

## SeND 0.9.29 build 98 (2026-09-22)

- Give animated images their own bounded, lifecycle-aware frame decoder so GIF
  playback is independent of paused UI tickers. Preserve autoplay/Reduce Motion
  preferences and restart decoding after returning from the background.
- Keep quiet Android notification updates on the same visible notification
  channel instead of moving them into a low-importance silent channel.
- Retain a bounded attachment-event cache across room switches, and reset image
  loading state when a recycled message row receives a different attachment.
- Consolidate desktop room tools into the three-dot menu and keep the emoji
  button immediately beside Send.
- Add a unified Emoji, GIFs, and Stickers picker, with emoji favourites and
  frequently used sections and sticker/emoji pack management under Stickers.
- Lower the mobile keyboard when opening the expression picker, without
  automatically reopening it after selecting an emoji.
- Replace mobile's long attachment menu with a paginated photo/video grid,
  camera tile, and floating Picker/Poll/Files actions. Clipboard image paste
  remains available from the composer's text-selection menu.
- Request an Android IME draft-state reset after sending without hiding and
  showing the keyboard window. Physical keyboard Caps Lock remains OS-managed.

## SeND 0.9.29 build 97 (2026-09-16)

- Reset every Android per-conversation alert cadence when SeND opens, so
  the next message can vibrate immediately after the app is backgrounded.
- Prevented in-flight UnifiedPush workers from restoring a cleared cooldown or
  posting after the app/room was opened, and suppressed already-read events.
- Recreated animated image codecs after Android resume, recognized normalized
  GIF/APNG/WebP MIME metadata and GIF signatures, and made GIF-provider video
  renditions loop continuously while preserving Reduce Motion behavior.

## SeND 0.9.29 build 96 (2026-09-16)

- Added first-party account registration for `matrix.deltie.net`, including
  password-manager autofill, password confirmation, Matrix UI-auth handling,
  friendly username/rate-limit errors, and automatic sign-in after creation.
- Automatically onboard newly registered accounts into the Deltie Space and
  its public Announcements and General channels, with explicit server-side
  registration throttling.
- Re-armed Android’s per-conversation five-minute alert cadence whenever its
  notification is opened, acted upon, or swiped away, without muting or
  disturbing other conversations.
- Prevented stale room membership state from evicting the already cached own
  profile avatar while a timeline hydrates.
- Added safe promotion of personal sticker and custom-emoji packs to a server:
  existing stable MXC media IDs are reused, the server pack is subscribed
  account-wide, and the personal source is removed only after publication.
- Renamed the user-facing Regular appearance option to Gray while preserving
  its stored setting and palette for compatibility.

## SeND 0.9.29 build 95 (2026-09-16)

- Unified own-user, room-list, timeline, and profile avatar caching; validate
  sender avatar metadata on newly sent/received messages and propagate changed
  avatars throughout the app without re-downloading unchanged media.
- Made profiles cache-first with automatic background refresh on open, removed
  the manual refresh control, and increased status refresh frequency.
- Added an encrypted-room warning when the current device/account encryption
  setup is unverified or needs attention, and replaced low-level Base58 errors
  with an actionable invalid-recovery-key message.
- Repaired missing and incorrect GIF/image geometry from encoded dimensions,
  added full-image fallback when a Matrix thumbnail is unavailable, and refresh
  expiring YouTube playback URLs immediately before opening a video.
- Added Android keyboard image insertion, bounded Android Share-sheet import for
  text/images/videos, and an explicit mobile Paste image action.
- Removed clipboard object-replacement markers from attachment captions so
  Windows multi-image pastes no longer emit visible OBJ message rows.
- Fixed message grouping across member/system events after a display-name
  change and made desktop timeline avatars slightly larger and centered.
- Added a device-local appearance mode, four clearly named themes (Light,
  Regular, Dark, Night), a new deeper charcoal Dark palette, and a safe legacy
  theme migration.
- Fixed light-theme composer foregrounds, improved neutral high-contrast
  separators and avatar fallbacks, completed the curved mobile panel edge, and
  made reduced-motion settings navigation snap without constructing a
  transition.
- Prevented a cancelled mobile navigation swipe from becoming a message reply
  gesture.
- Fixed the Windows installer desktop-shortcut target and added a CI installer
  smoke test that verifies the shortcut points to the installed executable.
- Kept the Android first-run tour phone-only, with Close on its final page,
  Matrix homeserver caveats, password-manager-ready login/password fields, and
  detailed ntfy/UnifiedPush setup and public-rate-limit guidance.

## SeND 0.9.28 build 94 (2026-09-15)

- Fixed Android’s five-minute alert cadence so each conversation owns an
  independent alert identity and atomically committed cooldown timestamp.
- Recreated mobile video players after Android suspend/resume, discarded stale
  near-end seek positions, learned natural video dimensions at playback time,
  and retained a generated poster-frame fallback for link-preview videos.
- Added bounded native first-frame extraction for Android camera uploads so
  newly sent videos include accurate rotation-aware dimensions, duration, and
  thumbnails without routing arbitrary conversion work through a public API.
- Made failed inline image loads retryable, preferred bounded Matrix thumbnails
  in the timeline, and retried stale media requests after returning to the app.
- Folded adjacent captionless image/video-only messages into compact media
  albums while excluding GIFs, captions, replies, and messages five minutes
  apart.
- Added editable trusted link-preview domains, including the ability to disable
  a bundled provider without weakening exact hostname-boundary checks.
- Added explicit personal/server destinations for imported sticker and emoji
  packs. Published server packs can be added account-wide and retain their
  stable Matrix room/state reference so owner edits propagate to subscribers.
- Rendered explicitly selected custom emoji in the Android composer, kept
  duplicate typed aliases literal until a specific result is selected, and
  added `:name\:` as a plaintext opt-out syntax.
- Prevented a cancelled room-panel swipe from becoming a message reply swipe,
  and standardised desktop presence badges at the avatar’s bottom-right.
- Added password-manager autofill semantics to login and account-password
  prompts, refreshed the first-login presentation, and documented limitations
  that custom homeservers may impose on optional SeND services.
- Reworked the first-run tour’s Android notification guidance with ntfy setup,
  battery/rate-limit notes, and a dedicated-provider explanation. Desktop no
  longer sees the Android page and the tour now ends with Close.

## SeND 0.9.27 build 93 (2026-09-04)

- Made transparent-canvas trimming the default for imported and reprocessed
  static custom emoji while keeping it optional, with a stable live preview.
- Added editing for manageable personal and server emoji packs: reopen a pack,
  reprocess its artwork, rename aliases, and rename the pack without replacing
  unrelated personal packs.
- Rendered emoji-only messages at 64 logical pixels for both Unicode and custom
  emoji, while returning inline custom emoji to a compact 20-pixel size.
- Raised the stock mobile text scale to 110% without changing the desktop
  default or overwriting deliberate existing accessibility sizes.
- Replaced Android's unreliable save-as image flow with a single Save image
  action that writes through scoped storage to Downloads/SeND.
- Kept cached generated build tooling outside CI formatting checks and made
  verified Flutter archive cache guards portable across Linux containers.

## SeND 0.9.27 build 90 (2026-09-04)

- Fixed custom-emoji imports silently completing without becoming available
  in the emoji picker or `:alias:` autocomplete.
- Stored ordinary personal packs together in Matrix's interoperable personal
  image-pack event, with opaque per-pack identities and collision-safe item
  keys so importing emoji preserves existing sticker and emoji packs.
- Added authoritative post-write verification and SDK-cache reconciliation so
  a paused `/sync` cannot leave a successfully uploaded pack invisible.
- Preserved legacy personal packs during migration and made deletion remove
  only the selected pack from a merged personal collection.

## SeND 0.9.27 build 89 (2026-09-04)

- Fixed personal sticker and custom-emoji imports replacing the previously
  saved pack by assigning additional packs distinct synced account-data slots.
- Kept the first personal pack in Matrix's interoperable image-pack slot,
  added independent removal and safe reuse for up to 64 active personal packs.
- Waited for authoritative Matrix sync after personal-pack writes and refreshed
  packs when synced sources change, so imported emoji appear without reopening
  the picker repeatedly.
- Added visible progress while uploading imported packs and increased inline
  custom-emoji rendering from 20 to 26 logical pixels.

## SeND 0.9.27 build 88 (2026-09-04)

- Added optional transparent-padding trimming when importing static custom
  emoji, fitting visible artwork into a centred 128×128 canvas without
  stretching it; animated emoji retain their original animation and canvas.
- Made inline custom emoji tappable/clickable in message timelines so their
  accessible source pack can be inspected and added on mobile or desktop.
- Preserved a stable source-pack hint in newly sent custom emoji while still
  resolving older emoji by their immutable Matrix media ID and degrading
  gracefully when a pack is unavailable.

## SeND 0.9.27 build 87 (2026-09-04)

- Fixed sticker and custom-emoji previews permanently waiting on a
  self-referential completion future, including inline historical emoji.
- Added bounded in-memory reuse for Matrix sticker media and newly uploaded
  pack assets, while retaining timeouts and graceful name fallbacks.
- Made custom emoji available immediately in the picker, grouped them by pack,
  and added validated per-item aliases for Telegram and local imports.
- Applied the selected Dark, OLED, or Light palette to attachment, sticker,
  emoji, and pack-management surfaces.
- Made Telegram imports more resilient to intermittent upstream stalls with
  bounded retries, earlier upstream timeouts, and cached static and converted
  media that avoids redundant Telegram downloads.

## SeND 0.9.27 build 86 (2026-09-04)

- Added bounded server-side conversion of Telegram TGS and WebM animations to
  animated WebP, with separate 128px emoji and 256px sticker outputs.
- Restricted conversion to Bot API-resolved pack items and added fixed media
  bounds, subprocess resource limits, per-client and global quotas, two
  conversion workers, and a bounded result cache; arbitrary uploads and URLs
  are never accepted.
- Reworked the sticker picker into compact, theme-aware mobile sheets and
  desktop dialogs, including search, favourites, pack actions, removal, and
  Matrix-compatible global room-pack enablement.
- Rendered `m.sticker` events as dedicated 128px stickers, opened their pack
  instead of generic image actions, and included stable pack hints in newly
  sent events without breaking standard Matrix clients.
- Added retryable, four-at-a-time Telegram preview/import downloads and made
  transient failures recover instead of poisoning the download cache.
- Added aspect-preserving 128×128 custom-emoji preparation with transparent
  centring and a previewable bicubic/bilinear choice for oversized assets.
- Fixed Android room/Space navigation after long background suspension,
  notification dismissal races when opening a room, desktop AFK detection
  during keyboard/pointer activity, and desktop bottom-island spacing.

## SeND 0.9.27 build 85 (2026-09-04)

- Fixed Telegram pack links copied from rich message text being rejected when
  they contain invisible direction/format characters, wrappers, harmless
  query strings, trailing slashes, or current `addemoji` link forms.
- Added an explicit release-publisher option for clearing an invalidated
  stable channel while preserving historical artifacts.

## SeND 0.9.27 build 84 (2026-09-04)

- Restyled sticker selection and pack management as bounded desktop dialogs
  while retaining draggable mobile sheets, and made every pack/import action
  reachable through a properly scrollable viewport.
- Nudged the active Android Matrix timeline through its existing SDK
  subscription whenever the app resumes, so messages received during a long
  suspension appear without switching rooms or sending a message.
- Removed repeated room-hero database loads and repeated last-event decryption
  from every sync, prioritised the selected room, and reused already-decoded DM
  avatars directly in the timeline sender cache.
- Added a strict, channel-selectable release command that drives the existing
  platform CI, verifies the exact artifact set, and atomically publishes
  `latest`, `stable`, or both on deltie.net.

## SeND 0.9.27 build 83 (2026-09-04)

- Added custom/server emoji on top of Matrix image packs, including 120-item
  packs, strict 128×128 and 256 KiB per-emoji limits, animated inline
  rendering, stable MXC references, fallback names, autocomplete, picker and
  reaction support, server-scoped permissions, Telegram import, and deletion.
- Preserved custom-emoji references in mobile drafts and kept legacy image
  packs that advertised both `sticker` and `emoticon` usage as stickers.
- Reconciled the mobile navigation subtree and transient gesture/open state
  after Android resumes, so Home and Space selection cannot remain frozen.

- Added selective import of public static Telegram sticker packs through a
  bounded, token-hiding SeND proxy. Animated TGS and WebM stickers are
  identified and skipped until cross-platform rendering is ready.
- Raised personal image packs from 50 to 120 stickers, added aggregate media
  and metadata limits, and preserved each sticker's actual MIME type.
- Made sticker-pack refresh metadata-only and lazily loaded visible previews
  with at most four concurrent requests.
- Made Space categories and channels substantially denser on desktop and
  mobile while retaining full-row interaction and trailing collapse controls.
- Reduced the timeline-to-composer gutter to the typing row's actual height
  and tightened all aligned desktop bottom panels accordingly.

## SeND 0.9.26 build 82 (2026-09-03)

- Fixed mobile attachment-only image and video events rendering an empty text
  row above their media.
- Anchored Home and Space attention badges to their full navigation buttons.
- Made mobile's rail separator follow the rounded room-card corner and removed
  the final physical-pixel seam between the typing backdrop and composer.
- Aligned mobile composer text with timeline content while tightening its side
  margins.
- Removed the desktop resize gutter from layout flow so the timeline and
  composer move left together and the user island no longer crosses into chat.
- Slightly reduced and vertically centred desktop timeline avatars.
- Restyled category labels on desktop and mobile with preserved casing, a
  one-pixel-smaller bold font, leading-panel alignment, and trailing chevrons.

## SeND 0.9.26 build 81 (2026-09-03)

- Added per-installation first-run guidance for preview privacy, Matrix
  recovery, and private Android notification setup with ntfy/UnifiedPush.
- Reworked preview privacy into Never, Known providers, and All public sites;
  homeserver previews remain first, and opted-in provider enrichment adds
  playable YouTube and GIF/media cards where available.
- Fixed Android notification history retaining already-read messages, made
  room notifications clear when their conversation opens, and prevented
  foreground mobile banners from appearing over the active room.
- Added structured Matrix mention/reply highlighting, DM and Space ping
  badges, and a ping-focused inbox model.
- Added local favourites for GIFs, emoji, and stickers, plus bounded creation
  and ZIP import for Matrix-compatible personal sticker packs.
- Fixed poll responses not refreshing their Matrix aggregation after voting.
- Hardened resume handling for stale Android keyboard metrics, interrupted
  gestures, endpoint reconciliation, and account-setting refresh.
- Made the typing backdrop persistent and gradual, while reserving just enough
  timeline space to avoid covering message text.
- Tightened desktop/mobile message and composer alignment, filled mobile Space
  avatars, and added a subtle rail separator.
- Removed obsolete compactness/font controls and the unreliable bundled font;
  merged diagnostics into About and added device-aware session icons.
- Replaced desktop message/call cues with HaelDB's CC0 UI sound #8. Call sound
  remains a separate asset slot for straightforward future replacement.
- Extended reduced motion to snap navigation/settings transitions and disable
  automatic animated-attachment playback.
