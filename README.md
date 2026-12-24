# ReFocus

ReFocus is a speed-first daily execution system. The macOS app remains native
SwiftUI/AppKit so the wall-clock timer and blocking overlays stay immediate.
SQLite is the local source of truth, Cloudflare D1 synchronizes devices, and a
small offline-first PWA provides the same agenda and daily inputs on iPhone,
Ubuntu, and any modern browser.

## What changed

The old runtime treated `tasks.md`, `agenda.md`, and daily Markdown logs as a
distributed database. A single edit could rewrite several iCloud files, trigger
broad vault watchers, reparse the same content repeatedly, and let a stale reload
overwrite a reschedule. That was the source of both latency and the intermittent
Agenda bugs.

The new data path is:

```text
SwiftUI / PWA → local transaction → sync outbox → Cloudflare D1
                         └────────→ background clean Markdown projection
```

- Task edits and reschedules commit once in SQLite WAL on macOS or IndexedDB in
  the PWA.
- Sync is field-level latest-wins with hybrid clocks, idempotent mutation IDs,
  tombstones, and an offline outbox.
- D1 is durable cross-device truth. A 90-second server lease ensures only one Mac
  writes iCloud projections.
- `tasks.md` is output-only and deliberately contains no UUIDs, HTML comments,
  or machine metadata.
- Clean machine logs are written to `log/YYYY-MM-DD.md`; human writing and approved day analysis live in `journal/mon-D.md`.
- The old Markdown files are imported once, preserved, and recorded in
  `legacy-import-report.json` beside the local database.

The full design is in [docs/architecture.md](docs/architecture.md), migration
details are in [docs/migration.md](docs/migration.md), and AI access is described
in [docs/mcp.md](docs/mcp.md).

## Planning capacity

Today, Tomorrow, and Agenda start without default tasks or reserved hours.
With **Enable No Plan Block** on, save at least one unfinished scheduled work
task in the active block: Morning (06:00–12:00), Afternoon (12:00–18:00),
Evening (18:00–21:30), or Late Night (21:30–23:00), in Asia/Dhaka. Untimed
tasks and Rest alone do not unlock work. To start immediately, use up to
three unplanned cycles per six-hour Dhaka block. Each use asks what you will
work on and logs the answer under that cycle's start time in Today. It unlocks
only the current wall-clock cycle and keeps the five-minute break. Allowances
reset at 06:00, 12:00 and 18:00 during planning hours and survive app restarts.
Use **Rename** on the entry in Today to edit its text without changing the
cycle or its allowance. The intention is not a scheduled task or saved plan.
The separate one-minute planning pause stays available after all three
unplanned cycles are used, and yields to any due periodic screen break.
Existing user tasks and historical snapshots are preserved when legacy defaults
are retired.

## Native AI assistant

ReFocus includes an opt-in AI tab and a screen-break AI panel powered by the
OpenAI Responses API. The API key is supplied by the user and stored only in
macOS Keychain. Streaming answers include supported reasoning summaries and
tool progress; hidden chain-of-thought is never displayed. Tool calls read and
write through the same SQLite-backed task and Daily-field paths as the native
UI and can search a bounded set of planning context in the configured Obsidian
vault.

During a screen break, each expanded work item is a compact execution editor:
task name, MVP, Description, and three subtasks only. The current task is always
expanded. Description is the one record of what happened and how execution
could improve or become faster; Diff, focus logs, and day analysis all use it.
Each periodic break first requires an answer to “What is the one thing today?”;
the AI and task panels and skip control appear only after a non-empty answer.
The blocker stays visible if the five-minute interval ends before the answer.
Click the overlay to restore keyboard focus, or use **Focus answer field**.
Command-Q still quits ReFocus; there is no quit button on the prompt.
After a late answer, the panels close after 30 seconds or when you select
**End screen break**. Periodic breaks may be skipped three times per six-hour
Dhaka block, and the overlay
follows macOS full-screen Space changes.

The ReFocus menu-bar icon is a retained AppKit status item with an active-Space
floating panel, so its quick menu opens from any macOS Space even when the
dashboard window lives in another one. Launch at login is controlled explicitly
from Settings rather than enabled implicitly at startup.

The assistant receives a fresh Dhaka date, time, cycle, and current task on
every turn. It understands `cur -> did ...` as an append to the current task
Description and sequential `next -> N cyc/cycle -> ...` planning. New AI tasks
always receive one terse custom MVP and exactly three terse custom subtasks.
The only persistent AI policy is the small, user-editable `How I Work`
document stored in ReFocus SQLite and shown in Settings. The assistant does not
read Ikigai or other vault files; current tasks and time come from a compact,
fresh SQLite context. Per-prompt and day-total token use is shown in chat. Native
AI writes are planner-validated and reported successful only after durable
read-back verification. The assistant respects Rest you actually scheduled,
matches close task names before creating duplicates, and allocates untimed
tasks after the last explicitly timed task in a partial plan. It does not
assume recurring Rest hours.

The AI uses a 50/50 split without hiding the selected tab;
the split can be closed independently and its conversation remains in the AI
tab. Response text supports mouse selection across the entire multi-paragraph
message.

## Workspace restoration

[Workspace](docs/workspace.md) is built into the ReFocus macOS app. Open it
from ReFocus Settings or the ReFocus menu to restore selected window layouts.
Obsidian, Notion and Codex are included by default. Snapshots and profiles
stay on this Mac. The guide covers permissions, restart setup and compatibility.

## Install on a Mac

Open [ReFocus Releases](https://github.com/mtbishmam/refocus/releases/latest).
Download `ReFocus-macOS-arm64.zip` for an Apple silicon Mac or
`ReFocus-macOS-x86_64.zip` for an Intel Mac. The app requires macOS 15 or
later. Extract the ZIP, quit any running copy of ReFocus, move `ReFocus.app`
to Applications, and open it there. No Mac restart is needed. The app
includes the Workspace and ReFocus Plus helpers.

The release is ad-hoc signed, not notarized. If macOS won't open the download,
follow [Apple's guidance](https://support.apple.com/en-us/102445) for apps
from a trusted source, or build the release tag locally using the commands
below. Use the published `.sha256` file to check the ZIP before opening it.

On each Mac where you want targeted entertainment limits, go to
**Settings → ReFocus Plus** and turn it on. Plus does not lock the screen.
From 2 to 8 a.m. Dhaka time it closes restricted active tabs, Stremio and
Discord, including when reopened. Check **Startup → Launch ReFocus when I log in**
and confirm the login item in macOS if prompted. Allow Automation for the browser you want
ReFocus to enforce limits in. Under the single **ReFocus Plus** switch, hourly
tracking defaults to five minutes per Dhaka clock hour. Entertainment sites ask
before starting a session; choosing the hourly limit or letting the prompt
expire uses the same hourly budget and extensions. The entertainment and hourly
site lists remain editable. **Closed Tab History** groups repeat closures and
offers search, site filters, and page controls. Click the menu-bar icon for the
timers. Preferences and entertainment sessions stay on this Mac.

Enable **ReFocus Plus AI** to use the active tab title. Clear entertainment
uses the same hourly countdown as social media and offers an entertainment
session when available. Study titles skip both; ambiguous titles follow the
configured site rules. The AI itself does not close tabs.

## Build and verify

```sh
swift build
swift run RefocusCoreChecks
scripts/package-app.sh
open .build/release/ReFocus.app
```

To check screen-break keyboard recovery in a logged-in desktop session,
compile and run the isolated native smoke test. It does not open ReFocus data:

```sh
smoke_dir=$(mktemp -d)
swiftc Sources/RefocusApp/ScreenBreakPanel.swift Tests/NativeScreenBreakSmoke/main.swift -o "$smoke_dir/screen-break-smoke"
"$smoke_dir/screen-break-smoke"
```

The web client lives in `web/` and uses the bundled Sites/vinext toolchain:

```sh
cd web
pnpm install --frozen-lockfile
pnpm exec tsc --noEmit
pnpm run build
node --test tests/rendered-html.test.mjs
```

Its canonical production host is `https://refocus.mtbishmam.chatgpt.site`.
The mtbishmam-owned D1 was seeded from the local SQLite source of truth and
verified against the previous Bari cloud on 2026-08-08. Runtime no longer
depends on the previous deployment.

Deployment identity is intentionally account-stable: `mtbishmam@gmail.com` is
the official owner, while `bari86838683@gmail.com` is a secondary access/Codex
account. Changing Codex sessions or IDs must not change the Sites project,
hostname, D1 owner, or native pairing target. See
[docs/deployment.md](docs/deployment.md).

## Daily context and AI

Daily fields are extensible instead of hard-coded streak columns. The Daily
dashboard preserves the rapid date-by-habit entry workflow and adds compact
weight and habit analytics above it. Non-Negotiables contain the four current
rules from `ego/non-negotiables.md`; the visible Good Habits are only `Wake up @5:5` and
`Solve 5 harder problems`. Historical values for retired/hidden fields remain
stored.

Checked is always a Win, an explicit failure is a Loss, and blank is neutral.
Calendar-month Delta and lifetime Delta are derived from the daily records;
Stage is derived only from lifetime Delta and can move up or down. Weight ETA
uses a recent measured downward trend, is always shown in days, and remains
`Not enough data` when the history or trend is not meaningful. Weight (kg),
Calories (kcal), and Solved problems remain structured immediate-save metrics.
Daily summary is not an app field: the user or AI writes it in the Summary
section of `journal/mon-D.md`.

The MCP endpoint is `/api/mcp`. AI clients should call
`get_optimization_context` first and `get_daily_dashboard` during day analysis.
The Daily response includes every editable field, weight, calories, solved
problems, every habit's current/maximum streak, wins/losses, Deltas, Stage,
weight progress, prompts for the analysis conversation, and immutable
Initial-vs-20:00-Final plan evidence. `get_plan_diff` returns only that plan
evidence when a smaller response is preferable. Explicit Daily
edits use the write-scoped `update_daily_values` tool; it covers every field
advertised by `writeAccess.editableFields`, while streaks, Deltas, Stage,
progress, and ETA remain derived.

Explicit task removal uses the write-scoped `delete_task` or `delete_tasks`
tools. Before deleting, the AI rereads `get_day` or `get_agenda` with
`include_task_ids=true`; normal reads omit IDs. Deletions create synchronized
tombstones, including when the user explicitly removes a predefined or fixed
evening block for that date.

## Safety boundary

The screen-break overlay stays native and leaves Command-Q, Force Quit, logout,
restart, and system security interfaces available. ReFocus contains no Electron,
Tauri, embedded web runtime, or in-app terminal. The optional native assistant
is the only direct model integration and requires the user's Keychain-backed
OpenAI API key.
