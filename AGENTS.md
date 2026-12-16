# ReFocus project instructions

## Shared ReApp context

Whenever a task mentions any ReApp or asks about how ReFocus relates to ReSync
or ReSolve, read the canonical AI context at
[`agents/context/reapps.md`](<../../Library/Mobile Documents/iCloud~md~obsidian/Documents/obsidian/agents/context/reapps.md>).
It is derived from the current code under `/Users/mtbishmam/code` and contains
the family vocabulary, exact Site URLs, product boundaries, repository map,
architecture, data model, and planned-versus-shipped distinctions. This file
remains authoritative for ReFocus-specific implementation rules; the shared
note prevents cross-app context from being lost.

## Build and architecture

- Build with `swift build`, run `swift run RefocusCoreChecks`, and package with
  `scripts/package-app.sh`.
- Keep ReFocus native to SwiftUI/AppKit. Speed is the primary product
  constraint.
- Keep one active ReFocus process per user. Acquire the local instance lease
  before constructing the app model or starting helpers. Only
  `/Applications/ReFocus.app` may register itself at login.
- The one-second clock belongs to `ClockDisplay`, which only live-clock views
  observe. Keep the exact AppModel clock value non-published and avoid
  per-second writes to other published properties; a dashboard-wide refresh
  on every tick makes independent native text input lag.
- Control–Space Quick Note uses a retained AppKit panel and text editor prepared
  at launch. Draft typing stays local to the text field and must not publish
  per-keystroke AppModel changes or rebuild the dashboard. Every open restores
  keyboard focus immediately, including above screen-break and Rest overlays;
  Return commits through the SQLite worker and
  clears the draft only after success. Escape preserves the draft. A durable
  SQLite export queue appends captures to the Obsidian `dump.md` selected in
  Settings using a security-scoped bookmark. Never use `ReFocus/Internal/dump.md`
  as the capture destination. Pending exports survive restarts, retain per-ID
  append receipts, and surface file-access/lease errors in Settings and Quick Note.
- The user explicitly approved the database/cloud redesign on 2026-08-07.
  SQLite WAL is the native local source of truth, IndexedDB is the web cache,
  and Cloudflare D1 is durable cross-device truth. Do not add Electron, Tauri,
  an embedded web runtime, or an in-app terminal. The native opt-in ReFocus AI
  assistant may call the OpenAI Responses API directly with a user-supplied API
  key stored in macOS Keychain; never store that secret in SQLite, Markdown,
  UserDefaults, source control, logs, or Cloudflare.
- A universal PWA lives in `web/`; it must remain offline-first and fast. Its
  canonical Sites host is `refocus.mtbishmam.chatgpt.site`. Its mtbishmam-owned
  D1 was seeded and verified on 2026-08-08; runtime has no dependency on the
  previous Bari-owned Site or database.
- The canonical Site and D1 owner account is `mtbishmam@gmail.com`. The
  `bari86838683@gmail.com` account is secondary and may run Codex or access the
  private web app, but it must never replace the canonical deployment owner.
  Codex/session IDs are transient and must not be used as deployment identity;
  use the documented project ID, slug, hostname, and canonical owner instead.
- Site-identity gate: before creating a new ChatGPT Site, confirm the exact
  display name, owner namespace, slug, and complete hostname. Do not ask again
  for rebuilds, updates, or redeployments to an already confirmed Site. Ask
  again only when creating a new Site or changing its slug, namespace, or
  hostname. Never infer, normalize, shorten, or substitute a slug from the app
  name, repo name, prior project, or hostname. Treat a mismatched account,
  owner namespace, hostname, or deployment target as a deployment issue to
  diagnose and resolve.
- The vault is
  `/Users/mtbishmam/Library/Mobile Documents/iCloud~md~obsidian/Documents/obsidian`.
- Legacy Markdown is read once during migration and preserved. Runtime state
  must never be reloaded from a Markdown projection.

## Files and ownership

- SQLite stores live tasks, templates, captures, snapshots, check-ins, analyses,
  extensible daily fields, tombstones, and the sync outbox.
- `tasks.md` is a one-way, read-only mobile projection containing unfinished
  overdue work, all Today tasks, and all future tasks. It must contain no UUIDs,
  HTML comments, or machine metadata.
- `log/YYYY-MM-DD.md` is a one-way clean machine activity projection without internal IDs or end-of-day analysis.
- `journal/mon-D.md` is the human-authored daily journal. Preserve unrelated writing exactly; approved `analyze_day` output belongs in its managed analysis block.
- Daily summary is written by the user or AI in the Summary section of `journal/mon-D.md`; it must not be collected as a Daily app field.
- Daily exposes editable dated history for Weight, Calories, Expenses, Solved
  Problems, and CP Hours in addition to habit history; current and historical
  values remain immediate-save and derived analytics recalculate from edits.
- `dump.md` is an append-only destination for raw Quick Notes; preserve all
  existing Obsidian writing. It is not a source of live task or AI state.
- `agenda.md`, `task-templates.md`, legacy `journal/mon-D.md`, and
  `ego/non-negotiables.md` are preserved migration sources, not runtime stores.
- Cloud-paired projection writes require the D1 export lease. A denied or failed
  lease must not write to iCloud.

## Four planning gates

The day is independently planned and snapshotted in four super-blocks:

| Block | Window | Required cycles |
|---|---:|---:|
| Morning | 06:00–12:00 | `min(12, usable half-hour cycles remaining in this block)` |
| Afternoon | 12:00–18:00 | `min(12, usable half-hour cycles remaining in this block)` |
| Evening | 18:00–21:30 | `min(7, usable half-hour cycles remaining in this block)` |
| Late Night | 21:30–23:00 | `min(3, usable half-hour cycles remaining in this block)` |

- The normal 11:00–12:00 and 17:00–18:00 Rest tasks consume two physical
  cycles each, leaving the usual Morning/Afternoon requirement at 10. The
  05:00–06:00 and 23:00–00:00 windows are protected guard periods outside the
  planning quota. Because Rest is editable per date, deleting one
  immediately releases its two physical slots and raises that block's required
  plan to 12 cycles where applicable.

- Floor the current time to its active wall-clock cycle. At 07:13 the current
  cycle begins at 07:00.
- Count the physical half-hour cycles that each task overlaps inside the active
  block. A task that crosses a block boundary contributes its in-block cycles
  to each relevant gate; it does not make the earlier gate appear incomplete.
  The predefined five-hour Mashup follows the same overlap rule.
  The fixed evening tasks count only toward the Evening gate.
- The first successful save in each block creates its immutable Initial
  snapshot. Later saves refresh that block's Modified snapshot. A save also
  refreshes Modified snapshots for earlier initialized blocks so end-of-day
  state is accurate.
- Red errors block saving. Yellow routine-exception warnings may be explicitly
  accepted for that date. Sort tasks by start time before validating; any
  unapproved collision remains red.
- When the Settings toggle `Enable No Plan Block` is on (the default), planning
  is a hard gate; when off, unsaved plans do not block work. Command-Q must
  always remain available either way. The separate five-minute screen-break
  blocker stays active regardless of this setting.
- During a screen break, expanding a task exposes only its editable name, MVP,
  Description, and exactly three editable subtask slots. The current task is
  always expanded. Those execution-field edits autosave through Today and
  refresh the active Modified snapshot without rewriting its Initial snapshot.
- Morning and Afternoon still require an explicit save even when their
  predefined defaults are accepted unchanged. Diff may show an unsaved block's
  predefined routine as a labelled default Initial baseline, but that fallback
  has no capture timestamp, does not initialize the planning gate, and does not
  unlock work. If the user edits before the first save, that edited plan becomes
  the immutable Initial snapshot.
- Tomorrow and an all-day predefined-plan confirmation initialize Morning,
  Afternoon, and Evening only. Late Night is deliberately excluded so the
  enabled no-plan blocker returns at 21:30 and requires an explicit
  21:30–23:00 save.
  The planning gate ends at 23:00; tasks may still be recorded through the date
  boundary without another planning-cycle quota.

## Task rules

- `normal` and `contest` are the only kinds.
- Normal and contest tasks use one to four cycles (two hours maximum). The
  predefined five-hour Mashup remains the only longer routine exception.
- Every Today/Tomorrow task has a concrete MVP as its sole completion
  definition and at least three named subtasks; more are allowed.
- Task Description is the single execution narrative: what actually happened,
  whether the work was done properly, what could improve, and what could be
  faster. It replaces the former What-did/Better/Faster check-in questions in
  screen breaks, Focus-session projections, Diff review, and `analyze_day`.
- A task is historical when its scheduled date is before today in Asia/Dhaka,
  or when it is scheduled today and its complete interval has ended. Historical
  tasks may omit MVP and subtasks (and retain unnamed imported subtasks), while
  timing, duration, and malformed-data validation remains available for record
  integrity, but completed intervals are excluded from planning totals and do
  not trigger Rest/protected-window or collision blockers for later work.
- Scheduled Agenda tasks may omit MVP and subtasks. They must satisfy the full
  task rules when promoted into Tomorrow or Today.
- Explicit write-scoped MCP `create_task` calls create quick tasks that may
  omit MVP and subtasks even in Today/Tomorrow. They may be unscheduled dated
  Agenda tasks, which appear automatically in that date's Today view, or
  scheduled tasks. Scheduled tasks retain all timing,
  duration, collision, and cutoff rules. An MCP quick task durably replaces
  overlapping non-Rest predefined routine blocks for that date, but never silently
  deletes fixed evening tasks or existing user tasks.
- Explicit write-scoped MCP `delete_task` and `delete_tasks` calls may remove
  tasks only after an ID-enabled `get_day` or `get_agenda` read and an explicit
  user instruction. Normal reads omit IDs. Optional expected date/title/start
  guards should be supplied when practical. Deletion writes the same durable
  tombstone and sync change used by native/web UI deletion; an explicitly
  targeted predefined or fixed evening block remains deleted for that date.
- Ikigai-derived University, Rest, Morning Routine, and Return Home blocks are
  predefined synchronized routine blocks. They are deliberately editable and
  removable for a date; a deletion is durable and must not silently reappear.
- User-planned tasks and focused work may continue after 21:30 through the
  midnight boundary. Work after midnight belongs to the next dated plan. The
  five-minute periodic screen-break blocker runs around the clock whenever
  ReFocus is running and may be skipped at most three times in each six-hour
  Asia/Dhaka block (00:00–06:00, 06:00–12:00, 12:00–18:00, and 18:00–00:00).
  A skipped periodic break stays dismissed through that break's end; the
  allowance resets at each six-hour boundary. Every periodic screen break
  first requires a non-empty answer to “What is the one thing today?” before
  revealing ReFocus AI and task controls; skip is available only after the
  answer. If the five-minute window expires first, the blocker stays visible
  until the user answers. After a late answer, the panels close within 30
  seconds, or immediately with End screen break. Screen-break panels must be
  activatable: clicking anywhere on one selects ReFocus, and the first-answer
  field receives keyboard focus. Never disable app switching; Command-Q and
  macOS Force Quit remain recovery paths while blockers are visible. The
  Settings toggle `Enable No Plan Block` defaults on and controls only the
  unsaved-plan overlay; disabling it leaves the periodic five-minute
  screen-break blocker active. Scheduled
  one-hour Rest blockers and the enabled no-plan blocker each offer 1-, 5-, and
  10-minute temporary releases before relocking. A release yields to the next
  periodic screen break if it would overlap it. The no-plan blocker also
  allows at most two durable, uninterrupted 25-minute work releases in each
  wall-clock six-hour block (00:00–06:00, 06:00–12:00, 12:00–18:00, and
  18:00–24:00), then relocks automatically at the end of each release.
- Every day starts with these fixed evening defaults, each explicitly deletable
  for that date:
  - 20:00–20:30 — `Day Analysis and Streaks (CF & Git)`.
  - 20:30–21:00 — `Plan Tomorrow + Miscel Tasks`, extendable to 21:30.
  - 21:00–21:30 — `ReVision`, with ReSolve, ReSync, and Routes, Goals and
    Milestones.
- Only the 21:00–21:30 overlap between Plan Tomorrow and ReVision is permitted.

## Browser time limits

- Website limits are opt-in and default off. The Settings control defaults to
  five minutes per Dhaka clock hour for Facebook and Instagram combined,
  plus YouTube Shorts; tracked host/path rules and the allowed minutes are
  editable. A host-only rule tracks the whole site, while a path rule such as
  `youtube.com/shorts` tracks that path and its descendants only.
- Track only the frontmost tab while Google Chrome, Brave, or Safari is the
  active app. The hourly budget is shared across those browsers and their
  profiles. Background tabs and unlisted sites do not count.
- Request macOS Automation access only after the user enables the feature.
  Read the active tab URL/title only from the supported browser and re-check
  the exact URL immediately before closing. If the active tab changed, close
  nothing.
- Settings shows both used time and a live remaining-budget countdown. The
  countdown advances only while a tracked site is the active tab.
- Usage intervals and closed-tab history are local SQLite data, never cloud
  outbox mutations. Store only host and timestamps during tracking; persist the
  full URL/title only for tabs closed at the limit, retain at most 100 recent
  links, and provide a way to reopen them.
- The menu-bar panel shows remaining Website Limits budget and the time until
  the next hour when the budget is exhausted. This display
  is independent of ReFocus Plus.
- The menu-bar panel and Website Limits settings offer up to three manual
  five-minute extensions in a Dhaka clock hour. All grants expire at the
  next hour and are saved in local SQLite. Extensions affect only
  Website Limits, not Plus curfew, entertainment limits, or Plus AI.
- When the hourly social budget runs out, show a centered, non-activating
  15-second +5m prompt over the active browser even in full screen, if
  extensions remain. No response or no extensions means the still-active
  matching tab is closed. Changing tabs cannot renew the grace.
- The YouTube title test is a manual, no-close dry run. The user reviews the
  pasted or sampled title before sending it to OpenAI; no URL, history,
  planner context, or tools may be included. Ambiguous and incomplete results
  never recommend closing a tab.

## ReFocus Plus

- Plus defaults off and is enabled independently on each Mac. The 02:00–08:00
  Asia/Dhaka curfew closes restricted active browser tabs and quits Stremio
  and Discord, including after reopening. Plus never covers the screen,
  blocks unrelated work apps, prevents quitting, or changes macOS Screen Time.
  Regular screen breaks and planning/Rest rules are independent. Enabling Plus
  requests Launch at Login if not already registered; the OS and user can disable it.
- The first matching active browser tab or frontmost Stremio starts one durable
  six-hour wall-clock session, limited by the next curfew. After it ends, matching
  active tabs are closed and saved, and Stremio is quit, until 08:00. Browser
  control remains active-tab-only, with explicit opt-in and macOS Automation.
  Session and preferences remain local and do not sync. The compact bundled
  site list covers MangaFire, Re:Anime, AniKoto, AnimePahe, AnimeKai.be, and all
  YouTube URLs; Stremio starts the timer, but Discord is curfew-only. Settings
  displays the effective site rules and app identifiers and accepts user
  additions. The list is static and does not crawl the web.
- The unprivileged, one-shot bundled Plus enforcer accepts only fixed app
  allowlists for the two restriction phases and stops at the 08:00 reset.
  It does not interact with Workspace, use administrator access or install
  a login item. Main ReFocus remains sandboxed.
- Keep initial Cloud and OpenAI Keychain checks off the main actor. A
  pending macOS approval must not delay the local ticker or curfew.
- The separate, default-off ReFocus Plus AI switch classifies active tabs with
  only their bounded title and sanitized URL, using the existing key. It does
  not send query strings, fragments, credentials or arbitrary path segments.
  Re-check browser, window, tab, exact URL and title before closing a clearly
  distracting tab; keep tabs open on uncertainty or errors. Save closed URLs
  locally and grant a short AI exception when reopening through the saved list.

## Workspace restoration

- Workspace is a built-in macOS feature available from the ReFocus menu and
  Settings. ReFocus manages its bundled Accessibility component through
  Launch Services; keep the main app sandboxed and don't add a second status
  item or login toggle. Workspace needs no SIP changes and keeps snapshots,
  profiles and settings out of ReFocus sync and AI. Automatic capture and
  recovery and browser backup remain user-controlled.
- Workspace periodic captures offer 1, 3, or 6 hours (default and migration:
  6 hours). The total retention limit reserves space for named profiles and
  manual or unclassified legacy snapshots; only known automatic entries rotate.
- Default targets are Obsidian, Notion, and the installed Codex host. Brave
  and Chrome use native browser restore by default; their optional backup
  never replaces existing tabs. Keep unsupported Space operations out of the
  restore path and verify every cross-Desktop move by reading membership.
  See [Workspace compatibility and setup](docs/workspace.md).

## Native ReFocus AI

- The AI tab and screen-break AI panel use the OpenAI Responses API with
  streaming text, supported reasoning summaries, and visible tool progress.
  Never expose or claim access to hidden chain-of-thought.
- The assistant must read current SQLite-backed ReFocus context before changing
  records. Its tools may create, edit, reschedule, complete, move, or delete
  tasks and may edit current or historical Daily fields. Task deletion still
  requires an explicit delete/remove/cancel instruction from the user.
- Native AI task creation always supplies a custom, very terse MVP and exactly
  three custom, very terse subtasks, using nearby saved tasks as style context.
  AI quick tasks may replace only overlapping predefined routine blocks. They
  must never silently remove fixed evening or existing user tasks.
- AI must preserve Rest by default at 05:00–06:00, 11:00–12:00, 17:00–18:00,
  and 23:00–00:00. A task named "break" is interpreted as Rest. Work that
  overlaps a current or future Rest window is moved after it and reported;
  completed intervals are historical evidence and never keep a later plan
  blocked. Only an explicit current-prompt instruction to override, overwrite,
  overrule, bypass, ignore, or force through Rest or a protected window may
  replace that date's Rest row, and the overwrite is reported. Do not infer an
  override and never silently cross midnight.
- Exact task times supplied by the user are authoritative. The requested work
  keeps that slot; every overlapping task except Rest is retained without a
  time in the dated `Unscheduled` section, the overlapping Rest row is
  overwritten for that date, and every displacement is reported. `Unscheduled`
  is hidden when empty. After every AI prompt, the app deterministically lists
  all non-empty dated Unscheduled tasks and asks the user to assign times.
  Untimed Agenda tasks appear in that date's Today view under `Unscheduled`.
  Similar task names are matched to existing tasks before a new record is
  created, and any X → Y interpretation is reported to the user.
- Every Responses API turn and tool round receives a fresh Asia/Dhaka date,
  time, phase, current-cycle start, next-cycle start, and current task. Older
  chat turns must never override this live context after midnight.
- Native AI has one small, user-editable `How I Work` preference document
  stored in ReFocus SQLite and exposed in Settings. This is its only persistent
  policy/context document; it does not read Ikigai, the Obsidian vault, or
  targeted Markdown history. Every prompt additionally receives only a compact
  live SQLite task snapshot and fresh Asia/Dhaka clock data. The user may edit
  the document directly or explicitly ask ReFocus AI to update it. Mutable
  facts such as today's tasks and current time must never be stored in it.
- Responses API usage is recorded per user prompt in SQLite and shown beside
  the response, with a day-scoped total in the composer. Chat history is
  bounded to four recent messages and 6,000 characters, and response output is
  capped to avoid runaway token use.
- Native AI task writes use the ordinary planner validator and must pass a
  durable SQLite read-back before the tool returns `verified: true`. The AI
  must not report a write as successful without both `ok: true` and
  `verified: true`.
- Shorthand is executable: `cur -> did X` appends X to the Description of the
  task occupying the current cycle (the just-ended focus cycle during its
  screen break). `next -> 1 cyc/cycle -> Y, then 2 cyc/cycle -> Z` schedules Y
  for the next half-hour cycle and Z for the following two cycles, continuing
  sequentially for additional `then` clauses. `cyc` and `cycle` are synonyms.
- Increasing a task duration or inserting a task before, between, or after
  another task pushes later movable work forward by the added cycles while
  preserving fixed routine/Rest windows and task order.
- The native AI navigation tab is named `Reminders`. Reminder definitions and
  daily occurrences are SQLite-backed and use half-hour start times. Any due,
  unanswered reminder is repeated in the chat panel during every screen break
  until answered for that date. The default Weight reminder and Hair Spray 1
  run at 05:30; Hair Spray 2 runs at 17:30. Weight answers write the verified
  Daily Weight field and may offer an optional 75 kg goal/trend analysis. Hair
  reminders write their
  corresponding Daily checkboxes. The default every-cycle reminder asks what
  happened when no task occupied that cycle. For a planned work task, it first
  asks whether the task was done: Yes completes the task; No asks what happened
  instead and appends that answer to the planned task Description.
  Cycle-review reminders reset automatically at each named boundary: Sol Block
  06:00–12:00, Terra Block 12:00–18:00, and Luna Block 18:00–00:00.
  Unanswered cycle reviews from an earlier named block do not carry into the
  next one; the regular reminder history remains available in chat.

## Live routine authority

The native app and native ReFocus AI do not read `ego/ikigai.md`. For explicit
Codex planning work against the user's vault, reread `ego/ikigai.md` and
calculate the actual weekday in `Asia/Dhaka`; that file remains the authority
for those external planning workflows.

Current recurring profiles:

- Monday/Wednesday: Standard Routine, including the suggested 06:00–11:00
  contest.
- Saturday/Thursday: omit the contest, ordinary work 06:00–08:00, protect
  University 08:00–14:00, then ordinary blocks.
- Sunday/Tuesday: keep the 06:00–11:00 contest, enforce Rest 11:00–12:00,
  protect University/transition until 17:00, enforce Rest 17:00–18:00, then
  resume the evening routine.
- Every profile preserves the 23:00–00:00 Rest window; it is outside the
  planning quota but remains a screen guard.
- Friday: omit the normal contest and use the 09:00–13:00 SSC contest.

Precedence: explicit dated instruction, live Special Event, recurring
University Hours, Standard Routine. If live exceptions conflict without a
precedence rule, ask. University/special-event protection is a yellow,
date-overridable warning that must name its exact window and reason. Rest,
collision, malformed-task, duration, and cutoff failures are red. University
protection remains a named yellow warning that can be accepted for the date.

## Codex commands

`sort_tasks` is an alias for the complete `plan_tasks` workflow. Read the live
Ikigai and obtain current application context through MCP read tools (prefer
`get_optimization_context`) or the clean projections. Resolve conflicts, show
the complete proposed Today/Tomorrow/Agenda changes, and obtain explicit user
approval before the user applies writes in ReFocus.

`analyze_day` is the scheduled `refocus-day-analysis` heartbeat. Read the
canonical vault document at
`/Users/mtbishmam/Library/Mobile Documents/iCloud~md~obsidian/Documents/obsidian/agents/scheduled/analyze_day.md`
before running it; that document contains the complete context for its
trigger, source order, snapshot and Daily/MCP contract, evidence rules,
approval gate, allowed writes, forbidden mutations, storage/lease behavior,
validation, rollback, and verification. Do not maintain a project-local copy.

Any change to `analyze_day`, Daily fields or calculations, MCP read/write
tools, plan snapshots/final capture, projection destinations, approval rules,
or safety behavior must update the canonical vault document in the same
change. `log/YYYY-MM-DD.md` remains machine-generated; approved day analysis
belongs only in the managed block of `journal/mon-D.md` (the current projector
uses names such as `journal/aug-10.md`).

`clean_dump`:

Read `/Users/mtbishmam/Library/Mobile Documents/iCloud~md~obsidian/Documents/obsidian/agents/commands/clean_dump.md`
before running the command. That file is the canonical, complete clean_dump
context. It contains the parsing grammar, routing map, approval gate,
Agenda/storage rules, ambiguity policy, commit behavior, and verification
requirements. Any future change to clean_dump must update that file in the same
change; do not maintain a second inline copy here.

The intended evening sequence is `analyze_day` → review captures → save the plan
in Tomorrow. Tomorrow becomes Today by scheduled date inside the database; no
Markdown promotion is involved.

## Streaks

- Import every bullet in the legacy `ego/non-negotiables.md`, then manage fields
  in the extensible daily-field table.
- The dashboard categories are `Non-Negotiables` (the current rules from
  `ego/non-negotiables.md`: no all-nighter, no unplanned food after 8, no
  unplanned InstaS, and no unplanned entertainment) and `Good Habits` (`Wake up
  @5:5` and `Solve 5 harder problems` only). Preserve stored values for removed
  or other imported habits even when they are hidden.
- Each date cycles blank → green Win → red Loss → blank. Checked always means
  success, including rules whose names begin with `No`.
- Current Month Delta is Wins minus Losses in the current calendar month. Total
  Delta is Wins minus Losses across all time and never resets. Derive Stage
  exclusively from Total Delta using the dashboard thresholds; stages may fall.
- Weight progress has a permanent 75 kg goal. Derive ETA in days from a recent
  measured downward trend; show `Not enough data` for sparse or non-downward
  histories and never fabricate a rate.

## ChatGPT Account, Site, and Codex Context

### ChatGPT accounts

- Both ChatGPT accounts may be used to build, edit, debug, and test these
  projects:
  - `mtbishmam@gmail.com`
  - `bari86838683@gmail.com`
- ChatGPT Site deployment currently works through `mtbishmam@gmail.com`.
- When working from `bari86838683@gmail.com`, build and stress-test locally
  using localhost, development servers, local APIs, local databases, mocks,
  browser testing, automated tests, and production-style build checks whenever
  possible.
- Treat final deployment as a handoff step to `mtbishmam@gmail.com`. Do not
  claim that a Site was deployed until deployment has been performed or
  independently verified through that account.
- Both accounts use the same local project and source files. Account
  differences do not imply separate codebases.

### Secondary-account workflow

- If the active ChatGPT account is `bari86838683@gmail.com`, treat the
  secondary account as a build, test, and preparation environment only.
- Do not attempt to deploy a ChatGPT Site or claim that a Site deployment
  succeeded from the secondary account.
- For any task involving application data, create or refresh a local snapshot
  of the current persistence layer before testing:
  - D1: use a local D1 database seeded from the available schema and data
    snapshot.
  - R2: use a local R2 simulation populated from the available object
    snapshot.
  - If the project uses another database or storage system, create the
    equivalent isolated local snapshot.
- Keep local bindings pointed at local resources. Do not enable remote
  bindings or connect destructive tests to production D1, R2, or equivalent
  storage.
- Run the local build, migrations, unit tests, API tests, browser checks, and
  relevant insert/update/delete stress tests against the local snapshot.
- If an exact production snapshot is unavailable, say so explicitly and use
  schema-valid fixtures or seed data. Do not claim that production data was
  verified.
- Treat all database and storage changes made from the secondary account as
  local-only. They do not change the deployed Site.
- Before handing work back, report clearly: **Site not yet deployed. Deploy
  the verified build from `mtbishmam@gmail.com`.**
- The primary account is responsible for deploying the approved saved version
  and for any intended production database or storage mutation. After the
  primary account deploys, verify the canonical hostname and report the
  production result separately from local test results.

### Canonical deployed Sites

| Project | Hostname | Description |
|---|---|---|
| ReSync | https://resync.mtbishmam.chatgpt.site | Intentional video and reading consumption system using RePlay, ReRead, Inbox, cooldown, Queue, Finished, AI summaries, value scoring, grounded chat, notes, and learning memory. |
| ReFocus | https://refocus.mtbishmam.chatgpt.site | Personal planning and focus-control system for daily plans, prioritized tasks, work cycles, screen-break overlays, agendas, routines, check-ins, streaks, metrics, offline use, and synchronization. |
| ReSolve | https://resolve.mtbishmam.chatgpt.site | Competitive-programming learning and active-recall system for problem capture, structured reflections, mistakes, mental models, memory cues, difficulty, status, review history, and spaced repetition. |

### Site identity rules

- Before creating a new ChatGPT Site, confirm the exact display name, owner
  namespace, slug, and complete hostname.
- Do not ask again for rebuilds, updates, or redeployments to an already
  confirmed Site.
- Ask again only when creating a new Site or changing its slug, namespace, or
  hostname.
- Never infer, rename, shorten, or substitute a Site slug or hostname.
- Treat a mismatched account, owner namespace, hostname, or deployment target
  as a deployment issue to diagnose and resolve.

### Codex context

- Codex task, thread, and conversation IDs may change frequently and are
  session-specific.
- Do not use Codex IDs as permanent project, Site, or deployment identifiers.
- Use the repository path, Git remote, branch, commit, canonical Site
  hostname, and active ChatGPT account as stable references.
- If an old Codex ID cannot be found, re-establish context from those stable
  references instead of assuming that the project or Site has changed.
