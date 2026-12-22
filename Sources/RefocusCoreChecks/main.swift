import Foundation
import CoreGraphics
import RefocusCore

enum CheckFailure: Error, CustomStringConvertible {
    case failed(String)
    var description: String {
        switch self { case .failed(let message): return message }
    }
}

let calendar = WallClock.dhakaCalendar()

func date(_ value: String, format: String = "yyyy-MM-dd HH:mm:ss") throws -> Date {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = format
    guard let date = formatter.date(from: value) else { throw CheckFailure.failed("Could not parse \(value)") }
    return date
}

func time(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}

func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw CheckFailure.failed(message) }
}

func require<T>(_ value: T?, _ message: String) throws -> T {
    guard let value else { throw CheckFailure.failed(message) }
    return value
}

func expectIndex(_ needle: String, in text: String) throws -> String.Index {
    guard let range = text.range(of: needle) else {
        throw CheckFailure.failed("Missing expected text: \(needle)")
    }
    return range.lowerBound
}

var checks = 0
func check(_ name: String, _ body: () throws -> Void) rethrows {
    try body()
    checks += 1
    print("✓ \(name)")
}

do {
    try check("Workspace matches duplicate titles one-to-one without trusting stale window IDs") {
        let left = WorkspaceWindow(systemID: 1, title: "Notes", frame: CGRect(x: 0, y: 0, width: 600, height: 400), ordinal: 0)
        let right = WorkspaceWindow(systemID: 2, title: "Notes", frame: CGRect(x: 650, y: 0, width: 600, height: 400), ordinal: 1)
        var swappedID = right
        swappedID.systemID = 1
        try expect(WorkspacePolicy.windowMatches([left, right], [swappedID, left], sameProcess: false) == [0: 1, 1: 0],
                   "Window IDs from a different process lifetime outranked geometry")
        var changedTitle = left
        changedTitle.title = "Changed"
        try expect(WorkspacePolicy.windowMatches([left], [changedTitle, right], sameProcess: true) == [0: 0],
                   "Same-process identity was lost when its title changed")
    }
    try check("Inactive Workspace windows use scoped IDs or mutually unique geometry") {
        let left = CGRect(x: 0, y: 40, width: 600, height: 400)
        let right = CGRect(x: 600, y: 40, width: 600, height: 400)
        var original = WorkspaceWindow(systemID: 17, title: "Original", frame: left, displayID: "Primary", ordinal: 0)
        original.spaces = [8]
        var relocated = WorkspaceWindow(systemID: 17, frame: right, displayID: "Primary", ordinal: 1)
        relocated.desktopMetadataOnly = true
        relocated.spaces = [9]
        try expect(WorkspacePolicy.windowMatches([original], [relocated], sameProcess: true) == [0: 0],
                   "The same window on another Desktop was not found")
        try expect(WorkspacePolicy.windowMatches([original], [relocated], sameProcess: false).isEmpty,
                   "Stale server window ID was trusted across app restarts")
        var replacement = relocated
        replacement.systemID = 23
        replacement.frame = left
        try expect(WorkspacePolicy.windowMatches([original], [relocated, replacement], sameProcess: false) == [0: 1],
                   "A unique frame match did not recover an inactive window")
        var twin = replacement
        twin.systemID = 24
        try expect(WorkspacePolicy.windowMatches([original], [replacement, twin], sameProcess: false).isEmpty,
                   "An ambiguous inactive window was selected")
        var secondSlot = original
        secondSlot.spaces = [12]
        twin.spaces = [14]
        try expect(WorkspacePolicy.windowMatches([original, secondSlot], [twin, replacement], sameProcess: false,
                                                destinations: [0: 9, 1: 14]) == [0: 1, 1: 0],
                   "Identical frames on different mapped Desktops couldn't be matched")
        twin.spaces = [9]
        try expect(WorkspacePolicy.windowMatches([original, secondSlot], [replacement, twin], sameProcess: false,
                                                destinations: [0: 9, 1: 14]).isEmpty,
                   "Desktop matching guessed between indistinguishable windows")
    }
    try check("Workspace remaps existing Desktops and clamps windows after a display disconnects") {
        let external = WorkspaceDisplay(id: "External", usableFrame: CGRect(x: 1500, y: -100, width: 1920, height: 1000))
        let internalDisplay = WorkspaceDisplay(id: "Internal", usableFrame: CGRect(x: 0, y: 30, width: 1400, height: 860))
        var saved = WorkspaceWindow(frame: CGRect(x: 2000, y: 300, width: 1200, height: 600), displayID: "External", ordinal: 0)
        saved.spaces = [12]
        let chosen = WorkspacePolicy.destinationFrame(for: saved, previous: [external], current: [internalDisplay])
        try expect(internalDisplay.usableFrame.contains(chosen), "Disconnected-monitor window was still offscreen")
        let old = WorkspaceSpaceDisplay(id: "External", active: 12, orderedSpaces: [
            .init(id: 11, uuid: "a", kind: 0), .init(id: 12, uuid: "b", kind: 0), .init(id: 13, uuid: nil, kind: 4)
        ])
        let new = WorkspaceSpaceDisplay(id: "External", active: 21, orderedSpaces: [
            .init(id: 22, uuid: "b", kind: 0), .init(id: 21, uuid: "a", kind: 0)
        ])
        try expect(WorkspacePolicy.desktopDestination(for: saved, saved: [old], current: [new], sameBoot: false) == 22,
                   "Desktop identity was lost after reordering and reboot")
        let missing = WorkspaceSpaceDisplay(id: "External", active: 21, orderedSpaces: [.init(id: 21, uuid: "a", kind: 0)])
        try expect(WorkspacePolicy.desktopDestination(for: saved, saved: [old], current: [missing], sameBoot: false) == nil,
                   "A missing Desktop was replaced with an unrelated one")
    }
    try check("Workspace preserves saved bounds and stages only on a safe Desktop") {
        let monitor = WorkspaceDisplay(id: "Primary", usableFrame: CGRect(x: 8, y: 40, width: 1700, height: 1050))
        // A tiled or partly off-screen window can extend beyond the usable
        // area. Do not normalize its exact recorded bounds on the same screen.
        let frame = CGRect(x: 0, y: 37, width: 855, height: 1074)
        let window = WorkspaceWindow(frame: frame, displayID: monitor.id, ordinal: 0)
        try expect(WorkspacePolicy.destinationFrame(for: window, previous: [monitor], current: [monitor]) == frame,
                   "Same-display restore unexpectedly clamped saved bounds")
        try expect(WorkspacePolicy.matchesRestoredFrame(frame.offsetBy(dx: 1, dy: 0), frame),
                   "WindowServer point rounding was considered a failed restore")
        try expect(!WorkspacePolicy.matchesRestoredFrame(frame.offsetBy(dx: 4, dy: 0), frame),
                   "The fuzzy identity tolerance hid a position error")
        let desktops: [WorkspaceSpace] = [.init(id: 9, uuid: nil, kind: 0), .init(id: 10, uuid: nil, kind: 0),
                                          .init(id: 11, uuid: nil, kind: 4)]
        let other = WorkspaceSpaceDisplay(id: "Other", active: 22, orderedSpaces: [.init(id: 22, uuid: nil, kind: 0)])
        let online = WorkspaceSpaceDisplay(id: "Primary", active: 9, orderedSpaces: desktops)
        let fullscreen = WorkspaceSpaceDisplay(id: "Primary", active: 11, orderedSpaces: desktops)
        try expect(WorkspacePolicy.geometryStagingDesktop(for: 10, in: [other, online]) == 9,
                   "Staging did not use the target display's active ordinary Desktop")
        try expect(WorkspacePolicy.geometryStagingDesktop(for: 10, in: [other, fullscreen]) == nil,
                   "Staging tried to use fullscreen or an unrelated display")
    }
    try check("Workspace archive recovers from a corrupt newest snapshot and profiles import independently") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-workspace-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = WorkspaceArchive(directory: dir)
        var snapshot = WorkspaceSnapshot(boot: "boot-1", displays: [], spaces: [], frontmost: "md.obsidian", apps: [
            .init(bundleID: "md.obsidian", windows: [.init(title: "Vault", frame: CGRect(x: 0, y: 0, width: 600, height: 400), ordinal: 0)])
        ])
        try archive.save(snapshot, retention: 2)
        let first = snapshot
        snapshot.id = UUID()
        snapshot.capturedAt = snapshot.capturedAt.addingTimeInterval(10)
        try archive.save(snapshot, retention: 2)
        let history = dir.appendingPathComponent("History")
        let newest = try require(FileManager.default.contentsOfDirectory(at: history, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.contains(snapshot.id.uuidString) }, "Newest snapshot missing")
        try Data("broken".utf8).write(to: newest, options: .atomic)
        let recovered = try archive.recent()
        try expect(recovered == [first], "Corruption did not fall back to the last known good snapshot")
        let profile = WorkspaceProfile(name: "Study", snapshot: first)
        let export = dir.appendingPathComponent("Export.json")
        try archive.saveProfiles([profile])
        try archive.export(profile, to: export)
        let imported = try archive.importProfile(from: export)
        try expect(imported.id != profile.id && imported.snapshot == first, "Import reused the profile ID or lost the snapshot")
    }
    try check("Workspace hourly captures rotate only automatic slots") {
        try expect(WorkspacePolicy.captureIntervals == [3600, 10800, 21600]
                   && WorkspacePolicy.captureInterval(60) == 21600
                   && WorkspacePolicy.captureInterval(10800) == 10800, "Invalid interval or legacy migration")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-workspace-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = WorkspaceArchive(directory: dir)
        func makeSnapshot(_ offset: Int) -> WorkspaceSnapshot {
            var item = WorkspaceSnapshot(boot: nil, displays: [], spaces: [], frontmost: nil, apps: [
                .init(bundleID: "md.obsidian")
            ])
            item.capturedAt = Date(timeIntervalSince1970: Double(100_000 + offset))
            return item
        }
        let manual = makeSnapshot(0)
        let named = WorkspaceProfile(name: "Original Layout", snapshot: makeSnapshot(1))
        try archive.saveProfiles([named])
        let withProfile = try archive.automaticCapacity(retention: 12)
        try expect(withProfile == 11, "A protected profile did not reserve a slot")
        try archive.save(manual, retention: 12)
        let autos = (2...13).map(makeSnapshot)
        for snapshot in autos { try archive.save(snapshot, retention: 12, automatic: true) }
        let history = try archive.recent()
        try expect(history == Array(autos.suffix(10).reversed()) + [manual], "Only the oldest automatic snapshots should rotate")
        try archive.pruneAutomatic(retention: 2)
        let protectedHistory = try archive.recent()
        let savedProfiles = try archive.profiles()
        try expect(protectedHistory == [manual] && savedProfiles.first?.id == named.id && savedProfiles.first?.snapshot == named.snapshot,
                   "Reducing capacity removed protected data")
        do {
            try archive.save(makeSnapshot(14), retention: 2, automatic: true)
            throw CheckFailure.failed("Automatic save should not displace protected snapshots")
        } catch WorkspaceArchive.Failure.noAutomaticSlots {}
    }
    try check("Browser workspace recovery adds only missing ordinary URLs") {
        let watch = "https://www.youtube.com/watch?v=example"
        let kept = WorkspacePolicy.missingBrowserURLs([
            watch, "https://example.org/page?token=private&sort=new#local",
            "https://example.org/page?sort=new", "chrome://settings", "https://name:secret@example.org/"
        ], existing: [watch])
        try expect(kept == ["https://example.org/page?sort=new"], "Existing tabs or sensitive URL components were not filtered")
    }
    try check("Screen break answers use the displayed break's deadline") {
        let clock = WallClock()
        let cycle = clock.snapshot(at: try date("2026-08-05 10:55:00"))
        var onTime = ScreenBreakGate(cycleStart: cycle.cycleStart, scheduledEnd: cycle.phaseEnd)
        try expect(!onTime.answer(" \n ", at: cycle.phaseStart), "A blank answer opened the panels")
        try expect(onTime.dismissAt == nil, "An unanswered break has a dismissal deadline")
        try expect(onTime.answer("Finish the draft", at: cycle.phaseStart), "A valid answer was rejected")
        try expect(onTime.dismissAt == cycle.phaseEnd, "An on-time answer changed the scheduled end")

        var overdue = ScreenBreakGate(cycleStart: cycle.cycleStart, scheduledEnd: cycle.phaseEnd)
        let nextCycle = clock.snapshot(at: try date("2026-08-05 11:25:00"))
        try expect(overdue.answer("Finish the draft", at: nextCycle.phaseStart), "An overdue answer was rejected")
        try expect(overdue.dismissAt == nextCycle.phaseStart.addingTimeInterval(30), "The next break extended the old overlay")
        try expect(!overdue.answer("Try again", at: nextCycle.phaseStart.addingTimeInterval(10)), "A duplicate answer extended the handoff")
        let fresh = ScreenBreakGate(cycleStart: nextCycle.cycleStart, scheduledEnd: nextCycle.phaseEnd)
        try expect(fresh.dismissAt == nil, "A fresh break inherited an earlier answer")
    }

    try check("Browser site limits match subdomains and path-scoped URLs safely") {
        let settings = BrowserLimitSettings(trackedDomains: [
            "https://www.facebook.com/path/", " instagram.com ", "facebook.com", "bad domain",
            "https://www.youtube.com/shorts/"
        ])
        try expect(
            settings.trackedDomains == ["facebook.com/path", "instagram.com", "facebook.com", "youtube.com/shorts"],
            "Tracked host/path rules were not safely normalized"
        )
        try expect(settings.trackedDomain(for: "m.facebook.com") == "facebook.com", "Facebook subdomain did not match")
        try expect(settings.trackedDomain(for: "instagram.com") == "instagram.com", "Instagram root domain did not match")
        try expect(settings.trackedDomain(for: "notfacebook.com") == nil, "Lookalike domain was incorrectly matched")
        try expect(
            settings.trackedRule(for: "https://m.youtube.com/shorts/abc123") == "youtube.com/shorts",
            "YouTube Shorts URL or subdomain did not match its path rule"
        )
        try expect(
            settings.trackedRule(for: "https://youtube.com/shorts") == "youtube.com/shorts",
            "Exact YouTube Shorts path did not match"
        )
        try expect(settings.trackedRule(for: "https://youtube.com/shortseller") == nil, "A similar but different path was incorrectly matched")
        try expect(settings.trackedRule(for: "https://youtube.com/watch?v=abc123") == nil, "A non-Shorts YouTube URL was incorrectly matched")
        try expect(
            settings.trackedRule(for: "https://www.facebook.com/path/article") == "facebook.com/path",
            "Path-scoped domain rule did not match a descendant path"
        )
    }
    try check("Rolling browser usage combines sessions and excludes time older than one hour") {
        let now = try date("2026-08-04 12:00:00")
        let active = BrowserUsageSession(
            host: "instagram.com", browserBundleID: "com.google.Chrome", browserName: "Google Chrome",
            startedAt: now.addingTimeInterval(-100), lastSeenAt: now.addingTimeInterval(-10)
        )
        let ended = BrowserUsageSession(
            host: "facebook.com", browserBundleID: "com.brave.Browser", browserName: "Brave Browser",
            startedAt: now.addingTimeInterval(-500), lastSeenAt: now.addingTimeInterval(-260),
            endedAt: now.addingTimeInterval(-260)
        )
        let expired = BrowserUsageSession(
            host: "facebook.com", browserBundleID: "com.apple.Safari", browserName: "Safari",
            startedAt: now.addingTimeInterval(-5_000), lastSeenAt: now.addingTimeInterval(-4_700),
            endedAt: now.addingTimeInterval(-4_700)
        )
        let used = BrowserUsagePolicy.seconds(
            in: [active, ended, expired], since: now.addingTimeInterval(-3_600),
            through: now, activeSessionID: active.id
        )
        try expect(used == 340, "Rolling usage did not combine 240 seconds + 100 seconds (got \(used))")
    }
    try check("Browser-limit countdown advances only during active tracked-site use") {
        let sampledAt = try date("2026-08-04 12:00:00")
        let activeRemaining = BrowserUsagePolicy.remainingSeconds(
            limitSeconds: 300, reportedUsageSeconds: 120, trackingActive: true,
            sampledAt: sampledAt, now: sampledAt.addingTimeInterval(30)
        )
        let idleRemaining = BrowserUsagePolicy.remainingSeconds(
            limitSeconds: 300, reportedUsageSeconds: 120, trackingActive: false,
            sampledAt: sampledAt, now: sampledAt.addingTimeInterval(30)
        )
        let exhaustedRemaining = BrowserUsagePolicy.remainingSeconds(
            limitSeconds: 300, reportedUsageSeconds: 300, trackingActive: false,
            sampledAt: sampledAt, now: sampledAt
        )
        try expect(activeRemaining == 150, "Active countdown did not include elapsed seconds")
        try expect(idleRemaining == 180, "Countdown advanced while no tracked site was active")
        try expect(exhaustedRemaining == 0, "Remaining time went below zero")
    }
    try check("11:17 joins the 11:00 focus phase") {
        let snapshot = WallClock(calendar: calendar).snapshot(at: try date("2026-08-04 11:17:00"))
        try expect(snapshot.phase == .focus, "Expected focus")
        try expect(time(snapshot.phaseStart) == "11:00", "Wrong focus start")
        try expect(time(snapshot.phaseEnd) == "11:25", "Wrong focus end")
        try expect(snapshot.secondsRemaining == 480, "Wrong countdown")
    }
    try check("11:27 joins the 11:25 screen break") {
        let snapshot = WallClock(calendar: calendar).snapshot(at: try date("2026-08-04 11:27:00"))
        try expect(snapshot.phase == .screenBreak, "Expected break")
        try expect(time(snapshot.phaseEnd) == "11:30", "Wrong break end")
    }
    try check("19:51 remains focus and 19:55 begins screen break") {
        let focus = WallClock(calendar: calendar).snapshot(at: try date("2026-08-05 19:51:00"))
        let screenBreak = WallClock(calendar: calendar).snapshot(at: try date("2026-08-05 19:55:00"))
        try expect(focus.phase == .focus, "19:51 incorrectly entered screen break")
        try expect(time(focus.phaseEnd) == "19:55", "19:51 focus should end at 19:55")
        try expect(screenBreak.phase == .screenBreak, "19:55 did not enter screen break")
        try expect(time(screenBreak.phaseEnd) == "20:00", "19:55 break should end at 20:00")
    }
    try check("Live Dhaka cycles roll into the new date at midnight") {
        let clock = WallClock(calendar: calendar)
        let beforeMidnight = clock.snapshot(at: try date("2026-09-02 23:57:00"))
        try expect(beforeMidnight.phase == .screenBreak, "23:57 should be the final screen break")
        let nextCycle = calendar.date(byAdding: .minute, value: 30, to: beforeMidnight.cycleStart)
        try expect(nextCycle.map { calendar.component(.day, from: $0) } == 3, "Next cycle did not roll into September 3")
        try expect(time(nextCycle ?? beforeMidnight.phaseEnd) == "00:00", "Midnight next-cycle time was not 00:00")
    }
    try check("Monday uses Standard Routine") {
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: try date("2026-08-03", format: "yyyy-MM-dd"))
        try expect(profile.kind == .standard, "Monday was not standard")
        try expect(profile.windows.contains { $0.kind == .contest && $0.startMinute == 360 && $0.endMinute == 660 }, "Morning contest missing")
    }
    try check("Tuesday keeps contest and protects university") {
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: try date("2026-08-04", format: "yyyy-MM-dd"))
        try expect(profile.kind == .universityLate, "Tuesday profile wrong")
        try expect(profile.windows.contains { $0.kind == .contest && $0.startMinute == 360 }, "Tuesday contest missing")
        try expect(profile.protectedWindows.contains { $0.startMinute == 750 && $0.endMinute == 1020 }, "Tuesday university missing")
        try expect(profile.windows.contains { $0.kind == .eveningRoutine && $0.startMinute == 1080 }, "Tuesday evening missing")
    }
    try check("Thursday omits contest and protects university") {
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: try date("2026-08-06", format: "yyyy-MM-dd"))
        try expect(profile.kind == .universityEarly, "Thursday profile wrong")
        try expect(!profile.windows.contains { $0.kind == .contest }, "Thursday should omit contest")
        try expect(profile.protectedWindows.contains { $0.startMinute == 480 && $0.endMinute == 840 }, "Thursday university missing")
    }
    try check("Friday uses only the SSC contest") {
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: try date("2026-08-07", format: "yyyy-MM-dd"))
        let contests = profile.windows.filter { $0.kind == .contest }
        try expect(profile.kind == .fridaySSC, "Friday profile wrong")
        try expect(contests == [RoutineWindow(540, 780, .contest, "Four-hour SSC contest")], "Friday contest wrong")
    }
    try check("Plan validation rejects university overlap") {
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: try date("2026-08-04", format: "yyyy-MM-dd"))
        let contest = PlanTask(
            title: "Codeforces contest", startMinute: 360, cycles: 4, kind: .contest,
            priority: "Do/Die", difficulty: "Hard", mvp: "Complete the contest",
            coreTasks: [CoreTask(title: "Setup"), CoreTask(title: "Compete"), CoreTask(title: "Review")]
        )
        let overlapping = PlanTask(title: "Bad task", startMinute: 750, cycles: 1, mvp: "Finish")
        let issues = PlanValidator().validate(tasks: [contest, overlapping], profile: profile)
        try expect(issues.contains(where: {
            if case .routineConflict(_, "Bad task", "University", 750, 1020) = $0 { return true }
            return false
        }), "University overlap not found")
        try expect(issues.contains(where: { $0.severity == .warning }), "University overlap was not overridable")
        try expect(!issues.contains(.invalidContest(task: "Codeforces contest")), "Flexible contest was rejected")
    }
    try check("Today parser ignores Later") {
        let markdown = """
        # Today - 2026-08-04

        <!-- refocus:plan v=1 profile=university-late -->
        - [ ] 06:00–11:00 → Five-hour contest
          <!-- refocus:task id=11111111-1111-1111-1111-111111111111 start=06:00 cycles=10 kind=contest priority=Do/Die difficulty=Hard -->
          - MVP → Finish the contest
          - Core tasks
            1. [ ] Setup
            2. [ ] Compete
            3. [ ] Review
        <!-- /refocus:plan -->

        # Later
        - [ ] 12:00–14:00 → Must not appear
        """
        let plan = try MarkdownPlanCodec(calendar: calendar).parseToday(markdown, date: date("2026-08-04", format: "yyyy-MM-dd"))
        try expect(plan.tasks.count == 1, "Later leaked into Today")
        try expect(plan.tasks.first?.coreTasks.count == 3, "Core tasks not parsed")
    }
    try check("Managed writes preserve Later and Inbox") {
        let original = """
        # Today - 2026-08-04

        <!-- refocus:plan v=1 profile=university-late -->
        <!-- /refocus:plan -->

        # Later
        Keep this exactly.

        # Inbox
        Raw thought.
        """
        let task = PlanTask(title: "Task", startMinute: 1080, cycles: 1, mvp: "Done")
        let updated = try MarkdownPlanCodec(calendar: calendar).replacingTodayBlock(
            in: original, date: date("2026-08-04", format: "yyyy-MM-dd"), tasks: [task], profile: .universityLate
        )
        try expect(updated.contains("Keep this exactly."), "Later was changed")
        try expect(updated.contains("Raw thought."), "Inbox was changed")
        try expect(updated.contains("18:00–18:30 → Task"), "Task not rendered")
        try expect(!updated.contains("Completion →"), "Legacy Completion field rendered")
    }
    try check("Initial and modified plans remain distinct") {
        let planDate = try date("2026-08-06", format: "yyyy-MM-dd")
        let codec = MarkdownPlanCodec(calendar: calendar)
        let initial = PlanTask(
            title: "Initial", startMinute: 840, cycles: 1, mvp: "Initial result",
            coreTasks: [CoreTask(title: "One"), CoreTask(title: "Two"), CoreTask(title: "Three")]
        )
        let modified = PlanTask(
            title: "Modified", startMinute: 870, cycles: 1, mvp: "Modified result",
            coreTasks: [CoreTask(title: "One"), CoreTask(title: "Two"), CoreTask(title: "Three")]
        )
        let markdown = "# Today - 2026-08-06\n\n\(codec.renderInitialBlock(tasks: [initial], profile: .universityEarly))\n\n\(codec.renderManagedBlock(tasks: [modified], profile: .universityEarly))"
        let parsed = try codec.parseToday(markdown, date: planDate)
        try expect(parsed.initialSegments.contains(.morning), "Morning initial plan marker was not detected")
        try expect(parsed.tasks.map(\.title) == ["Modified"], "Initial plan leaked into the live plan")
    }
    try check("Agenda Markdown round-trips future tasks") {
        let futureDate = try date("2026-08-27", format: "yyyy-MM-dd")
        let task = PlanTask(
            title: "MAT120 Exam", startMinute: 1020, cycles: 3, priority: "Do/Die", difficulty: "Hard",
            mvp: "Complete the exam", coreTasks: [CoreTask(title: "Arrive"), CoreTask(title: "Solve"), CoreTask(title: "Review")]
        )
        let codec = AgendaMarkdownCodec(calendar: calendar)
        let rendered = codec.render([AgendaTask(date: futureDate, task: task)])
        let parsed = codec.parse(rendered)
        try expect(parsed.count == 1 && parsed[0].task.title == "MAT120 Exam", "Agenda task did not round-trip")
        try expect(MarkdownPlanCodec.isoDate(parsed[0].date, calendar: calendar) == "2026-08-27", "Agenda date changed")
    }
    try check("First plan preserves unrelated Markdown") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-first-plan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let tasksURL = temporary.appendingPathComponent("tasks.md")
        let original = """
        # Later
        Keep later exactly.

        # Inbox
        Keep inbox exactly.
        """
        try original.write(to: tasksURL, atomically: true, encoding: .utf8)
        let repository = VaultRepository(vaultURL: temporary, calendar: calendar)
        let task = PlanTask(title: "Named task", startMinute: 1080, cycles: 1, priority: "High", difficulty: "Hard", mvp: "Concrete result")
        let planDate = try date("2026-08-05", format: "yyyy-MM-dd")
        try repository.saveToday(date: planDate, tasks: [task], profile: .standard, segment: .evening, expectedTasks: [])
        let updated = try String(contentsOf: tasksURL, encoding: .utf8)
        try expect(updated.hasPrefix("# Today - 2026-08-05"), "Current Today heading was not created")
        try expect(updated.contains("Keep later exactly."), "Later was overwritten")
        try expect(updated.contains("Keep inbox exactly."), "Inbox was overwritten")
        try expect(updated.contains("refocus:initial-plan"), "Initial plan snapshot missing")
    }
    try check("Planning gate rejects placeholder and blank core tasks") {
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: try date("2026-08-05", format: "yyyy-MM-dd"))
        let placeholder = PlanTask(
            title: "New task", startMinute: 720, cycles: 4, priority: "Medium", difficulty: "Moderate",
            mvp: "Concrete result", coreTasks: [CoreTask(title: ""), CoreTask(title: "Two"), CoreTask(title: "Three")]
        )
        let issues = PlanValidator().validate(tasks: [placeholder], profile: profile)
        try expect(issues.contains(.missingTaskTitle), "Placeholder task name was accepted")
        try expect(issues.contains(.emptyCoreTask(task: "New task")), "Blank core task was accepted")
    }
    try check("Editable Rest blocks block collisions until removed") {
        let planDate = try date("2026-08-05", format: "yyyy-MM-dd")
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: planDate)
        let task = PlanTask(
            title: "Rest collision", startMinute: 660, cycles: 1, mvp: "Done",
            coreTasks: [CoreTask(title: "One"), CoreTask(title: "Two"), CoreTask(title: "Three")],
            routineOverride: false
        )
        let defaults = PredefinedRoutineBlocks.daily(for: planDate, calendar: calendar)
        let issues = PlanValidator().validate(tasks: [task] + defaults + FixedPlanTasks.daily(), profile: profile, minimumCycles: 0)
        try expect(issues.contains(where: {
            if case .overlap(let first, let second) = $0 { return first.contains("Rest") || second.contains("Rest") }
            return false
        }), "Rest collision was not blocked while the default remained")
        let withoutRest = defaults.filter { !$0.title.hasPrefix("Rest") }
        let customized = PlanValidator().validate(tasks: [task] + withoutRest + FixedPlanTasks.daily(), profile: profile, minimumCycles: 0)
        try expect(!customized.contains(where: {
            if case .overlap = $0 { return true }; return false
        }), "Deleted Rest default continued to block customization")
    }
    try check("Ikigai routine blocks match the weekly timetable") {
        let saturday = try date("2026-08-08", format: "yyyy-MM-dd")
        let sunday = try date("2026-08-09", format: "yyyy-MM-dd")
        let saturdayBlocks = PredefinedRoutineBlocks.daily(for: saturday, calendar: calendar)
        let sundayBlocks = PredefinedRoutineBlocks.daily(for: sunday, calendar: calendar)
        try expect(saturdayBlocks.contains { $0.title == "CSE111/220 Study" && $0.startMinute == 570 && $0.endMinute == 615 }, "Saturday 09:30–10:15 study block missing")
        try expect(saturdayBlocks.contains { $0.title == "Return Home / Transition" && $0.startMinute == 750 && $0.endMinute == 780 }, "Saturday return-home block missing")
        let saturdayRestWindows = Set(saturdayBlocks.filter { $0.predefinedKind == .rest }.map { "\($0.startMinute)-\($0.endMinute)" })
        try expect(saturdayRestWindows == Set(["300-360", "660-720", "1020-1080", "1380-1440"]), "Saturday did not materialize all four exact Rest blocks")
        try expect(saturdayBlocks.contains { $0.predefinedKey == "rest-night" && $0.startMinute == 1380 && $0.endMinute == 1440 }, "Saturday omitted the 23:00–00:00 Rest block")
        try expect(saturdayBlocks.filter { $0.predefinedKind == .rest }.allSatisfy {
            FixedPlanTasks.isAllowedScheduledRest(start: $0.startMinute, end: $0.endMinute)
        }, "Saturday retained an out-of-window Rest block")
        let saturdayMashup = saturdayBlocks.first { $0.title == "5H Mashup" }
        let sundayMashup = sundayBlocks.first { $0.title == "5H Mashup" }
        try expect(saturdayMashup?.startMinute == 840 && saturdayMashup?.endMinute == 1140, "Saturday 14:00–19:00 mashup missing")
        try expect(saturdayMashup?.priority == "High" && saturdayMashup?.difficulty == "Hard" && saturdayMashup?.kind == .contest, "Saturday mashup metadata drifted")
        try expect(saturdayMashup?.mvp.isEmpty == true && saturdayMashup?.description == "Just start the contest" && saturdayMashup?.displayColor == .yellow, "Saturday mashup description, MVP, or color drifted")
        try expect(saturdayMashup?.coreTasks.first?.title == "2 - 2.5 -> Skim & Write approaches, tags", "Saturday mashup subtasks did not start at 2")
        try expect(saturdayMashup?.coreTasks.last?.title == "6 - 7 -> if 4 unsolved, then retry; else 5th", "Saturday mashup subtasks did not end at 7")
        try expect(sundayMashup?.coreTasks.first?.title == "6 - 6.5 -> Skim & Write approaches, tags", "Morning mashup subtasks did not start at 6")
        try expect(sundayMashup?.coreTasks.last?.title == "10 - 11 -> if 4 unsolved, then retry; else 5th", "Morning mashup subtasks did not end at 11")
        try expect(saturdayMashup?.planningCycles(in: .afternoon) == 8, "Afternoon gate did not count the 14:00–18:00 mashup cycles")
        try expect(saturdayMashup?.planningCycles(in: .evening) == 2, "Evening gate did not count the 18:00–19:00 mashup cycles")
        if let saturdayMashup {
            let duplicateIssues = PlanValidator().validate(
                tasks: [saturdayMashup, saturdayMashup],
                profile: RoutineProfileResolver(calendar: calendar).profile(for: saturday),
                minimumCycles: 8, requireFixedTasks: false, requireTaskDetails: true,
                countedSegment: .afternoon
            )
            try expect(!duplicateIssues.contains { if case .overlap = $0 { return true }; return false }, "Duplicate task identity created a self-overlap")
            try expect(!duplicateIssues.contains { if case .insufficientCycles = $0 { return true }; return false }, "Spanning mashup reported 0/8 Afternoon cycles")
        }
        try expect(sundayBlocks.contains { $0.title == "CSE220 Lab" && $0.mvp.isEmpty && $0.description == "CSE220L-15-TBA-09B-09L" && $0.startMinute == 840 && $0.endMinute == 1020 }, "Sunday university lab missing")
        try expect(sundayBlocks.filter { $0.predefinedKind == .university }.allSatisfy { $0.displayColor == .red && $0.predefinedVersion == 4 && $0.mvp.isEmpty }, "Sunday university classes are not canonical red blocks with empty MVPs")
        if let university = sundayBlocks.first(where: { $0.title == "CSE220 Lab" }) {
            var staleUniversity = university
            staleUniversity.title = "CSE220L Class"
            staleUniversity.description = nil
            staleUniversity.mvp = "CSE220L-15-TBA-09B-09L"
            staleUniversity.displayColor = .orange
            staleUniversity.predefinedVersion = 3
            let upgraded = PredefinedRoutineBlocks.upgrade(staleUniversity, to: university)
            try expect(upgraded.title == "CSE220 Lab" && upgraded.description == "CSE220L-15-TBA-09B-09L" && upgraded.mvp.isEmpty, "Existing university MVP was not migrated into Description")
            try expect(upgraded.displayColor == .red && upgraded.predefinedVersion == 4, "Existing orange university class was not repaired")
        }
        if let canonicalRest = sundayBlocks.first(where: { $0.predefinedKey == "rest-evening" }) {
            let staleRest = PlanTask(
                id: canonicalRest.id, title: "Rest", startMinute: 1050, cycles: 1,
                routineBlock: true, durationMinutes: 30, predefinedKind: .rest,
                predefinedKey: "rest-evening", predefinedVersion: 4
            )
            let upgraded = PredefinedRoutineBlocks.upgrade(staleRest, to: canonicalRest)
            try expect(upgraded.startMinute == 1020 && upgraded.endMinute == 1080 && upgraded.predefinedVersion == 5, "Legacy 17:30–18:00 Rest was not repaired to 17:00–18:00")
        }
        let tuesday = try date("2026-08-11", format: "yyyy-MM-dd")
        let tuesdayBlocks = PredefinedRoutineBlocks.daily(for: tuesday, calendar: calendar)
        try expect(tuesdayBlocks.contains { $0.title == "CSE111 Lab" && $0.startMinute == 840 && $0.endMinute == 1020 }, "Tuesday three-hour CSE111 Lab title missing")
        try expect(sundayBlocks.contains { $0.title == "Return Home / Transition" && $0.startMinute == 1020 && $0.endMinute == 1050 }, "Sunday return-home block missing")
        try expect(sundayBlocks.first { $0.title == "Rest" }?.countsTowardPlanning == false, "Rest counted toward the planning gate")
        try expect(sundayBlocks.filter { $0.predefinedKind == .rest }.allSatisfy {
            FixedPlanTasks.isAllowedScheduledRest(start: $0.startMinute, end: $0.endMinute)
        }, "Sunday retained a Rest block outside the allowed screen-guard windows")
        try expect(Set(saturdayBlocks.map(\.id)).count == saturdayBlocks.count, "Routine IDs are not unique")
        try expect(
            PredefinedRoutineBlocks.stableID(date: saturday, key: "morning-routine", calendar: calendar).uuidString.lowercased()
                == "1027c355-0f27-51c2-8e27-c02f0d27be9c",
            "Native routine IDs drifted from the web ID algorithm"
        )
    }
    try check("Scheduled Rest screen guards are limited to the four live windows") {
        try expect(FixedPlanTasks.isAllowedScheduledRest(start: 300, end: 360), "05:00–06:00 Rest was not allowed")
        try expect(FixedPlanTasks.isAllowedScheduledRest(start: 660, end: 720), "11:00–12:00 Rest was not allowed")
        try expect(FixedPlanTasks.isAllowedScheduledRest(start: 1020, end: 1080), "17:00–18:00 Rest was not allowed")
        try expect(FixedPlanTasks.isAllowedScheduledRest(start: 1050, end: 1080), "A shorter Rest entry inside 17:00–18:00 was rejected")
        try expect(FixedPlanTasks.isAllowedScheduledRest(start: 1380, end: 1440), "23:00–00:00 Rest was not allowed")
        try expect(!FixedPlanTasks.isAllowedScheduledRest(start: 270, end: 330), "04:30–05:30 Rest incorrectly crossed into the early guard window")
        try expect(!FixedPlanTasks.isAllowedScheduledRest(start: 780, end: 840), "13:00–14:00 Rest incorrectly remained a screen guard")
        try expect(!FixedPlanTasks.isAllowedScheduledRest(start: 990, end: 1050), "16:30–17:30 Rest incorrectly crossed into the screen-guard window")
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: try date("2026-08-05", format: "yyyy-MM-dd"))
        let workDuringRest = PlanTask(title: "Work during Rest", startMinute: 1020, cycles: 1, mvp: "Done", coreTasks: [CoreTask(title: "One"), CoreTask(title: "Two"), CoreTask(title: "Three")])
        try expect(PlanValidator().validate(tasks: [workDuringRest], profile: profile, minimumCycles: 0).contains {
            if case .restConflict = $0 { return true }; return false
        }, "Work without an explicit override was allowed during protected Rest")
        let explicitOverride = PlanTask(title: "Work with override", startMinute: 1020, cycles: 1, mvp: "Done", coreTasks: [CoreTask(title: "One"), CoreTask(title: "Two"), CoreTask(title: "Three")], routineOverride: true)
        let rest = PlanTask(title: "Rest", startMinute: 1020, cycles: 2, routineBlock: true, predefinedKind: .rest)
        let overrideIssues = PlanValidator().validate(tasks: [explicitOverride, rest], profile: profile, minimumCycles: 0)
        try expect(!overrideIssues.contains {
            if case .restConflict = $0 { return true }; return false
        }, "An explicit override still produced a Rest conflict")
        try expect(!overrideIssues.contains {
            if case .overlap = $0 { return true }; return false
        }, "An explicit override still produced a Rest overlap")
        let legacyBreak = PlanTask(title: "Break", startMinute: 300, cycles: 2, mvp: "Rest", coreTasks: [CoreTask(title: "One"), CoreTask(title: "Two"), CoreTask(title: "Three")])
        let breakIssues = PlanValidator().validate(tasks: [legacyBreak], profile: profile, minimumCycles: 0)
        try expect(!breakIssues.contains {
            if case .restConflict = $0 { return true }; return false
        }, "A legacy Break capture inside an allowed Rest window was still rejected")
        try expect(!legacyBreak.countsTowardPlanning, "A legacy Break capture still counted as work")
    }
    try check("Completed tasks no longer block future planning") {
        let planDate = try date("2026-08-05", format: "yyyy-MM-dd")
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: planDate)
        let pastSleep = PlanTask(title: "Sleep", startMinute: 480, cycles: 10, mvp: "Sleep")
        let pastGraph = PlanTask(title: "CSE220 Ass 6 (Graph)", startMinute: 1020, cycles: 2, mvp: "Finish")
        let eveningNow = try date("2026-08-05 20:00:00")
        let pastIssues = PlanValidator().validate(
            tasks: [pastSleep, pastGraph], profile: profile, minimumCycles: 1,
            requireFixedTasks: false, requireTaskDetails: false,
            scheduledDate: planDate, now: eveningNow, calendar: calendar
        )
        try expect(pastIssues.contains(.insufficientCycles(actual: 0, required: 1)), "Past work still counted toward the active planning gate")
        try expect(!pastIssues.contains { if case .restConflict = $0 { return true }; return false }, "Past work still produced a protected Rest error")
        try expect(!pastIssues.contains { if case .overlap = $0 { return true }; return false }, "Past work still produced an overlap error")

        let morningNow = try date("2026-08-05 08:00:00")
        let futureWork = PlanTask(title: "Future work", startMinute: 660, cycles: 1, mvp: "Finish")
        let futureIssues = PlanValidator().validate(
            tasks: [futureWork], profile: profile, minimumCycles: 0,
            requireFixedTasks: false, requireTaskDetails: false,
            scheduledDate: planDate, now: morningNow, calendar: calendar
        )
        try expect(futureIssues.contains { if case .restConflict = $0 { return true }; return false }, "Future work no longer respected protected Rest")
    }
    try check("Slot placement skips early Rest even without a persisted Rest row") {
        try expect(PlanValidator().firstUnusedSlot(in: [], startingAt: 300, before: 360) == nil, "05:00–06:00 was treated as an available work slot")
    }
    try check("Stored predefined MVP descriptions migrate across every date") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-predefined-description-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let databaseURL = temporary.appendingPathComponent("refocus.sqlite3")
        let day = try date("2026-08-11", format: "yyyy-MM-dd")
        let canonical = PredefinedRoutineBlocks.daily(for: day, calendar: calendar).first { $0.title == "CSE111 Lab" }
        try expect(canonical != nil, "Canonical CSE111 Lab was unavailable for migration check")
        if var stale = canonical {
            stale.title = "CSE111 Class"
            stale.description = nil
            stale.mvp = "CSE111-08-KNI-09B-11L"
            stale.predefinedVersion = 3
            do {
                let store = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
                try store.importLegacy(
                    today: TodayPlan(date: day, profile: .universityLate, tasks: [stale]),
                    tomorrow: nil, agenda: [], templates: [], streaks: []
                )
            }
            let reopened = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
            let repaired = try reopened.tasks(on: day).first { $0.id == stale.id }
            try expect(repaired?.title == "CSE111 Lab", "Stored three-hour CSE111 block did not migrate to Lab")
            try expect(repaired?.description == "CSE111-08-KNI-09B-11L" && repaired?.mvp.isEmpty == true, "Stored predefined MVP was not moved into Description")
            try expect(repaired?.predefinedVersion == 4, "Stored predefined version did not advance")
        }
    }
    try check("Fixed evening blocks and flexible subtasks validate") {
        var tasks = FixedPlanTasks.daily()
        tasks[1].cycles = 2
        tasks[1].coreTasks.append(CoreTask(title: "Call family"))
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: try date("2026-08-06", format: "yyyy-MM-dd"))
        let issues = PlanValidator().validate(tasks: tasks, profile: profile, minimumCycles: 0)
        try expect(!issues.contains(where: {
            if case .overlap = $0 { return true }; return false
        }), "Allowed Plan Tomorrow/ReVision overlap was rejected")
        try expect(!issues.contains(where: {
            if case .tooFewSubtasks = $0 { return true }; return false
        }), "More than three subtasks was rejected")
    }
    try check("User contests are capped at four cycles") {
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: try date("2026-08-05", format: "yyyy-MM-dd"))
        let valid = PlanTask(
            title: "Codeforces contest", startMinute: 960, cycles: 4, kind: .contest,
            priority: "High", difficulty: "Hard", mvp: "Submit the contest",
            coreTasks: [CoreTask(title: "Solve A"), CoreTask(title: "Solve B"), CoreTask(title: "Review")]
        )
        let tooLong = PlanTask(
            title: "Too long", startMinute: 360, cycles: 5, kind: .contest,
            priority: "High", difficulty: "Hard", mvp: "Finish",
            coreTasks: [CoreTask(title: "One"), CoreTask(title: "Two"), CoreTask(title: "Three")]
        )
        let validator = PlanValidator()
        try expect(!validator.validate(tasks: [valid], profile: profile, minimumCycles: 4).contains(.invalidContest(task: "Codeforces contest")), "Four-cycle contest was rejected")
        try expect(validator.validate(tasks: [tooLong], profile: profile).contains(.invalidContest(task: "Too long")), "Five-cycle contest was accepted")
    }
    try check("Late planning minimum shrinks to remaining cycles") {
        let moment = try date("2026-08-05 20:15:00")
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: moment)
        try expect(PlanValidator().requiredCycles(at: moment, profile: profile, calendar: calendar) == 3, "Expected three evening slots through 21:30")
    }
    try check("Planning minimums are independent per super-block") {
        let validator = PlanValidator()
        let thursdayMorning = try date("2026-08-06 06:00:00")
        let thursdayAfternoon = try date("2026-08-06 14:00:00")
        let thursdayEvening = try date("2026-08-06 18:00:00")
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: thursdayMorning)
        try expect(validator.requiredCycles(at: thursdayMorning, profile: profile, calendar: calendar) == 4, "Thursday morning should stop at University")
        try expect(validator.requiredCycles(at: thursdayAfternoon, profile: profile, calendar: calendar) == 6, "Thursday afternoon should count 14:00–17:00")
        try expect(validator.requiredCycles(at: thursdayEvening, profile: profile, calendar: calendar) == 7, "Evening should expose seven cycles through 21:30")
        let issues = validator.validate(
            tasks: FixedPlanTasks.daily(), profile: profile, minimumCycles: 4,
            countedSegment: .morning
        )
        try expect(issues.contains(.insufficientCycles(actual: 0, required: 4)), "Fixed evening cycles leaked into the morning gate")
        let eveningBoundaryTasks = [
            PlanTask(title: "Evening one", startMinute: 1140, cycles: 2, mvp: "Done"),
            PlanTask(title: "Evening two", startMinute: 1200, cycles: 2, mvp: "Done"),
            PlanTask(title: "Crosses evening boundary", startMinute: 1260, cycles: 2, mvp: "Done")
        ]
        let boundaryIssues = validator.validate(
            tasks: eveningBoundaryTasks, profile: profile, minimumCycles: 5,
            requireFixedTasks: false, requireTaskDetails: false,
            countedSegment: .evening
        )
        try expect(!boundaryIssues.contains(.insufficientCycles(actual: 4, required: 5)), "A task crossing 21:30 still failed to contribute its evening half-hour")
    }
    try check("Deleting Rest releases two required planning cycles") {
        let validator = PlanValidator()
        let planDate = try date("2026-08-05", format: "yyyy-MM-dd")
        let morningStart = try date("2026-08-05 06:00:00")
        let afternoonStart = try date("2026-08-05 12:00:00")
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: planDate)
        let routine = PredefinedRoutineBlocks.daily(for: planDate, calendar: calendar) + FixedPlanTasks.daily()

        try expect(
            validator.requiredCycles(at: morningStart, profile: profile, tasks: routine, calendar: calendar) == 10,
            "Morning Rest did not consume its two physical slots"
        )
        let withoutMorningRest = routine.filter {
            !($0.predefinedKind == .rest && $0.startMinute == 660 && $0.endMinute == 720)
        }
        try expect(
            validator.requiredCycles(at: morningStart, profile: profile, tasks: withoutMorningRest, calendar: calendar) == 12,
            "Deleting 11:00–12:00 Rest did not raise Morning to 12 cycles"
        )

        try expect(
            validator.requiredCycles(at: afternoonStart, profile: profile, tasks: routine, calendar: calendar) == 10,
            "Afternoon Rest did not consume its two physical slots"
        )
        let withoutAfternoonRest = routine.filter {
            !($0.predefinedKind == .rest && $0.startMinute == 1020 && $0.endMinute == 1080)
        }
        try expect(
            validator.requiredCycles(at: afternoonStart, profile: profile, tasks: withoutAfternoonRest, calendar: calendar) == 12,
            "Deleting 17:00–18:00 Rest did not raise Afternoon to 12 cycles"
        )
    }
    try check("Add Task placement chooses the first unused slot") {
        let validator = PlanValidator()
        let tasks = [
            PlanTask(title: "Plan Routes", startMinute: 360, cycles: 1),
            PlanTask(
                title: "Rest", startMinute: 660, cycles: 2,
                routineBlock: true, predefinedKind: .rest
            ),
            PlanTask(
                title: "University", startMinute: 750, cycles: 3,
                routineBlock: true, predefinedKind: .university
            ),
        ]
        try expect(
            validator.firstUnusedSlot(in: tasks, startingAt: 360, before: 720) == 390,
            "Add Task skipped the 06:30 gap and jumped behind later routine blocks"
        )
        try expect(
            validator.firstUnusedSlot(in: tasks, startingAt: 660, before: 720) == nil,
            "Add Task placed work inside Rest"
        )
    }
    try check("Block Add Task placement chooses the earliest unused slot in every block") {
        let validator = PlanValidator()
        let tasks = [
            PlanTask(title: "Morning start", startMinute: 360, cycles: 1),
            PlanTask(title: "Afternoon start", startMinute: 720, cycles: 2),
            PlanTask(title: "Night start", startMinute: 1080, cycles: 1),
            PlanTask(
                title: "Rest", startMinute: 1020, cycles: 2,
                routineBlock: true, predefinedKind: .rest
            ),
        ]
        try expect(
            validator.firstUnusedSlot(in: tasks, startingAt: 360, before: 720) == 390,
            "Morning Add Task did not select the first free half-hour"
        )
        try expect(
            validator.firstUnusedSlot(in: tasks, startingAt: 720, before: 1080) == 780,
            "Afternoon Add Task did not select the first free half-hour"
        )
        try expect(
            validator.firstUnusedSlot(in: tasks, startingAt: 1080, before: 1440) == 1110,
            "Night Add Task did not select the first free half-hour"
        )
        try expect(
            validator.firstUnusedSlot(
                in: [PlanTask(title: "Untimed", startMinute: 690, cycles: 1, timeAssigned: false)],
                startingAt: 360,
                before: 720
            ) == 360,
            "An untimed task incorrectly occupied a physical planning slot"
        )
    }
    try check("Quick and ordinary dated tasks may remain in Unscheduled") {
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: try date("2026-08-10", format: "yyyy-MM-dd"))
        let quick = PlanTask(
            title: "Capture for later", startMinute: 360, cycles: 1,
            quickCapture: true, timeAssigned: false
        )
        let ordinary = PlanTask(
            title: "Ordinary untimed task", startMinute: 360, cycles: 1,
            mvp: "Finish it",
            coreTasks: [CoreTask(title: "One"), CoreTask(title: "Two"), CoreTask(title: "Three")],
            timeAssigned: false
        )
        let quickIssues = PlanValidator().validate(
            tasks: [quick], profile: profile, minimumCycles: 0,
            requireFixedTasks: false, requireTaskDetails: true
        )
        let ordinaryIssues = PlanValidator().validate(
            tasks: [ordinary], profile: profile, minimumCycles: 0,
            requireFixedTasks: false, requireTaskDetails: true
        )
        try expect(!quickIssues.contains { if case .missingTime = $0 { return true }; return false }, "Global quick task incorrectly required a time")
        try expect(!ordinaryIssues.contains { if case .missingTime = $0 { return true }; return false }, "Ordinary dated task was rejected from Unscheduled")
    }
    try check("Live Sunday planning state uses the current morning window") {
        let sundayEarly = try date("2026-08-09 04:35:00")
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: sundayEarly)
        let validator = PlanValidator()
        try expect(validator.segment(at: sundayEarly, calendar: calendar) == .morning, "04:35 was treated as the wrong planning block")
        try expect(validator.requiredCycles(at: sundayEarly, profile: profile, calendar: calendar) == 10, "Sunday morning required cycles did not refresh")
    }
    try check("Zero available cycles remain a hard planning lock") {
        let sundayAfternoon = try date("2026-08-09 14:40:00")
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: sundayAfternoon)
        let validator = PlanValidator()
        try expect(validator.requiredCycles(at: sundayAfternoon, profile: profile, calendar: calendar) == 0, "Sunday protected afternoon unexpectedly exposed work cycles")
        try expect(
            validator.availabilityIssue(in: .afternoon, at: sundayAfternoon, profile: profile, calendar: calendar)
                == .noAvailableCycles(segment: .afternoon),
            "A zero-availability planning block did not produce a hard lock issue"
        )
    }
    try check("Explicit work in a protected window stays saveable") {
        let moment = try date("2026-08-06 08:37:00")
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: moment)
        let validator = PlanValidator()
        let task = PlanTask(
            title: "CSE111 Assignment", startMinute: 480, cycles: 4,
            mvp: "Submit the assignment",
            coreTasks: [CoreTask(title: "Part one"), CoreTask(title: "Part two"), CoreTask(title: "Review")]
        )

        try expect(
            validator.requiredCycles(in: .morning, at: moment, profile: profile, calendar: calendar) == 0,
            "The test day should have no protected-window-free morning slots remaining"
        )
        try expect(
            validator.hasRemainingPlannedWork(in: .morning, at: moment, tasks: [task], calendar: calendar),
            "Future work inside the protected window was not detected"
        )
        try expect(
            validator.availabilityIssue(in: .morning, at: moment, profile: profile, tasks: [task], calendar: calendar) == nil,
            "Explicit protected-window work was incorrectly converted into a hard availability lock"
        )

        let issues = validator.validate(
            tasks: [task], profile: profile, minimumCycles: 0,
            requireFixedTasks: false, requireTaskDetails: true,
            countedSegment: .morning, scheduledDate: moment, now: moment,
            calendar: calendar
        )
        try expect(
            issues.contains { if case .routineConflict = $0 { return true }; return false },
            "The protected-window exception did not remain visible as a warning"
        )
        try expect(
            !issues.contains { if case .noAvailableCycles = $0 { return true }; return false },
            "A saveable protected-window plan still produced a hard availability issue"
        )
    }
    try check("Late Night relocks at 21:30 and plans only through 23:00") {
        let before = try date("2026-08-05 21:29:00")
        let moment = try date("2026-08-05 22:00:00")
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: moment)
        let task = PlanTask(
            title: "Late mock rotations", startMinute: 1290, cycles: 3, kind: .contest,
            priority: "High", difficulty: "Hard", mvp: "Finish the rotations",
            coreTasks: [CoreTask(title: "One"), CoreTask(title: "Two"), CoreTask(title: "Three")]
        )
        let issues = PlanValidator().validate(
            tasks: [task], profile: profile, minimumCycles: 0,
            requireFixedTasks: false, requireTaskDetails: true,
            scheduledDate: moment, now: moment
        )
        try expect(PlanValidator().segment(at: before, calendar: calendar) == .evening, "Evening switched before 21:30")
        try expect(PlanValidator().segment(at: moment, calendar: calendar) == .lateNight, "Late Night did not activate after 21:30")
        try expect(!issues.contains { if case .afterDayBoundary = $0 { return true }; return false }, "A task ending at 23:00 was rejected")
        try expect(PlanValidator().requiredCycles(at: moment, profile: profile, calendar: calendar) == 2, "Late-night gate did not stop at 23:00")
    }
    try check("Task templates round-trip through Markdown") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-template-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let repository = VaultRepository(vaultURL: temporary, calendar: calendar)
        let template = PlanTask(
            title: "Five-hour contest", startMinute: 360, cycles: 10, kind: .contest,
            priority: "Do/Die", difficulty: "Hard", mvp: "Finish the contest",
            coreTasks: [CoreTask(title: "Setup"), CoreTask(title: "Compete"), CoreTask(title: "Review")]
        )
        try repository.saveTemplates([template])
        let loaded = try repository.loadTemplates()
        try expect(loaded.count == 1 && loaded[0].title == template.title, "Saved template could not be loaded")
        try expect(loaded[0].cycles == 10 && loaded[0].kind == .contest, "Template fields changed")
    }
    try check("MCP quick tasks may omit MVP and subtasks without relaxing normal tasks") {
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: try date("2026-08-12", format: "yyyy-MM-dd"))
        let quick = PlanTask(title: "Prompt-created task", startMinute: 1080, cycles: 1, quickCapture: true)
        let normal = PlanTask(title: "Normal task", startMinute: 1110, cycles: 1)
        let quickIssues = PlanValidator().validate(
            tasks: [quick], profile: profile, minimumCycles: 0,
            requireFixedTasks: false, requireTaskDetails: true
        )
        let normalIssues = PlanValidator().validate(
            tasks: [normal], profile: profile, minimumCycles: 0,
            requireFixedTasks: false, requireTaskDetails: true
        )
        try expect(!quickIssues.contains(.missingMVP(task: quick.title)), "Quick task still required an MVP")
        try expect(!quickIssues.contains(.tooFewSubtasks(task: quick.title)), "Quick task still required three subtasks")
        try expect(normalIssues.contains(.missingMVP(task: normal.title)), "Normal task MVP rule was accidentally relaxed")
        try expect(normalIssues.contains(.tooFewSubtasks(task: normal.title)), "Normal task subtask rule was accidentally relaxed")
    }
    try check("AI task writes replace only routine blocks and preserve stable IDs") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-ai-task-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let originalDay = try date("2026-08-29", format: "yyyy-MM-dd")
        let movedDay = try date("2026-08-30", format: "yyyy-MM-dd")
        let routine = PlanTask(
            title: "Upsolve", startMinute: 1080, cycles: 2, routineBlock: true,
            displayColor: .green, predefinedKind: .upsolve, predefinedKey: "upsolve-evening"
        )
        let user = PlanTask(title: "Existing user task", startMinute: 1110, cycles: 1, quickCapture: true)
        let fixed = PlanTask(title: "Fixed task", startMinute: 1080, cycles: 1, fixedRole: .dayAnalysis)
        try store.saveScheduledEntries([
            AgendaTask(date: originalDay, task: routine), AgendaTask(date: originalDay, task: user),
            AgendaTask(date: originalDay, task: fixed),
        ])

        var aiTask = PlanTask(title: "AI plan", startMinute: 1080, cycles: 2, quickCapture: true)
        try store.upsertAIQuickTask(aiTask, on: originalDay)
        let saved = try store.tasks(on: originalDay)
        try expect(!saved.contains(where: { $0.id == routine.id }), "AI task did not replace the overlapping routine block")
        try expect(saved.contains(where: { $0.id == user.id }), "AI task replaced an existing user task")
        try expect(saved.contains(where: { $0.id == fixed.id }), "AI task replaced a fixed evening task")

        aiTask.title = "AI plan revised"
        aiTask.startMinute = 1260
        try store.replaceAITask(id: aiTask.id, with: aiTask, on: movedDay)
        let remainingOriginal = try store.tasks(on: originalDay)
        try expect(!remainingOriginal.contains(where: { $0.id == aiTask.id }), "Moved AI task remained on its source date")
        let moved = try require(store.tasks(on: movedDay).first(where: { $0.id == aiTask.id }), "Moved AI task disappeared")
        try expect(moved.title == "AI plan revised" && moved.startMinute == 1260, "AI update lost its stable ID or edited fields")
    }
    try check("AI deletion and historical Daily values survive durable read-back") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-ai-verification-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let historicalDay = try date("2026-08-30", format: "yyyy-MM-dd")
        let task = PlanTask(title: "Delete me", startMinute: 600, cycles: 1, quickCapture: true)
        try store.upsertAIQuickTask(task, on: historicalDay)
        let createdEntry = try store.taskEntry(id: task.id)
        try expect(createdEntry != nil, "AI task was not durably created")
        try store.deleteTask(id: task.id)
        let deletedEntry = try store.taskEntry(id: task.id)
        try expect(deletedEntry == nil, "Deleted task survived durable read-back")
        try store.setFieldValue(definitionID: "weight", value: "78.4", date: historicalDay)
        let values = try store.fieldValues(from: historicalDay, through: historicalDay)
        try expect(values.contains { $0.definitionID == "weight" && $0.value == "78.4" }, "Historical Daily metric failed read-back")
    }
    try check("Historical tasks may omit MVP and subtasks while active tasks remain strict") {
        let validator = PlanValidator()
        let profile = RoutineProfileResolver(calendar: calendar).profile(for: try date("2026-08-13", format: "yyyy-MM-dd"))
        let ended = PlanTask(title: "Earlier task", startMinute: 360, cycles: 1)
        let endedUntimed = PlanTask(title: "Earlier untimed event", startMinute: 540, cycles: 2, timeAssigned: false)
        let active = PlanTask(title: "Active task", startMinute: 600, cycles: 1)
        let now = try date("2026-08-13 09:00:00")
        let pastIssues = validator.validate(
            tasks: [ended], profile: profile, minimumCycles: 0, requireFixedTasks: false,
            scheduledDate: now, now: now, calendar: calendar
        )
        let activeIssues = validator.validate(
            tasks: [active], profile: profile, minimumCycles: 0, requireFixedTasks: false,
            scheduledDate: now, now: now, calendar: calendar
        )
        let endedUntimedIssues = validator.validate(
            tasks: [endedUntimed], profile: profile, minimumCycles: 0, requireFixedTasks: false,
            scheduledDate: now, now: try date("2026-08-13 21:00:00"), calendar: calendar
        )
        try expect(!pastIssues.contains(.missingMVP(task: ended.title)), "Ended task still required an MVP")
        try expect(!pastIssues.contains(.tooFewSubtasks(task: ended.title)), "Ended task still required subtasks")
        try expect(!endedUntimedIssues.contains(.missingMVP(task: endedUntimed.title)), "Ended untimed event still required an MVP")
        try expect(!endedUntimedIssues.contains(.tooFewSubtasks(task: endedUntimed.title)), "Ended untimed event still required subtasks")
        try expect(!endedUntimedIssues.contains(.missingTime(task: endedUntimed.title)), "Ended untimed event still required a start time")
        try expect(activeIssues.contains(.missingMVP(task: active.title)), "Active task MVP rule was relaxed")
        try expect(activeIssues.contains(.tooFewSubtasks(task: active.title)), "Active task subtask rule was relaxed")
    }
    try check("Task descriptions round-trip through Codable and Markdown") {
        let task = PlanTask(
            title: "Document architecture", description: "Preserve context\nKeep it concise",
            startMinute: 600, cycles: 1, mvp: "A decision exists",
            coreTasks: [CoreTask(title: "Read"), CoreTask(title: "Write"), CoreTask(title: "Review")]
        )
        let data = try JSONEncoder().encode(task)
        let decoded = try JSONDecoder().decode(PlanTask.self, from: data)
        try expect(decoded.description == task.description, "Codable lost task description")
        let markdown = MarkdownPlanCodec(calendar: calendar).renderManagedBlock(tasks: [task], profile: .standard)
        let parsed = try MarkdownPlanCodec(calendar: calendar).parseToday(
            "# Today - 2026-08-13\n\n\(markdown)", date: try date("2026-08-13", format: "yyyy-MM-dd")
        )
        try expect(parsed.tasks.first?.description == task.description, "Markdown round-trip lost task description")
    }
    try check("New dates and unsaved Diff have no defaults; first save captures only user tasks") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-default-diff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let day = try date("2026-08-12", format: "yyyy-MM-dd")
        let fallback = try store.planSnapshotsForDiff(on: day)
        try expect(fallback.initial.isEmpty && fallback.initialCapturedAt.isEmpty, "Diff fabricated a default baseline")
        let unsavedPlan = try store.loadPlan(date: day)
        try expect(unsavedPlan == nil, "Reading Diff created a day plan")

        let displayed = [PlanTask(title: "My first task", startMinute: 360, cycles: 1)]
        try store.savePlan(date: day, tasks: displayed, profile: .standard, segment: .morning)
        let stored = try require(store.planSnapshots(on: day), "Saved Initial missing")
        try expect(stored.initial[.morning] == displayed, "First save did not capture the user's work")
        try expect(stored.initialCapturedAt[.morning] != nil, "Explicit save timestamp missing")
        try expect(stored.initial[.afternoon] == nil, "Saving Morning incorrectly initialized Afternoon")
    }
    try check("Retiring defaults keeps user tasks, older dates, and the immutable Initial") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-manual-plan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try RefocusStore(databaseURL: dir.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        let today = try date("2026-08-12", format: "yyyy-MM-dd")
        let yesterday = try date("2026-08-11", format: "yyyy-MM-dd")
        let tomorrow = try date("2026-08-13", format: "yyyy-MM-dd")
        let generated = PredefinedRoutineBlocks.daily(for: today, calendar: calendar)
        let past = try require(PredefinedRoutineBlocks.daily(for: yesterday, calendar: calendar).first, "Missing historical fixture")
        let fixed = try require(FixedPlanTasks.daily().first, "Missing fixed fixture")
        let user = PlanTask(title: "Morning Routine", startMinute: 540, cycles: 1, mvp: "My own task")
        try store.saveScheduledEntries([AgendaTask(date: yesterday, task: past), AgendaTask(date: tomorrow, task: fixed)])
        try store.savePlan(date: today, tasks: generated + [user], profile: .standard, segment: .morning)
        let before = try store.planSnapshots(on: today)
        let changed = try store.retireDefaultBlocks(asOf: today)
        let todayTasks = try store.tasks(on: today)
        let pastTasks = try store.tasks(on: yesterday)
        let futureTasks = try store.tasks(on: tomorrow)
        let after = try store.planSnapshots(on: today)
        let repeated = try store.retireDefaultBlocks(asOf: today)
        try expect(changed == [today, tomorrow] && todayTasks == [user] && futureTasks.isEmpty && pastTasks == [past],
                   "Removal did not respect provenance and date")
        try expect(before?.initial == after?.initial && after?.modified[.morning] == [user] && repeated.isEmpty,
                   "Retirement changed Initial or did not refresh Modified idempotently")
        try store.saveCompletePlan(date: tomorrow, tasks: [user], profile: .standard, initializeOnlyPlanned: true)
        let sparse = try store.loadPlan(date: tomorrow)
        try expect(sparse?.initialSegments == [.morning], "A sparse Tomorrow save initialized empty planning blocks")
    }
    try check("One remaining scheduled manual task satisfies the active block with no virtual Rest") {
        let moment = try date("2026-08-12 11:10:00")
        let validator = PlanValidator()
        let work = PlanTask(title: "Work", startMinute: 660, cycles: 1, quickCapture: true)
        var completed = work
        completed.isComplete = true
        var untimed = work
        untimed.timeAssigned = false
        try expect(validator.hasRemainingManualWork(in: .morning, at: moment, tasks: [work], calendar: calendar),
                   "One scheduled task did not count")
        try expect(!validator.hasRemainingManualWork(in: .morning, at: moment, tasks: [completed, untimed], calendar: calendar),
                   "Completed or untimed tasks unlocked the block")
        try expect(validator.firstUnusedSlot(in: [], startingAt: 660, before: 720, reserveLegacyRest: false) == 660,
                   "A retired Rest window still blocked slot selection")
        try expect(validator.validate(tasks: [work], profile: .manual, minimumCycles: 0, requireFixedTasks: false,
                                      scheduledDate: moment, now: moment, calendar: calendar).isEmpty,
                   "A task in a retired Rest window failed validation")
    }
    try check("Later saves preserve Initial and refresh Modified snapshots") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-snapshot-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let repository = VaultRepository(vaultURL: temporary, calendar: calendar)
        let planDate = try date("2026-08-05", format: "yyyy-MM-dd")
        let morning = PlanTask(title: "Morning initial", startMinute: 360, cycles: 1, mvp: "Initial")
        try repository.saveToday(date: planDate, tasks: [morning], profile: .standard, segment: .morning, expectedTasks: [])
        var changed = morning
        changed.title = "Morning modified"
        let afternoon = PlanTask(title: "Afternoon", startMinute: 720, cycles: 1, mvp: "Done")
        try repository.saveToday(date: planDate, tasks: [changed, afternoon], profile: .standard, segment: .afternoon, expectedTasks: [morning])
        let log = try String(contentsOf: repository.dailyLogURL(for: planDate), encoding: .utf8)
        try expect(log.contains("Morning initial"), "Immutable morning Initial snapshot changed")
        try expect(log.contains("Morning modified"), "Morning Modified snapshot was not refreshed")
        try expect(log.contains("initial-plan-snapshot segment=afternoon"), "Afternoon Initial snapshot missing")
    }
    try check("Human daily filename is journal/aug-4.md") {
        let repository = VaultRepository(vaultURL: FileManager.default.temporaryDirectory, calendar: calendar)
        let augustFourth = try date("2026-08-04", format: "yyyy-MM-dd")
        try expect(repository.dailyLogURL(for: augustFourth).lastPathComponent == "aug-4.md", "Wrong filename")
        try expect(repository.dailyLogURL(for: augustFourth).path.contains("/journal/"), "Human journal is not inside journal")
    }
    try check("Repository preserves unrelated content and detects same-plan conflicts") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let tasksURL = temporary.appendingPathComponent("tasks.md")
        let original = """
        # Today - 2026-08-04

        <!-- refocus:plan v=1 profile=university-late -->
        - [ ] 18:00–18:30 → Original
          <!-- refocus:task id=11111111-1111-1111-1111-111111111111 start=18:00 cycles=1 kind=normal priority=High difficulty=Hard -->
          - MVP → Original MVP
        <!-- /refocus:plan -->

        # Later
        Keep later.

        # Completed

        ---

        # Inbox
        Keep inbox.
        """
        try original.write(to: tasksURL, atomically: true, encoding: .utf8)
        let repository = VaultRepository(vaultURL: temporary, calendar: calendar)
        let augustFourth = try date("2026-08-04", format: "yyyy-MM-dd")
        let baseline = try repository.loadToday(date: augustFourth).tasks
        var edited = baseline
        edited[0].mvp = "Edited MVP"
        try repository.saveToday(date: augustFourth, tasks: edited, profile: .universityLate, segment: .evening, expectedTasks: baseline)
        let afterSave = try String(contentsOf: tasksURL, encoding: .utf8)
        try expect(afterSave.contains("Keep later."), "Later was overwritten")
        try expect(afterSave.contains("Keep inbox."), "Inbox was overwritten")

        let external = afterSave.replacingOccurrences(of: "Edited MVP", with: "External MVP")
        try external.write(to: tasksURL, atomically: true, encoding: .utf8)
        do {
            try repository.saveToday(date: augustFourth, tasks: edited, profile: .universityLate, segment: .evening, expectedTasks: edited)
            throw CheckFailure.failed("Expected an external-edit conflict")
        } catch VaultRepositoryError.planConflict {
            // Expected.
        }
    }
    try check("Legacy focus check-in creates the hyphenated journal") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-log-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let logDirectory = temporary.appendingPathComponent("log", isDirectory: true)
        try FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
        let streakText = """
        # Streak Definitions
        - Solve five harder problems <!-- refocus:streak id=five-harder-problems mode=manual -->
        - Complete the minimum daily plan <!-- refocus:streak id=minimum-plan mode=planMinimum -->
        - No missed check-ins <!-- refocus:streak id=no-missed-checkins mode=noMissedCheckIns -->
        """
        try streakText.write(to: logDirectory.appendingPathComponent("streaks.md"), atomically: true, encoding: .utf8)
        let repository = VaultRepository(vaultURL: temporary, calendar: calendar)
        try expect(repository.streaksURL.path.hasSuffix("/log/streaks.md"), "Streak definitions are not inside log")
        let focusStart = try date("2026-08-04 11:00:00")
        let focusEnd = try date("2026-08-04 11:25:00")
        let checkIn = CheckIn(
            id: "20260804-1100", taskID: nil, taskTitle: "Do/Die",
            focusStart: focusStart, focusEnd: focusEnd, whatDid: "Solved one problem", outcome: .complete
        )
        try repository.saveCheckIn(checkIn, date: focusStart, streaks: VaultRepository.defaultStreaks)
        let logURL = repository.dailyLogURL(for: focusStart)
        let text = try String(contentsOf: logURL, encoding: .utf8)
        try expect(logURL.lastPathComponent == "aug-4.md", "Daily log filename wrong")
        try expect(text.contains("date: 2026-08-04"), "ISO frontmatter missing")
        try expect(text.contains("Description → Solved one problem"), "Description-backed check-in missing")
        try expect(text.contains("state=blank"), "Blank streak state missing")
        let automaticDefinition = VaultRepository.defaultStreaks[2]
        try repository.setStreakValue(automaticDefinition, status: .fail, date: focusStart)
        let manuallyFailed = try String(contentsOf: logURL, encoding: .utf8)
        try expect(manuallyFailed.contains("state=fail"), "Fail streak state was not saved")
    }
    try check("Today check-ins stay above the Tomorrow section") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-checkin-section-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let repository = VaultRepository(vaultURL: temporary, calendar: calendar)
        let today = try date("2026-08-06", format: "yyyy-MM-dd")
        let tomorrow = try date("2026-08-07", format: "yyyy-MM-dd")
        let task = PlanTask(title: "Work", startMinute: 840, cycles: 1, mvp: "Done")
        try repository.saveToday(date: today, tasks: [task], profile: .universityEarly, segment: .afternoon, expectedTasks: [])
        try repository.saveTomorrow(date: tomorrow, tasks: [task], profile: .fridaySSC)
        let checkIn = CheckIn(
            id: "20260806-1400", taskID: task.id, taskTitle: task.title,
            focusStart: try date("2026-08-06 14:00:00"), focusEnd: try date("2026-08-06 14:25:00"),
            whatDid: "Finished the task"
        )
        try repository.saveCheckIn(checkIn, date: today, streaks: VaultRepository.defaultStreaks)
        let text = try String(contentsOf: repository.tasksURL, encoding: .utf8)
        let logPosition = try expectIndex("## Screen Break Logs", in: text)
        let tomorrowPosition = try expectIndex("# Tomorrow - 2026-08-07", in: text)
        try expect(logPosition < tomorrowPosition, "Today check-in was written beneath Tomorrow")
    }
    try check("Rollover archives old Today and promotes prepared Tomorrow") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-rollover-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let repository = VaultRepository(vaultURL: temporary, calendar: calendar)
        let oldDate = try date("2026-08-06", format: "yyyy-MM-dd")
        let newDate = try date("2026-08-07", format: "yyyy-MM-dd")
        let oldTask = PlanTask(title: "Old work", startMinute: 840, cycles: 1, mvp: "Old result")
        let prepared = PlanTask(title: "Prepared tomorrow", startMinute: 360, cycles: 1, mvp: "New result")
        try repository.saveToday(date: oldDate, tasks: [oldTask], profile: .universityEarly, segment: .afternoon, expectedTasks: [])
        try repository.saveTomorrow(date: newDate, tasks: [prepared], profile: .fridaySSC)
        try repository.saveToday(date: newDate, tasks: [prepared], profile: .fridaySSC, segment: .morning, expectedTasks: [])
        let tasks = try String(contentsOf: repository.tasksURL, encoding: .utf8)
        try expect(!tasks.contains("# Today - 2026-08-06"), "Stale Today remained after rollover")
        try expect(tasks.contains("# Today - 2026-08-07"), "Prepared Tomorrow was not promoted")
        let oldLog = try String(contentsOf: repository.dailyLogURL(for: oldDate), encoding: .utf8)
        try expect(oldLog.contains("Old work"), "Old Today was not archived in its daily log")
    }
    try check("Unfinished stale Today tasks migrate to Agenda once") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-agenda-rollover-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let repository = VaultRepository(vaultURL: temporary, calendar: calendar)
        let oldDate = try date("2026-08-06", format: "yyyy-MM-dd")
        let newDate = try date("2026-08-07", format: "yyyy-MM-dd")
        let unfinished = PlanTask(title: "Carry this work", startMinute: 840, cycles: 1, mvp: "Carry result")
        let finished = PlanTask(title: "Already done", startMinute: 870, cycles: 1, mvp: "Done", isComplete: true)
        try repository.saveToday(date: oldDate, tasks: [unfinished, finished], profile: .universityEarly, segment: .afternoon, expectedTasks: [])
        let firstLoad = try repository.loadAgenda(asOf: newDate)
        try expect(firstLoad.map(\.task.title) == ["Carry this work"], "Only unfinished stale work migrated")
        let agendaMarkdown = try String(contentsOf: repository.agendaURL, encoding: .utf8)
        try expect(agendaMarkdown.contains("Carry this work"), "Migrated task was not persisted")
        try repository.saveAgenda([])
        let afterDelete = try repository.loadAgenda(asOf: newDate)
        try expect(afterDelete.isEmpty, "Deleted migrated task was resurrected")
    }
    try check("Quick notes append blank-line-separated entries to dump.md") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-quick-note-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let repository = VaultRepository(vaultURL: temporary, calendar: calendar)
        try "existing capture".write(to: repository.dumpURL, atomically: true, encoding: .utf8)
        try repository.appendQuickNote("first quick note")
        try repository.appendQuickNote("second quick note")
        let dump = try String(contentsOf: repository.dumpURL, encoding: .utf8)
        try expect(dump == "existing capture\n\nfirst quick note\n\nsecond quick note\n", "Quick notes were not separated by blank lines")
    }
    try check("Quick capture retries are idempotent without suppressing intentional repeats") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-capture-retry-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let before = try store.pendingMutations(limit: 100).count
        let submissionID = UUID().uuidString.lowercased()
        try store.appendCapture("same text", id: submissionID)
        try store.appendCapture("same text", id: submissionID)
        let after = try store.pendingMutations(limit: 100).count
        try expect(after == before + 1, "A retried capture was inserted twice")

        let writer = ProjectionWriter(vaultURL: temporary, calendar: calendar)
        try writer.appendCapture("same text")
        try writer.appendCapture("same text")
        let dump = try String(contentsOf: temporary.appendingPathComponent("dump.md"), encoding: .utf8)
        try expect(dump == "same text\n\nsame text\n", "Two intentional identical captures were collapsed")
    }
    try check("Quick-note exports survive restarts and preserve intentional duplicate notes") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-dump-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let databaseURL = temporary.appendingPathComponent("refocus.sqlite3")
        let dumpURL = temporary.appendingPathComponent("dump.md")
        try "Existing Obsidian writing".write(to: dumpURL, atomically: true, encoding: .utf8)
        let store = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        try store.appendCapture("same note", id: "first")
        try store.appendCapture("same note", id: "second")
        let reopened = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        let pending = try reopened.pendingCaptureExports()
        try expect(pending.count == 2, "Pending exports were lost after reopening")
        let exported = try QuickNoteExporter.exportPendingCaptures(from: reopened, to: dumpURL)
        try expect(exported == 2, "Both intentional notes were not exported")
        let output = try String(contentsOf: dumpURL, encoding: .utf8)
        try expect(output == "Existing Obsidian writing\n\nsame note\n\nsame note\n", "The append changed existing writing or collapsed duplicate captures")
        try store.appendCapture("same note", id: "first")
        let retried = try store.pendingCaptureExports()
        try expect(retried.isEmpty, "Retrying an exported capture queued it again")
    }
    try check("Quick-note export receipts recover crashes and retain failed exports") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-dump-receipt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let databaseURL = temporary.appendingPathComponent("refocus.sqlite3")
        let dumpURL = temporary.appendingPathComponent("dump.md")
        let store = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        try store.appendCapture("crash note", id: "crash")
        let suffix = Data("crash note\n".utf8)
        try store.prepareCaptureExport(id: "crash", destination: dumpURL.path, byteOffset: 0, suffix: suffix)
        try suffix.write(to: dumpURL)
        let reopened = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        _ = try QuickNoteExporter.exportPendingCaptures(from: reopened, to: dumpURL)
        let crashOutput = try Data(contentsOf: dumpURL)
        try expect(crashOutput == suffix, "A crash between append and acknowledgement duplicated a note")
        try store.appendCapture("partial note", id: "partial")
        let partialSuffix = Data("\npartial note\n".utf8)
        try store.prepareCaptureExport(id: "partial", destination: dumpURL.path, byteOffset: Int64(suffix.count), suffix: partialSuffix)
        try (suffix + partialSuffix.prefix(5)).write(to: dumpURL)
        _ = try QuickNoteExporter.exportPendingCaptures(from: reopened, to: dumpURL)
        let partialOutput = try Data(contentsOf: dumpURL)
        try expect(partialOutput == suffix + partialSuffix, "Partial append was not resumed exactly")
        try store.appendCapture("retry after failure", id: "failure")
        var exportFailed = false
        do {
            _ = try QuickNoteExporter.exportPendingCaptures(from: store, to: temporary.appendingPathComponent("missing/dump.md"))
        } catch { exportFailed = true }
        try expect(exportFailed, "An unavailable destination appeared successful")
        let failedPending = try store.pendingCaptureExports()
        try expect(failedPending.count == 1, "A failed export lost its saved note")
        _ = try QuickNoteExporter.exportPendingCaptures(from: store, to: dumpURL)
        let finalPending = try store.pendingCaptureExports()
        try expect(finalPending.isEmpty, "A failed export could not be retried")
    }
    try check("Voice transcripts append to dump.md with durable idempotent receipts") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-voice-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        let dumpURL = temporary.appendingPathComponent("dump.md")
        try Data("# Existing dump content\n\nKeep this note.\n".utf8).write(to: dumpURL)
        let firstTime = try date("2026-08-07 17:42:13")
        try store.appendVoiceNote("First spoken thought.", id: "voice-1", recordedAt: firstTime)
        try store.appendVoiceNote("First spoken thought.", id: "voice-1", recordedAt: firstTime)
        let pendingAfterRetry = try store.pendingVoiceNoteExports()
        try expect(pendingAfterRetry.count == 1, "A retry duplicated the queued transcript")

        let exported = try VoiceNoteExporter.exportPendingVoiceNotes(from: store, to: dumpURL, calendar: calendar)
        try expect(exported == 1, "The first transcript was not exported")
        var markdown = try String(contentsOf: dumpURL, encoding: .utf8)
        try expect(markdown.hasPrefix("# Existing dump content\n\nKeep this note."), "Existing dump content was not preserved")
        try expect(markdown.contains("## Voice Note — 2026-08-07 17:42:13\n\nFirst spoken thought."), "Transcript date, time, or text is missing")
        let pendingAfterExport = try store.pendingVoiceNoteExports()
        try expect(pendingAfterExport.isEmpty, "An exported transcript remained pending")
        let duplicateRetryExport = try VoiceNoteExporter.exportPendingVoiceNotes(from: store, to: dumpURL, calendar: calendar)
        try expect(duplicateRetryExport == 0,
                   "Retrying export wrote a duplicate transcript")

        try store.appendVoiceNote("Second spoken thought.", id: "voice-2", recordedAt: firstTime.addingTimeInterval(600))
        try VoiceNoteExporter.exportPendingVoiceNotes(from: store, to: dumpURL, calendar: calendar)
        markdown = try String(contentsOf: dumpURL, encoding: .utf8)
        try expect(markdown.components(separatedBy: "First spoken thought.").count == 2, "First transcript was duplicated")
        try expect(markdown.contains("Second spoken thought."), "A later transcript was not appended")

        let nextDay = try date("2026-08-08 00:05:00")
        try store.appendVoiceNote("Next day's thought.", id: "voice-3", recordedAt: nextDay)
        try VoiceNoteExporter.exportPendingVoiceNotes(from: store, to: dumpURL, calendar: calendar)
        markdown = try String(contentsOf: dumpURL, encoding: .utf8)
        try expect(markdown.contains("## Voice Note — 2026-08-08 00:05:00\n\nNext day's thought."), "A next-day transcript was not appended to dump.md")

        try store.appendVoiceNote("Retry after destination failure.", id: "voice-4", recordedAt: nextDay.addingTimeInterval(60))
        let obstruction = temporary.appendingPathComponent("not-a-folder")
        try Data("file, not folder".utf8).write(to: obstruction)
        var failed = false
        do {
            _ = try VoiceNoteExporter.exportPendingVoiceNotes(
                from: store,
                to: obstruction.appendingPathComponent("dump.md"),
                calendar: calendar
            )
        } catch { failed = true }
        let retainedAfterFailure = try store.pendingVoiceNoteExports()
        try expect(failed && retainedAfterFailure.count == 1, "A failed vault write lost or acknowledged its queued transcript")
        _ = try VoiceNoteExporter.exportPendingVoiceNotes(from: store, to: dumpURL, calendar: calendar)
        let nextDayMarkdown = try String(contentsOf: dumpURL, encoding: .utf8)
        try expect(nextDayMarkdown.contains("Retry after destination failure."), "A failed export could not be retried")
    }
    try check("Archived daily logs do not repopulate Agenda") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-agenda-archive-\(UUID().uuidString)")
        let logDirectory = temporary.appendingPathComponent("log", isDirectory: true)
        try FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let archived = """
        ---
        date: 2026-08-05
        refocus_schema: 1
        ---

        # Today - 2026-08-05

        <!-- refocus:plan v=1 profile=standard -->
        - [ ] 18:00–18:30 → Archived task
          <!-- refocus:task id=11111111-1111-1111-1111-111111111111 start=18:00 cycles=1 kind=normal priority=Medium difficulty=Moderate -->
          - MVP → Archived result
        <!-- /refocus:plan -->
        """
        try archived.write(to: logDirectory.appendingPathComponent("aug-5.md"), atomically: true, encoding: .utf8)
        let repository = VaultRepository(vaultURL: temporary, calendar: calendar)
        let agenda = try repository.loadAgenda()
        try expect(agenda.isEmpty, "Archived task leaked back into Agenda")
    }
    try check("Initial snapshots are immutable and Final is captured only at 20:00 Dhaka") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-final-snapshot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let day = try date("2026-08-11", format: "yyyy-MM-dd")
        let morning = PlanTask(title: "Morning Routine", startMinute: 330, cycles: 1, mvp: "Start", routineBlock: true, predefinedKind: .morningRoutine)
        let rest = PlanTask(title: "Rest", startMinute: 660, cycles: 2, mvp: "Recover", routineBlock: true, predefinedKind: .rest)
        let university = PlanTask(title: "CSE111 Class", startMinute: 750, cycles: 3, mvp: "Attend", routineBlock: true, predefinedKind: .university)
        let user = PlanTask(title: "CP Plan", startMinute: 1080, cycles: 2, mvp: "Plan", coreTasks: [CoreTask(title: "Routes"), CoreTask(title: "Targets"), CoreTask(title: "Review")])
        let fixed = PlanTask(title: "ReVision", startMinute: 1260, cycles: 1, mvp: "Review", fixedRole: .revision)
        try store.saveCompletePlan(date: day, tasks: [morning, rest, university, user, fixed], profile: .universityLate)
        let first = try require(store.planSnapshots(on: day), "Initial snapshots missing")
        try expect(Set(first.initial.keys) == Set(PlanningSegment.preplannedCases), "The three advance-planning blocks were not initialized")
        try expect(first.initialCapturedAt.count == 3, "Initial snapshot timestamps were not persisted")
        try expect(first.initial[.lateNight] == nil, "Tomorrow save incorrectly initialized the 21:30 Late Night gate")
        var changedUser = user
        changedUser.title = "Changed later"
        try store.saveCompletePlan(date: day, tasks: [morning, rest, university, changedUser, fixed], profile: .universityLate)
        let second = try require(store.planSnapshots(on: day), "Snapshots disappeared")
        try expect(second.initial[.evening]?.contains(where: { $0.title == "CP Plan" }) == true, "Initial snapshot was rewritten")
        try expect(second.initialCapturedAt == first.initialCapturedAt, "Initial snapshot timestamp was rewritten")
        let beforeCutoff = try date("2026-08-11 19:59:59")
        let pending = try store.finalSnapshot(on: day, now: beforeCutoff)
        let earlyCapture = try store.captureFinalSnapshot(on: day, at: beforeCutoff)
        let cutoff = try date("2026-08-11 20:00:30")
        let didCapture = try store.captureFinalSnapshot(on: day, at: cutoff)
        try expect(pending == .pending, "Final was not pending before cutoff")
        try expect(!earlyCapture, "Final captured before 20:00")
        try expect(didCapture, "Final did not capture during exact 20:00 minute")
        let captured: FinalPlanSnapshot
        if case .available(let value) = try store.finalSnapshot(on: day, now: try date("2026-08-11 20:00:31")) { captured = value }
        else { throw CheckFailure.failed("Captured Final was unavailable") }
        try expect(captured.tasks.contains(where: { $0.task.predefinedKind == .rest }), "Final omitted Rest")
        try expect(captured.tasks.contains(where: { $0.task.predefinedKind == .university }), "Final omitted University")
        try expect(captured.tasks.contains(where: { $0.task.predefinedKind == .morningRoutine }), "Final omitted routine")
        try expect(captured.tasks.contains(where: { $0.task.fixedRole == .revision }), "Final omitted fixed evening task")
        var postCutoff = changedUser
        postCutoff.title = "Post-cutoff mutation"
        try store.saveAgendaEdits(date: day, tasks: [morning, rest, university, postCutoff, fixed], profile: .universityLate)
        let capturedTwice = try store.captureFinalSnapshot(on: day, at: try date("2026-08-11 20:00:50"))
        try expect(!capturedTwice, "Final captured twice")
        if case .available(let value) = try store.finalSnapshot(on: day, now: try date("2026-08-11 21:00:00")) {
            try expect(value == captured, "Post-20:00 state leaked into immutable Final")
        } else { throw CheckFailure.failed("Final disappeared") }
        let missedDay = try date("2026-08-10", format: "yyyy-MM-dd")
        let missed = try store.finalSnapshot(on: missedDay, now: try date("2026-08-11 20:01:00"))
        try expect(missed == .unavailable, "Missed Final was fabricated")
    }
    try check("Diff aligns by stable task ID and classifies task changes") {
        let moved = PlanTask(title: "Moved", startMinute: 360, cycles: 1, mvp: "Same", coreTasks: [CoreTask(title: "One")])
        var movedFinal = moved
        movedFinal.startMinute = 420
        movedFinal.isComplete = true
        movedFinal.coreTasks[0].isComplete = true
        let removed = PlanTask(title: "Removed", startMinute: 450, cycles: 1, mvp: "Old")
        let metadata = PlanTask(title: "Metadata", startMinute: 480, cycles: 1, mvp: "Old MVP")
        var metadataFinal = metadata
        metadataFinal.mvp = "New MVP"
        let added = PlanTask(title: "Added", startMinute: 510, cycles: 1, mvp: "New")
        let rows = PlanDiffEngine.rows(initial: [moved, removed, metadata], final: [
            FinalTaskSnapshot(task: movedFinal, scheduledDate: "2026-08-11"),
            FinalTaskSnapshot(task: removed, scheduledDate: "2026-08-11", deleted: true),
            FinalTaskSnapshot(task: metadataFinal, scheduledDate: "2026-08-11"),
            FinalTaskSnapshot(task: added, scheduledDate: "2026-08-11"),
        ], date: "2026-08-11")
        let movedRow = try require(rows.first(where: { $0.id == moved.id }), "Moved row missing")
        try expect(movedRow.initial?.id == movedRow.final?.id, "Moved task did not align by ID")
        try expect(movedRow.changes.contains(.moved) && movedRow.changes.contains(.completion) && movedRow.changes.contains(.subtaskCompletion), "Moved/completion/subtask changes were missed")
        try expect(rows.first(where: { $0.id == removed.id })?.changes.contains(.removed) == true, "Removed task was missed")
        try expect(rows.first(where: { $0.id == metadata.id })?.changes.contains(.metadata) == true, "Metadata change was missed")
        try expect(rows.first(where: { $0.id == added.id })?.changes.contains(.added) == true, "Added task was missed")
    }
    try check("Diff tolerates one stable task appearing in multiple planning blocks") {
        let mashup = PlanTask(
            title: "5H Mashup", startMinute: 540, cycles: 10, kind: .contest,
            priority: "High", difficulty: "Hard", mvp: "Compete",
            coreTasks: [CoreTask(title: "Start"), CoreTask(title: "Solve"), CoreTask(title: "Review")],
            routineBlock: true, predefinedKind: .mashup
        )
        let rows = PlanDiffEngine.rows(
            initial: [mashup, mashup],
            final: [FinalTaskSnapshot(task: mashup, scheduledDate: "2026-08-11")],
            date: "2026-08-11"
        )
        try expect(rows.count == 1, "Cross-block task produced duplicate Diff rows")
        try expect(rows[0].id == mashup.id && rows[0].changes == [.unchanged], "Cross-block task was not compared safely")
    }
    try check("SQLite reschedule is immediate, atomic, and durable") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let source = try date("2026-08-07", format: "yyyy-MM-dd")
        let destination = try date("2026-08-08", format: "yyyy-MM-dd")
        let moved = PlanTask(title: "Move once", startMinute: 1080, cycles: 1, mvp: "Moved")
        let stays = PlanTask(title: "Stay here", startMinute: 1110, cycles: 1, mvp: "Stayed")
        try store.savePlan(date: source, tasks: [moved, stays], profile: .fridaySSC, segment: .evening)
        try store.rescheduleTask(
            id: moved.id, to: destination, sourceDate: source, remainingSourceTasks: [stays],
            profile: .fridaySSC, segment: .evening
        )
        let sourceTitles = try store.tasks(on: source).map(\.title)
        let destinationTitles = try store.tasks(on: destination).map(\.title)
        let destinationPlan = try store.loadPlan(date: destination)
        let pending = try store.pendingMutations()
        try expect(sourceTitles == ["Stay here"], "Source still contains moved task")
        try expect(destinationTitles == ["Move once"], "Destination did not receive moved task")
        try expect(destinationPlan?.tasks.map(\.title) == ["Move once"], "Destination day did not become loadable")
        try expect(destinationPlan?.initialSegments.isEmpty == true, "Rescheduling incorrectly created an Initial snapshot")
        try expect(!pending.isEmpty, "Atomic writes were not queued for sync")
        let mutation = try JSONSerialization.jsonObject(with: pending[0]) as? [String: Any]
        try expect(mutation?["entityId"] != nil, "Sync mutation omitted the server entityId key")
        try expect(mutation?["entityID"] == nil, "Sync mutation leaked the legacy entityID key")
    }
    try check("A new cloud target receives a complete local reseed") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-cloud-reseed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        let day = try date("2026-08-08", format: "yyyy-MM-dd")
        let task = PlanTask(title: "Migrate me", startMinute: 1080, cycles: 1, mvp: "Present in new D1")
        try store.importLegacy(
            today: nil, tomorrow: nil, agenda: [AgendaTask(date: day, task: task)],
            templates: [], streaks: [StreakDefinition(id: "exercise", name: "Exercise", mode: .manual)]
        )
        let oldPending = try store.pendingMutations()
        let oldIDs = oldPending.compactMap { payload -> String? in
            (try? JSONSerialization.jsonObject(with: payload) as? [String: Any])?["mutationId"] as? String
        }
        try store.acknowledgeMutations(oldIDs)
        let clearedPending = try store.pendingMutations()
        try expect(clearedPending.isEmpty, "Test setup still had old outbox entries")

        let staged = try store.prepareCloudTarget("https://refocus.mtbishmam.chatgpt.site")
        let reseed = try store.pendingMutations(limit: 500)
        let kinds = Set(reseed.compactMap { payload -> String? in
            (try? JSONSerialization.jsonObject(with: payload) as? [String: Any])?["entityKind"] as? String
        })
        try expect(staged > 0, "Cloud target change staged no records")
        try expect(kinds.contains("task"), "Cloud reseed omitted tasks")
        try expect(kinds.contains("field_definition"), "Cloud reseed omitted daily-field definitions")
        let repeated = try store.prepareCloudTarget("https://refocus.mtbishmam.chatgpt.site")
        try expect(repeated == 0, "Same target reseeded twice")
    }
    try check("Deleted routine defaults never reappear") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-routines-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let day = try date("2026-08-05", format: "yyyy-MM-dd")
        let initiallySeeded = try store.ensurePredefinedRoutineBlocks(on: day)
        try expect(initiallySeeded, "Routine defaults were not seeded")
        let seededRests = try store.tasks(on: day).filter { $0.predefinedKind == .rest }
        try expect(Set(seededRests.map { "\($0.startMinute)-\($0.endMinute)" }) == Set(["300-360", "660-720", "1020-1080", "1380-1440"]), "Routine seeding omitted one of the four predefined Rest windows")
        let rest = seededRests.first
        try expect(rest != nil, "Seeded routine omitted Rest")
        if let rest { try store.deleteTask(id: rest.id) }
        let reseeded = try store.ensurePredefinedRoutineBlocks(on: day)
        let activeTasks = try store.tasks(on: day)
        try expect(!reseeded, "Deleted default was inserted again")
        try expect(!activeTasks.contains { $0.id == rest?.id }, "Deleted Rest remained active")
    }
    try check("Agenda promotion appears in Today without changing Initial snapshots") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-promote-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let today = try date("2026-08-07", format: "yyyy-MM-dd")
        let future = try date("2026-08-10", format: "yyyy-MM-dd")
        let existing = PlanTask(title: "Already today", startMinute: 1080, cycles: 1, mvp: "Done")
        let promoted = PlanTask(title: "Promoted", startMinute: 1110, cycles: 1, mvp: "Done")
        try store.savePlan(date: today, tasks: [existing], profile: .fridaySSC, segment: .evening)
        try store.saveScheduledEntries([AgendaTask(date: future, task: promoted)])
        try store.rescheduleTaskIntoPlan(
            id: promoted.id, to: today, destinationTasks: [existing, promoted],
            profile: .fridaySSC, segment: .evening
        )
        let plan = try store.loadPlan(date: today)
        try expect(plan?.tasks.map(\.title) == ["Already today", "Promoted"], "Promoted task is missing from Today")
        try expect(plan?.initialSegments == [.evening], "Promotion changed the initialized planning gates")
    }
    try check("Two agenda tasks can be promoted into Today without either disappearing") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-double-promote-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let yesterday = try date("2026-08-08", format: "yyyy-MM-dd")
        let today = try date("2026-08-09", format: "yyyy-MM-dd")
        let first = PlanTask(title: "CP Plan", startMinute: 1080, cycles: 1, mvp: "Plan")
        let second = PlanTask(title: "Remake Routine", startMinute: 1140, cycles: 1, mvp: "Remake")
        try store.saveScheduledEntries([
            AgendaTask(date: yesterday, task: first), AgendaTask(date: yesterday, task: second),
        ])
        try store.rescheduleTaskIntoPlan(
            id: first.id, to: today, destinationTasks: [first],
            profile: .universityLate, segment: .evening
        )
        try store.rescheduleTaskIntoPlan(
            id: second.id, to: today, destinationTasks: [first, second],
            profile: .universityLate, segment: .evening
        )
        let promoted = try store.tasks(on: today)
        let remainingYesterday = try store.tasks(on: yesterday)
        try expect(Set(promoted.map(\.id)) == Set([first.id, second.id]), "One of two rapid Agenda promotions disappeared from Today")
        try expect(remainingYesterday.isEmpty, "Promoted tasks remained on yesterday")
    }
    try check("Existing scheduled tasks repair missing destination day records") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-repair-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let databaseURL = temporary.appendingPathComponent("refocus.sqlite3")
        let scheduledDate = try date("2026-08-07", format: "yyyy-MM-dd")
        let scheduled = PlanTask(title: "Recovered original", startMinute: 1080, cycles: 1, mvp: "Visible")
        do {
            let store = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
            try store.importLegacy(
                today: nil, tomorrow: nil,
                agenda: [AgendaTask(date: scheduledDate, task: scheduled)], templates: [], streaks: []
            )
        }
        let sqlite = Process()
        sqlite.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        sqlite.arguments = [databaseURL.path, "DELETE FROM day_plans WHERE date = '2026-08-07'"]
        try sqlite.run()
        sqlite.waitUntilExit()
        try expect(sqlite.terminationStatus == 0, "Could not construct the legacy missing-day state")
        let reopened = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        let plan = try reopened.loadPlan(date: scheduledDate)
        try expect(plan?.tasks.map(\.title) == ["Recovered original"], "Scheduled task remained hidden after reopening")
        try expect(plan?.initialSegments.isEmpty == true, "Repair created an Initial snapshot")
    }
    try check("Daily fields persist and clean projections omit machine IDs") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-projection-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        let planDate = try date("2026-08-07", format: "yyyy-MM-dd")
        let task = PlanTask(title: "Fast task", startMinute: 1080, cycles: 1, mvp: "Ship it")
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        try store.savePlan(date: planDate, tasks: [task], profile: .fridaySSC, segment: .evening)
        try store.setFieldValue(definitionID: "weight", value: "72.4", date: planDate)
        try store.setFieldValue(definitionID: "expenses", value: "450", date: planDate)
        try store.setFieldValue(definitionID: "cp-hours", value: "3.5", date: planDate)
        let values = try store.fieldValues(from: planDate, through: planDate)
        try expect(values.contains { $0.definitionID == "weight" && $0.value == "72.4" }, "Weight was not stored")
        try expect(values.contains { $0.definitionID == "expenses" && $0.value == "450" }, "Expenses were not stored")
        try expect(values.contains { $0.definitionID == "cp-hours" && $0.value == "3.5" }, "CP Hours were not stored")
        let metricOrder = try store.fieldDefinitions().filter { ["weight", "calories", "expenses", "solved-problems", "cp-hours"].contains($0.id) }.map(\.id)
        try expect(metricOrder == ["weight", "calories", "expenses", "solved-problems", "cp-hours"], "Daily metrics are not in the requested order")
        let markdown = CleanMarkdownExporter(calendar: calendar).renderAgenda(
            [AgendaTask(date: planDate, task: task)], asOf: planDate
        )
        try expect(markdown.hasPrefix("# Tasks"), "Mobile projection kept the old Agenda heading")
        try expect(markdown.contains("Fast task"), "Clean Agenda omitted task")
        try expect(!markdown.contains(task.id.uuidString), "Clean Agenda leaked an internal ID")
        try expect(!markdown.contains("refocus:"), "Clean Agenda leaked a machine marker")
        let projectionDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-projection-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: projectionDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: projectionDirectory) }
        try ProjectionWriter(vaultURL: projectionDirectory, calendar: calendar).exportTasks(
            [AgendaTask(date: planDate, task: task)], asOf: planDate
        )
        try expect(FileManager.default.fileExists(atPath: projectionDirectory.appendingPathComponent("tasks.md").path), "tasks.md projection was not written")
        try expect(!FileManager.default.fileExists(atPath: projectionDirectory.appendingPathComponent("agenda.md").path), "agenda.md was recreated")
    }
    try check("Habit catalog merges sources and retires Daily summary without data loss") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-habits-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let databaseURL = temporary.appendingPathComponent("refocus.sqlite3")
        do {
            _ = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        }
        let sqlite = Process()
        sqlite.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        sqlite.arguments = [databaseURL.path, """
            INSERT OR REPLACE INTO field_definitions(id,name,kind,unit,position,success_rule,archived)
            VALUES('daily-summary','Daily summary','text',NULL,999,NULL,0);
            INSERT OR REPLACE INTO field_values(definition_id,day,value,updated_hlc)
            VALUES('daily-summary','2026-08-08','Historical summary must survive','legacy');
            INSERT OR REPLACE INTO field_definitions(id,name,kind,unit,position,success_rule,archived)
            VALUES('solve-5-harder-problems','solve 5 harder problems','triState',NULL,2,NULL,0);
            INSERT OR REPLACE INTO field_values(definition_id,day,value,updated_hlc)
            VALUES('solve-5-harder-problems','2026-08-08','win','legacy');
            """]
        try sqlite.run()
        sqlite.waitUntilExit()
        try expect(sqlite.terminationStatus == 0, "Could not construct the legacy Daily summary state")

        let reopened = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        let definitions = try reopened.fieldDefinitions()
        let values = try reopened.fieldValues(
            from: try date("2026-08-08", format: "yyyy-MM-dd"),
            through: try date("2026-08-08", format: "yyyy-MM-dd")
        )
        let habitIDs = Set(definitions.filter { $0.kind == .triState }.map(\.id))
        try expect(Set(HabitCatalog.entries.map(\.id)).isSubset(of: habitIDs), "Merged Good/Bad habit definitions are incomplete")
        try expect(!definitions.contains { $0.id == "solve-5-harder-problems" }, "Legacy duplicate habit remains visible")
        try expect(values.contains { $0.definitionID == "five-harder-problems" && $0.value == "win" }, "Legacy habit value was not merged into its canonical column")
        try expect(values.contains { $0.definitionID == "solve-5-harder-problems" && $0.value == "win" }, "Legacy habit value was destructively removed")
        try expect(HabitCatalog.dashboardHabitIDs.contains("no-food-after-8"), "Current unplanned-food rule is hidden")
        try expect(!HabitCatalog.dashboardHabitIDs.contains("no-food-with-media"), "Removed non-negotiable still appears on the dashboard")
        let foodDefinition = definitions.first { $0.id == "no-food-after-8" }
        try expect(foodDefinition?.name == "no unplanned food (after 8)", "Current non-negotiable name was not applied to its historical streak ID")
        try expect(definitions.contains { $0.id == "no-food-with-media" }, "Removed habit history was destructively deleted instead of hidden")
        try expect(!definitions.contains { $0.id == "daily-summary" }, "Daily summary still appears as an app field")
        try expect(values.contains { $0.definitionID == "daily-summary" && $0.value == "Historical summary must survive" }, "Retiring Daily summary deleted its historical value")
    }
    try check("Habit Delta, monthly history, stages, and weight ETA derive from preserved daily values") {
        let definitions = [
            StreakDefinition(id: "no-all-nighter", name: "No all-nighter", mode: .manual),
            StreakDefinition(id: "wake-up-5-5", name: "Wake up @5:5", mode: .manual),
            StreakDefinition(id: "keto-only-diet", name: "Keto only diet", mode: .manual),
        ]
        let values = [
            DailyFieldValue(definitionID: "no-all-nighter", date: "2026-07-31", value: "win"),
            DailyFieldValue(definitionID: "no-all-nighter", date: "2026-08-01", value: "win"),
            DailyFieldValue(definitionID: "no-all-nighter", date: "2026-08-02", value: "fail"),
            DailyFieldValue(definitionID: "no-all-nighter", date: "2026-08-03", value: "win"),
            DailyFieldValue(definitionID: "wake-up-5-5", date: "2026-08-01", value: "fail"),
            DailyFieldValue(definitionID: "keto-only-diet", date: "2026-08-01", value: "win"),
            DailyFieldValue(definitionID: "weight", date: "2026-06-15", value: "82.0"),
            DailyFieldValue(definitionID: "weight", date: "2026-07-15", value: "80.5"),
            DailyFieldValue(definitionID: "weight", date: "2026-08-08", value: "79.0"),
        ]
        let analytics = DailyAnalytics.dashboard(
            definitions: definitions,
            values: values,
            asOf: try date("2026-08-09", format: "yyyy-MM-dd"),
            calendar: calendar
        )
        try expect(analytics.habits.map(\.definition.id) == ["no-all-nighter", "wake-up-5-5"], "Excluded Good Habits appeared in the dashboard")
        let nonNegotiable = try require(analytics.habits.first(where: { $0.id == "no-all-nighter" }), "Missing Non-Negotiable analytics")
        try expect(nonNegotiable.currentMonthDelta == 1, "Current calendar month Delta is incorrect")
        try expect(nonNegotiable.totalDelta == 2, "Total Delta did not include historical and live current-month results")
        try expect(nonNegotiable.stage == .awakening, "Stage was not derived from Total Delta")
        try expect(nonNegotiable.monthlyHistory.map(\.monthKey) == ["2026-08", "2026-07"], "Monthly history was not preserved in descending order")
        try expect(analytics.weight.currentWeight == 79.0, "Latest weight did not become Current Weight")
        try expect(analytics.weight.remaining == 4.0, "Weight Remaining was not calculated against 75 kg")
        try expect((analytics.weight.etaDays ?? 0) > 0, "A meaningful downward trend did not produce an ETA in days")
        try expect(HabitStage(totalDelta: 89) == .ascension && HabitStage(totalDelta: 90) == .mastery, "Stage boundary 89 to 90 is incorrect")
        try expect(HabitStage(totalDelta: 0) == .started && HabitStage(totalDelta: -4) == .started, "Non-positive Delta must remain Started")
    }
    try check("Weight ETA refuses sparse or non-downward data") {
        let now = try date("2026-08-09", format: "yyyy-MM-dd")
        let sparse = DailyAnalytics.weightProgress(
            values: [DailyFieldValue(definitionID: "weight", date: "2026-08-08", value: "79.1")],
            asOf: now,
            calendar: calendar
        )
        try expect(sparse.etaDays == nil, "Sparse weight history fabricated an ETA")
        let rising = DailyAnalytics.weightProgress(
            values: [
                DailyFieldValue(definitionID: "weight", date: "2026-07-01", value: "78.0"),
                DailyFieldValue(definitionID: "weight", date: "2026-07-20", value: "79.0"),
                DailyFieldValue(definitionID: "weight", date: "2026-08-08", value: "80.0"),
            ],
            asOf: now,
            calendar: calendar
        )
        try expect(rising.etaDays == nil, "A non-downward trend fabricated an ETA")
    }
    try check("Agenda contains only user tasks and supports tasks without a time") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-agenda-user-only-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let day = try date("2026-08-26", format: "yyyy-MM-dd")
        let untimed = PlanTask(title: "Choose exam topics", startMinute: 540, cycles: 1, timeAssigned: false)
        let routine = PlanTask(title: "Rest", startMinute: 660, cycles: 2, routineBlock: true, predefinedKind: .rest)
        let fixed = FixedPlanTasks.daily()[0]
        try store.saveScheduledEntries([
            AgendaTask(date: day, task: untimed), AgendaTask(date: day, task: routine), AgendaTask(date: day, task: fixed),
        ])
        let agenda = try store.agenda(asOf: day)
        try expect(agenda.map(\.task.title) == ["Choose exam topics"], "Agenda included predefined or fixed blocks")
        try expect(agenda[0].task.hasScheduledTime == false, "Agenda fabricated a time for an untimed task")
        let markdown = CleanMarkdownExporter(calendar: calendar).renderAgenda(agenda, asOf: day)
        try expect(markdown.contains("Choose exam topics"), "Untimed task was omitted from the mobile projection")
        try expect(!markdown.contains("09:00"), "Mobile projection fabricated a 09:00 time")
        let issues = PlanValidator().validate(
            tasks: [untimed], profile: RoutineProfileResolver(calendar: calendar).profile(for: day),
            minimumCycles: 0, requireFixedTasks: false, requireTaskDetails: true
        )
        try expect(!issues.contains(.missingTime(task: "Choose exam topics")), "Today validation rejected an untimed Unscheduled task")
    }
    try check("Authoritative AI slots overwrite Rest and move work to Unscheduled") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-ai-displace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let day = try date("2026-09-08", format: "yyyy-MM-dd")
        _ = try store.ensurePredefinedRoutineBlocks(on: day)
        let existing = PlanTask(title: "Existing work", startMinute: 660, cycles: 1, mvp: "Done")
        let routine = PlanTask(
            title: "Existing routine", startMinute: 660, cycles: 1,
            routineBlock: true, predefinedKind: .upsolve
        )
        try store.saveScheduledEntries([
            AgendaTask(date: day, task: existing), AgendaTask(date: day, task: routine),
        ])
        let requested = PlanTask(title: "Requested work", startMinute: 660, cycles: 2, mvp: "Done", quickCapture: true)
        let receipts = try store.upsertAIQuickTask(requested, on: day, displacingOverlaps: true)
        let tasks = try store.tasks(on: day)
        let displaced = try require(tasks.first(where: { $0.id == existing.id }), "Displaced work was deleted")
        let displacedRoutine = try require(tasks.first(where: { $0.id == routine.id }), "Displaced routine was deleted")
        try expect(!displaced.hasScheduledTime, "Displaced work did not move to Unscheduled")
        try expect(!displacedRoutine.hasScheduledTime, "Displaced routine did not move to Unscheduled")
        try expect(tasks.contains { $0.id == requested.id && $0.hasScheduledTime && $0.startMinute == 660 }, "Requested task did not keep its exact slot")
        try expect(!tasks.contains { $0.predefinedKind == .rest && $0.startMinute == 660 }, "Overwritten Rest remained active")
        try expect(receipts.contains { $0.contains("Existing work") && $0.contains("Unscheduled") }, "Displaced work receipt was missing")
        try expect(receipts.contains { $0.contains("Existing routine") && $0.contains("Unscheduled") }, "Displaced routine receipt was missing")
        try expect(receipts.contains { $0.contains("Rest") && $0.contains("overwritten") }, "Rest overwrite receipt was missing")
        let plan = try require(store.loadPlan(date: day), "Dated plan disappeared")
        try expect(plan.tasks.contains { $0.id == existing.id && !$0.hasScheduledTime }, "Unscheduled task was omitted from Today")
    }
    try check("Task sync sends changed fields only and merges remote fields independently") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-field-merge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let day = try date("2026-08-08", format: "yyyy-MM-dd")
        var task = PlanTask(title: "Local title", startMinute: 1080, cycles: 2)
        try store.saveScheduledEntries([AgendaTask(date: day, task: task)])
        var pending = try store.pendingMutations(limit: 500)
        let initialIDs = pending.compactMap { payload in
            (try? JSONSerialization.jsonObject(with: payload) as? [String: Any])?["mutationId"] as? String
        }
        try store.acknowledgeMutations(initialIDs)

        task.title = "Local title edit"
        try store.saveScheduledEntries([AgendaTask(date: day, task: task)])
        pending = try store.pendingMutations(limit: 10)
        let mutation = try JSONSerialization.jsonObject(with: pending[0]) as? [String: Any]
        let fields = mutation?["fields"] as? [String: Any]
        try expect(Set(fields?.keys ?? Dictionary<String, Any>().keys) == ["title"], "Native task update resent unchanged fields")

        let remote: [String: Any] = [
            "cursor": 2,
            "entities": [[
                "kind": "task", "id": task.id.uuidString.lowercased(),
                "fields": ["title": "Older remote title", "time": "06:00", "date": "2026-08-08"],
                "clocks": [
                    "title": ["hlc": "0000000000000001", "deviceId": "web"],
                    "time": ["hlc": "9999999999999999", "deviceId": "web"],
                    "date": ["hlc": "0000000000000001", "deviceId": "web"],
                ],
            ]],
        ]
        try store.applyRemotePull(JSONSerialization.data(withJSONObject: remote))
        let merged = try store.tasks(on: day)[0]
        try expect(merged.title == "Local title edit", "Older remote field overwrote a pending local field")
        try expect(merged.startMinute == 360, "Newer remote time did not merge beside the local title")
    }
    try check("Agenda edits persist even while the full plan is incomplete") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-agenda-edit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [], templates: [], streaks: [])
        let day = try date("2026-08-08", format: "yyyy-MM-dd")
        var task = PlanTask(title: "Agenda draft", startMinute: 540, cycles: 1)
        try store.saveScheduledEntries([AgendaTask(date: day, task: task)])
        task.startMinute = 600
        task.timeAssigned = false
        try store.saveAgendaEdits(date: day, tasks: [task], profile: .universityEarly)
        let saved = try store.tasks(on: day)[0]
        try expect(saved.startMinute == 600 && !saved.hasScheduledTime, "Incomplete Agenda edit stayed in memory instead of SQLite")
        let pending = try store.pendingMutations(limit: 500)
        try expect(pending.contains { payload in
            guard let mutation = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                  let fields = mutation["fields"] as? [String: Any] else { return false }
            return fields["hasScheduledTime"] as? Bool == false
        }, "Incomplete Agenda edit was not queued for cloud sync")
        try store.saveAgendaEdits(date: day, tasks: [], profile: .universityEarly)
        let remainingAfterDelete = try store.tasks(on: day)
        try expect(remainingAfterDelete.isEmpty, "Deleting an Agenda task did not remove it from SQLite")
        let deletionPending = try store.pendingMutations(limit: 500)
        try expect(deletionPending.contains { payload in
            guard let mutation = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return false }
            return mutation["entityKind"] as? String == "task" && mutation["deleted"] as? Bool == true
        }, "Deleting an Agenda task did not queue a cloud tombstone")
    }
    try check("Day analysis updates Journal without entering the machine log") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-journal-\(UUID().uuidString)")
        let journalDirectory = temporary.appendingPathComponent("journal", isDirectory: true)
        try FileManager.default.createDirectory(at: journalDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let planDate = try date("2026-08-07", format: "yyyy-MM-dd")
        let journalURL = journalDirectory.appendingPathComponent("aug-7.md")
        try "# My writing\n\nKeep this exactly.\n".write(to: journalURL, atomically: true, encoding: .utf8)
        let analysis = DayAnalysis(summary: "Final summary", progress: "Moved forward", mistakes: "One miss", gains: "Clearer plan")
        let projection = ProjectionWriter(vaultURL: temporary, calendar: calendar)
        try projection.exportJournalAnalysis(date: planDate, analysis: analysis)
        let journal = try String(contentsOf: journalURL, encoding: .utf8)
        let machineLog = CleanMarkdownExporter(calendar: calendar).renderDailyLog(
            date: planDate, tasks: [], checkIns: [], definitions: [], values: [], analysis: analysis
        )
        try expect(journal.contains("Keep this exactly."), "Journal writing was overwritten")
        try expect(journal.contains("Final summary"), "Approved analysis was not written to Journal")
        try expect(!machineLog.contains("Final summary"), "Analysis leaked into the machine log")
    }
    try check("Clean daily log preserves Initial and Modified plan evidence without IDs") {
        let planDate = try date("2026-08-11", format: "yyyy-MM-dd")
        let id = UUID()
        let initial = PlanTask(
            id: id, title: "CP Plan", startMinute: 420, cycles: 2,
            mvp: "Create the sprint", coreTasks: [CoreTask(title: "Draft"), CoreTask(title: "Check"), CoreTask(title: "Commit")]
        )
        var modified = initial
        modified.startMinute = 510
        let snapshots = PlanSnapshots(
            profile: .universityLate,
            initial: [.morning: [initial]],
            modified: [.morning: [modified]]
        )
        let log = CleanMarkdownExporter(calendar: calendar).renderDailyLog(
            date: planDate, tasks: [modified], snapshots: snapshots,
            checkIns: [], definitions: [], values: [], analysis: nil
        )
        try expect(log.contains("## Morning Block - Initial plan"), "Initial snapshot heading missing from clean log")
        try expect(log.contains("07:00–08:00 · CP Plan"), "Initial snapshot time missing from clean log")
        try expect(log.contains("## Morning Block - Modified plan"), "Modified snapshot heading missing from clean log")
        try expect(log.contains("08:30–09:30 · CP Plan"), "Modified snapshot time missing from clean log")
        try expect(!log.localizedCaseInsensitiveContains(id.uuidString), "Internal task ID leaked into clean log")
    }
    try check("Legacy focus answers migrate into one Description") {
        struct LegacyCheckIn: Encodable {
            var id: String
            var taskID: UUID?
            var taskTitle: String
            var focusStart: Date
            var focusEnd: Date
            var whatDid: String
            var better: String
            var faster: String
            var outcome: CheckInOutcome
        }
        let start = try date("2026-09-02 08:00:00")
        let legacy = LegacyCheckIn(
            id: "legacy", taskID: nil, taskTitle: "Study", focusStart: start,
            focusEnd: try date("2026-09-02 08:25:00"), whatDid: "Solved Q1",
            better: "Read first", faster: "Use template", outcome: .partial
        )
        let decoded = try JSONDecoder().decode(CheckIn.self, from: JSONEncoder().encode(legacy))
        try expect(decoded.description == "Solved Q1\nBetter: Read first\nFaster: Use template", "Legacy answers were not preserved")
        let log = CleanMarkdownExporter(calendar: calendar).renderDailyLog(
            date: start, tasks: [], checkIns: [decoded], definitions: [], values: [], analysis: nil
        )
        try expect(log.contains("Description: Solved Q1 / Better: Read first / Faster: Use template"), "Focus log did not use Description")
        try expect(!log.contains("  - Did:"), "Legacy question label leaked into the new log")
    }
    try check("Description edits appear as Diff metadata") {
        let id = UUID()
        let initial = PlanTask(id: id, title: "Work", description: "Started", startMinute: 480, cycles: 1)
        var finalTask = initial
        finalTask.description = "Finished and checked"
        let rows = PlanDiffEngine.rows(
            initial: [initial],
            final: [FinalTaskSnapshot(task: finalTask, scheduledDate: "2026-09-02")],
            date: "2026-09-02"
        )
        try expect(rows.first?.changes.contains(.metadata) == true, "Description change was absent from Diff")
    }
    try check("ReFocus Plus spans midnight, ends after six hours and resets only at 08:00 Dhaka") {
        let start = try date("2026-12-13 19:00:00")
        let midnight = try date("2026-12-14 00:00:00")
        let end = try date("2026-12-14 01:00:00")
        let curfew = try date("2026-12-14 02:00:00")
        let oldReset = try date("2026-12-14 06:00:00")
        let reset = try date("2026-12-14 08:00:00")
        let phase = RefocusPlusPolicy.phase(at:startedAt:)
        try expect(phase(midnight, start) == .entertainment(until: end), "Midnight cut or restarted a session")
        try expect(phase(end, start) == .finished(until: reset), "Expired session could be restarted early")
        try expect(phase(curfew, start) == .curfew(until: reset), "Curfew did not override session")
        try expect(phase(curfew.addingTimeInterval(-1), curfew.addingTimeInterval(-3_600)) == .entertainment(until: curfew),
                   "Late session was not clipped to curfew")
        try expect(phase(oldReset, start) == .curfew(until: reset)
                   && phase(reset.addingTimeInterval(-1), nil) == .curfew(until: reset), "Curfew lifted early")
        try expect(phase(reset, start) == .ready, "Curfew and session did not reset at 08:00")
        try expect(phase(reset, reset) == .entertainment(until: reset.addingTimeInterval(6 * 3_600)),
                   "A session starting at reset should have six hours")
    }
    try check("Plus app enforcement targets Stremio after session expiry and adds Discord only during curfew") {
        let start = try date("2026-12-13 18:00:00")
        let finished = try date("2026-12-14 00:00:00")
        let curfew = try date("2026-12-14 02:00:00")
        let reset = try date("2026-12-14 08:00:00")
        let earliestExpiry = try date("2026-12-14 14:00:00")
        let phase = RefocusPlusPolicy.phase(at:startedAt:)
        try expect(phase(start, nil).appRestriction == nil && phase(start, start).appRestriction == nil,
                   "Apps must not be quit when ready or during an active session")
        let spent = phase(finished, start).appRestriction
        try expect(spent?.kind.bundleIDs == ["com.westbridge.stremio5-mac"] && spent?.deadline == reset,
                   "Only Stremio should be quit at session expiry")
        let night = phase(curfew, nil).appRestriction
        try expect(night?.kind.bundleIDs == ["com.westbridge.stremio5-mac", "com.hnc.Discord"] && night?.deadline == reset,
                   "Curfew must quit both apps even when no session ran")
        let scope = RefocusPlusPolicy.helperQuitScope(at:)
        try expect(scope(finished) == .entertainmentLimit
                   && scope(curfew.addingTimeInterval(-1)) == .entertainmentLimit
                   && scope(curfew) == .nightCurfew && scope(reset.addingTimeInterval(-1)) == .nightCurfew,
                   "The helper must never touch Discord outside curfew")
        try expect(scope(reset) == nil && scope(earliestExpiry.addingTimeInterval(-1)) == nil
                   && scope(earliestExpiry) == .entertainmentLimit && phase(reset, start).appRestriction == nil,
                   "Enforcement must stop at the reset, including an in-flight force quit")
    }
    try check("ReFocus Plus persists one session locally through reopen and refuses curfew starts") {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-plus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let url = temp.appendingPathComponent("refocus.sqlite3")
        let store = try RefocusStore(databaseURL: url, calendar: calendar)
        let curfew = try date("2026-12-13 03:00:00")
        let start = try date("2026-12-13 19:00:00")
        let expired = try date("2026-12-14 01:20:00")
        let reset = try date("2026-12-14 08:00:00")
        let deniedBeforeResetAt = try date("2026-12-14 07:59:59")
        let deniedCurfew = try store.confirmEntertainmentIfReady(at: curfew)
        let first = try store.confirmEntertainmentIfReady(at: start)
        let reopened = try RefocusStore(databaseURL: url, calendar: calendar)
        let persisted = try reopened.entertainmentStartedAt()
        let deniedActive = try reopened.confirmEntertainmentIfReady(at: start.addingTimeInterval(60))
        let deniedExpired = try reopened.confirmEntertainmentIfReady(at: expired)
        let deniedBeforeReset = try reopened.confirmEntertainmentIfReady(at: deniedBeforeResetAt)
        let next = try reopened.confirmEntertainmentIfReady(at: reset)
        try expect(deniedCurfew == nil && first == start && persisted == start, "Session did not persist or began during curfew")
        try expect(deniedActive == nil && deniedExpired == nil && deniedBeforeReset == nil && next == reset,
                   "Session restarted before reset or was still locked at 08:00")
    }
    try check("Entertainment requires consent and declines use the same hourly pool") {
        let now = try date("2026-12-13 19:10:00")
        let later = now.addingTimeInterval(21_600)
        let rule = "mangafire.to"
        var prompt = RefocusPlusPolicy.EntertainmentPrompt()
        func mode(_ phase: RefocusPlusPolicy.Phase, _ deferred: Bool) -> RefocusPlusPolicy.WebsiteMode {
            RefocusPlusPolicy.websiteMode(phase: phase, entertainmentRule: rule, hourlyRule: nil, deferred: deferred)
        }
        try expect(mode(.ready, false) == .ask && mode(.ready, true) == .hourly(rule), "An entertainment-only site bypassed consent or hourly fallback")
        try expect(mode(.entertainment(until: later), false) == .entertainment, "Confirmed entertainment was also hourly metered")
        try expect(mode(.finished(until: later), true) == .blocked && mode(.curfew(until: later), true) == .blocked,
                   "Hourly choice bypassed the lockout")
        try expect(RefocusPlusPolicy.websiteMode(phase: .entertainment(until: later), entertainmentRule: nil,
                                                hourlyRule: "instagram.com", deferred: false) == .hourly("instagram.com"),
                   "A verified session stopped tracking unrelated hourly sites")
        prompt.request(key: rule, site: rule, supportsHourly: true, at: now)
        let offer = try require(prompt.offer, "Missing offer")
        try expect(!prompt.respond(id: UUID(), at: now), "An old or unrelated prompt was accepted")
        try expect(!prompt.respond(id: offer.id, at: offer.deadline), "An expired offer was accepted")
        try expect(prompt.isDeferred(rule, at: offer.deadline) && prompt.offer == nil, "An ignored offer was not deferred")
        try expect(!prompt.isDeferred(rule, at: BrowserUsagePolicy.hour(containing: now).end),
                   "The next hour did not reset the request")
    }
    try check("Plus AI routes study, entertainment, and unknown titles without an AI closure") {
        let now = try date("2026-12-13 19:10:00")
        let later = now.addingTimeInterval(21_600)
        func route(_ verdict: RefocusPlusPolicy.WebsiteClassification, phase: RefocusPlusPolicy.Phase = .ready,
                   listed: Bool = true, deferred: Bool = false,
                   entertainmentEnabled: Bool = true) -> RefocusPlusPolicy.WebsiteMode {
            RefocusPlusPolicy.websiteMode(phase: phase, entertainmentRule: listed ? "youtube.com" : nil,
                                          hourlyRule: listed ? "youtube.com" : nil, deferred: deferred,
                                          classification: verdict, host: listed ? "youtube.com" : "video.example.org",
                                          entertainmentEnabled: entertainmentEnabled)
        }
        // Simulated API verdicts paired with the same domain and route.
        for (title, label, expected) in [
            ("Linear Algebra: Eigenvectors and Diagonalization", "productive", RefocusPlusPolicy.WebsiteMode.untracked),
            ("Funniest Celebrity Reaction Clips", "distracting", .hourlyWithOffer("youtube.com")),
            ("You Need to See This", "unsure", .hourly("youtube.com")),
        ] {
            let page = try require(BrowserAIPage(url: "https://www.youtube.com/watch?v=fixture", title: title), "Missing fixture page")
            try expect(page.title == title, "The classifier did not receive the video title")
            let json = Data("""
                {"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"\(label)"}]}]}
                """.utf8)
            let result = try YouTubeTitlePreview.decodeResponse(json)
            try expect(route(.init(result.verdict)) == expected, "Unexpected routing for \(title)")
        }
        try expect(route(.pending) == .checking, "The existing domain rule preempted AI classification")
        try expect(route(.distracting, deferred: true) == .hourly("youtube.com"), "Declining did not route to hourly")
        let distraction = route(.distracting, listed: false)
        try expect(distraction.offersEntertainment && distraction.hourlyDomain == "video.example.org",
                   "Unlisted entertainment must be metered before the popup is answered")
        let disabledOffer = route(.distracting, listed: false, entertainmentEnabled: false)
        try expect(!disabledOffer.offersEntertainment && disabledOffer.hourlyDomain == "video.example.org",
                   "Turning off offers disabled AI-based hourly tracking")
        try expect(route(.distracting, phase: .finished(until: later), listed: false) == .hourly("video.example.org"),
                   "AI-only page became untracked after the entertainment window")
        try expect(route(.distracting, phase: .curfew(until: later), listed: false) == .hourly("video.example.org"),
                   "AI-only page became untracked when the curfew prevented an offer")
        try expect(route(.distracting, listed: false, deferred: true) == .hourly("video.example.org"), "Unlisted entertainment did not enter the shared hourly budget")
        try expect(route(.productive, listed: false) == .untracked, "Unlisted study was wrongly metered")
        try expect(route(.productive, phase: .entertainment(until: later)) == .untracked, "A study title started hourly tracking during entertainment")
        try expect(route(.distracting, phase: .entertainment(until: later)) == .entertainment, "An active entertainment session was double-metered")
        try expect(route(.productive, phase: .curfew(until: later)) == .blocked, "AI bypassed configured curfew")
        try expect(route(.unsure, phase: .finished(until: later)) == .blocked, "AI bypassed configured session lockout")
        try expect(route(.off) == .ask, "Disabling AI changed the configured site prompt")
    }
    try check("An unanswered AI offer uses the existing shared hourly countdown") {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-ai-meter-\(UUID())")
        defer { try? FileManager.default.removeItem(at: temp) }
        let store = try RefocusStore(databaseURL: temp.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        let now = try date("2026-12-18 12:05:00")
        let social = BrowserUsageSession(host: "instagram.com", browserBundleID: "test", browserName: "Fixture",
                                         startedAt: now.addingTimeInterval(-40), lastSeenAt: now)
        try store.beginBrowserUsageSession(social)
        try store.finishBrowserUsageSession(social.id, at: now)
        let route = RefocusPlusPolicy.websiteMode(phase: .ready, entertainmentRule: nil, hourlyRule: nil,
                                                 deferred: false, classification: .distracting, host: "video.example.org")
        let domain = try require(route.hourlyDomain, "The AI offer did not provide a metered route")
        var prompt = RefocusPlusPolicy.EntertainmentPrompt()
        prompt.request(key: "video-fixture", site: domain, supportsHourly: true, at: now)
        let distracting = BrowserUsageSession(host: domain, browserBundleID: "test", browserName: "Fixture",
                                               startedAt: now, lastSeenAt: now)
        try store.beginBrowserUsageSession(distracting)
        let sample = now.addingTimeInterval(8)
        let budget = try store.browserUsageBudget(at: sample, activeSessionID: distracting.id, limitSeconds: 300)
        let remaining = BrowserUsagePolicy.remainingSeconds(limitSeconds: budget.limitSeconds,
                                                             reportedUsageSeconds: budget.used, trackingActive: true,
                                                             sampledAt: sample, now: sample)
        try expect(prompt.offer != nil && remaining == 252, "The countdown paused for the popup or reset earlier social usage")
        let started = try store.entertainmentStartedAt()
        try expect(started == nil, "Entertainment launched without consent")
    }
    try check("Closed tab history groups duplicates, retains the newest receipt and searches locally") {
        let start = try date("2026-12-13 19:10:00")
        let url = "https://www.youtube.com/watch?v=example"
        let older = ClosedBrowserTab(url: url, title: "Old title", browserBundleID: "com.brave.Browser",
                                     browserName: "Brave", closedAt: start)
        let newer = ClosedBrowserTab(url: url, title: "Focus tips", browserBundleID: "com.google.Chrome",
                                     browserName: "Chrome", closedAt: start.addingTimeInterval(10))
        let groups = ClosedTabHistory.entries(from: [older, newer])
        try expect(groups.count == 1 && groups.first?.latest == newer && groups.first?.count == 2,
                   "Repeated closures appeared as separate links or picked an old receipt")
        try expect(groups.first?.site == "youtube.com" && groups.first?.matches("focus chrome") == true
                   && groups.first?.matches("unrelated") == false, "History search misidentified a link")
    }
    try check("Entertainment rules stay compact and cover the configured sites without unrelated sites") {
        let sites = BrowserLimitSettings(trackedDomains: EntertainmentSiteDefaults.rules)
        try expect(sites.trackedDomains.count == 21, "Expected only the selected services and their known mirrors")
        for url in ["https://www.youtube.com/watch?v=123", "https://m.youtube.com/shorts/123",
                    "https://youtu.be/123", "https://mangafire.to/read/abc",
                    "https://reanime.to/watch/abc", "https://anikoto.cx/watch/abc",
                    "https://animepahe.com/anime/abc", "https://animekai.be/watch/abc"] {
            try expect(sites.trackedRule(for: url) != nil, "Missing entertainment target \(url)")
        }
        for url in ["https://github.com", "https://google.com", "https://kobo.com/en/ebooks/history",
                    "https://youtube.com.example.com/watch", "https://docs.google.com",
                    "https://hianime.to/watch/abc", "https://mangavyvy.com/"] {
            try expect(sites.trackedRule(for: url) == nil, "Unrelated URL matched \(url)")
        }
    }
    try check("Plus AI uses sites beyond the default list without sharing opaque URLs") {
        let video = BrowserAIPage(url: "https://www.youtube.com/watch?v=secret#fragment", title: "Linear Algebra - YouTube")
        try expect(video?.url == "https://www.youtube.com/watch" && video?.title == "Linear Algebra",
                   "Expected a route hint and title but no query or fragment")
        let other = BrowserAIPage(url: "https://video.example.org/docs/signed-share-id", title: "Intro")
        try expect(other?.url == "https://video.example.org/docs", "Expected host matching outside the defaults")
        let opaque = BrowserAIPage(url: "https://wiki.example.org/user-private-workspace?id=secret", title: "My work")
        try expect(opaque?.url == "https://wiki.example.org", "An unrecognized path must not be sent")
        for excluded in ["file:///Users/local/private.html", "chrome://settings", "http://127.0.0.1/activity",
                         "http://router.local/config", "https://me:hunter2@example.org",
                         "https://example.org/account/reset?token=secret"] {
            try expect(BrowserAIPage(url: excluded, title: "Sensitive") == nil, "Eligible private URL: \(excluded)")
        }
    }
    try check("YouTube title preview samples only video pages and bounds the title") {
        try expect(YouTubeTitlePreview.videoTitle(url: "https://www.youtube.com/watch?v=123", title: "  Binary   Search - YouTube") == "Binary Search",
                   "A YouTube video title was not captured and normalized")
        try expect(YouTubeTitlePreview.videoTitle(url: "https://m.youtube.com/shorts/123", title: "A Short") == "A Short",
                   "Shorts should be eligible for the YouTube dry run")
        let excluded = ["https://youtube.com/", "https://youtube.com/watchlater",
                        "https://www.facebook.com/watch", "https://instagram.com/reels",
                        "https://youtube.com.example.com/watch?v=123"]
        try expect(excluded.allSatisfy { YouTubeTitlePreview.videoTitle(url: $0, title: "Unrelated") == nil },
                   "An unrelated website or page was captured")
        try expect(YouTubeTitlePreview.normalizedTitle("YouTube") == nil
                   && YouTubeTitlePreview.normalizedTitle(String(repeating: "x", count: 1_000))?.count == 256,
                   "Generic titles or oversized titles were not handled")
    }
    try check("YouTube title preview accepts an exact completed verdict and keeps on uncertainty") {
        func result(status: String, content: [[String: String]]) throws -> YouTubeTitlePreview.Result {
            try YouTubeTitlePreview.decodeResponse(JSONSerialization.data(withJSONObject: [
                "status": status,
                "output": [["type": "message", "content": content]],
                "usage": ["input_tokens": 70, "output_tokens": 3, "total_tokens": 73],
            ]))
        }
        let distracting = ["type": "output_text", "text": "distracting"]
        let completed = try result(status: "completed", content: [distracting])
        try expect(completed.verdict == .distracting && completed.usage?.totalTokens == 73,
                   "The preview lost its verdict or API token usage")
        let incomplete = try result(status: "incomplete", content: [distracting])
        let invalid = try result(status: "completed", content: [["type": "output_text", "text": "not distracting"]])
        let refusal = try result(status: "completed", content: [distracting, ["type": "refusal"]])
        try expect(incomplete.verdict == .unsure && invalid.verdict == .unsure && refusal.verdict == .unsure,
                   "Incomplete, malformed, or refused output must not suggest closing")
    }
    try check("Social limit offers one 15-second grace, then closes unless an extension is granted") {
        let now = try date("2026-12-16 13:00:00")
        var prompt = BrowserExtensionPrompt()
        try expect(prompt.decision(at: now, extensionsRemaining: 0) == .close,
                   "An exhausted extension allowance must not delay closure")
        let deadline = now.addingTimeInterval(15)
        try expect(prompt.decision(at: now, extensionsRemaining: 3) == .offer(until: deadline),
                   "Available extensions should open a 15-second prompt")
        try expect(prompt.decision(at: now.addingTimeInterval(3), extensionsRemaining: 3) == .offer(until: deadline),
                   "Moving between tracked tabs must not renew the prompt")
        try expect(prompt.canAccept(until: deadline, at: now.addingTimeInterval(14))
                   && !prompt.canAccept(until: deadline, at: deadline)
                   && !prompt.canAccept(until: deadline.addingTimeInterval(1), at: now),
                   "Accept only the current offer before its deadline")
        try expect(prompt.decision(at: deadline, extensionsRemaining: 3) == .close
                   && prompt.decision(at: deadline.addingTimeInterval(10), extensionsRemaining: 3) == .close,
                   "An ignored prompt must not reopen on later polls in the same cooldown")
        prompt.reset()
        try expect(prompt.decision(at: deadline, extensionsRemaining: 2) == .offer(until: deadline.addingTimeInterval(15)),
                   "A newly exhausted budget should get a new offer")
        prompt.reset()
        let reset = now.addingTimeInterval(2)
        try expect(prompt.decision(at: now, extensionsRemaining: 3, resetAt: reset) == .offer(until: reset)
                   && !prompt.canAccept(until: reset, at: reset),
                   "An old-hour offer must not use an extension in the new hour")
    }
    try check("Three social extensions persist until the next Dhaka clock hour") {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-social-extensions-\(UUID())")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let db = temp.appendingPathComponent("refocus.sqlite3")
        let store = try RefocusStore(databaseURL: db, calendar: calendar)
        let now = try date("2026-12-16 12:05:00")
        let reset = try date("2026-12-16 13:00:00")
        let session = BrowserUsageSession(
            host: "instagram.com", browserBundleID: "com.brave.Browser", browserName: "Brave",
            startedAt: now.addingTimeInterval(-300), lastSeenAt: now, endedAt: now
        )
        try store.beginBrowserUsageSession(session)
        let before = try store.browserUsageBudget(at: now, limitSeconds: 300)
        try expect(before.used == 300 && before.availableAt == reset && before.extensionsRemaining == 3,
                   "The five-minute base budget should be in cooldown until 13:00")
        let first = try store.grantBrowserUsageExtension(at: now)
        let resumed = try store.browserUsageBudget(at: now, limitSeconds: 300)
        try expect(first && resumed.limitSeconds - resumed.used == 300 && resumed.availableAt == nil,
                   "One extension should immediately release five more minutes from cooldown")
        let second = try store.grantBrowserUsageExtension(at: now.addingTimeInterval(30))
        let third = try store.grantBrowserUsageExtension(at: now.addingTimeInterval(60))
        let reopened = try RefocusStore(databaseURL: db, calendar: calendar)
        let denied = try reopened.grantBrowserUsageExtension(at: reset.addingTimeInterval(-1))
        let full = try reopened.browserUsageBudget(at: reset.addingTimeInterval(-1), limitSeconds: 300)
        try expect(second && third && !denied && full.limitSeconds == 1_200 && full.extensionsRemaining == 0,
                   "Three grants should persist after restart, with no fourth grant")
        let expired = try reopened.browserUsageBudget(at: reset, limitSeconds: 300)
        let renewed = try reopened.grantBrowserUsageExtension(at: reset)
        let newHour = try reopened.browserUsageBudget(at: reset, limitSeconds: 300)
        try expect(expired.used == 0 && expired.extensionsRemaining == 3 && expired.limitSeconds == 300
                   && expired.availableAt == nil && renewed && newHour.extensionsRemaining == 2,
                   "All three grants and the base allowance should reset precisely at 13:00")
    }
    try check("An active session crossing a Dhaka hour counts only its new-hour portion") {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-social-hour-\(UUID())")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let store = try RefocusStore(databaseURL: temp.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        let boundary = try date("2026-12-16 00:00:00")
        let first = BrowserUsageSession(
            host: "instagram.com", browserBundleID: "com.brave.Browser", browserName: "Brave",
            startedAt: boundary.addingTimeInterval(-400), lastSeenAt: boundary.addingTimeInterval(-220)
        )
        let active = BrowserUsageSession(
            host: "youtube.com", browserBundleID: "com.google.Chrome", browserName: "Chrome",
            startedAt: boundary.addingTimeInterval(-150), lastSeenAt: boundary.addingTimeInterval(-2)
        )
        try store.beginBrowserUsageSession(first)
        try store.finishBrowserUsageSession(first.id, at: first.lastSeenAt)
        try store.beginBrowserUsageSession(active)
        let previous = try store.browserUsageBudget(at: boundary.addingTimeInterval(-1), activeSessionID: active.id, limitSeconds: 300)
        let current = try store.browserUsageBudget(at: boundary.addingTimeInterval(45), activeSessionID: active.id, limitSeconds: 300)
        try expect(previous.used == 329 && previous.availableAt == boundary,
                   "Combined prior-hour usage should remain blocked until midnight")
        try expect(current.used == 45 && current.availableAt == nil,
                   "The continuing tab should count only its 45 seconds after midnight")
    }
    try check("Fixed hourly limits keep the existing persisted minutes setting") {
        let data = Data(#"{"enabled":true,"minutesPerRollingHour":7,"trackedDomains":["facebook.com"]}"#.utf8)
        let settings = try JSONDecoder().decode(BrowserLimitSettings.self, from: data)
        let encoded = try JSONEncoder().encode(settings)
        try expect(settings.enabled && settings.minutesPerHour == 7 && settings.limitSeconds == 420
                   && String(decoding: encoded, as: UTF8.self).contains("\"minutesPerRollingHour\":7"),
                   "The update must preserve the prior saved allowance")
    }
    try check("Screen-break skips are durable and idempotent per six-hour block") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-break-skips-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        let first = try date("2026-09-02 05:25:00")
        let firstCount = try store.recordScreenBreakSkip(id: "08:00", at: first)
        let retryCount = try store.recordScreenBreakSkip(id: "08:00", at: first)
        _ = try store.recordScreenBreakSkip(id: "08:30", at: date("2026-09-02 05:40:00"))
        _ = try store.recordScreenBreakSkip(id: "09:00", at: date("2026-09-02 05:55:00"))
        let cappedCount = try store.recordScreenBreakSkip(id: "09:30", at: date("2026-09-02 05:59:00"))
        let morning = try date("2026-09-02 06:00:00")
        let noon = try date("2026-09-02 12:00:00")
        let evening = try date("2026-09-02 18:00:00")
        let midnight = try date("2026-09-03 00:00:00")
        let morningCount = try store.screenBreakSkipCount(on: morning)
        let noonCount = try store.screenBreakSkipCount(on: noon)
        let eveningCount = try store.screenBreakSkipCount(on: evening)
        let midnightCount = try store.screenBreakSkipCount(on: midnight)
        try expect(firstCount == 1, "First skip was not recorded")
        try expect(retryCount == 1, "Retry counted the same break twice")
        try expect(cappedCount == 3, "The persistence layer allowed more than three skips in one block")
        try expect(morningCount == 0, "Skip count did not reset at 06:00")
        try expect(noonCount == 0, "Skip count did not reset at 12:00")
        try expect(eveningCount == 0, "Skip count did not reset at 18:00")
        try expect(midnightCount == 0, "Skip count did not reset at midnight")
        _ = try store.recordScreenBreakSkip(id: "morning-1", at: morning)
        _ = try store.recordScreenBreakSkip(id: "morning-2", at: morning.addingTimeInterval(30 * 60))
        _ = try store.recordScreenBreakSkip(id: "morning-3", at: morning.addingTimeInterval(60 * 60))
        let morningCappedCount = try store.recordScreenBreakSkip(id: "morning-4", at: morning.addingTimeInterval(90 * 60))
        try expect(morningCappedCount == 3, "Morning block did not enforce its independent three-skip cap")
    }
    try check("One intention unlocks one cycle, with at most three per six-hour block") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-unplanned-work-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let databaseURL = temporary.appendingPathComponent("refocus.sqlite3")
        let store = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        let beforeMorning = try date("2026-09-14 05:59:00")
        let morning = try date("2026-09-14 06:00:00")
        let noon = try date("2026-09-14 12:00:00")
        let afternoon = try date("2026-09-14 13:30:00")
        let afternoonEnd = try date("2026-09-14 17:59:00")
        let evening = try date("2026-09-14 18:00:00")

        try expect(UnplannedWorkAllowance.blockIndex(at: beforeMorning, calendar: calendar) == 0, "00:00–06:00 block was misclassified")
        try expect(UnplannedWorkAllowance.blockIndex(at: morning, calendar: calendar) == 1, "06:00 boundary was misclassified")
        try expect(UnplannedWorkAllowance.blockIndex(at: noon, calendar: calendar) == 2, "12:00 boundary was misclassified")
        try expect(UnplannedWorkAllowance.blockIndex(at: evening, calendar: calendar) == 3, "18:00 boundary was misclassified")

        let start = afternoon.addingTimeInterval(7 * 60)
        do {
            _ = try store.recordUnplannedWork(intention: "  \n ", at: start)
            throw CheckFailure.failed("A blank intention unlocked work")
        } catch is RefocusStoreError {}
        let before = try store.unplannedWorkStatus(at: start)
        try expect(before.used == 0 && before.intentions.isEmpty, "A blank intention spent a cycle")

        let secondStart = try date("2026-09-14 14:00:00")
        let thirdStart = try date("2026-09-14 14:30:00")
        let end = try date("2026-09-14 15:00:00")
        let first = try store.recordUnplannedWork(intention: "  Draft the introduction ", at: start)
        let retry = try store.recordUnplannedWork(intention: "Do not overwrite the first answer", at: start.addingTimeInterval(1))
        try expect(first.used == 1 && first.activeUntil == secondStart && retry == first,
                   "One click did not grant exactly one cycle idempotently")
        try expect(first.intentions.first?.text == "Draft the introduction" && first.intentions.first?.cycleStart == afternoon,
                   "Today did not retain the intention at the wall-clock cycle start")
        let reopened = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        let restored = try reopened.unplannedWorkStatus(at: start.addingTimeInterval(60))
        try expect(restored == first, "The grant or intention did not survive reopening")
        let between = try reopened.unplannedWorkStatus(at: secondStart)
        try expect(between.used == 1 && between.activeUntil == nil, "A second cycle started without its own intention")
        _ = try reopened.recordUnplannedWork(intention: "Check the citations", at: secondStart)
        _ = try reopened.recordUnplannedWork(intention: "Rewrite the conclusion", at: thirdStart)
        let denied = try reopened.recordUnplannedWork(intention: "Fourth cycle", at: end)
        try expect(denied.used == 3 && denied.activeUntil == nil && denied.intentions.count == 3,
                   "A fourth cycle opened or appeared in Today")
        let renamed = try reopened.renameUnplannedWork(cycleStart: afternoon, to: "  Revise the opening  ")
        let afterRename = try RefocusStore(databaseURL: databaseURL, calendar: calendar).unplannedWorkStatus(at: end)
        try expect(renamed.text == "Revise the opening" && afterRename.intentions.first == renamed,
                   "The edited name was not saved at the original time")
        try expect(afterRename.used == denied.used && afterRename.activeUntil == denied.activeUntil
                   && Array(afterRename.intentions.dropFirst()) == Array(denied.intentions.dropFirst()),
                   "Renaming changed the allowance, release, or another entry")
        do {
            _ = try reopened.renameUnplannedWork(cycleStart: afternoon, to: " ")
            throw CheckFailure.failed("A blank rename was saved")
        } catch is RefocusStoreError {}
        let tasks = try reopened.tasks(on: start)
        let savedPlan = try reopened.loadPlan(date: start)
        try expect(tasks.isEmpty && savedPlan?.initialSegments.isEmpty != false,
                   "An intention was treated as a scheduled task or saved plan")

        let lateMorning = try date("2026-09-14 11:50:00")
        let morningRun = try store.recordUnplannedWork(intention: "Read notes", at: lateMorning)
        let eveningStatus = try reopened.unplannedWorkStatus(at: evening)
        let afternoonStatus = try reopened.unplannedWorkStatus(at: afternoonEnd)
        try expect(morningRun.used == 1 && morningRun.activeUntil == noon, "A grant crossed its six-hour boundary")
        try expect(afternoonStatus.used == 3 && eveningStatus.used == 0 && eveningStatus.intentions.count == 4,
                   "The quota did not reset at 18:00 or Today lost earlier intentions")
        let nextDay = try date("2026-09-15 12:00:00")
        let newAfternoon = try reopened.unplannedWorkStatus(at: nextDay)
        try expect(newAfternoon.used == 0 && newAfternoon.intentions.isEmpty, "Yesterday’s data carried into Today")

        let duringBreak = try date("2026-09-14 18:26:00")
        let cannotStart = try store.recordUnplannedWork(intention: "Not during the break", at: duringBreak)
        try expect(cannotStart.used == 0 && cannotStart.activeUntil == nil, "Unplanned work could start during a screen break")
        let gateEnd = try date("2026-09-15 23:00:00")
        let afterGate = try store.recordUnplannedWork(intention: "Not during the cutoff", at: gateEnd)
        try expect(afterGate.used == 0 && afterGate.activeUntil == nil, "Quota changed outside planning hours")

        let clock = WallClock(calendar: calendar)
        let focusPause = TemporaryBreakPolicy.planningPauseEnd(
            startedAt: end, clock: clock.snapshot(at: end),
            hasPendingScreenBreak: false, handledCycleStart: nil
        )
        try expect(afterRename.used == 3 && focusPause == end.addingTimeInterval(60),
                   "The one-minute pause was blocked by exhausted work allowance")
        let handledBreakTime = try date("2026-09-14 14:29:30")
        let handledClock = clock.snapshot(at: handledBreakTime)
        try expect(TemporaryBreakPolicy.planningPauseEnd(
            startedAt: handledBreakTime, clock: handledClock,
            hasPendingScreenBreak: false, handledCycleStart: handledClock.cycleStart
        ) == handledBreakTime.addingTimeInterval(60), "A handled periodic break blocked the planning pause")
        try expect(TemporaryBreakPolicy.planningPauseEnd(
            startedAt: handledBreakTime, clock: handledClock,
            hasPendingScreenBreak: false, handledCycleStart: nil
        ) == nil, "The planning pause bypassed a due periodic break")
        try expect(TemporaryBreakPolicy.planningPauseEnd(
            startedAt: end, clock: clock.snapshot(at: end),
            hasPendingScreenBreak: true, handledCycleStart: handledClock.cycleStart
        ) == nil, "The planning pause bypassed a pending late screen break")

        let breakStart = try date("2026-09-14 17:21:00")
        let screenBreakStart = try date("2026-09-14 17:25:00")
        try expect(
            TemporaryBreakPolicy.end(startedAt: breakStart, minutes: 5, nextScreenBreakAt: screenBreakStart) == screenBreakStart,
            "A temporary five-minute break did not yield to the next screen break"
        )
        try expect(
            TemporaryBreakPolicy.end(startedAt: breakStart, minutes: 1, nextScreenBreakAt: screenBreakStart) == breakStart.addingTimeInterval(60),
            "A one-minute break was incorrectly extended to the screen break"
        )
        try expect(
            TemporaryBreakPolicy.end(startedAt: screenBreakStart.addingTimeInterval(-15), minutes: 1,
                                     nextScreenBreakAt: screenBreakStart) == screenBreakStart,
            "A one-minute planning pause hid the beginning of a scheduled screen break"
        )
    }
    try check("Reminders persist, become due on half-hour boundaries, and stop after answers") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-reminders-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let databaseURL = temporary.appendingPathComponent("refocus.sqlite3")
        let store = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        let defaults = try store.reminders()
        try expect(defaults.contains(where: { $0.id == "weight" && $0.startMinute == 330 && $0.kind == .weight }), "05:30 Weight reminder was not seeded")
        try expect(defaults.contains(where: { $0.id == "hair-spray-1" && $0.startMinute == 330 }), "05:30 Hair Spray reminder was not seeded")
        try expect(defaults.contains(where: { $0.id == "hair-spray-2" && $0.startMinute == 1050 }), "17:30 Hair Spray reminder was not seeded")
        try expect(defaults.contains(where: { $0.kind == .cycleReview }), "Every-cycle review reminder was not seeded")

        let beforeHair = try date("2026-09-19 05:29:00")
        let hairTime = try date("2026-09-19 05:30:00")
        let beforeHairDue = try store.dueReminders(at: beforeHair)
        try expect(beforeHairDue.isEmpty, "Hair reminder appeared before its start time")
        let dueHair = try store.dueReminders(at: hairTime)
        try expect(dueHair.contains(where: { $0.reminder.id == "weight" }), "Weight reminder did not become due at 05:30")
        guard let hair = dueHair.first(where: { $0.reminder.id == "hair-spray-1" }) else {
            throw CheckFailure.failed("Hair reminder did not become due at 05:30")
        }
        _ = try store.answerReminder(hair, answer: "Yes", at: hairTime)
        let afterHairAnswer = try store.dueReminders(at: hairTime)
        try expect(afterHairAnswer.allSatisfy { $0.reminder.id != "hair-spray-1" }, "Answered reminder remained due")

        let cycleStart = try date("2026-09-19 06:00:00")
        let breakTime = try date("2026-09-19 06:25:00")
        let cycleDue = try store.dueReminders(at: breakTime, cycleStart: cycleStart)
        guard let cycle = cycleDue.first(where: { $0.reminder.kind == .cycleReview && $0.dueMinute == 360 }) else {
            throw CheckFailure.failed("Cycle review occurrence was not created for the completed cycle")
        }
        _ = try store.answerReminder(cycle, answer: "Solved two problems", at: breakTime)
        let afterCycleAnswer = try store.dueReminders(at: breakTime)
        try expect(afterCycleAnswer.allSatisfy { $0.id != cycle.id }, "Answered cycle review remained due")

        let afternoonCycleStart = try date("2026-09-19 15:00:00")
        let afternoonCycleTime = try date("2026-09-19 15:25:00")
        let oldBlockDue = try store.dueReminders(at: afternoonCycleTime, cycleStart: afternoonCycleStart)
        try expect(oldBlockDue.contains(where: { $0.reminder.kind == .cycleReview && $0.dueMinute == 900 }), "Terra cycle review was not created")
        let lunaCycleStart = try date("2026-09-19 18:00:00")
        let lunaCycleTime = try date("2026-09-19 18:25:00")
        let resetDue = try store.dueReminders(at: lunaCycleTime, cycleStart: lunaCycleStart)
        try expect(resetDue.contains(where: { $0.reminder.kind == .cycleReview && $0.dueMinute == 1080 }), "Luna cycle review was not created")
        try expect(resetDue.allSatisfy { $0.reminder.kind != .cycleReview || $0.dueMinute >= 1080 }, "A previous reset block's cycle review remained due")
        let midnightDue = try store.dueReminders(at: try date("2026-09-19 05:25:00"))
        try expect(midnightDue.allSatisfy { $0.reminder.kind != .cycleReview }, "Cycle review appeared in the pre-Sol block")
        try expect(ReminderResetBlock.forMinute(360)?.title == "Sol Block", "Sol reset block was not defined")
        try expect(ReminderResetBlock.forMinute(720)?.title == "Terra Block", "Terra reset block was not defined")
        try expect(ReminderResetBlock.forMinute(1080)?.title == "Luna Block", "Luna reset block was not defined")

        let custom = ReminderDefinition(
            title: "Water", question: "Did you drink water?", startMinute: 421,
            position: 10
        )
        try store.saveReminder(custom)
        let savedReminders = try store.reminders()
        try expect(savedReminders.contains(where: { $0.id == custom.id && $0.startMinute == 420 }), "Custom reminder did not persist on a half-hour boundary")
        try store.deleteReminder(id: custom.id)
        let reopened = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        let reopenedReminders = try reopened.reminders()
        try expect(reopenedReminders.allSatisfy { $0.id != custom.id }, "Deleted reminder reappeared after reopening")
        let hairFields = try reopened.fieldDefinitions().filter { $0.id == "hair-spray-1" || $0.id == "hair-spray-2" }
        try expect(hairFields.count == 2 && hairFields.allSatisfy { $0.kind == .triState }, "Hair Spray Daily checkboxes were not migrated")

        let rest = PlanTask(
            title: "Rest", startMinute: 330, cycles: 1,
            routineBlock: true, predefinedKind: .rest, predefinedKey: "rest-05"
        )
        let planned = PlanTask(title: "Planned work", startMinute: 360, cycles: 2, mvp: "Finish work")
        try expect(CycleReviewResolver.task(in: [rest, planned], at: 330) == nil, "Cycle review treated Rest as planned work")
        try expect(CycleReviewResolver.task(in: [rest, planned], at: 360)?.id == planned.id, "Cycle review did not resolve the occupying planned task")
    }
    try check("AI preferences and prompt usage stay local and day-scoped") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-ai-local-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        let defaultPreferences = try store.aiPreferences()
        try expect(defaultPreferences.contains("Sol Block") && defaultPreferences.contains("Terra Block") && defaultPreferences.contains("Luna Block"), "Default internal AI preferences were not seeded")
        try store.saveAIPreferences("# How I Work\n\n- Keep it short.")
        let savedPreferences = try store.aiPreferences()
        try expect(savedPreferences.contains("Keep it short"), "Internal AI preferences did not persist")
        let firstDay = try date("2026-09-03 10:30:00")
        let nextDay = try date("2026-09-04 10:30:00")
        try store.recordAIUsage(
            promptID: UUID(), on: firstDay,
            usage: AITokenUsage(inputTokens: 100, outputTokens: 25, totalTokens: 125, cachedInputTokens: 40)
        )
        let usage = try store.aiUsage(on: firstDay)
        try expect(usage.totalTokens == 125 && usage.cachedInputTokens == 40, "Prompt token usage was not persisted")
        let nextDayUsage = try store.aiUsage(on: nextDay)
        try expect(nextDayUsage == .zero, "AI token usage leaked into another day")
    }
    try check("Streamed AI tool calls follow output order, not opaque item IDs") {
        var order = AIResponseToolOrder()
        order.record(id: "aaa", outputIndex: 3)
        order.record(id: "zzz", outputIndex: 1)
        order.record(id: "mmm", outputIndex: 2)
        order.record(id: "zzz", outputIndex: 1)
        try expect(order.orderedIDs == ["zzz", "mmm", "aaa"], "Tool calls were reordered by ID or duplicated")
    }
    try check("AI task lists continue from the verified start instead of a model-guessed time") {
        var plan = try require(AISequentialPlan(prompt: """
        add tasks starting from 1:30 pm
        Starting from Eigenvector, here’s your 30-minute study cycle at 1× speed.
        1 0:00–0:30 Eigenvector: 0:00–30:00
        2 0:30–1:00 Eigenvector → Diagonalization
        """), "The requested start was not recognized")
        try expect(plan.nextMinute == 810 && !plan.hasWritten, "1:30 pm did not resolve to 13:30")
        let firstID = UUID()
        plan.recordVerifiedTask(id: firstID, endingAt: 840)
        try expect(plan.handledTaskIDs.contains(firstID), "A previously placed task could be matched again")
        try expect(plan.nextAvailableStart(cycles: 1, occupied: [810..<840]) == 840,
                   "Second task did not start at 14:00")
        plan.recordVerifiedTask(id: UUID(), endingAt: 870)
        try expect(plan.nextAvailableStart(cycles: 2, occupied: [870..<930]) == 930,
                   "Sequence did not skip an occupied slot")
        plan.recordVerifiedTask(id: UUID(), endingAt: 1_440)
        try expect(plan.nextAvailableStart(cycles: 1, occupied: []) == nil, "Sequence crossed midnight")
    }
    try check("AI sequences respect explicit individual times and 24-hour starts") {
        try expect(AISequentialPlan(prompt: "Add tasks starting at 13:30")?.nextMinute == 810,
                   "24-hour start was not recognized")
        try expect(AISequentialPlan(prompt: "Add tasks starting at 1:30 pm; 2 pm: review") == nil,
                   "Explicit per-task times were overridden")
        try expect(AISequentialPlan(prompt: "Schedule tasks starting at 13:30\n14:30 - Review") == nil,
                   "Explicit 24-hour task times were overridden")
        try expect(AISequentialPlan(prompt: "Add tasks starting at 12 am")?.nextMinute == 0,
                   "Midnight conversion failed")
    }
    try check("Duration expansion consumes an empty adjacent cycle without shifting later tasks") {
        let anchorID = UUID()
        let expanded = PlanTask(id: anchorID, title: "Current task", startMinute: 1_020, cycles: 2)
        let later = PlanTask(title: "Later task", startMinute: 1_080, cycles: 1)
        let result = try require(
            TimelineScheduler.tasksAfterExpanding(
                [expanded, later], taskID: anchorID, previousCycles: 1,
                protectedRanges: [300..<360, 660..<720, 1_020..<1_080, 1_380..<1_440]
            ),
            "An available 17:30–18:00 cycle was incorrectly rejected"
        )
        try expect(result.first(where: { $0.id == later.id })?.startMinute == 1_080, "Unrelated later work moved despite the free gap")
    }
    try check("Duration expansion pushes only the newly overlapping task chain") {
        let anchorID = UUID()
        let expanded = PlanTask(id: anchorID, title: "Current task", startMinute: 960, cycles: 2)
        let first = PlanTask(title: "First", startMinute: 990, cycles: 1)
        let second = PlanTask(title: "Second", startMinute: 1_020, cycles: 1)
        let unrelated = PlanTask(title: "Unrelated", startMinute: 1_140, cycles: 1)
        let result = try require(
            TimelineScheduler.tasksAfterExpanding(
                [expanded, first, second, unrelated], taskID: anchorID,
                previousCycles: 1, protectedRanges: []
            ),
            "The overlapping chain could not be shifted"
        )
        try expect(result.first(where: { $0.id == first.id })?.startMinute == 1_020, "First overlapping task did not move one cycle")
        try expect(result.first(where: { $0.id == second.id })?.startMinute == 1_050, "Second overlapping task did not preserve chain order")
        try expect(result.first(where: { $0.id == unrelated.id })?.startMinute == 1_140, "Work after the next free gap moved unnecessarily")
    }
    try check("Impossible duration expansion fails without a partial schedule") {
        let anchorID = UUID()
        let expanded = PlanTask(id: anchorID, title: "Current task", startMinute: 1_380, cycles: 2)
        let later = PlanTask(title: "Later task", startMinute: 1_410, cycles: 1)
        let result = TimelineScheduler.tasksAfterExpanding(
            [expanded, later], taskID: anchorID, previousCycles: 1, protectedRanges: []
        )
        try expect(result == nil, "Expansion past midnight should fail atomically")
    }
    try check("Full YouTube replaces the Shorts rule without resetting other limits") {
        let old = BrowserLimitSettings(enabled: true, minutesPerHour: 8,
                                       trackedDomains: ["facebook.com", "youtube.com/shorts", "example.com/only"])
        let migrated = old.includingAllYouTube
        try expect(migrated.enabled && migrated.minutesPerHour == 8
                   && migrated.trackedDomains.contains("example.com/only"),
                   "YouTube migration overwrote unrelated settings")
        for url in ["https://www.youtube.com/watch?v=abc", "https://m.youtube.com/shorts/abc",
                    "https://youtu.be/abc", "https://www.youtube-nocookie.com/embed/abc"] {
            try expect(migrated.trackedRule(for: url) != nil, "An ordinary YouTube link bypassed Website Limits")
        }
        try expect(!migrated.trackedDomains.contains("youtube.com/shorts"), "Migration left a redundant Shorts-only entry")
        let noYouTube = BrowserLimitSettings(trackedDomains: migrated.trackedDomains.filter { !BrowserLimitSettings.isYouTubeRule($0) })
        try expect(noYouTube.trackedRule(for: "https://www.youtube.com/watch?v=abc") == nil
                   && noYouTube.trackedRule(for: "https://www.facebook.com") != nil,
                   "Removing YouTube from a replacement list also changed unrelated sites")
    }
    try check("Browser limits, rolling usage, and closed tabs persist locally") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-browser-limits-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let databaseURL = temporary.appendingPathComponent("refocus.sqlite3")
        let store = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        let settings = BrowserLimitSettings(
            enabled: true, minutesPerHour: 5,
            trackedDomains: ["facebook.com", "instagram.com", "youtube.com/shorts"]
        )
        try store.saveBrowserLimitSettings(settings)
        let savedSettings = try store.browserLimitSettings()
        try expect(savedSettings == settings, "Browser settings did not read back")

        let now = try date("2026-08-04 12:00:00")
        let older = BrowserUsageSession(
            host: "facebook.com", browserBundleID: "com.brave.Browser", browserName: "Brave Browser",
            startedAt: now.addingTimeInterval(-500), lastSeenAt: now.addingTimeInterval(-260)
        )
        let active = BrowserUsageSession(
            host: "instagram.com", browserBundleID: "com.google.Chrome", browserName: "Google Chrome",
            startedAt: now.addingTimeInterval(-100), lastSeenAt: now.addingTimeInterval(-10)
        )
        try store.beginBrowserUsageSession(older)
        try store.finishBrowserUsageSession(older.id, at: now.addingTimeInterval(-260))
        try store.beginBrowserUsageSession(active)
        let used = try store.browserUsageSeconds(inLast: 3_600, at: now, activeSessionID: active.id)
        try expect(
            used == 340,
            "SQLite usage did not combine earlier and active browser sessions"
        )
        let closed = ClosedBrowserTab(
            url: "https://www.instagram.com/reel/example", title: "Saved Reel",
            browserBundleID: "com.google.Chrome", browserName: "Google Chrome", closedAt: now
        )
        try store.saveClosedBrowserTab(closed)

        let reopened = try RefocusStore(databaseURL: databaseURL, calendar: calendar)
        let reloadedSettings = try reopened.browserLimitSettings()
        let savedTabs = try reopened.recentClosedBrowserTabs()
        try expect(reloadedSettings == settings, "Browser settings did not survive reopening the database")
        try expect(savedTabs == [closed], "Closed tab history did not survive reopening the database")
    }
    try check("Local store stays inside the speed budget") {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("refocus-speed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let startupBeginning = DispatchTime.now().uptimeNanoseconds
        let store = try RefocusStore(databaseURL: temporary.appendingPathComponent("refocus.sqlite3"), calendar: calendar)
        let startupMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - startupBeginning) / 1_000_000
        let firstDay = try date("2026-08-07", format: "yyyy-MM-dd")
        let secondDay = try date("2026-08-08", format: "yyyy-MM-dd")
        let task = PlanTask(title: "Benchmark", startMinute: 1080, cycles: 1)
        try store.importLegacy(today: nil, tomorrow: nil, agenda: [AgendaTask(date: firstDay, task: task)], templates: [], streaks: [])
        var transactionTimes: [Double] = []
        for index in 0..<80 {
            let beginning = DispatchTime.now().uptimeNanoseconds
            try store.rescheduleTask(id: task.id, to: index.isMultiple(of: 2) ? secondDay : firstDay)
            transactionTimes.append(Double(DispatchTime.now().uptimeNanoseconds - beginning) / 1_000_000)
        }
        transactionTimes.sort()
        let p95 = transactionTimes[Int(Double(transactionTimes.count - 1) * 0.95)]
        try expect(startupMilliseconds < 200, "Warm store startup exceeded 200 ms (\(startupMilliseconds) ms)")
        try expect(p95 < 10, "SQLite transaction p95 exceeded 10 ms (\(p95) ms)")
    }
    print("\nAll \(checks) ReFocus core checks passed.")
} catch {
    fputs("ReFocus core check failed: \(error)\n", stderr)
    exit(1)
}
