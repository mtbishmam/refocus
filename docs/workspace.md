# ReFocus Workspace for macOS

Workspace is built into the native ReFocus app. Open it from ReFocus Settings
or the ReFocus menu bar icon. There is one app to install and one menu bar
icon. A bundled access component runs with ReFocus so Accessibility control
stays separate from the sandboxed main process. It needs neither Screen
Recording nor SIP changes.

## Install and set up

1. Quit ReFocus before updating. If you still have the old standalone
   Workspace menu icon, quit it too. Unzip the export if needed, copy the
   whole ReFocus.app to /Applications and open it. This build is locally
   signed, not notarized. Existing Workspace profiles and history are reused.
2. In ReFocus, open **Settings → Workspace → Open Workspace**. Click
   **Grant Accessibility** and enable **ReFocus Workspace**
   (not the main ReFocus app). If you must add it manually, it is at
   `/Applications/ReFocus.app/Contents/Helpers/ReFocus Workspace.app`.
   If Settings says On but Workspace says access is required, remove the old
   entry and use Add to select that exact bundle. Toggling the old entry
   can leave it tied to the previous build's signature. In the Add dialog,
   press Command–Shift–G to go to the Helpers folder.
3. Put your windows where you want them, then click **Save Workspace Now**.
   Move a window to another Desktop, click **Restore Last Workspace**, and
   check Diagnostics for anything that did not restore.
4. For restart recovery, enable **Launch at Login** in ReFocus, then
   **Restore automatically after a Mac restart** and optionally **Automatic
   workspace saving** in Workspace. Automatic saves run every 1, 3, or 6 hours
   (6 hours by default). Earlier minute-based settings migrate to 6 hours.
   Switching Spaces and moving windows don't trigger extra saves. The startup
   delay gives Login Items and macOS window reopening a head start. A same-boot
   app relaunch does not trigger automatic restoration.

Defaults are Obsidian (`md.obsidian`), Notion (`notion.id`), and the app
hosting Codex on this Mac (`com.openai.codex`, displayed by macOS as ChatGPT).
ChatGPT Classic, ReFocus itself, browsers, Sublime Text and Terminal are not
altered by default. To add Sublime Text or Terminal, add
`com.sublimetext.4` or `com.apple.Terminal` to Included bundle IDs. Use
comma-separated title exclusions to leave out specific native app windows.
Codex and other windows hosted by the same app process cannot be distinguished
by bundle ID; use a title exclusion if needed.

## Compatibility and limitations

- Workspace launches included apps and retries window discovery. It matches
  windows using an ID scoped to the process lifetime, document URL,
  Accessibility identifier, or title plus geometry and ordinal. It never
  closes other windows to force a match. Identical windows can still be
  ambiguous. The optional file action reopens existing local files the app
  exposed. Unsaved documents, Notion page state, and other app-internal
  content that macOS does not expose cannot be reconstructed.
- Accessibility restores frame and, where supported, minimized and full-screen
  state. If a display is absent or resized, Workspace fits the window to a
  visible frame. Maximized geometry is restored as bounds; private zoom state
  isn't portable. macOS chooses the full-screen Space.
- For ordinary windows on inactive Desktops that Accessibility doesn't list,
  Workspace uses WindowServer's owner, window ID and frame (no pixels or titles)
  to capture placement without switching Desktops. When an ordinary window
  needs resizing, Workspace can briefly bring that matched window onto the
  active ordinary Desktop on the same display, resize it through Accessibility,
  and send it back. It verifies both the final bounds and saved Desktop after
  the whole restore. It does not switch Desktops just to resize a window.
  Windows that macOS or the app won't resize, and minimized or full-screen
  state that Accessibility doesn't expose, can still need manual attention.
  After an app restarts,
  those title-free windows can be matched by an unambiguous frame on the same
  display. ReFocus checks the mapped Desktop first to distinguish identical
  tile sizes on separate Desktops. Conflicting matches on the same Desktop
  are skipped, and Diagnostics distinguishes missing windows from ambiguous
  matches. With title exclusions set,
  unidentifiable windows are skipped to honor those exclusions.
- Experimental Desktop restore uses an isolated SkyLight adapter. It records
  display/Space order, active Spaces, and individual memberships where
  available. It prefers persistent Desktop UUIDs, then same-boot IDs, then
  Desktop order after reboot only if the display and Desktop count still
  agree. It counts a move only after membership is read back. It does not
  create, delete, or reorder Desktops, inject code into Dock, or synthesize
  input. The saved foreground window is raised where possible; an empty Space
  or a Space belonging to an untracked app is not switched to directly.
- Leave Brave and Chrome to their own session restoration by default.
  Optional **Back up Brave and Chrome tabs** requests Automation for running
  browsers. It skips windows marked incognito and keeps only HTTP(S) links,
  dropping URL userinfo, fragments, and common sensitive query parameters.
  It adds missing URLs, never closes existing tabs, and does not reorder
  browser-restored windows. Newly recreated windows get bounds and the saved
  active tab where possible. Browser profiles, pinned tabs, tab groups, exact
  browser Desktop placement, and non-HTTP tabs are not recovered. Leave it
  off if you don't want links from different browser profiles mixed. No
  session-file, cookie, or credential stores are accessed. Opera GX is not
  included. Treat export files as private: ordinary URLs can also contain
  sensitive data.

## History, recovery, and uninstalling

- Use the Workspace panel for Save, Restore, Profiles, History, Settings,
  Diagnostics and the automatic-saving switch. Profiles are separate, named
  copies of workspace layouts.
  Optional global shortcuts are Control–Option–Command–S (save) and
  Control–Option–Command–R (restore).
- Atomic snapshots are stored under
  `~/Library/Application Support/ReFocus Workspace/History`; profiles are
  beside them. Nothing is sent to ReFocus sync, AI, or Obsidian. Corrupt files
  are skipped in history. A startup or partial-restore hold protects the last
  layout; retry history restoration, explicitly save a new layout, or click
  **Resume Automatic Saving** to clear it. Restoring a named profile doesn't
  put history on hold. The snapshot limit is shared: with 12 slots and one
  saved profile, there are 11 automatic slots if there are no other protected
  saves. Manual saves and older history whose source is unknown also reserve
  space. Only automatic history rotates; even when protected saves fill the
  limit, no profile or manual save is deleted to make room.
- If a window is missing, open it normally and retry. If a Desktop is missing,
  recreate it in Mission Control. If macOS stops honoring Desktop moves, turn
  the experimental option off and use frame-only restoration. After a locally
  signed rebuild, macOS may ask for Accessibility again; remove the old entry
  and add the installed companion if necessary.
- To stop automatic activity, turn off automatic saving, restart recovery,
  browser backup and global shortcuts in Workspace Settings. Quitting ReFocus
  also quits the bundled Workspace process. Revoke its Accessibility and
  Automation grants to remove its access. Optionally move
  `~/Library/Application Support/ReFocus Workspace` to Trash to remove
  history and profiles; it does not contain your ReFocus tasks.

## Build and verify

```sh
swift build
swift run RefocusCoreChecks
scripts/package-app.sh
.build/debug/ReFocusWorkspace --spaces-probe
.build/debug/ReFocusWorkspace --spaces-move-probe
.build/debug/ReFocusWorkspace --scripts-check
```

The move probe uses a disposable window in a separate process and requires
two existing Desktops on one display. It does not move real app windows. The
script check compiles against installed Brave and Chrome without reading
sessions. The end-to-end test is an actual restart with Accessibility granted.
See Apple's [App Sandbox limits](https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox)
and [window collection behaviors](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct)
for why the companion is separate and AppKit alone cannot manage other apps'
Spaces.

For release builds, set `REFOCUS_SIGN_IDENTITY` to the same valid Developer ID
Application identity each time so macOS can recognize the helper across
updates. Without a configured identity, the packager signs ad hoc and
Accessibility may need to be regranted after a rebuild.
