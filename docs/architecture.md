# ReFocus architecture

## Priorities

1. A local interaction must never wait for iCloud or the network.
2. Rescheduling is one transactional command, not two file rewrites.
3. Every editing client works offline and converges when connectivity returns.
4. Human and AI exports contain useful context, not storage machinery.

Target budgets are under 50 ms p95 for a visible local change, under 10 ms p95
for a SQLite write transaction, under 200 ms for warm local-store startup, and
under two seconds for online convergence under ordinary network conditions.

## Components

| Component | Responsibility |
|---|---|
| Native macOS app | Normal macOS app with a retained active-Space AppKit status panel, planning gates, timer, blockers, fast editing, SQLite WAL |
| Native ReFocus AI | Optional OpenAI Responses API chat; Keychain secret; SQLite-backed task/Daily tools; bounded vault context |
| Universal PWA | iPhone/Ubuntu/browser editing, IndexedDB cache and outbox |
| Cloudflare D1 | Durable cross-device entities, field clocks, mutations, leases |
| Markdown projector | One-way `tasks.md` and clean daily logs for Obsidian |
| MCP | Compact optimization context plus explicit, write-scoped Daily edits and quick scheduled-task creation |

Screen-break overlays use an activatable all-Spaces/full-screen-auxiliary key
panel so clicks select ReFocus and the initial intention field can receive
input. Do not disable macOS app switching while a blocker is shown; Command-Q
and Force Quit must remain available as emergency recovery paths.

The canonical Site is private at the Sites dispatch layer. Native sync and the
local Codex MCP proxy therefore authenticate twice: `OAI-Sites-Authorization`
crosses the Site gate, then the scoped ReFocus bearer token selects and
authorizes the D1 owner. A browser session is never treated as an MCP
connection. Hosted clients that cannot send both headers require a separate
public MCP ingress (or a public Site with all data APIs still protected by the
ReFocus bearer-token layer).

SQLite tables hold tasks, day plans and immutable/modified snapshots, Description-backed check-ins,
daily-field definitions and values, analyses, captures, local-only voice-note
and browser-tab export/history, browser-usage sessions, tombstones, migration
history, per-day periodic-break skip records, and the sync outbox. The main
thread only updates observable state after the local transaction; sync and
projections are debounced background work.

The D1 schema stores fields independently. Each field is resolved by its hybrid
clock and device identifier, while mutation IDs make retries idempotent. Deletes
are tombstones. Pull uses a monotonic change cursor and returns the latest merged
entity state.

The native AI surface is not part of persistence or synchronization. It streams
through the OpenAI Responses API only when the user configures a Keychain-backed
API key. Supported reasoning summaries and tool progress are display metadata;
hidden chain-of-thought is never requested for display. Its sole persistent
policy layer is a small `How I Work` document stored in SQLite and editable in
Settings or through an explicit AI tool call. It does not ingest Ikigai, the
vault, or targeted Markdown history. Each request adds a compact live SQLite
task snapshot and fresh Asia/Dhaka clock data; mutable facts never enter the
preference document. Per-prompt usage and day totals are persisted locally.

Every mutation passes the ordinary planner validation, writes through the same
`RefocusStore` transaction and sync outbox as a manual edit, then receives a
durable SQLite read-back. Tool results expose `verified: true` only after that
read-back matches; deletion additionally requires explicit delete/remove/cancel
language. Chat context is bounded to four recent messages and 6,000 characters,
and output is capped to keep latency and token use predictable.

The task Description is the canonical execution/reflection narrative. The
screen-break task expander edits only the task name, MVP, Description, and three
subtask slots; the active task is always expanded. The four protected Rest
windows are 05:00–06:00, 11:00–12:00, 17:00–18:00, and 23:00–00:00 Asia/Dhaka. AI planning
preserves them by default for current/future intervals, interprets "break" as Rest, moves overlapping work
after Rest, matches close task names before creating duplicates, and allocates
omitted times after the last explicit task. An explicit current-prompt
override/overrule/bypass instruction may place work in Rest without deleting
the Rest row; the override is reported and never inferred. Work-task collisions
and the midnight boundary remain independently validated for current/future
intervals; completed intervals are historical evidence and cannot block later
planning;
those edits take the ordinary Today transaction path so Modified snapshots,
Diff, focus-session logs, and day analysis see the same value. Legacy
What-did/Better/Faster check-ins decode into one Description without discarding
history. Periodic five-minute screen breaks can be skipped no more than three
times in each six-hour Asia/Dhaka block (00:00–06:00, 06:00–12:00,
12:00–18:00, and 18:00–00:00); the allowance resets at each boundary.
Each break first displays a required “What is the one thing today?” answer.
ReFocus AI and Today task controls, including the skip control, appear only
after a non-empty answer. If the five-minute interval expires before the answer,
the overlay remains until the user answers. A late answer reveals the panels
for up to 30 seconds with an explicit End screen break button.
Screen-saver-level panels join all Spaces, reassert
themselves after active-Space changes, and remain above full-screen apps.

Every native AI request carries fresh Asia/Dhaka wall-clock and cycle context.
`cur -> did X` appends X to the current task Description. `next -> N cycles ->
Task` starts at the next half-hour cycle and consecutive `then` clauses continue
from the prior task's end. AI-created tasks include a terse custom MVP and
exactly three terse custom subtasks.

On the normal dashboard, typing into the shared composer smoothly reveals the
same two-pane work surface used during a screen break: ReFocus AI remains on the
left while the selected Agenda, Today, Tomorrow, Daily, Diff, or Settings view
stays editable on the right. Assistant output is rendered as one selectable
attributed-text surface so a mouse selection can cross paragraphs and lists;
the per-message copy action still copies the complete source response.

The menu-bar entry is a retained AppKit status item and floating panel rather
than a SwiftUI `MenuBarExtra` window. The panel uses `moveToActiveSpace` and is
positioned from the clicked status-bar button, keeping the quick menu anchored
to whichever Space the user is currently viewing, independent of the
dashboard window's last Space. Launch at login is user-controlled from
Settings and is not enabled implicitly at startup.

ReFocus Plus is an opt-in per-Mac setting. Its 02:00–08:00 Asia/Dhaka
curfew closes matching active tabs and quits Stremio and Discord while
ReFocus runs, including after login or wake. Plus does not block the screen
or interfere with unrelated work apps. Enabling Plus registers the existing
ReFocus login item if possible; macOS approval may still be required.

The first active visit to a matching entertainment site or activation of
Stremio starts one six-hour wall-clock window from local SQLite. Midnight,
sleep and app restarts do not extend it. The 02:00 curfew can shorten it and
the allowance reopens at 08:00. After expiry, supported browsers' still-active
matching tabs are closed and saved locally as they are encountered, not
swept from background windows. All YouTube URLs and the compact bundled list
for MangaFire, Re:Anime, AniKoto, AnimePahe, and AnimeKai.be are covered.
Settings displays the effective site rules and app bundle IDs and accepts
additional site rules. Stremio is restricted at session expiry and during the
curfew; Discord does not start the timer and is restricted only during the
curfew. The app independently checks for restricted apps, retries after a
relaunch, and uses a one-shot background helper with fixed bundle IDs and a
normal quit before force quit. No privilege, separate login item, browser
Automation permission for app quits, or workspace reads are involved. The
menu-bar panel shows entertainment time when Plus is on and Website Limits
remaining time and hourly cooldown
regardless of the Plus setting. These timers are independent. Up to three
manual five-minute Website Limits extensions per Dhaka clock hour are available
in the menu-bar panel and Settings. Grant timestamps live in local SQLite
and all expire when the new clock hour begins. Usage is clipped to the active
hour and cooldown ends at its boundary; other blockers are unchanged.
At exhaustion, if any grants remain, a non-activating card centered on the
active browser's display offers 15 seconds to take +5m. Only a still-active
matching tab is closed on expiry; with no grants left there is no popup.
The grace is shared across tracked tabs.
Initial macOS Keychain authorization for cloud sync or OpenAI stays off the
main actor so an unanswered prompt after an app update cannot delay the local
timer and app curfew.

Settings → YouTube title test is an explicit dry run. It can sample a
foreground YouTube video title after a short delay or accept a pasted title.
Only when the user presses Test Title does it send the bounded title and a
fixed classification instruction, with no chat history, URLs, planner data,
or tools. The preview uses the configured OpenAI key and reports actual
usage. It never closes tabs and does not change Website Limits or Plus.

Settings → ReFocus Plus → ReFocus Plus AI is a separate, default-off automatic
mode. It checks the active web tab across sites after a short dwell, only when
Plus is enabled, browser Automation is allowed and the existing OpenAI key is
configured. The request contains a bounded title and the URL's origin with at
most a recognized route; no tools or planner context. It skips browser-internal
pages, local-style addresses, common sensitive routes and Chromium incognito.
Safari does not expose a private-window flag. Repeated checks reuse a bounded
in-memory verdict cache; errors pause new requests briefly. Only an exact
distracting verdict can close a tab, after rechecking its window, identity,
URL, and title. The existing local closed-tab list lets the user reopen that
URL with a ten-minute AI-only exception.

[Workspace](workspace.md) is a built-in macOS feature available from the
ReFocus menu and Settings. ReFocus owns the lifetime of its bundled, separately
signed access component; there is no separate status item or login item.
Launch Services keeps cross-app Accessibility out of the sandboxed main
process. Workspace's local archive and adapters do not access the ReFocus
store, AI, vault or sync. Automatic saving, restart recovery, browser backup
and shortcuts are still individually user-controlled.

On the canonical personal Site, authenticated browser sessions from either of
the user's ChatGPT accounts resolve to the durable owner attached to the first
Mac write token. A bearer device token always takes precedence over a Sites
session header. This keeps browser-to-Mac and Mac-to-browser edits in the same
D1 partition.

## Projection ownership

Control–Space Quick Note keeps typing local to a prewarmed AppKit text field.
Its panel uses a higher window level than the screen-break overlays, so the
shortcut remains visible and editable while a break is active.
The one-second timer publishes through a separate `ClockDisplay`; the exact
AppModel clock value is not published, so timer ticks do not redraw the full
dashboard while the Quick Note field is active.
Return commits the capture and its `capture_exports` row in one SQLite
transaction. A separate exporter appends to the existing Obsidian `dump.md`
selected in Settings, using a persistent security-scoped bookmark. It never
falls back to an Internal dump file. Append intents and acknowledgements remain
in SQLite, allowing crash recovery without inserting IDs into the document or
collapsing intentional identical notes. File access and lease failures leave
the queue intact and appear in Quick Note and Settings. Export retries run on
startup, after capture, and during background sync; typing never waits on them.

Push-to-talk uses a distinct Carbon global hotkey with press and release
events. The default is Control–Option–Space; Settings offers Control–Shift–Space
and Option–Shift–Space alternatives. AVFoundation records mono AAC locally
while held, and release starts an upload to OpenAI's Audio Transcriptions API
using `gpt-transcribe` and the existing Keychain API key. Microphone permission
can be granted in Settings before using the shortcut. The original recording
remains in the local Application Support retry queue until transcription succeeds, then is deleted.
The transcript is committed to the local-only `voice_note_exports` SQLite queue
before a background exporter appends a dated entry to the security-scoped
`dump.md` selected in Quick Note Settings. Durable byte receipts make retries
safe; voice transcripts do not enter the ReFocus cloud-sync outbox (the selected
vault's own sync behavior still applies). A user can retry a failed
transcription or `dump.md` export from Settings. Carbon press and release events
are installed through one event handler that subscribes to both event types.

Website limits are opt-in and use browser-specific Apple Events for the
installed Google Chrome, Brave, and Safari apps. Only the frontmost tab counts;
the default five-minute allowance is shared per Dhaka clock hour across
those browsers and all their profiles. Rules may match a whole host or a URL
path (for example, `youtube.com/shorts` matches Shorts pages and descendants,
not ordinary YouTube pages). Background tabs and unlisted URLs do not count.
ReFocus stores only site host and time intervals during normal tracking; it
saves a full URL/title locally just before closing the still-active matching
tab, and keeps the latest 100 such links for reopening. This data is not written
to the cloud-sync outbox. macOS Automation permission is requested per browser
only after the user enables the feature. Settings shows a live remaining-budget
countdown that advances only while a tracked URL is active.

When cloud pairing is configured, a Mac requests a 90-second export lease and
renews through normal background activity. A failed or denied lease suppresses
the iCloud write. Without cloud pairing, the only local Mac is allowed to export.

`tasks.md` contains unfinished overdue tasks, all of Today, and all future
tasks. Completed historical tasks stay in their daily logs instead of cluttering
Agenda. Each `log/YYYY-MM-DD.md` includes a clean, ID-free Initial and latest
Modified plan for every initialized planning block, so `analyze_day` can compare
intent with later rescheduling and edits. SQLite also stores immutable first-save
timestamps and a separate immutable Final snapshot captured during the exact
20:00 Asia/Dhaka minute. The Final includes task dates and tombstones so moved,
removed, completed, and edited tasks remain comparable by UUID; it is synced as
the write-once `day_plan_final` D1 entity. A missed cutoff is reported as
unavailable and is never reconstructed. Projection files never feed back into
live state.
