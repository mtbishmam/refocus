import AppKit
import SwiftUI
import RefocusCore

struct MenuContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MenuClockStatus(model: model, clock: model.clockDisplay)
            Text(model.planMessage).font(.caption).foregroundStyle(.secondary)
                .lineLimit(2)
            Divider()
            MenuRestrictionTimers()
            Divider()
            if model.isArmed {
                Button("End Work") { model.stopWork() }
            } else {
                Button("Start Work") { model.startNow() }
                    .disabled(!model.isPlanReady)
                if !model.isPlanReady {
                    Text(model.planGateMessage)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(3)
                }
            }
            Button("Open Dashboard") {
                DashboardWindowController.shared.show(model: model)
            }
            Button("Workspace…") { WorkspaceLauncher.open() }
            Divider()
            Button("Quit ReFocus") { NSApp.terminate(nil) }
        }
        .padding()
        .frame(width: 300)
    }
}

private struct MenuRestrictionTimers: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let now = timeline.date
            VStack(alignment: .leading, spacing: 6) {
                if model.refocusPlusEnabled && model.plusEntertainmentEnabled {
                    switch RefocusPlusPolicy.phase(at: now, startedAt: model.entertainmentStartedAt) {
                    case .ready:
                        row("Entertainment", "Ready · asks first")
                    case .entertainment(let end):
                        row("Entertainment left", duration(until: end, now: now, hours: true))
                    case .finished(let until):
                        row("Entertainment locked", "Until \(EntertainmentEnforcer.deadlineText(until))")
                    case .curfew(let until):
                        row("Entertainment + Discord locked", "Until \(EntertainmentEnforcer.deadlineText(until))")
                    }
                }
                if model.browserLimitSettings.enabled {
                    let remaining = BrowserUsagePolicy.remainingSeconds(
                        limitSeconds: model.browserLimitBudgetSeconds,
                        reportedUsageSeconds: model.browserLimitUsageSeconds,
                        trackingActive: model.browserLimitActiveDomain != nil,
                        sampledAt: model.browserLimitSampledAt, now: now
                    )
                    HStack(spacing: 6) {
                        Text("Website Limits left").foregroundStyle(.secondary)
                        Spacer()
                        BrowserExtensionButton("+5m")
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        Text(duration(seconds: remaining)).fontWeight(.semibold)
                    }
                    row("Cooldown", model.browserLimitAvailableAt.map { duration(until: $0, now: now) } ?? "—")
                    if let issue = model.browserExtensionIssue {
                        Text(issue).foregroundStyle(.orange)
                    }
                } else {
                    row("Website Limits", "Off")
                    row("Cooldown", "—")
                }
            }
            .font(.caption)
            .monospacedDigit()
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold)
        }
    }

    private func duration(until end: Date, now: Date, hours: Bool = false) -> String {
        duration(seconds: max(0, Int(ceil(end.timeIntervalSince(now)))), hours: hours)
    }

    private func duration(seconds: Int, hours: Bool = false) -> String {
        hours ? String(format: "%d:%02d:%02d", seconds / 3_600, seconds / 60 % 60, seconds % 60)
              : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct BrowserExtensionButton: View {
    @EnvironmentObject private var model: AppModel
    let label: String

    init(_ label: String) { self.label = label }

    var body: some View {
        Button { model.extendBrowserLimit() } label: { Text(label).fixedSize() }
            .disabled(model.browserExtensionsRemaining == 0 || model.isGrantingBrowserExtension)
            .accessibilityLabel("Add five minutes to Website Limits")
            .accessibilityValue("\(model.browserExtensionsRemaining) extensions left")
            .help("Add five minutes to Website Limits. \(model.browserExtensionsRemaining) of \(BrowserUsagePolicy.maximumExtensions) extensions left until the next hour.")
    }
}

private struct BrowserExtensionControl: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                BrowserExtensionButton("+5 min")
                Spacer()
                Text("\(model.browserExtensionsRemaining)/\(BrowserUsagePolicy.maximumExtensions) extensions left")
                    .foregroundStyle(.secondary)
            }
            if let issue = model.browserExtensionIssue {
                Text(issue).foregroundStyle(.orange).font(.caption)
            }
        }
    }
}

private struct MenuClockStatus: View {
    @ObservedObject var model: AppModel
    @ObservedObject var clock: ClockDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.phaseTitle)
                    .font(.caption.bold())
                    .foregroundStyle(clock.snapshot.phase == .focus ? .green : .orange)
                Spacer()
                Text(model.countdownText).monospacedDigit().font(.title3.bold())
            }
            Text(model.currentTaskTitle).font(.headline).lineLimit(2)
        }
    }
}

struct DashboardView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $model.selectedDashboardTab) {
                Text("Agenda").tag(DashboardTab.agenda)
                Text("Today").tag(DashboardTab.today)
                Text("Tomorrow").tag(DashboardTab.tomorrow)
                Text("Daily").tag(DashboardTab.streaks)
                Text("Diff").tag(DashboardTab.diff)
                Text("Reminders").tag(DashboardTab.reminders)
                Text("Settings").tag(DashboardTab.settings)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 680)
            .padding(.top, 16)
            .padding(.bottom, 12)
            .onChange(of: model.selectedDashboardTab) { _, _ in
                withAnimation(.snappy(duration: 0.32)) {
                    model.dashboardTabDidChange()
                }
            }

            Group {
                if model.aiSplitPresented && model.selectedDashboardTab != .reminders {
                    GeometryReader { proxy in
                        let aiWidth = proxy.size.width * 0.5
                        HStack(spacing: 0) {
                            DashboardAIChatPanel()
                                .frame(minWidth: 0, idealWidth: aiWidth, maxWidth: aiWidth)
                                .frame(maxHeight: .infinity)
                            Divider()
                            dashboardContent(for: model.selectedDashboardTab)
                                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .clipped()
                        }
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.985, anchor: .center)))
                } else {
                    dashboardContent(for: model.selectedDashboardTab)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !model.aiSplitPresented || model.selectedDashboardTab == .reminders {
                HStack {
                    Spacer(minLength: 0)
                    AIComposer()
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .padding(.top, 2)
                .padding(.bottom, 8)
            }

        }
        .animation(.snappy(duration: 0.32), value: model.aiSplitPresented)
        .background(dashboardBackground)
        .frame(minWidth: 860, minHeight: 620)
        .alert("ReFocus", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var dashboardBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.075, green: 0.08, blue: 0.10)
            : Color(nsColor: .windowBackgroundColor)
    }

    @ViewBuilder
    private func dashboardContent(for tab: DashboardTab) -> some View {
        switch tab {
        case .agenda: AgendaView()
        case .today: PlanEditorView()
        case .tomorrow: TomorrowPlanView()
        case .streaks: StreaksView()
        case .diff: DiffView()
        case .reminders: RemindersView()
        case .settings: SettingsView()
        }
    }
}

private struct RemindersView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Reminders").font(.title2.bold())
                        Text("Unanswered reminders return during every screen break.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Add Reminder", systemImage: "plus") { model.addReminder() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(18)
                Divider()
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach($model.reminders) { $reminder in
                            ReminderEditorRow(reminder: $reminder)
                        }
                    }
                    .padding(16)
                }
            }
            .frame(minWidth: 350, idealWidth: 440, maxWidth: 560)

            VStack(spacing: 0) {
                if let active = model.activeReminder {
                    ReminderReplyCard(occurrence: active).id(active.id)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    Divider()
                }
                AIChatView()
                if model.weightAnalysisOffered {
                    WeightAnalysisActions().padding(.bottom, 10)
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ReminderReplyCard: View {
    @EnvironmentObject private var model: AppModel
    let occurrence: ReminderOccurrence
    @State private var reply = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(occurrence.reminder.title, systemImage: "bell.badge.fill").font(.headline)
                Spacer()
                Text(ReminderEditorRow.timeText(occurrence.dueMinute))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(model.reminderQuestion(for: occurrence)).font(.subheadline)
            HStack {
                if model.reminderExpectsYesNo(occurrence) {
                    Button("Yes") { model.answerReminder("Yes", occurrenceID: occurrence.id) }
                    Button("No") { model.answerReminder("No", occurrenceID: occurrence.id) }
                } else {
                    TextField(occurrence.reminder.kind == .weight ? "Weight in kg" : "Reply to reminder", text: $reply)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(submit)
                    Button("Save Reply", action: submit)
                        .disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if model.reminderIsSaving { ProgressView().controlSize(.small) }
            }
            .buttonStyle(.bordered)
            .disabled(model.reminderIsSaving)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }

    private func submit() {
        model.answerReminder(reply, occurrenceID: occurrence.id)
    }
}

private struct WeightAnalysisActions: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack {
            Button("Analyze weight against 75 kg goal") { model.requestWeightAnalysis() }
                .buttonStyle(.borderedProminent)
                .disabled(model.aiIsResponding)
            Button("Not Now") { model.dismissWeightAnalysis() }
        }
    }
}

private struct ReminderEditorRow: View {
    @EnvironmentObject private var model: AppModel
    @Binding var reminder: ReminderDefinition

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Reminder name", text: $reminder.title)
                    .font(.headline)
                    .textFieldStyle(.plain)
                Toggle("", isOn: $reminder.enabled).labelsHidden()
                Button(role: .destructive) { model.deleteReminder(reminder) } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
            }
            TextField("Question", text: $reminder.question, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...4)
            HStack(spacing: 10) {
                Picker("Type", selection: $reminder.kind) {
                    ForEach(ReminderKind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .frame(maxWidth: 180)
                if reminder.kind == .cycleReview {
                    Text("Runs after every cycle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Start", selection: $reminder.startMinute) {
                        ForEach(Array(stride(from: 0, through: 1410, by: 30)), id: \.self) { minute in
                            Text(Self.timeText(minute)).tag(minute)
                        }
                    }
                    .frame(maxWidth: 145)
                }
                Spacer()
            }
        }
        .padding(13)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08)))
        .onChange(of: reminder) { _, value in model.saveReminder(value) }
    }

    static func timeText(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }
}

private struct DashboardAIChatPanel: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("ReFocus AI", systemImage: "sparkles")
                    .font(.headline.bold())
                Spacer()
                if model.aiIsResponding { AIShimmerStatus(text: model.aiStatus) }
                Button {
                    withAnimation(.snappy(duration: 0.32)) {
                        model.closeAISplit()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.callout.weight(.semibold))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close ReFocus AI")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            Divider()
            AIChatView()
            AIComposer()
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct AIChatView: View {
    @EnvironmentObject private var model: AppModel

    private let bottomID = "refocus-ai-chat-bottom"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    if model.aiMessages.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "sparkles").font(.system(size: 34)).foregroundStyle(.blue)
                            Text(model.selectedDashboardTab == .reminders ? "Reminders + ReFocus AI" : "Plan with ReFocus AI")
                                .font(.title.bold())
                            Text(model.selectedDashboardTab == .reminders
                                 ? "Reply to a reminder above, or use the chat box to ask ReFocus AI about your plan or Daily data."
                                 : "Create, move, edit, or delete tasks and update present or historical Daily metrics.")
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 90)
                    }
                    ForEach(model.aiMessages) { message in
                        AIMessageView(message: message).id(message.id)
                    }
                    Color.clear.frame(height: 1).id(bottomID)
                }
                .frame(maxWidth: 980)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 32)
                .padding(.vertical, 26)
            }
            .onChange(of: model.aiMessages.count) { _, _ in
                withAnimation { proxy.scrollTo(bottomID, anchor: .bottom) }
            }
            .onChange(of: model.aiMessages.last?.text) { _, _ in
                proxy.scrollTo(bottomID, anchor: .bottom)
            }
            .onAppear { proxy.scrollTo(bottomID, anchor: .bottom) }
        }
    }
}

private struct AIMessageView: View {
    let message: AIChatMessage

    private var userContentWidth: CGFloat? {
        guard message.role == .user else { return nil }
        let font = NSFont.systemFont(ofSize: 16, weight: .regular)
        let widestLine = message.text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                (String(line) as NSString).size(withAttributes: [.font: font]).width
            }
            .max() ?? 0
        // The bubble has 20 points of padding on each side, leaving a
        // 406-point content area inside the 446-point total-width cap.
        return min(406, max(24, ceil(widestLine)))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if message.role == .user { Spacer(minLength: 0) }
            if message.role == .assistant {
                Image(systemName: "sparkles")
                    .frame(width: 34, height: 34)
                    .background(Color.blue.opacity(0.13), in: Circle())
                    .foregroundStyle(.blue)
            }
            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 12) {
                if !message.reasoningSummary.isEmpty {
                    DisclosureGroup("Thinking") {
                        Text(message.reasoningSummary)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(.top, 4)
                    }
                    .font(.caption.bold())
                } else if message.isStreaming && message.text.isEmpty {
                    AIShimmerStatus(text: "Thinking")
                }
                ForEach(message.toolActivity, id: \.self) { activity in
                    Label(activity, systemImage: activity.hasPrefix("Completed") ? "checkmark.circle.fill" : "gearshape.2")
                        .font(.caption)
                        .foregroundStyle(activity.hasPrefix("Completed") ? .green : .secondary)
                }
                if !message.text.isEmpty {
                    if message.role == .user {
                        Text(message.text)
                            .font(.system(size: 16, weight: .regular))
                            .lineSpacing(6)
                            .textSelection(.enabled)
                            .multilineTextAlignment(.leading)
                            .frame(width: userContentWidth, alignment: .leading)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 14)
                            .background(
                                Color.primary.opacity(0.052),
                                in: RoundedRectangle(cornerRadius: 26, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 26, style: .continuous)
                                    .stroke(Color.primary.opacity(0.045), lineWidth: 1)
                            }
                            .shadow(color: Color.black.opacity(0.035), radius: 8, y: 2)
                    } else {
                        FormattedAIText(markdown: message.text)
                    }
                    Button {
                        copyAIText(message.text)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .frame(width: 24, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("Copy this message")
                }
                if message.role == .assistant, message.tokenUsage.totalTokens > 0 {
                    Text("Prompt: \(message.tokenUsage.totalTokens.formatted()) tokens · \(message.tokenUsage.inputTokens.formatted()) in · \(message.tokenUsage.outputTokens.formatted()) out")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .textSelection(.enabled)
                }
            }
            .multilineTextAlignment(message.role == .user ? .trailing : .leading)
            // Keep user messages compact like ChatGPT while allowing the
            // assistant response to use the available reading width.
            .frame(
                maxWidth: message.role == .user ? 446 : 860,
                alignment: message.role == .user ? .trailing : .leading
            )
            if message.role == .assistant { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
    }
}

private func copyAIText(_ text: String) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
}

private struct FormattedAIText: View {
    let markdown: String

    var body: some View {
        // One Text surface is intentional: macOS can extend a mouse selection
        // across the full response only when paragraphs and list rows share a
        // single text-storage object.
        Text(attributedResponse)
            .font(.system(size: 16, weight: .regular))
            .lineSpacing(6)
        .textSelection(.enabled)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var attributedResponse: AttributedString {
        let blocks = MarkdownBlockParser.parse(markdown)
        var result = AttributedString()
        for (index, block) in blocks.enumerated() {
            var rendered = attributedBlock(block)
            if index < blocks.count - 1 { rendered += AttributedString("\n\n") }
            result += rendered
        }
        return result
    }

    private func attributedBlock(_ block: MarkdownBlock) -> AttributedString {
        switch block.kind {
        case .paragraph:
            return inline(block.lines[0])
        case .heading:
            var text = inline(block.lines[0])
            text.font = .system(size: block.level == 1 ? 20 : 17, weight: .semibold)
            return text
        case .bullets:
            return joinedList(block.lines, numbered: false)
        case .numbered:
            return joinedList(block.lines, numbered: true)
        case .quote:
            var text = AttributedString("▍ ") + inline(block.lines[0])
            text.foregroundColor = .secondary
            return text
        case .code:
            var text = AttributedString(block.lines.joined(separator: "\n"))
            text.font = .system(size: 14, design: .monospaced)
            return text
        }
    }

    private func joinedList(_ lines: [String], numbered: Bool) -> AttributedString {
        var result = AttributedString()
        for (index, line) in lines.enumerated() {
            let marker = numbered ? "\(index + 1). " : "• "
            result += AttributedString(marker) + inline(line)
            if index < lines.count - 1 { result += AttributedString("\n") }
        }
        return result
    }

    private func inline(_ value: String) -> AttributedString {
        (try? AttributedString(
            markdown: value,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(value)
    }
}

private struct MarkdownBlock: Identifiable {
    enum Kind {
        case paragraph
        case heading
        case bullets
        case numbered
        case quote
        case code
    }

    let id: Int
    let kind: Kind
    let lines: [String]
    let level: Int
}

private enum MarkdownBlockParser {
    static func parse(_ markdown: String) -> [MarkdownBlock] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [MarkdownBlock] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                index += 1
                continue
            }

            if trimmed.hasPrefix("```") {
                let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                index += 1
                var codeLines: [String] = []
                while index < lines.count {
                    if lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        index += 1
                        break
                    }
                    codeLines.append(lines[index])
                    index += 1
                }
                let displayedLines = language.isEmpty ? codeLines : ["\(language):"] + codeLines
                blocks.append(MarkdownBlock(id: blocks.count, kind: .code, lines: displayedLines, level: 0))
                continue
            }

            if let heading = headingText(trimmed) {
                blocks.append(MarkdownBlock(id: blocks.count, kind: .heading, lines: [heading.text], level: heading.level))
                index += 1
                continue
            }

            if let firstItem = listItem(trimmed) {
                let kind: MarkdownBlock.Kind = firstItem.number == nil ? .bullets : .numbered
                var items: [String] = []
                var item = firstItem
                repeat {
                    items.append(item.text)
                    index += 1
                    guard index < lines.count else { break }
                    guard let next = listItem(lines[index].trimmingCharacters(in: .whitespaces)),
                          (next.number == nil) == (firstItem.number == nil) else { break }
                    item = next
                } while index < lines.count
                blocks.append(MarkdownBlock(id: blocks.count, kind: kind, lines: items, level: 0))
                continue
            }

            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let next = lines[index].trimmingCharacters(in: .whitespaces)
                    guard next.hasPrefix(">") else { break }
                    quoteLines.append(String(next.dropFirst()).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                blocks.append(MarkdownBlock(id: blocks.count, kind: .quote, lines: [quoteLines.joined(separator: " ")], level: 0))
                continue
            }

            var paragraphLines = [line.trimmingCharacters(in: .whitespaces)]
            index += 1
            while index < lines.count {
                let next = lines[index]
                let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                guard !nextTrimmed.isEmpty,
                      !nextTrimmed.hasPrefix("```") && headingText(nextTrimmed) == nil,
                      listItem(nextTrimmed) == nil,
                      !nextTrimmed.hasPrefix(">") else { break }
                paragraphLines.append(nextTrimmed)
                index += 1
            }
            blocks.append(MarkdownBlock(id: blocks.count, kind: .paragraph, lines: [paragraphLines.joined(separator: " ")], level: 0))
        }

        return blocks
    }

    private static func headingText(_ line: String) -> (level: Int, text: String)? {
        let prefix = line.prefix { $0 == "#" }
        guard !prefix.isEmpty, prefix.count <= 6 else { return nil }
        let text = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (prefix.count, text)
    }

    private static func listItem(_ line: String) -> (number: Int?, text: String)? {
        if let marker = line.first, ["-", "*", "+"].contains(marker), line.dropFirst().first == " " {
            return (nil, String(line.dropFirst()).trimmingCharacters(in: .whitespaces))
        }
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        let remainder = line.dropFirst(digits.count)
        guard let marker = remainder.first, [".", ")"].contains(marker), remainder.dropFirst().first == " " else { return nil }
        return (Int(digits), String(remainder.dropFirst()).trimmingCharacters(in: .whitespaces))
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock

    var body: some View {
        switch block.kind {
        case .paragraph:
            inlineText(block.lines[0])
                .font(.system(size: 16, weight: .regular))
                .lineSpacing(6)
        case .heading:
            inlineText(block.lines[0])
                .font(.system(size: block.level == 1 ? 20 : 17, weight: .semibold))
                .padding(.top, 3)
        case .bullets:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(block.lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("•").font(.system(size: 16, weight: .semibold))
                        inlineText(line).font(.system(size: 16)).lineSpacing(5)
                    }
                }
            }
        case .numbered:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(block.lines.enumerated()), id: \.offset) { index, line in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(index + 1).").font(.system(size: 16).monospacedDigit())
                        inlineText(line).font(.system(size: 16)).lineSpacing(5)
                    }
                }
            }
        case .quote:
            HStack(alignment: .top, spacing: 10) {
                Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 3)
                inlineText(block.lines[0])
                    .font(.system(size: 16))
                    .lineSpacing(5)
                    .foregroundStyle(.secondary)
            }
        case .code:
            Text(block.lines.joined(separator: "\n"))
                .font(.system(size: 14, design: .monospaced))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func inlineText(_ value: String) -> Text {
        guard let attributed = try? AttributedString(markdown: value, options: .init(interpretedSyntax: .full)) else {
            return Text(value)
        }
        return Text(attributed)
    }
}

private final class AIComposerTextView: NSTextView {
    var onSend: (() -> Void)?
    var placeholder = "" {
        didSet {
            if oldValue != placeholder {
                needsDisplay = true
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }

        let origin = textContainerOrigin
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 16),
            .foregroundColor: NSColor.placeholderTextColor
        ]
        // A small gap leaves the insertion caret visibly before the first
        // placeholder glyph while retaining NSTextView's native baseline.
        (placeholder as NSString).draw(
            at: NSPoint(x: origin.x + 5, y: origin.y),
            withAttributes: attributes
        )
    }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        guard isReturn else {
            super.keyDown(with: event)
            return
        }

        if event.modifierFlags.contains(.shift) {
            // Use NSTextView's selection instead of appending to the bound
            // string so Shift+Return inserts exactly where the caret is.
            insertText("\n", replacementRange: selectedRange())
        } else {
            onSend?()
        }
    }
}

private struct AIComposerInput: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSend: () -> Void

    final class Coordinator: NSObject, NSTextViewDelegate {
        let parent: AIComposerInput
        weak var textView: AIComposerTextView?

        init(parent: AIComposerInput) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            textView.needsDisplay = true
            if parent.text != textView.string {
                parent.text = textView.string
            }
            // Keep the insertion point visible when pasted text exceeds the
            // composer's eight-line viewport. This also makes arrow-key
            // navigation scroll the editor instead of moving offscreen.
            textView.scrollRangeToVisible(textView.selectedRange())
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            textView?.scrollRangeToVisible(textView?.selectedRange() ?? NSRange(location: 0, length: 0))
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        let textView = AIComposerTextView()
        textView.delegate = context.coordinator
        textView.onSend = onSend
        textView.string = text
        textView.placeholder = placeholder
        textView.font = .systemFont(ofSize: 16)
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        // A 16-point combined inset around a 20-point line fills the
        // 36-point single-line editor evenly above and below.
        textView.textContainerInset = NSSize(width: 0, height: 8)
        textView.textContainer?.containerSize = NSSize(
            width: scrollView.contentSize.width,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.lineBreakMode = .byWordWrapping
        textView.textContainer?.maximumNumberOfLines = 0

        scrollView.documentView = textView
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? AIComposerTextView else { return }
        textView.onSend = onSend
        textView.placeholder = placeholder

        guard textView.string != text else { return }
        let selection = textView.selectedRange()
        textView.string = text
        let textLength = (textView.string as NSString).length
        let location = min(selection.location, textLength)
        textView.setSelectedRange(NSRange(location: location, length: 0))
        textView.scrollRangeToVisible(textView.selectedRange())
    }
}

private struct AIComposer: View {
    @EnvironmentObject private var model: AppModel

    private var inputHeight: CGFloat {
        let explicitLines = max(
            1,
            model.aiDraft.split(separator: "\n", omittingEmptySubsequences: false).count
        )
        return min(160, max(36, CGFloat(explicitLines) * 20 + 12))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
          HStack(alignment: .center, spacing: 10) {
            AIComposerInput(
                text: $model.aiDraft,
                placeholder: "Ask ReFocus to plan or update anything…"
            ) {
                model.sendAIMessage()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: inputHeight)
            if model.aiIsResponding {
                Button { model.cancelAIResponse() } label: {
                    Image(systemName: "stop.fill")
                        .frame(width: 30, height: 30)
                        .background(Color.primary, in: Circle())
                        .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                }.buttonStyle(.plain)
            } else {
                Button { model.sendAIMessage() } label: {
                    Image(systemName: "arrow.up")
                        .font(.headline.bold())
                        .frame(width: 30, height: 30)
                        .background(model.aiDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.secondary.opacity(0.35) : Color.primary, in: Circle())
                        .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                }
                .buttonStyle(.plain)
                .disabled(model.aiDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
          }
          Text("Today: \(model.aiDailyUsage.totalTokens.formatted()) tokens · \(model.aiDailyUsage.inputTokens.formatted()) in · \(model.aiDailyUsage.outputTokens.formatted()) out")
              .font(.caption2)
              .foregroundStyle(.secondary)
              .monospacedDigit()
              .padding(.horizontal, 2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(maxWidth: 900)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
    }
}

private struct AIShimmerStatus: View {
    let text: String
    @State private var phase = -1.0

    var body: some View {
        Text(text)
            .font(.callout.weight(.semibold))
            .foregroundStyle(.secondary)
            .overlay {
                LinearGradient(colors: [.clear, .primary.opacity(0.9), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 70)
                    .offset(x: phase * 150)
                    .mask(Text(text).font(.callout.weight(.semibold)))
            }
            .onAppear {
                withAnimation(.linear(duration: 1.25).repeatForever(autoreverses: false)) { phase = 1 }
            }
    }
}

private struct DiffView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Diff").font(.largeTitle.bold())
                        Text("First saved plan vs immutable 20:00 final").foregroundStyle(.secondary)
                    }
                    Spacer()
                    DatePicker("Date", selection: Binding(get: { model.diffDate }, set: { model.loadDiff(on: $0) }), displayedComponents: .date)
                        .labelsHidden().frame(width: 150)
                }
                HStack(spacing: 8) {
                    Text(profileLabel).diffBadge(.blue)
                    Text(finalLabel).diffBadge(finalColor)
                    Text(summaryLabel).diffBadge(.secondary)
                }
                HStack(spacing: 12) {
                    ForEach(PlanDiffChange.allCases, id: \.self) { change in Text(change.rawValue.capitalized).diffBadge(color(change)) }
                }.font(.caption)
                ForEach(PlanningSegment.allCases, id: \.self) { segment in
                    DiffSegmentView(
                        segment: segment,
                        date: MarkdownPlanCodec.isoDate(model.diffDate),
                        initial: model.diffInitialSnapshots?.initial[segment],
                        initialCapturedAt: model.diffInitialSnapshots?.initialCapturedAt[segment],
                        final: finalTasks(for: segment),
                        finalStatus: finalLabel
                    )
                }
            }.padding(18)
        }
        .task { model.loadDiff(on: model.diffDate) }
    }

    private var finalSnapshot: FinalPlanSnapshot? { if case .available(let value) = model.diffFinalSnapshot { value } else { nil } }
    private var profileLabel: String { (model.diffInitialSnapshots?.profile ?? finalSnapshot?.profile).map { "Profile: \($0.rawValue)" } ?? "Profile unavailable" }
    private var finalLabel: String {
        switch model.diffFinalSnapshot {
        case .pending: "Final snapshot pending"
        case .unavailable: "Final snapshot unavailable"
        case .available(let value): "Final: \(value.capturedAt.formatted(date: .omitted, time: .shortened))"
        }
    }
    private var finalColor: Color { if case .available = model.diffFinalSnapshot { return .green }; if case .pending = model.diffFinalSnapshot { return .orange }; return .red }
    private var allRows: [PlanDiffRow] { PlanDiffEngine.rows(initial: model.diffInitialSnapshots?.initial.values.flatMap { $0 } ?? [], final: finalSnapshot?.tasks ?? [], date: MarkdownPlanCodec.isoDate(model.diffDate)) }
    private var summaryLabel: String { PlanDiffChange.allCases.filter { $0 != .unchanged }.map { change in "\(allRows.filter { $0.changes.contains(change) }.count) \(change.rawValue)" }.filter { !$0.hasPrefix("0 ") }.joined(separator: " · ").ifEmpty("No changes") }
    private func finalTasks(for segment: PlanningSegment) -> [FinalTaskSnapshot]? {
        guard let snapshot = finalSnapshot else { return nil }
        let initialIDs = Set(model.diffInitialSnapshots?.initial[segment]?.map(\.id) ?? [])
        let allInitialIDs = Set(model.diffInitialSnapshots?.initial.values.flatMap { $0.map(\.id) } ?? [])
        return snapshot.tasks.filter {
            initialIDs.contains($0.id) ||
                (!allInitialIDs.contains($0.id) && $0.scheduledDate == MarkdownPlanCodec.isoDate(model.diffDate) && segment.contains($0.task))
        }
    }
    private func color(_ change: PlanDiffChange) -> Color { switch change { case .added: .green; case .removed: .red; case .moved: .orange; case .unchanged: .secondary; default: .blue } }
}

private struct DiffSegmentView: View {
    let segment: PlanningSegment
    let date: String
    let initial: [PlanTask]?
    let initialCapturedAt: Date?
    let final: [FinalTaskSnapshot]?
    let finalStatus: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text(segment.title).font(.title3.bold()); Spacer(); Text(totals).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Text(initialCapturedAt.map { "Initial · \($0.formatted(date: .omitted, time: .shortened))" }
                    ?? (initial == nil ? "Initial Plan" : "Default Initial · not saved"))
                    .frame(maxWidth: .infinity)
                Text("Final Plan").frame(maxWidth: .infinity)
                Color.clear.frame(width: 86)
            }
                .font(.caption.bold()).foregroundStyle(.secondary)
            if initial == nil {
                Text("Not initialized").font(.caption).foregroundStyle(.secondary).padding(8)
            }
            if final == nil {
                Text(finalStatus).font(.caption).foregroundStyle(.secondary).padding(8)
            } else {
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: 8) {
                        Group { if let task = row.initial { DiffTaskRow(task: task) } else { Text("—").foregroundStyle(.secondary) } }.frame(maxWidth: .infinity)
                        Group { if let state = row.final, !state.deleted { DiffTaskRow(task: state.task, scheduledDate: state.scheduledDate) } else { Text("—").foregroundStyle(.secondary) } }.frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: 3) { ForEach(Array(row.changes).sorted { $0.rawValue < $1.rawValue }, id: \.self) { Text($0.rawValue.capitalized).font(.caption2.bold()) } }.frame(width: 86, alignment: .leading)
                    }
                }
            }
        }.padding(12).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }
    private var rows: [PlanDiffRow] { PlanDiffEngine.rows(initial: initial ?? [], final: final ?? [], date: date) }
    private var totals: String {
        let rows = PlanDiffEngine.rows(initial: initial ?? [], final: final ?? [], date: date)
        return "\(initial?.count ?? 0) initial · \(final?.filter { !$0.deleted }.count ?? 0) final · \(rows.filter { !$0.changes.contains(.unchanged) }.count) changed"
    }
}

private struct DiffTaskRow: View {
    let task: PlanTask
    var scheduledDate: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: task.isComplete ? "checkmark.circle.fill" : "circle").foregroundStyle(task.isComplete ? .green : .secondary)
                Text("\(MarkdownPlanCodec.time(task.startMinute))–\(MarkdownPlanCodec.time(task.endMinute))").monospacedDigit().foregroundStyle(.secondary)
                Text(task.title).bold().lineLimit(1); Spacer(); Text("\(task.cycles)×").foregroundStyle(.secondary)
            }.font(.caption)
            Text("\(task.kind.rawValue) · \(task.priority) · \(task.difficulty)").font(.caption2).foregroundStyle(.secondary)
            if let scheduledDate { Text("Scheduled: \(scheduledDate)").font(.caption2).foregroundStyle(.secondary) }
            if let description = task.description, !description.isEmpty {
                Text("Description: \(description)").font(.caption2).lineLimit(4)
            }
            if !task.mvp.isEmpty { Text("MVP: \(task.mvp)").font(.caption2).lineLimit(2) }
            ForEach(task.coreTasks) { sub in Text("\(sub.isComplete ? "☑" : "☐") \(sub.title)").font(.caption2).lineLimit(1) }
        }.padding(7).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
    }
}

private extension View { func diffBadge(_ color: Color) -> some View { self.font(.caption.bold()).foregroundStyle(color).padding(.horizontal, 8).padding(.vertical, 4).background(color.opacity(0.14), in: Capsule()) } }
private extension String { func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self } }

private func taskVisible(
    _ task: PlanTask, showUser: Bool, showPredefined: Bool, showFixed: Bool
) -> Bool {
    if task.fixedRole != nil { return showFixed }
    if task.isRoutineBlock { return showPredefined }
    return showUser
}

private func planningSegment(for task: PlanTask) -> PlanningSegment {
    // Midnight tasks belong to the same dated plan, but are displayed in the
    // dedicated Midnight section rather than being mistaken for Morning work.
    // They do not create another planning gate.
    if task.hasScheduledTime && task.startMinute < PlanningSegment.morning.startMinute { return .lateNight }
    if task.startMinute < PlanningSegment.afternoon.startMinute { return .morning }
    if task.startMinute < PlanningSegment.evening.startMinute { return .afternoon }
    if task.startMinute < PlanningSegment.lateNight.startMinute { return .evening }
    return .lateNight
}

private func isMidnightTask(_ task: PlanTask) -> Bool {
    task.hasScheduledTime && task.startMinute < PlanningSegment.morning.startMinute
}

private struct UnscheduledBlockHeader: View {
    let taskCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Unscheduled").font(.headline)
            Text("No time assigned · \(taskCount) \(taskCount == 1 ? "task" : "tasks")")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 5)
    }
}

private struct MidnightBlockHeader: View {
    let taskCount: Int
    var addTask: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Midnight Block").font(.headline)
                Text("00:00–06:00 · \(taskCount) \(taskCount == 1 ? "task" : "tasks")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            if let addTask {
                Button(action: addTask) {
                    Label("Add Task", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 5)
    }
}

private struct PlanningBlockHeader: View {
    let segment: PlanningSegment
    let taskCount: Int
    var addTask: (() -> Void)?

    private var title: String { segment.title }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text("\(MarkdownPlanCodec.time(segment.startMinute))–\(MarkdownPlanCodec.time(segment.endMinute)) · \(taskCount) \(taskCount == 1 ? "task" : "tasks")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            if let addTask {
                Button(action: addTask) {
                    Label("Add Task", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 5)
    }
}

private struct UnplannedIntentionRows: View {
    @EnvironmentObject private var model: AppModel
    let segment: PlanningSegment

    var body: some View {
        let intentions = model.unplannedWorkStatus?.intentions ?? []
        ForEach(intentions.filter { (segment.startMinute..<segment.endMinute).contains($0.startMinute) }) { entry in
            UnplannedIntentionRow(entry: entry)
        }
    }
}

private struct UnplannedIntentionRow: View {
    @EnvironmentObject private var model: AppModel
    let entry: UnplannedWorkIntention
    @State private var editing = false
    @State private var draft = ""
    @State private var saving = false
    @State private var issue: String?

    var body: some View {
        let start = entry.startMinute
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(
                    "\(MarkdownPlanCodec.time(start))–\(MarkdownPlanCodec.time(start + 30)) · Unplanned intention",
                    systemImage: "bolt"
                )
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                Spacer()
                if !editing {
                    Button("Rename") {
                        draft = entry.text
                        issue = nil
                        editing = true
                        model.focusUnplannedWorkPrompt()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            if editing {
                HStack {
                    ScreenBreakAnswerField(
                        text: $draft, placeholder: "Unplanned work name",
                        accessibilityLabel: "Unplanned work name", submit: save
                    )
                    .frame(height: 26)
                    .padding(.horizontal, 6)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                    Button(saving ? "Saving…" : "Save") { save(draft) }
                        .buttonStyle(.borderedProminent)
                        .disabled(saving || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Cancel") { editing = false; issue = nil }
                        .disabled(saving)
                }
                if let issue { Text(issue).font(.caption).foregroundStyle(.red) }
            } else {
                Text(entry.text).textSelection(.enabled)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
    }

    private func save(_ value: String) {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !saving, !clean.isEmpty else { return }
        guard clean != entry.text else { editing = false; return }
        saving = true
        issue = nil
        Task { @MainActor in
            defer { saving = false }
            do {
                try await model.renameUnplannedWork(entry, to: clean)
                editing = false
            } catch {
                issue = "Could not rename this entry: \(error.localizedDescription)"
            }
        }
    }
}

private struct TaskVisibilityMenu: View {
    @Binding var showUser: Bool
    @Binding var showPredefined: Bool
    @Binding var showFixed: Bool

    var body: some View {
        Menu("Filter") {
            Toggle("User tasks", isOn: $showUser)
            Toggle("Predefined blocks", isOn: $showPredefined)
            Toggle("Fixed blocks", isOn: $showFixed)
            Divider()
            Button("Show All") {
                showUser = true
                showPredefined = true
                showFixed = true
            }
        }
    }
}

struct PlanEditorView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("todayFilterShowUser") private var showUserTasks = true
    @AppStorage("todayFilterShowPredefined") private var showPredefinedBlocks = true
    @AppStorage("todayFilterShowFixed") private var showFixedBlocks = true

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 7) {
                        Text("Today").font(.largeTitle.bold())
                    HStack(spacing: 7) {
                        headerTag(profileName, color: .secondary)
                        headerTag(model.activeScheduleBlockTitle, color: .blue)
                        headerTag(
                            "\(model.plannedCycles) planned cycles",
                            color: model.isPlanCommitted ? .green : .orange
                        )
                    }
                }
                Spacer()
                TaskVisibilityMenu(showUser: $showUserTasks, showPredefined: $showPredefinedBlocks, showFixed: $showFixedBlocks)
                Button {
                    model.toggleAllTasksCollapsed(model.tasks)
                } label: {
                    Label(
                        model.allTasksCollapsed(model.tasks) ? "Expand All" : "Collapse All",
                        systemImage: model.allTasksCollapsed(model.tasks) ? "rectangle.expand.vertical" : "rectangle.compress.vertical"
                    )
                }
                .buttonStyle(.borderless)
                Toggle("Hide Completed", isOn: $model.hideCompleted)
                    .toggleStyle(.checkbox)
                    .fixedSize(horizontal: true, vertical: false)
                if model.isEditingPlan {
                    if model.planMessage == "Today is planned." {
                        Button("Cancel") { model.cancelEditingPlan() }
                    }
                    Button("Add Task") { model.addTaskToToday() }
                    if !model.taskTemplates.isEmpty {
                        Menu("Use Template") {
                            ForEach(model.taskTemplates) { template in
                                Button(template.title) { model.addTemplateToToday(template) }
                            }
                        }
                    }
                    Button(model.isSavingPlan ? "Saving…" : "Save Plan") { model.savePlan() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.isPlanReady || model.isSavingPlan || (!model.planIsDirty && model.isPlanCommitted))
                        .help(model.planGateMessage)
                } else {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button("Reload") { model.reloadVault(force: true) }
                    Button("Edit Plan") { model.beginEditingPlan() }
                        .buttonStyle(.bordered)
                }
            }
            .padding()

            if model.tasks.isEmpty && model.unplannedWorkStatus?.intentions.isEmpty != false {
                ContentUnavailableView(
                    "Today has not been planned",
                    systemImage: "calendar.badge.exclamationmark",
                    description: Text("Schedule a task in this block and save Today to unlock work.")
                )
            } else if model.isEditingPlan || !model.isPlanCommitted {
                let visibleTasks = model.tasks.filter {
                    taskVisible($0, showUser: showUserTasks, showPredefined: showPredefinedBlocks, showFixed: showFixedBlocks)
                        && (!model.hideCompleted || !$0.isComplete)
                }
                ScrollView {
                    if visibleTasks.isEmpty && model.unplannedWorkStatus?.intentions.isEmpty != false {
                        FilteredTasksEmptyState {
                            showUserTasks = true
                            showPredefinedBlocks = true
                            showFixedBlocks = true
                            model.hideCompleted = false
                        }
                    } else {
                        LazyVStack(spacing: 12) {
                            let unscheduledTasks = visibleTasks.filter { !$0.hasScheduledTime }
                            if !unscheduledTasks.isEmpty {
                                UnscheduledBlockHeader(taskCount: unscheduledTasks.count)
                                ForEach(unscheduledTasks) { task in
                                    TaskEditorRow(task: taskBinding(for: task), cyclesChanged: { oldCycles in
                                        model.taskCyclesChanged(task.id, previousCycles: oldCycles)
                                    }, delete: {
                                        model.removeTask(id: task.id)
                                    }, addSubtask: {
                                        model.addSubtask(to: task.id)
                                    }, removeSubtask: { subtaskID in
                                        model.removeSubtask(taskID: task.id, subtaskID: subtaskID)
                                    }, saveTemplate: {
                                        model.saveTaskAsTemplate(task)
                                    })
                                    .id(task.id)
                                    .padding(.horizontal, 16)
                                    .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.09)))
                                }
                            }
                            let midnightTasks = visibleTasks.filter(isMidnightTask)
                            if !midnightTasks.isEmpty {
                                MidnightBlockHeader(taskCount: midnightTasks.count) {
                                    model.addTask(startingAt: 0, before: PlanningSegment.morning.startMinute)
                                }
                                ForEach(Array(midnightTasks.enumerated()), id: \.element.id) { index, task in
                                    TimelineInsertionControl { model.insertTask(before: task.id) }
                                    TaskEditorRow(task: taskBinding(for: task), cyclesChanged: { oldCycles in
                                        model.taskCyclesChanged(task.id, previousCycles: oldCycles)
                                    }, delete: {
                                        model.removeTask(id: task.id)
                                    }, addSubtask: {
                                        model.addSubtask(to: task.id)
                                    }, removeSubtask: { subtaskID in
                                        model.removeSubtask(taskID: task.id, subtaskID: subtaskID)
                                    }, saveTemplate: {
                                        model.saveTaskAsTemplate(task)
                                    })
                                    .id(task.id)
                                    .padding(.horizontal, 16)
                                    .background((task.displayColor ?? .none).swiftUIColor.opacity(task.displayColor == nil ? 0.055 : 0.13), in: RoundedRectangle(cornerRadius: 14))
                                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.09)))
                                    if index == midnightTasks.count - 1 {
                                        TimelineInsertionControl { model.insertTask(after: task.id) }
                                    }
                                }
                            }
                            ForEach(PlanningSegment.allCases, id: \.self) { segment in
                                let segmentTasks = visibleTasks.filter { $0.hasScheduledTime && !isMidnightTask($0) && planningSegment(for: $0) == segment }
                                PlanningBlockHeader(segment: segment, taskCount: segmentTasks.count) {
                                    model.addTask(in: segment)
                                }
                                UnplannedIntentionRows(segment: segment)
                                ForEach(Array(segmentTasks.enumerated()), id: \.element.id) { index, task in
                                    TimelineInsertionControl { model.insertTask(before: task.id) }
                                    TaskEditorRow(task: taskBinding(for: task), cyclesChanged: { oldCycles in
                                        model.taskCyclesChanged(task.id, previousCycles: oldCycles)
                                    }, delete: {
                                        model.removeTask(id: task.id)
                                    }, addSubtask: {
                                        model.addSubtask(to: task.id)
                                    }, removeSubtask: { subtaskID in
                                        model.removeSubtask(taskID: task.id, subtaskID: subtaskID)
                                    }, saveTemplate: {
                                        model.saveTaskAsTemplate(task)
                                    })
                                    .id(task.id)
                                    .padding(.horizontal, 16)
                                    .background((task.displayColor ?? .none).swiftUIColor.opacity(task.displayColor == nil ? 0.055 : 0.13), in: RoundedRectangle(cornerRadius: 14))
                                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.09)))
                                    if index == segmentTasks.count - 1 {
                                        TimelineInsertionControl { model.insertTask(after: task.id) }
                                    }
                                }
                            }
                        }
                        .padding()
                    }
                }
            } else {
                SavedPlanView()
            }

            if !model.validationIssues.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(model.validationIssues.enumerated()), id: \.offset) { _, issue in
                            Label(issue.description, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(model.isBlocking(issue) ? .red : .yellow)
                        }
                    }
                    .padding(.horizontal)
                }
                .frame(height: 38)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var profileName: String {
        "Manual Plan"
    }

    private func headerTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption.bold())
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }

    private func taskBinding(for task: PlanTask) -> Binding<PlanTask> {
        Binding(
            get: { model.tasks.first(where: { $0.id == task.id }) ?? task },
            set: { model.updateTodayTask($0) }
        )
    }
}

struct TomorrowPlanView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("tomorrowFilterShowUser") private var showUserTasks = true
    @AppStorage("tomorrowFilterShowPredefined") private var showPredefinedBlocks = true
    @AppStorage("tomorrowFilterShowFixed") private var showFixedBlocks = true

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Tomorrow").font(.largeTitle.bold())
                    Text(model.tomorrowDate.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .foregroundStyle(.secondary)
                    Text(model.tomorrowCycleSummary).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                TaskVisibilityMenu(showUser: $showUserTasks, showPredefined: $showPredefinedBlocks, showFixed: $showFixedBlocks)
                Button {
                    model.toggleAllTasksCollapsed(model.tomorrowTasks)
                } label: {
                    Label(
                        model.allTasksCollapsed(model.tomorrowTasks) ? "Expand All" : "Collapse All",
                        systemImage: model.allTasksCollapsed(model.tomorrowTasks) ? "rectangle.expand.vertical" : "rectangle.compress.vertical"
                    )
                }.buttonStyle(.borderless)
                Button("Add Task") { model.addTomorrowTask() }
                if !model.taskTemplates.isEmpty {
                    Menu("Use Template") {
                        ForEach(model.taskTemplates) { template in
                            Button(template.title) { model.addTemplateToTomorrow(template) }
                        }
                    }
                }
                Button(model.isSavingTomorrow ? "Saving…" : "Save Tomorrow") { model.saveTomorrowPlan() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.tomorrowIsReady || model.isSavingTomorrow || !model.tomorrowIsDirty)
            }
            .padding()

            ScrollView {
                LazyVStack(spacing: 12) {
                    let visibleTasks = model.tomorrowTasks.filter {
                        taskVisible($0, showUser: showUserTasks, showPredefined: showPredefinedBlocks, showFixed: showFixedBlocks)
                    }
                    let unscheduledTasks = visibleTasks.filter { !$0.hasScheduledTime }
                    if !unscheduledTasks.isEmpty {
                        UnscheduledBlockHeader(taskCount: unscheduledTasks.count)
                        ForEach(unscheduledTasks) { task in
                            TaskEditorRow(
                                task: taskBinding(for: task),
                                cyclesChanged: { oldCycles in model.taskCyclesChanged(task.id, previousCycles: oldCycles, tomorrow: true) },
                                delete: { model.removeTomorrowTask(id: task.id) },
                                addSubtask: { model.addTomorrowSubtask(to: task.id) },
                                removeSubtask: { model.removeTomorrowSubtask(taskID: task.id, subtaskID: $0) },
                                saveTemplate: { model.saveTaskAsTemplate(task) }
                            )
                            .id(task.id)
                            .padding(.horizontal, 16)
                            .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.09)))
                        }
                    }
                    let midnightTasks = visibleTasks.filter(isMidnightTask)
                    if !midnightTasks.isEmpty {
                        MidnightBlockHeader(taskCount: midnightTasks.count) {
                            model.addTomorrowTask(startingAt: 0, before: PlanningSegment.morning.startMinute)
                        }
                        ForEach(Array(midnightTasks.enumerated()), id: \.element.id) { index, task in
                            TimelineInsertionControl { model.insertTask(before: task.id, tomorrow: true) }
                            TaskEditorRow(
                                task: taskBinding(for: task),
                                cyclesChanged: { oldCycles in model.taskCyclesChanged(task.id, previousCycles: oldCycles, tomorrow: true) },
                                delete: { model.removeTomorrowTask(id: task.id) },
                                addSubtask: { model.addTomorrowSubtask(to: task.id) },
                                removeSubtask: { model.removeTomorrowSubtask(taskID: task.id, subtaskID: $0) },
                                saveTemplate: { model.saveTaskAsTemplate(task) }
                            )
                            .id(task.id)
                            .padding(.horizontal, 16)
                            .background((task.displayColor ?? .none).swiftUIColor.opacity(task.displayColor == nil ? 0.055 : 0.13), in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.09)))
                            if index == midnightTasks.count - 1 {
                                TimelineInsertionControl { model.insertTask(after: task.id, tomorrow: true) }
                            }
                        }
                    }
                    ForEach(PlanningSegment.preplannedCases, id: \.self) { segment in
                        let segmentTasks = visibleTasks.filter { $0.hasScheduledTime && !isMidnightTask($0) && planningSegment(for: $0) == segment }
                        PlanningBlockHeader(segment: segment, taskCount: segmentTasks.count) {
                            model.addTomorrowTask(in: segment)
                        }
                        ForEach(Array(segmentTasks.enumerated()), id: \.element.id) { index, task in
                            TimelineInsertionControl { model.insertTask(before: task.id, tomorrow: true) }
                            TaskEditorRow(
                                task: taskBinding(for: task),
                                cyclesChanged: { oldCycles in model.taskCyclesChanged(task.id, previousCycles: oldCycles, tomorrow: true) },
                                delete: { model.removeTomorrowTask(id: task.id) },
                                addSubtask: { model.addTomorrowSubtask(to: task.id) },
                                removeSubtask: { model.removeTomorrowSubtask(taskID: task.id, subtaskID: $0) },
                                saveTemplate: { model.saveTaskAsTemplate(task) }
                            )
                            .id(task.id)
                            .padding(.horizontal, 16)
                            .background((task.displayColor ?? .none).swiftUIColor.opacity(task.displayColor == nil ? 0.055 : 0.13), in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.09)))
                            if index == segmentTasks.count - 1 {
                                TimelineInsertionControl { model.insertTask(after: task.id, tomorrow: true) }
                            }
                        }
                    }
                }.padding()
            }

            if !model.tomorrowValidationIssues.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(model.tomorrowValidationIssues.enumerated()), id: \.offset) { _, issue in
                            Label(issue.description, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(issue.severity == .error ? .red : .yellow)
                        }
                    }.padding(.horizontal)
                }.frame(height: 38)
            }
        }
    }

    private func taskBinding(for task: PlanTask) -> Binding<PlanTask> {
        Binding(
            get: { model.tomorrowTasks.first(where: { $0.id == task.id }) ?? task },
            set: { model.updateTomorrowTask($0) }
        )
    }
}

private struct TaskEditorRow: View {
    @EnvironmentObject private var model: AppModel
    @Binding var task: PlanTask
    var cyclesChanged: (Int) -> Void
    var delete: () -> Void
    var addSubtask: () -> Void
    var removeSubtask: (UUID) -> Void
    var saveTemplate: () -> Void

    private let priorities = ["Do/Die", "High", "Medium", "Low"]
    private let difficulties = ["Hard", "Moderate", "Easy"]
    @FocusState private var taskNameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                Toggle("", isOn: $task.isComplete).labelsHidden()
                Text(task.hasScheduledTime
                    ? MarkdownPlanCodec.time(task.startMinute) + "–" + MarkdownPlanCodec.time(task.endMinute)
                    : "No time")
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 112, alignment: .leading)
                Text(task.title)
                    .font(.headline)
                    .lineLimit(2)
                    .layoutPriority(1)
                Spacer()
                Button("Delete", role: .destructive, action: delete)
                    .buttonStyle(.borderless)
                Button { model.toggleCollapsed(task.id) } label: {
                    Image(systemName: model.collapsedTaskIDs.contains(task.id) ? "chevron.down" : "chevron.up")
                        .frame(width: 56, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if !model.collapsedTaskIDs.contains(task.id) {
              editorField("Task name") {
                TextField("Rename this task", text: $task.title)
                    .textFieldStyle(.roundedBorder)
                    .font(.headline)
                    .disabled(task.fixedRole != nil)
                    .focused($taskNameFocused)
              }
              editorField("Description · optional") {
                TextField("Notes, context, or instructions", text: Binding(
                    get: { task.description ?? "" },
                    set: { task.description = $0.isEmpty ? nil : $0 }
                ), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...5)
              }
              LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 140), alignment: .top)],
                alignment: .leading,
                spacing: 14
              ) {
                editorField("Start") {
                    if task.fixedRole != nil || task.isRoutineBlock {
                        TimeEditorField(minute: $task.startMinute)
                            .disabled(task.fixedRole != nil)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(alignment: .center, spacing: 8) {
                            Toggle("Scheduled", isOn: Binding(
                                get: { task.hasScheduledTime },
                                set: { task.timeAssigned = $0 ? nil : false }
                            ))
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            if task.hasScheduledTime { TimeEditorField(minute: $task.startMinute) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    }
                }
                editorField("Priority") {
                    Picker("", selection: $task.priority) {
                    ForEach(priorities, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                editorField("Difficulty") {
                    Picker("", selection: $task.difficulty) {
                    ForEach(difficulties, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                editorField("Kind") {
                    Picker("", selection: $task.kind) {
                        Text("Normal").tag(TaskKind.normal)
                        Text("Contest").tag(TaskKind.contest)
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(task.fixedRole != nil)
                }
                editorField("Duration") {
                    Stepper(
                        "\(task.cycles) cycle\(task.cycles == 1 ? "" : "s")",
                        value: $task.cycles,
                        in: durationRange
                    )
                    .onChange(of: task.cycles) { oldCycles, _ in
                        task.durationMinutes = nil
                        cyclesChanged(oldCycles)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                editorField("Color") {
                    Picker("", selection: Binding(
                        get: { task.displayColor ?? TaskDisplayColor.none },
                        set: { task.displayColor = $0 == TaskDisplayColor.none ? nil : $0 }
                    )) {
                        ForEach(TaskDisplayColor.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
              }

              editorField(task.quickCapture == true ? "Optional MVP · MCP quick task" : "MVP · completion definition") {
                TextField(task.quickCapture == true ? "Optional" : "Describe exactly what must be true for this task to count as complete", text: $task.mvp, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...4)
              }

              if !task.isRoutineBlock {
              VStack(alignment: .leading, spacing: 8) {
                    HStack {
                    Text(task.quickCapture == true ? "SUBTASKS · optional" : "SUBTASKS · at least three")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Save as Template", action: saveTemplate)
                        .buttonStyle(.borderless)
                    Button("Add Subtask", action: addSubtask)
                        .buttonStyle(.borderless)
                    }
                    ForEach(Array(task.coreTasks.indices), id: \.self) { index in
                        if !model.hideCompleted || !task.coreTasks[index].isComplete {
                          HStack(spacing: 8) {
                            Toggle("", isOn: $task.coreTasks[index].isComplete).labelsHidden()
                            Text("\(index + 1).").foregroundStyle(.secondary).frame(width: 20, alignment: .trailing)
                            TextField("Name subtask \(index + 1)", text: $task.coreTasks[index].title)
                                .textFieldStyle(.roundedBorder)
                            Button(role: .destructive) {
                                removeSubtask(task.coreTasks[index].id)
                            } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .disabled(task.coreTasks.count <= (task.quickCapture == true ? 0 : 3))
                          }
                        }
                    }
              }
              .padding(.leading, 30)
              }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .onAppear {
            if model.requestedTaskNameFocusID == task.id {
                taskNameFocused = true
                model.requestedTaskNameFocusID = nil
            }
        }
        .onChange(of: model.requestedTaskNameFocusID) { _, requested in
            if requested == task.id {
                taskNameFocused = true
                model.requestedTaskNameFocusID = nil
            }
        }
    }

    private var durationRange: ClosedRange<Int> {
        switch task.fixedRole {
        case .planTomorrow: 1...2
        case .dayAnalysis, .revision: 1...1
        case nil: task.isRoutineBlock ? 1...10 : 1...4
        }
    }

    private func editorField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label.uppercased())
                .font(.caption2.bold())
                .foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TimelineInsertionControl: View {
    let insert: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: insert) {
            HStack(spacing: 8) {
                Rectangle().frame(height: 1)
                Label("Insert task", systemImage: "plus.circle.fill").fixedSize()
                Rectangle().frame(height: 1)
            }
            .font(.caption.bold())
            .foregroundStyle(.blue)
        }
        .buttonStyle(.plain)
        .opacity(hovering ? 1 : 0.001)
        .frame(maxWidth: .infinity, minHeight: 12)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .accessibilityLabel("Insert task here")
    }
}

private struct SavedPlanView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("todayFilterShowUser") private var showUserTasks = true
    @AppStorage("todayFilterShowPredefined") private var showPredefinedBlocks = true
    @AppStorage("todayFilterShowFixed") private var showFixedBlocks = true

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                let visibleTasks = model.tasks.filter {
                    taskVisible($0, showUser: showUserTasks, showPredefined: showPredefinedBlocks, showFixed: showFixedBlocks)
                        && (!model.hideCompleted || !$0.isComplete)
                }
                if visibleTasks.isEmpty && !model.tasks.isEmpty && model.unplannedWorkStatus?.intentions.isEmpty != false {
                    FilteredTasksEmptyState {
                        showUserTasks = true
                        showPredefinedBlocks = true
                        showFixedBlocks = true
                        model.hideCompleted = false
                    }
                } else {
                    let unscheduledTasks = visibleTasks.filter { !$0.hasScheduledTime }
                    if !unscheduledTasks.isEmpty {
                        UnscheduledBlockHeader(taskCount: unscheduledTasks.count)
                        ForEach(unscheduledTasks) { task in
                            SavedTaskCard(task: task, isCurrent: false)
                        }
                    }
                    let midnightTasks = visibleTasks.filter(isMidnightTask)
                    if !midnightTasks.isEmpty {
                        MidnightBlockHeader(taskCount: midnightTasks.count)
                        ForEach(Array(midnightTasks.enumerated()), id: \.element.id) { index, task in
                            TimelineInsertionControl { model.insertTask(before: task.id) }
                            SavedTaskCard(task: task, isCurrent: task.id == model.executionTask?.id)
                            if index == midnightTasks.count - 1 {
                                TimelineInsertionControl { model.insertTask(after: task.id) }
                            }
                        }
                    }
                    ForEach(PlanningSegment.allCases, id: \.self) { segment in
                        let segmentTasks = visibleTasks.filter { $0.hasScheduledTime && !isMidnightTask($0) && planningSegment(for: $0) == segment }
                        PlanningBlockHeader(segment: segment, taskCount: segmentTasks.count)
                        UnplannedIntentionRows(segment: segment)
                        ForEach(Array(segmentTasks.enumerated()), id: \.element.id) { index, task in
                            TimelineInsertionControl { model.insertTask(before: task.id) }
                            SavedTaskCard(task: task, isCurrent: task.id == model.executionTask?.id)
                            if index == segmentTasks.count - 1 {
                                TimelineInsertionControl { model.insertTask(after: task.id) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
    }
}

private struct SavedTaskCard: View {
    @EnvironmentObject private var model: AppModel
    let task: PlanTask
    let isCurrent: Bool
    @State private var rescheduleDate = Date()
    @State private var showingReschedule = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Button { model.toggleTaskCompletion(task.id) } label: {
                    Image(systemName: task.isComplete ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(task.isComplete ? .green : .secondary)
                }.buttonStyle(.plain)
                Text(task.hasScheduledTime
                    ? MarkdownPlanCodec.time(task.startMinute) + "–" + MarkdownPlanCodec.time(task.endMinute)
                    : "No time")
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 112, alignment: .leading)
                Text(task.title).font(.headline)
                tag(task.priority, color: priorityColor)
                tag(task.difficulty, color: difficultyColor)
                Spacer()
                if !task.isComplete && task.fixedRole == nil {
                    Button("Reschedule") {
                        rescheduleDate = WallClock.dhakaCalendar().date(byAdding: .day, value: 1, to: model.now) ?? model.now
                        showingReschedule = true
                    }
                    .buttonStyle(.borderless)
                }
                Button("Delete", role: .destructive) {
                    model.removeTask(id: task.id, autosave: true)
                }
                .buttonStyle(.borderless)
                Button { model.toggleCollapsed(task.id) } label: {
                    Image(systemName: model.collapsedTaskIDs.contains(task.id) ? "chevron.down" : "chevron.up")
                        .frame(width: 56, height: 44)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if !model.collapsedTaskIDs.contains(task.id) {
              if !task.mvp.isEmpty { Text("MVP → \(task.mvp)").font(.subheadline) }
              ForEach(Array(task.coreTasks.enumerated()), id: \.element.id) { index, core in
                if !model.hideCompleted || !core.isComplete {
                HStack(spacing: 8) {
                    Button { model.toggleSubtaskCompletion(taskID: task.id, subtaskID: core.id) } label: {
                        Image(systemName: core.isComplete ? "checkmark.square.fill" : "square")
                    }.buttonStyle(.plain)
                    Text("\(index + 1). \(core.title)")
                }
                .font(.caption)
                .foregroundStyle(core.isComplete ? .green : .secondary)
                .padding(.leading, 28)
                }
              }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isCurrent ? Color.orange.opacity(0.20) : (task.displayColor ?? .none).swiftUIColor.opacity(task.displayColor == nil ? 0.055 : 0.13),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(isCurrent ? Color.orange.opacity(0.35) : Color.primary.opacity(0.08)))
        .sheet(isPresented: $showingReschedule) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Reschedule \(task.title)").font(.title2.bold())
                DatePicker(
                    "Date", selection: $rescheduleDate,
                    in: WallClock.dhakaCalendar().startOfDay(for: model.now)...,
                    displayedComponents: .date
                )
                HStack {
                    Spacer()
                    Button("Cancel") { showingReschedule = false }
                    Button("Reschedule") {
                        model.rescheduleTask(task.id, to: rescheduleDate)
                        showingReschedule = false
                    }.buttonStyle(.borderedProminent)
                }
            }.padding(24).frame(width: 420)
        }
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.bold())
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
    }

    private var priorityColor: Color {
        switch task.priority {
        case "Do/Die": .red
        case "High": .orange
        case "Medium": .blue
        default: .secondary
        }
    }

    private var difficultyColor: Color {
        switch task.difficulty {
        case "Hard": .red
        case "Moderate": .purple
        default: .green
        }
    }
}

private struct TimeEditorField: View {
    @Binding var minute: Int

    var body: some View {
        Picker("Start time", selection: $minute) {
            ForEach(options, id: \.self) { value in
                Text(MarkdownPlanCodec.time(value)).tag(value)
            }
        }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 82)
    }

    private var options: [Int] {
        var values = Array(stride(from: 0, through: 23 * 60 + 30, by: 30))
        if !values.contains(minute) { values.append(minute); values.sort() }
        return values
    }
}

private enum AgendaRange: String, CaseIterable, Identifiable {
    case week = "1 Week"
    case month = "1 Month"
    case all = "All Time"
    var id: Self { self }
}

private enum AgendaPriority: String, CaseIterable, Identifiable {
    case all = "All Priorities"
    case doDie = "Do/Die"
    case high = "High"
    case medium = "Medium"
    case low = "Low"

    var id: Self { self }

    func includes(_ task: PlanTask) -> Bool {
        self == .all || task.priority == rawValue
    }
}

private struct FilteredTasksEmptyState: View {
    let showAll: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No tasks match these filters", systemImage: "line.3.horizontal.decrease.circle")
        } description: {
            Text("The day is loaded, but the selected task categories are hidden.")
        } actions: {
            Button("Show All Tasks", action: showAll)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
    }
}

struct AgendaView: View {
    @EnvironmentObject private var model: AppModel
    @State private var range: AgendaRange = .month
    @State private var priority: AgendaPriority = .all
    @State private var showingAdd = false
    @AppStorage("agendaHideCompleted") private var hideCompleted = false

    private var entries: [AgendaTask] {
        let calendar = WallClock.dhakaCalendar()
        let today = calendar.startOfDay(for: model.now)
        let futureLimit: Date? = switch range {
        case .week: calendar.date(byAdding: .day, value: 7, to: today)
        case .month: calendar.date(byAdding: .month, value: 1, to: today)
        case .all: nil
        }
        let todayEntries = model.tasks.map { AgendaTask(date: today, task: $0) }
        let tomorrowEntries = model.tomorrowTasks.map { AgendaTask(date: model.tomorrowDate, task: $0) }
        let liveIDs = Set((todayEntries + tomorrowEntries).map(\.id))
        return (todayEntries + tomorrowEntries + model.agendaTasks.filter { !liveIDs.contains($0.id) })
            .filter { $0.task.fixedRole == nil && !$0.task.isRoutineBlock }
            .filter { !hideCompleted || !$0.task.isComplete }
            .filter { priority.includes($0.task) }
            .filter { futureLimit == nil || $0.date < futureLimit! }
            .sorted {
                if $0.date != $1.date { return $0.date < $1.date }
                let left = $0.task.hasScheduledTime ? $0.task.startMinute : Int.max
                let right = $1.task.hasScheduledTime ? $1.task.startMinute : Int.max
                return left == right
                    ? $0.task.title.localizedCaseInsensitiveCompare($1.task.title) == .orderedAscending
                    : left < right
            }
    }

    private var grouped: [(Date, [AgendaTask])] {
        let dictionary = Dictionary(grouping: entries) { WallClock.dhakaCalendar().startOfDay(for: $0.date) }
        return dictionary.keys.sorted().map { ($0, dictionary[$0, default: []]) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading) {
                    Text("Agenda").font(.title.bold())
                    Text("Work Overview")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                }
                Spacer()
                Text("Range")
                    .font(.subheadline)
                    .fixedSize(horizontal: true, vertical: false)
                Picker("Range", selection: $range) {
                    ForEach(AgendaRange.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 225)
                Text("Priority")
                    .font(.subheadline)
                    .fixedSize(horizontal: true, vertical: false)
                Picker("Priority", selection: $priority) {
                    ForEach(AgendaPriority.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 125)
                Toggle("Hide Completed", isOn: $hideCompleted)
                    .toggleStyle(.checkbox)
                    .fixedSize(horizontal: true, vertical: false)
                Button("Add Task") { showingAdd = true }
                Button {
                    model.toggleAllTasksCollapsed(entries.map(\.task))
                } label: {
                    Label(
                        model.allTasksCollapsed(entries.map(\.task)) ? "Expand All" : "Collapse All",
                        systemImage: model.allTasksCollapsed(entries.map(\.task)) ? "rectangle.expand.vertical" : "rectangle.compress.vertical"
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(grouped, id: \.0) { date, items in
                        AgendaDaySection(date: date, items: items)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            if !model.agendaValidationIssues.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(Array(model.agendaValidationIssues.enumerated()), id: \.offset) { _, issue in
                            Label(issue.description, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(issue.severity == .error ? .red : .yellow)
                        }
                    }.padding(.horizontal)
                }.frame(height: 38)
            }
        }
        .sheet(isPresented: $showingAdd) { ScheduledTaskSheet(isPresented: $showingAdd) }
    }
}

private struct ScheduledTaskSheet: View {
    @EnvironmentObject private var model: AppModel
    @Binding var isPresented: Bool
    @State private var date = WallClock.dhakaCalendar().date(byAdding: .day, value: 1, to: Date()) ?? Date()
    @State private var task = PlanTask(
        title: "", startMinute: 540, cycles: 1, mvp: "", coreTasks: [], timeAssigned: false
    )
    @FocusState private var titleFocused: Bool

    private var canSave: Bool {
        !task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Task").font(.title2.bold())
            DatePicker(
                "Date", selection: $date,
                displayedComponents: .date
            )
            TextField("Task name", text: $task.title).textFieldStyle(.roundedBorder).focused($titleFocused)
            TextField("Description · optional", text: Binding(
                get: { task.description ?? "" }, set: { task.description = $0.isEmpty ? nil : $0 }
            ), axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...5)
            HStack {
                Toggle("Assign a time now", isOn: Binding(
                    get: { task.hasScheduledTime },
                    set: { task.timeAssigned = $0 ? nil : false }
                ))
                if task.hasScheduledTime { TimeEditorField(minute: $task.startMinute) }
                Spacer()
            }
            Text("You can add the time, MVP, and subtasks later when you prepare the day.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }
                Button("Add to Agenda") {
                    model.addAgendaTask(task, on: date)
                    isPresented = false
                }.buttonStyle(.borderedProminent).disabled(!canSave)
            }
        }
        .padding(24)
        .frame(width: 720)
        .onAppear { titleFocused = true }
    }
}

private struct AgendaDaySection: View {
    @EnvironmentObject private var model: AppModel
    let date: Date
    let items: [AgendaTask]

    private var heading: String {
        let formatter = DateFormatter()
        formatter.calendar = WallClock.dhakaCalendar()
        formatter.timeZone = formatter.calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d > EEEE"
        return formatter.string(from: date)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading).font(.headline.bold())
            ForEach(items) { entry in
                AgendaTaskRow(entry: entry)
            }
        }
    }
}

private struct AgendaTaskRow: View {
    @EnvironmentObject private var model: AppModel
    let entry: AgendaTask
    @State private var moveDate = Date()
    @State private var showingMove = false

    private var isLiveToday: Bool {
        WallClock.dhakaCalendar().isDate(entry.date, inSameDayAs: model.now)
            && model.tasks.contains(where: { $0.id == entry.id })
    }

    private var isLiveTomorrow: Bool {
        WallClock.dhakaCalendar().isDate(entry.date, inSameDayAs: model.tomorrowDate)
            && model.tomorrowTasks.contains(where: { $0.id == entry.id })
    }

    private var isScheduledAgenda: Bool { model.agendaTasks.contains(where: { $0.id == entry.id }) }

    private var taskBinding: Binding<PlanTask> {
        Binding(
            get: {
                if isLiveToday { return model.tasks.first(where: { $0.id == entry.id }) ?? entry.task }
                if isLiveTomorrow { return model.tomorrowTasks.first(where: { $0.id == entry.id }) ?? entry.task }
                return model.agendaTasks.first(where: { $0.id == entry.id })?.task ?? entry.task
            },
            set: { updated in
                if isLiveToday {
                    model.updateTodayTask(updated, autosave: true)
                } else if isLiveTomorrow {
                    model.updateTomorrowTask(updated, autosave: true)
                } else {
                    model.updateAgendaTask(updated)
                }
            }
        )
    }

    private var cycleBinding: Binding<Int> {
        Binding(
            get: { taskBinding.wrappedValue.cycles },
            set: { value in
                var task = taskBinding.wrappedValue
                task.cycles = value
                task.durationMinutes = nil
                taskBinding.wrappedValue = task
            }
        )
    }

    private var colorBinding: Binding<TaskDisplayColor> {
        Binding(
            get: { taskBinding.wrappedValue.displayColor ?? .none },
            set: { value in
                var task = taskBinding.wrappedValue
                task.displayColor = value == .none ? nil : value
                taskBinding.wrappedValue = task
            }
        )
    }

    private var hasTimeBinding: Binding<Bool> {
        Binding(
            get: { taskBinding.wrappedValue.hasScheduledTime },
            set: { value in
                var task = taskBinding.wrappedValue
                task.timeAssigned = value ? nil : false
                taskBinding.wrappedValue = task
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Button {
                    if isLiveToday {
                        model.toggleTaskCompletion(entry.id)
                    } else if isLiveTomorrow {
                        model.toggleTomorrowTaskCompletion(entry.id)
                    } else {
                        model.toggleAgendaTaskCompletion(entry.id)
                    }
                } label: {
                    Image(systemName: entry.task.isComplete ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(entry.task.isComplete ? .green : .secondary)
                }.buttonStyle(.plain)
                Text(entry.task.hasScheduledTime
                    ? MarkdownPlanCodec.time(entry.task.startMinute) + "–" + MarkdownPlanCodec.time(entry.task.endMinute)
                    : "No time")
                    .font(.caption)
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 92, alignment: .leading)
                Text(entry.task.title).font(.subheadline.weight(.semibold))
                Spacer()
                if canReschedule {
                    Button("Reschedule") {
                        moveDate = defaultMoveDate
                        showingMove = true
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
                if canDelete {
                    Button("Delete", role: .destructive) {
                        deleteEntry()
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
                agendaTag(entry.task.priority, color: priorityColor)
                agendaTag(entry.task.difficulty, color: difficultyColor)
                Button { model.toggleCollapsed(entry.id) } label: {
                    Image(systemName: model.collapsedTaskIDs.contains(entry.id) ? "chevron.down" : "chevron.up")
                        .frame(width: 38, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(model.collapsedTaskIDs.contains(entry.id) ? "Expand task" : "Collapse task")
            }
            if !model.collapsedTaskIDs.contains(entry.id) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Task name", text: taskBinding.title)
                        .textFieldStyle(.roundedBorder)
                    TextField("Description · optional", text: Binding(
                        get: { taskBinding.wrappedValue.description ?? "" },
                        set: { value in
                            var task = taskBinding.wrappedValue
                            task.description = value.isEmpty ? nil : value
                            taskBinding.wrappedValue = task
                        }
                    ), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...5)
                    HStack(spacing: 14) {
                        Toggle("Assign time", isOn: hasTimeBinding).toggleStyle(.checkbox)
                        if taskBinding.wrappedValue.hasScheduledTime {
                            TimeEditorField(minute: taskBinding.startMinute).frame(width: 74)
                        }
                        Text("Duration").font(.caption.bold()).foregroundStyle(.secondary)
                        Stepper(
                            "\(taskBinding.wrappedValue.cycles)×",
                            value: cycleBinding,
                            in: 1...(taskBinding.wrappedValue.isRoutineBlock ? 10 : 4)
                        ).frame(width: 92)
                        Picker("Kind", selection: taskBinding.kind) {
                            Text("Normal").tag(TaskKind.normal)
                            Text("Contest").tag(TaskKind.contest)
                        }.frame(width: 105)
                        Picker("Priority", selection: taskBinding.priority) {
                            ForEach(["Do/Die", "High", "Medium", "Low"], id: \.self) {
                                Text($0).tag($0)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 120)

                        Picker("Difficulty", selection: taskBinding.difficulty) {
                            ForEach(["Hard", "Moderate", "Easy"], id: \.self) {
                                Text($0).tag($0)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 120)
                        Picker("Color", selection: colorBinding) {
                            ForEach(TaskDisplayColor.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 105)
                        Spacer()
                    }
                    TextField("Optional MVP · add when preparing the task", text: taskBinding.mvp, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Text("SUBTASKS").font(.caption.bold()).foregroundStyle(.secondary)
                        Spacer()
                        Button("Add Subtask") {
                            var task = taskBinding.wrappedValue
                            task.coreTasks.append(CoreTask(title: ""))
                            taskBinding.wrappedValue = task
                        }.buttonStyle(.borderless)
                    }
                    ForEach(Array(taskBinding.wrappedValue.coreTasks.indices), id: \.self) { index in
                        HStack {
                            Toggle("", isOn: taskBinding.coreTasks[index].isComplete).labelsHidden()
                            TextField("Subtask \(index + 1)", text: taskBinding.coreTasks[index].title)
                                .textFieldStyle(.roundedBorder)
                            Button(role: .destructive) {
                                var task = taskBinding.wrappedValue
                                task.coreTasks.remove(at: index)
                                taskBinding.wrappedValue = task
                            } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                        }
                    }
                }.padding(.leading, 122)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(rowColor.opacity(entry.task.displayColor == nil ? 0.05 : 0.13), in: RoundedRectangle(cornerRadius: 8))
        .sheet(isPresented: $showingMove) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Reschedule \(entry.task.title)").font(.title2.bold())
                HStack {
                    Button("Today") {
                        moveDate = WallClock.dhakaCalendar().startOfDay(for: model.now)
                    }
                    Button("Tomorrow") {
                        moveDate = WallClock.dhakaCalendar().startOfDay(for: model.tomorrowDate)
                    }
                }
                DatePicker(
                    "Date", selection: $moveDate,
                    in: WallClock.dhakaCalendar().startOfDay(for: model.now)...,
                    displayedComponents: .date
                )
                .datePickerStyle(.field)
                HStack {
                    Spacer()
                    Button("Cancel") { showingMove = false }
                    Button("Reschedule") {
                        let normalized = WallClock.dhakaCalendar().startOfDay(for: moveDate)
                        if isLiveToday {
                            model.rescheduleTask(entry.id, to: normalized)
                        } else {
                            model.moveAgendaTask(entry.id, to: normalized)
                        }
                        showingMove = false
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(WallClock.dhakaCalendar().isDate(moveDate, inSameDayAs: entry.date))
                }
            }.padding(24).frame(width: 420)
        }
    }

    private var canReschedule: Bool {
        !entry.task.isComplete && entry.task.fixedRole == nil && (isLiveToday || isLiveTomorrow || isScheduledAgenda)
    }

    private var canDelete: Bool {
        entry.task.fixedRole == nil && (isLiveToday || isLiveTomorrow || isScheduledAgenda)
    }

    private func deleteEntry() {
        if isLiveToday {
            model.removeTask(id: entry.id, autosave: true)
        } else if isLiveTomorrow {
            model.removeTomorrowTask(id: entry.id, autosave: true)
        } else if isScheduledAgenda {
            model.deleteAgendaTask(entry.id)
        }
    }

    private var defaultMoveDate: Date {
        let calendar = WallClock.dhakaCalendar()
        let today = calendar.startOfDay(for: model.now)
        if calendar.isDate(entry.date, inSameDayAs: today) {
            return calendar.date(byAdding: .day, value: 1, to: today) ?? today
        }
        return today
    }

    private func agendaTag(_ text: String, color: Color) -> some View {
        Text(text).font(.caption2.bold()).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
    }

    private var priorityColor: Color {
        switch entry.task.priority {
        case "Do/Die": .red
        case "High": .orange
        case "Medium": .blue
        default: .secondary
        }
    }

    private var difficultyColor: Color {
        switch entry.task.difficulty {
        case "Hard": .red
        case "Moderate": .purple
        default: .green
        }
    }

    private var rowColor: Color {
        switch entry.task.displayColor ?? .none {
        case .none: .primary
        case .red: .red
        case .green: .green
        case .blue: .blue
        case .orange: .orange
        case .yellow: .yellow
        case .purple: .purple
        }
    }
}

private extension TaskDisplayColor {
    var label: String {
        switch self {
        case .none: "No Color"
        case .red: "Red"
        case .green: "Green"
        case .blue: "Blue"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .purple: "Purple"
        }
    }

    var swiftUIColor: Color {
        switch self {
        case .none: .primary
        case .red: .red
        case .green: .green
        case .blue: .blue
        case .orange: .orange
        case .yellow: .yellow
        case .purple: .purple
        }
    }
}

struct StreaksView: View {
    @EnvironmentObject private var model: AppModel

    private var nonNegotiables: [StreakSummary] {
        model.streakSummaries.filter {
            HabitCatalog.dashboardHabitIDs.contains($0.id)
                && HabitCatalog.entry(for: $0.definition).group == .bad
        }
    }

    private var goodHabits: [StreakSummary] {
        model.streakSummaries.filter {
            HabitCatalog.dashboardHabitIDs.contains($0.id)
                && HabitCatalog.entry(for: $0.definition).group == .good
        }
    }

    private var nonNegotiablePerformance: [HabitPerformance] {
        model.dailyDashboardAnalytics.habits.filter {
            HabitCatalog.entry(for: $0.definition).group == .bad
        }
    }

    private var goodHabitPerformance: [HabitPerformance] {
        model.dailyDashboardAnalytics.habits.filter {
            HabitCatalog.entry(for: $0.definition).group == .good
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Daily Dashboard").font(.title.bold())
                    Text("Weight progress, habit performance, and fast daily tracking.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                WeightProgressDashboard(progress: model.dailyDashboardAnalytics.weight)

                HabitPerformanceDashboard(
                    nonNegotiables: nonNegotiablePerformance,
                    goodHabits: goodHabitPerformance,
                    now: model.now
                )

                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(
                        title: "Daily Context",
                        subtitle: "Changes save immediately and feed your logs and analytics."
                    )
                    let hairSprays = model.dailyFieldDefinitions.filter {
                        $0.id == "hair-spray-1" || $0.id == "hair-spray-2"
                    }
                    if !hairSprays.isEmpty {
                        HStack(spacing: 18) {
                            ForEach(hairSprays) { definition in
                                Toggle(definition.name, isOn: Binding(
                                    get: { model.dailyFieldValues[definition.id] == StreakStatus.win.rawValue },
                                    set: { checked in
                                        model.setDailyField(
                                            definition,
                                            value: checked ? StreakStatus.win.rawValue : StreakStatus.blank.rawValue
                                        )
                                    }
                                ))
                                .toggleStyle(.checkbox)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                let inputs = model.dailyFieldDefinitions.filter { $0.kind != .triState && $0.id != "daily-summary" }
                if !inputs.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                        ForEach(inputs) { definition in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 4) {
                                    Text(definition.name).font(.caption.bold())
                                    if let unit = definition.unit { Text("(\(unit))").font(.caption).foregroundStyle(.secondary) }
                                }
                                TextField(
                                    definition.kind == .number ? "0" : "Add context…",
                                    text: Binding(
                                        get: { model.dailyFieldValues[definition.id, default: ""] },
                                        set: { model.setDailyField(definition, value: $0) }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                            }
                                .padding(11)
                                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.07)))
                            }
                        }
                    }
                }
                .dashboardSurface()

                DailyMetricHistoryTable(values: model.dailyMetricHistory)
                    .environmentObject(model)

                SectionTitle(
                    title: "Detailed Tracking",
                    subtitle: "Checked means Win. A marked × means Loss; blank days are neutral."
                )
                HabitDatabaseTable(title: "Non-Negotiables", summaries: nonNegotiables, now: model.now)
                HabitDatabaseTable(title: "Good Habits", summaries: goodHabits, now: model.now)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
    }
}

private struct DailyMetricHistoryTable: View {
    @EnvironmentObject private var model: AppModel
    @State private var newDate = Date()
    @State private var addedDates: Set<String> = []
    let values: [DailyFieldValue]
    private let metrics = [
        ("weight", "Weight"), ("calories", "Calories"), ("expenses", "Expenses"),
        ("solved-problems", "Solved"), ("cp-hours", "CP Hours")
    ]
    private var dates: [String] {
        Array(Set(values.map(\.date)).union(addedDates)).sorted(by: >).prefix(365).map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(
                title: "Daily Metrics",
                subtitle: "Edit past metrics here; dependent analytics update automatically."
            )
            HStack(spacing: 8) {
                DatePicker(
                    "Date",
                    selection: $newDate,
                    in: ...model.now,
                    displayedComponents: .date
                )
                .labelsHidden()
                Button("Add Date") {
                    addedDates.insert(Self.dateText(newDate))
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
            if dates.isEmpty {
                Text("No metric history yet.").font(.caption).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                    GridRow {
                        header("Date")
                        ForEach(metrics, id: \.0) { header($0.1) }
                    }
                    Divider().gridCellColumns(metrics.count + 1)
                    ForEach(dates, id: \.self) { date in
                        GridRow {
                            Text(date).monospacedDigit()
                            ForEach(metrics, id: \.0) { metric in
                                TextField("—", text: Binding(
                                    get: { values.first(where: { $0.date == date && $0.definitionID == metric.0 })?.value ?? "" },
                                    set: { model.setHistoricalDailyField(definitionID: metric.0, dateText: date, value: $0) }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .frame(minWidth: 72)
                            }
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .dashboardSurface()
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption2.bold()).foregroundStyle(.secondary)
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = WallClock.dhakaCalendar()
        formatter.timeZone = formatter.calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

private struct SectionTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.bold())
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
    }
}

private struct WeightProgressDashboard: View {
    let progress: WeightProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(
                title: "Weight Progress",
                subtitle: "Recent measurements determine the ETA; the goal is fixed at 75 kg."
            )
            HStack(spacing: 0) {
                metric("Current", value: weightText(progress.currentWeight), emphasis: true)
                Divider().frame(height: 42)
                metric("Goal", value: "75.0 kg")
                Divider().frame(height: 42)
                metric("Remaining", value: weightText(progress.remaining))
                Divider().frame(height: 42)
                metric("ETA", value: progress.etaDays.map { "\($0) days" } ?? "Not enough data")
            }
            ProgressView(value: progress.progress)
                .tint(Color.accentColor)
            HStack {
                Text(progress.startingWeight.map { "Started at \(weightText($0))" } ?? "Add weight measurements to begin")
                Spacer()
                Text("Goal 75 kg")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .dashboardSurface()
    }

    private func metric(_ label: String, value: String, emphasis: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.caption2.bold())
                .foregroundStyle(.secondary)
            Text(value)
                .font(emphasis ? .title3.bold() : .headline)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 13)
    }

    private func weightText(_ value: Double?) -> String {
        value.map { String(format: "%.1f kg", $0) } ?? "—"
    }
}

private struct HabitPerformanceDashboard: View {
    let nonNegotiables: [HabitPerformance]
    let goodHabits: [HabitPerformance]
    let now: Date
    @State private var expandedHistory: Set<String> = []

    private var monthLabel: String {
        let formatter = DateFormatter()
        formatter.calendar = WallClock.dhakaCalendar()
        formatter.timeZone = WallClock.dhakaCalendar().timeZone
        formatter.dateFormat = "MMM"
        return formatter.string(from: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(
                title: "Habit Performance",
                subtitle: "Daily Result → Month Δ → Total Δ → Stage"
            )
            HabitSummarySection(
                title: "Non-Negotiables", habits: nonNegotiables,
                monthLabel: monthLabel, expandedHistory: $expandedHistory
            )
            Divider()
            HabitSummarySection(
                title: "Good Habits", habits: goodHabits,
                monthLabel: monthLabel, expandedHistory: $expandedHistory
            )
        }
        .dashboardSurface()
    }
}

private struct HabitSummarySection: View {
    let title: String
    let habits: [HabitPerformance]
    let monthLabel: String
    @Binding var expandedHistory: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.headline).padding(.bottom, 8)
            HStack(spacing: 12) {
                Text("HABIT").frame(maxWidth: .infinity, alignment: .leading)
                Text("STAGE").frame(width: 150, alignment: .leading)
                Text("TOTAL Δ").frame(width: 72, alignment: .trailing)
                Text(monthLabel.uppercased()).frame(width: 58, alignment: .trailing)
                Color.clear.frame(width: 24)
            }
            .font(.caption2.bold())
            .foregroundStyle(.secondary)
            .padding(.vertical, 5)

            ForEach(habits) { habit in
                VStack(spacing: 0) {
                    Divider()
                    Button {
                        if expandedHistory.contains(habit.id) { expandedHistory.remove(habit.id) }
                        else { expandedHistory.insert(habit.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Text(displayName(habit.definition))
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            StageBadge(stage: habit.stage).frame(width: 150, alignment: .leading)
                            DeltaText(value: habit.totalDelta).frame(width: 72, alignment: .trailing)
                            DeltaText(value: habit.currentMonthDelta).frame(width: 58, alignment: .trailing)
                            Image(systemName: expandedHistory.contains(habit.id) ? "chevron.up" : "chevron.down")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                                .frame(width: 24)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if expandedHistory.contains(habit.id) {
                        HStack(spacing: 7) {
                            Text("Monthly history").font(.caption).foregroundStyle(.secondary)
                            ForEach(habit.monthlyHistory) { month in
                                HStack(spacing: 4) {
                                    Text(month.label)
                                    DeltaText(value: month.delta, compact: true)
                                }
                                .font(.caption2)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.05), in: Capsule())
                            }
                            Spacer()
                        }
                        .padding(.bottom, 8)
                    }
                }
            }
        }
    }

    private func displayName(_ definition: StreakDefinition) -> String {
        let name = HabitCatalog.entry(for: definition).name
        guard let first = name.first else { return name }
        return first.uppercased() + name.dropFirst()
    }
}

private struct StageBadge: View {
    let stage: HabitStage

    var body: some View {
        Text("\(stage.symbol) \(stage.title)")
            .font(.caption.bold())
            .foregroundStyle(stageColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(stageColor.opacity(0.12), in: Capsule())
    }

    private var stageColor: Color {
        switch stage {
        case .started: .secondary
        case .awakening: .purple
        case .breakthrough: .pink
        case .ascension: .blue
        case .mastery: Color(red: 0.66, green: 0.49, blue: 0.08)
        case .perfection: .orange
        case .transcendence: .red
        }
    }
}

private struct DeltaText: View {
    let value: Int
    var compact = false

    var body: some View {
        Text(value > 0 ? "+\(value)" : "\(value)")
            .font(compact ? .caption2.bold() : .subheadline.bold())
            .monospacedDigit()
            .foregroundStyle(value > 0 ? Color.green : value < 0 ? Color.red : Color.secondary)
    }
}

private extension View {
    func dashboardSurface() -> some View {
        self
            .padding(14)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.72), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.08)))
            .shadow(color: Color.black.opacity(0.035), radius: 10, y: 4)
    }
}

private struct HabitDatabaseTable: View {
    @EnvironmentObject private var model: AppModel
    let title: String
    let summaries: [StreakSummary]
    let now: Date

    private var days: [Int] {
        let calendar = WallClock.dhakaCalendar()
        return Array(Array(1...max(1, calendar.component(.day, from: now))).reversed())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title2.bold())
                Spacer()
                Text("blank → win → loss")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if summaries.isEmpty {
                ContentUnavailableView("No habits", systemImage: "tablecells")
                    .frame(maxWidth: .infinity, minHeight: 110)
            } else {
                ScrollView(.horizontal) {
                    Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                        GridRow {
                            tableHeader("Date", width: 110, alignment: .leading)
                            ForEach(summaries) { summary in
                                VStack(spacing: 2) {
                                    Text(displayName(summary.definition))
                                        .font(.caption.bold())
                                        .lineLimit(2)
                                    Text("Checked = Win")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.secondary)
                                }
                                .frame(width: 150, height: 48)
                                .padding(.horizontal, 6)
                                .background(Color.secondary.opacity(0.08))
                            }
                        }
                        ForEach(days, id: \.self) { day in
                            GridRow {
                                Text(dayLabel(day))
                                    .font(.caption.bold())
                                    .frame(width: 110, height: 38, alignment: .leading)
                                    .padding(.horizontal, 8)
                                    .background(Color.secondary.opacity(0.045))
                                ForEach(summaries) { summary in
                                    statusButton(summary, day: day)
                                }
                            }
                        }
                    }
                    .overlay(Rectangle().stroke(Color.primary.opacity(0.10)))
                }
            }
        }
        .dashboardSurface()
    }

    private func tableHeader(_ text: String, width: CGFloat, alignment: Alignment) -> some View {
        Text(text).font(.caption.bold())
            .frame(width: width, height: 48, alignment: alignment)
            .padding(.horizontal, 8)
            .background(Color.secondary.opacity(0.08))
    }

    private func statusButton(_ summary: StreakSummary, day: Int) -> some View {
        let status = summary.statuses[day] ?? .blank
        return Button {
            model.toggleStreak(summary, day: day)
        } label: {
            Image(systemName: statusSymbol(status))
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(streakColor(status))
                .frame(width: 150, height: 38)
                .background(Color.primary.opacity(status == .blank ? 0.025 : 0.045))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(displayName(summary.definition)) · \(dayLabel(day)): blank → Win → Loss → blank")
    }

    private func dayLabel(_ day: Int) -> String {
        var parts = WallClock.dhakaCalendar().dateComponents([.year, .month], from: now)
        parts.day = day
        let date = WallClock.dhakaCalendar().date(from: parts) ?? now
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    private func statusSymbol(_ status: StreakStatus) -> String {
        switch status {
        case .blank: "square"
        case .win: "checkmark.square.fill"
        case .fail: "xmark.square.fill"
        }
    }

    private func streakColor(_ status: StreakStatus) -> Color {
        switch status {
        case .blank: Color.secondary.opacity(0.12)
        case .win: Color.green
        case .fail: Color.red
        }
    }

    private func displayName(_ definition: StreakDefinition) -> String {
        let name = HabitCatalog.entry(for: definition).name
        guard let first = name.first else { return name }
        return first.uppercased() + name.dropFirst()
    }

}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var entertainmentSitesDraft = ""
    @State private var entertainmentSitesIssue = false

    private func formatBrowserUsage(_ seconds: Int) -> String {
        String(format: "%d:%02d", max(0, seconds) / 60, max(0, seconds) % 60)
    }

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch ReFocus when I log in", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { _ in model.toggleLaunchAtLogin() }
                ))
                .disabled(!model.canRegisterLaunchAtLogin)
                if !model.canRegisterLaunchAtLogin {
                    Text("Only /Applications/ReFocus.app can register at login.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Blockers") {
                Toggle("Enable No Plan Block", isOn: $model.noPlanBlockEnabled)
                Text("From 06:00 to 23:00 Dhaka time, save a scheduled work task or use one of three unplanned cycles per six-hour block. Regular five-minute screen breaks still apply.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("ReFocus Plus") {
                Toggle("Enable ReFocus Plus on this Mac", isOn: Binding(
                    get: { model.refocusPlusEnabled },
                    set: { model.setRefocusPlusEnabled($0) }
                ))
                Toggle("Offer entertainment sessions and enforce curfew", isOn: Binding(
                    get: { model.plusEntertainmentEnabled },
                    set: { model.setPlusEntertainmentEnabled($0) }
                ))
                .disabled(!model.refocusPlusEnabled)
                Text("From \(RefocusPlusPolicy.curfewStartHour):00 to \(RefocusPlusPolicy.curfewEndHour):00 AM Dhaka time, ReFocus closes restricted tabs, Stremio, and Discord, including if reopened. Plus does not lock the screen or restrict other apps. Enabling Plus requests Launch at Login if needed.")
                    .font(.caption).foregroundStyle(.secondary)
                if model.refocusPlusEnabled && model.canRegisterLaunchAtLogin && !model.launchAtLogin {
                    Text("Launch at Login is off or awaiting macOS approval. Enable it in Startup or System Settings → Login Items for protection after login.")
                        .font(.caption).foregroundStyle(.orange)
                }
                Text("Start Entertainment starts one six-hour window, ending by \(RefocusPlusPolicy.curfewStartHour):00 AM. Use Hourly Limit, or no answer, puts that site on your shared hourly budget instead. After a session expires, configured entertainment sites stay restricted until \(RefocusPlusPolicy.curfewEndHour):00 AM.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Tracked sites", value: "\(model.entertainmentRuleCount) rules")
                TextEditor(text: $entertainmentSitesDraft)
                    .font(.body.monospaced())
                    .frame(minHeight: 80, maxHeight: 120)
                    .accessibilityLabel("ReFocus Plus tracked sites")
                    .onAppear { entertainmentSitesDraft = model.entertainmentRuleSummary }
                    .onChange(of: model.entertainmentRuleSummary) { _, rules in entertainmentSitesDraft = rules }
                HStack {
                    Button("Save Tracked Sites", action: saveEntertainmentSites)
                        .disabled(entertainmentSitesDraft == model.entertainmentRuleSummary)
                    if model.entertainmentIncludesYouTube {
                        Button("Remove YouTube") {
                            model.removeYouTubeFromEntertainmentRules()
                            entertainmentSitesIssue = false
                            entertainmentSitesDraft = model.entertainmentRuleSummary
                        }
                    }
                }
                Text("These sites are used for curfew and session lockout. With AI off, they also trigger the entertainment choice. AI can offer a session on other sites too. Hourly Website Tracking has its own list.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Entertainment app", value: "Stremio · \(RefocusPlusPolicy.stremioBundleID)")
                LabeledContent("Curfew-only app", value: "Discord · \(RefocusPlusPolicy.discordBundleID)")
                if entertainmentSitesIssue {
                    Text("Enter a site such as mangafire.to. Separate multiple sites with commas or spaces.")
                        .font(.caption).foregroundStyle(.orange)
                }
                if model.refocusPlusEnabled, let status = model.entertainmentStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                if model.refocusPlusEnabled, let issue = model.entertainmentAppIssue {
                    Text(issue).font(.caption).foregroundStyle(.orange)
                }
                Toggle("ReFocus Plus AI", isOn: Binding(
                    get: { model.refocusPlusAIEnabled },
                    set: { model.setRefocusPlusAIEnabled($0) }
                ))
                .disabled(!model.refocusPlusAIEnabled && (!model.refocusPlusEnabled || !model.openAIKeyConfigured))
                Text("AI checks active tabs in Chrome, Brave, and Safari using their title and a stripped URL. Clear entertainment starts the shared hourly timer and offers a session when available. Study titles skip both; unclear titles follow your site rules. Existing curfew and session lockout still apply.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Incognito tabs in Chrome and Brave are skipped. Safari does not report private browsing to ReFocus; turn this off before viewing sensitive pages.")
                    .font(.caption).foregroundStyle(.secondary)
                if model.refocusPlusAIEnabled && model.refocusPlusEnabled && model.openAIKeyConfigured {
                    Text(model.refocusPlusAIStatus).font(.caption).foregroundStyle(.secondary)
                } else if !model.openAIKeyConfigured {
                    Text("Add an OpenAI API key in ReFocus AI settings to use automatic checks.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if !model.refocusPlusEnabled {
                    Text("Enable ReFocus Plus to use automatic checks.").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Text("Hourly Website Tracking").font(.subheadline.weight(.semibold))
                Stepper(
                    "Minutes allowed per hour: \(model.browserLimitSettings.minutesPerHour)",
                    value: $model.browserLimitSettings.minutesPerHour,
                    in: 1...60
                )
                TextField("Tracked sites or paths", text: $model.browserLimitDomainsDraft)
                    .textFieldStyle(.roundedBorder)
                Text("Use a domain to track the whole site, or add a path such as youtube.com/shorts to track only that section. Separate multiple rules with commas.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Save Website Limits") { model.saveBrowserLimitSettings() }
                    Button("Open Automation Settings") { model.openBrowserAutomationSettings() }
                }
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    let limitSeconds = model.browserLimitBudgetSeconds
                    let remainingSeconds = BrowserUsagePolicy.remainingSeconds(
                        limitSeconds: limitSeconds,
                        reportedUsageSeconds: model.browserLimitUsageSeconds,
                        trackingActive: model.browserLimitActiveDomain != nil,
                        sampledAt: model.browserLimitSampledAt,
                        now: timeline.date
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(
                            "Time remaining this hour",
                            value: model.browserLimitSettings.enabled
                                ? formatBrowserUsage(remainingSeconds)
                                : "Off"
                        )
                        LabeledContent(
                            "Used this hour",
                            value: "\(formatBrowserUsage(max(model.browserLimitUsageSeconds, limitSeconds - remainingSeconds))) / \(formatBrowserUsage(limitSeconds))"
                        )
                    }
                }
                if model.browserLimitSettings.enabled {
                    BrowserExtensionControl()
                    Text("The allowance and up to three +5m extensions reset each hour (Dhaka time). Extensions do not override curfew, entertainment lockout, or Plus AI.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(model.browserLimitStatus)
                    .font(.caption)
                    .foregroundStyle(model.browserLimitStatus.localizedCaseInsensitiveContains("couldn't")
                        || model.browserLimitStatus.localizedCaseInsensitiveContains("could not")
                        || model.browserLimitStatus.localizedCaseInsensitiveContains("allow ReFocus")
                        ? .orange : .secondary)
                Text("ReFocus checks only the frontmost tab in Chrome, Brave, or Safari. The hourly budget is shared across profiles. Browser control needs macOS Automation permission. At the limit, only the still-active matching tab is closed. Usage and the last 100 closures stay on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ClosedTabHistoryView(tabs: model.closedBrowserTabs, reopen: model.reopenClosedBrowserTab)
            }
            Section("Workspace") {
                Button("Open Workspace…") { WorkspaceLauncher.open() }
                Text("Save or restore Desktops, manage profiles, and set up automatic recovery. Workspace snapshots stay on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Quick Note") {
                Text(model.quickNoteDumpPath)
                    .font(.caption)
                    .textSelection(.enabled)
                HStack {
                    Button("Choose Obsidian dump.md…") { model.chooseQuickNoteDumpFile() }
                    Button("Retry Export") { model.refreshQuickNoteExport() }
                }
                Text(model.quickNoteExportMessage)
                    .font(.caption)
                    .foregroundStyle(model.quickNoteExportIssue == nil ? Color.secondary : Color.orange)
                Text("Control–Space opens Quick Note. Press Enter to save. Notes are saved locally first, then appended to the selected Obsidian dump.md; queued exports survive restarts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Voice Notes") {
                Picker("Hold shortcut", selection: $model.voiceShortcutPreset) {
                    ForEach(VoiceShortcutPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                Text(model.voiceShortcutStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LabeledContent("dump.md destination", value: model.voiceNotesDestinationPath)
                    .textSelection(.enabled)
                HStack {
                    Button(model.voiceMicrophoneIsRequesting ? "Requesting…" : "Enable Microphone") {
                        model.requestVoiceMicrophoneAccess()
                    }
                    .disabled(model.voiceMicrophoneIsRequesting)
                    Button("Retry Export") { model.retryVoiceNoteExport() }
                    if model.voiceHasPendingTranscription {
                        Button(model.voiceIsTranscribing ? "Transcribing…" : "Retry Transcription") {
                            model.retryVoiceTranscription()
                        }
                        .disabled(model.voiceIsTranscribing)
                    }
                }
                Text(model.voiceStatus)
                    .font(.caption)
                    .foregroundStyle(model.voiceStatus.localizedCaseInsensitiveContains("failed") ? .orange : .secondary)
                Text(model.voiceNoteExportMessage)
                    .font(.caption)
                    .foregroundStyle(model.voiceNoteExportIssue == nil ? Color.secondary : Color.orange)
                Text("Enable microphone access here before using the shortcut. Hold the shortcut anywhere to record; release it to transcribe with OpenAI gpt-transcribe. ReFocus keeps the audio on this Mac until transcription succeeds, then appends a dated entry to the dump.md selected above in Quick Note Settings. Audio is uploaded to OpenAI. Transcripts are not sent through ReFocus Cloudflare sync; the selected vault's own sync settings still apply.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Cloud sync") {
                LabeledContent("Status", value: model.cloudSyncStatus)
                if model.cloudSyncPendingCount > 0 {
                    LabeledContent("Pending uploads", value: String(model.cloudSyncPendingCount))
                }
                if let lastSuccess = model.cloudSyncLastSuccess {
                    LabeledContent("Last synced", value: lastSuccess.formatted(date: .omitted, time: .standard))
                }
                HStack {
                    SecureField("Paste Mac pairing token", text: $model.cloudPairingToken)
                    Button("Paste") { model.pasteCloudPairingToken() }
                }
                HStack {
                    Button(model.isConnectingCloud ? "Connecting…" : "Connect") { model.saveCloudPairingToken() }
                        .disabled(
                            model.cloudPairingToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || model.isConnectingCloud
                        )
                    if model.cloudSyncPaired {
                        Button("Disconnect") { model.disconnectCloudSync() }
                    }
                    Link("Open ReFocus Web", destination: CloudSyncClient.baseURL)
                }
                if let message = model.cloudConnectionMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(model.cloudSyncPaired ? .green : .secondary)
                }
                if let issue = model.cloudSyncIssue {
                    Text(issue).font(.caption).foregroundStyle(.orange)
                }
                Text("Generate a Mac pairing token from the Connections section on the web app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("ReFocus AI") {
                HStack {
                    SecureField(
                        model.openAIKeyConfigured ? "OpenAI API key is stored in Keychain" : "Paste OpenAI API key",
                        text: $model.openAIKeyDraft
                    )
                    Button("Paste") { model.pasteOpenAIKey() }
                }
                LabeledContent("Model") {
                    Text(model.openAIModel)
                }
                HStack {
                    Button("Save AI Settings") { model.saveOpenAISettings() }
                    if model.openAIKeyConfigured {
                        Button("Remove API Key", role: .destructive) { model.removeOpenAIKey() }
                    }
                    Spacer()
                    Text(model.aiStatus).font(.caption).foregroundStyle(.secondary)
                }
                Text("The key stays in macOS Keychain. ReFocus sends prompts directly to the OpenAI Responses API and shows supported reasoning summaries and tool activity.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            YouTubeTitlePreviewView()
            Section("How I Work") {
                Text("This is the only persistent preference document ReFocus AI reads. Live time and tasks still come directly from ReFocus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $model.aiPreferencesDraft)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 300)
                    .padding(8)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12)))
                HStack {
                    Button("Save How I Work") { model.saveAIPreferences() }
                        .buttonStyle(.borderedProminent)
                    Text(model.aiPreferencesStatus).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("Today: \(model.aiDailyUsage.totalTokens.formatted()) tokens")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Section("Timer") {
                Text("Focus: :00–:25 and :30–:55")
                Text("Screen break: :25–:30 and :55–:00")
                Text("Screen breaks stay active around the clock while ReFocus is running.")
                Text("Scheduled Rest and an unsaved planning gate can be released for one minute at a time.")
                Text("Timezone: Asia/Dhaka")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .padding()
    }

    private func saveEntertainmentSites() {
        entertainmentSitesIssue = !model.saveEntertainmentRules(entertainmentSitesDraft)
        if !entertainmentSitesIssue { entertainmentSitesDraft = model.entertainmentRuleSummary }
    }
}

struct BreakOverlayView: View {
    @EnvironmentObject private var model: AppModel
    @State private var intentionDraft = ""

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.04, blue: 0.055).ignoresSafeArea()
            VStack(spacing: 20) {
                BreakClockHeader(model: model, clock: model.clockDisplay)
                if model.screenBreakGate?.dismissAt != nil {
                    HStack(spacing: 0) {
                        ScreenBreakAIChatPanel()
                        Divider().overlay(Color.white.opacity(0.2))
                        TodayPlanPanel()
                    }
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 18))
                } else {
                    VStack(spacing: 20) {
                        Image(systemName: "scope")
                            .font(.system(size: 42, weight: .medium))
                            .foregroundStyle(.orange)
                        Text("What is the one thing today?")
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .multilineTextAlignment(.center)
                        ScreenBreakAnswerField(text: $intentionDraft, submit: model.submitScreenBreakIntention)
                            .frame(height: 26)
                            .padding(16)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.16)))
                            .frame(maxWidth: 640)
                        Button("Continue") { model.submitScreenBreakIntention(intentionDraft) }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .disabled(intentionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 18))
                }
            }
            .padding(.horizontal, 36)
            .padding(.bottom, 36)
            // Keep the header safely below the camera island without leaving
            // the large unused band that previously pushed the work surface
            // down the screen.
            .padding(.top, 36)
        }
        .foregroundStyle(.white)
    }
}

private struct ScreenBreakAnswerField: NSViewRepresentable {
    @Binding var text: String
    var placeholder = "Name the one thing you want to make progress on"
    var accessibilityLabel = "What is the one thing today?"
    var submit: (String) -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = AnswerTextField(string: text)
        field.placeholderString = placeholder
        field.setAccessibilityLabel(accessibilityLabel)
        field.font = .systemFont(ofSize: 18)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        (field.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.submitAnswer(_:))
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.currentEditor() == nil, field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ScreenBreakAnswerField

        init(parent: ScreenBreakAnswerField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        @objc func submitAnswer(_ field: NSTextField) {
            parent.submit(field.stringValue)
        }
    }

    private final class AnswerTextField: NSTextField {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var needsPanelToBecomeKey: Bool { true }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
            super.viewWillMove(toWindow: newWindow)
            if let newWindow {
                NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey(_:)),
                                                       name: NSWindow.didBecomeKeyNotification, object: newWindow)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.initialFirstResponder = self
            focusAnswer()
        }

        @objc private func windowBecameKey(_ notification: Notification) {
            focusAnswer()
        }

        private func focusAnswer() {
            // SwiftUI attaches the field before the panel is ordered onscreen.
            // Wait for attachment to complete before installing its editor.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, window.isKeyWindow else { return }
                if let editor = self.currentEditor(), window.firstResponder === editor { return }
                window.makeFirstResponder(self)
            }
        }
    }
}

private struct ScreenBreakAIChatPanel: View {
    @EnvironmentObject private var model: AppModel

    private let bottomID = "refocus-screen-break-chat-bottom"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Reminders + ReFocus AI", systemImage: "bell.badge.fill").font(.title2.bold())
                Spacer()
                if model.aiIsResponding { AIShimmerStatus(text: model.aiStatus) }
            }
            if let active = model.activeReminder {
                ReminderReplyCard(occurrence: active).id(active.id)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if model.aiMessages.isEmpty {
                            Text("Reply to reminders above, or use the chat box to ask AI to update this plan and Daily metrics.")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(Array(model.aiMessages.suffix(10))) { message in
                            AIMessageView(message: message).id(message.id)
                        }
                        Color.clear.frame(height: 1).id(bottomID)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: model.aiMessages.count) { _, _ in
                    withAnimation { proxy.scrollTo(bottomID, anchor: .bottom) }
                }
                .onChange(of: model.aiMessages.last?.text) { _, _ in
                    proxy.scrollTo(bottomID, anchor: .bottom)
                }
                .onAppear { proxy.scrollTo(bottomID, anchor: .bottom) }
            }
            if model.weightAnalysisOffered { WeightAnalysisActions() }
            AIComposer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private enum ReFocusOverlayDateTime {
    static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = WallClock.dhakaCalendar()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Dhaka")
        formatter.dateFormat = "EEE, MMM d, yyyy · h:mm:ss a"
        return formatter
    }()

    static func string(from date: Date) -> String {
        formatter.string(from: date)
    }
}

private struct BreakClockHeader: View {
    @ObservedObject var model: AppModel
    @ObservedObject var clock: ClockDisplay

    var body: some View {
        let clockSnapshot = clock.snapshot
        let currentTime = clockSnapshot.phaseEnd.addingTimeInterval(-TimeInterval(clockSnapshot.secondsRemaining))
        let gate = model.screenBreakGate
        let deadline = gate?.dismissAt ?? gate?.scheduledEnd ?? currentTime
        let remaining = max(0, Int(ceil(deadline.timeIntervalSince(currentTime))))
        VStack(spacing: 4) {
            Text("SCREEN BREAK")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .tracking(3)
                .foregroundStyle(.orange)
                .offset(y: 6)
            Text(String(format: "%02d:%02d", remaining / 60, remaining % 60))
                .font(.system(size: 64, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text(model.currentTaskTitle).font(.title2.bold())
            Text(ReFocusOverlayDateTime.string(from: currentTime))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.68))
                .monospacedDigit()
            if let gate, gate.dismissAt != nil {
                if currentTime >= gate.scheduledEnd {
                    Button("End screen break") { model.finishOverdueScreenBreak() }
                        .buttonStyle(.bordered)
                        .padding(.top, 4)
                } else {
                    Button {
                        model.skipCurrentScreenBreak()
                    } label: {
                        Text(model.screenBreakSkipsRemaining > 0
                             ? "Skip this break · \(model.screenBreakSkipsRemaining) left this block"
                             : "Block skip limit reached")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.screenBreakSkipsRemaining == 0)
                    .padding(.top, 4)
                }
            }
        }
    }
}

struct PlanningGateOverlayView: View {
    @EnvironmentObject private var model: AppModel
    let isPrimary: Bool
    @ObservedObject var clock: ClockDisplay
    @State private var askingIntention = false
    @State private var intentionDraft = ""
    private let intentionQuestion = "What will you work on?"

    var body: some View {
        let clockSnapshot = clock.snapshot
        let currentTime = clockSnapshot.phaseEnd.addingTimeInterval(-TimeInterval(clockSnapshot.secondsRemaining))
        let status = model.unplannedWorkStatus
        let remaining = status.map { max(0, UnplannedWorkAllowance.maximumCycles - $0.used) } ?? 0
        let available = status.flatMap { UnplannedWorkAllowance.eligibleCycleStart(at: currentTime, used: $0.used) } != nil
        ZStack {
            Color(red: 0.035, green: 0.04, blue: 0.055).ignoresSafeArea()
            if isPrimary {
                VStack(spacing: 14) {
                    VStack(spacing: 12) {
                        Text("PLAN REQUIRED")
                            .font(.system(size: 18, weight: .heavy, design: .rounded))
                            .tracking(4)
                            .foregroundStyle(.orange)
                        Text(status != nil && remaining == 0 ? "Save a plan to keep working" : "Start now or save a plan")
                            .font(.title2.bold())
                            .foregroundStyle(.white)
                        Text(model.planGateMessage)
                            .foregroundStyle(.white.opacity(0.7))
                        Text(ReFocusOverlayDateTime.string(from: currentTime))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.68))
                            .monospacedDigit()
                        if askingIntention && available {
                            VStack(spacing: 8) {
                                Text(intentionQuestion).font(.headline)
                                HStack(spacing: 10) {
                                    ScreenBreakAnswerField(
                                        text: $intentionDraft, placeholder: "e.g. Draft the introduction",
                                        accessibilityLabel: intentionQuestion,
                                        submit: model.startUnplannedWork
                                    )
                                    .frame(width: 300, height: 28)
                                    .padding(.horizontal, 8)
                                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                                    Button("Log & Start") { model.startUnplannedWork(intention: intentionDraft) }
                                        .buttonStyle(.borderedProminent)
                                        .disabled(model.isStartingUnplannedWork || intentionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                    Button("Cancel") { askingIntention = false }
                                        .disabled(model.isStartingUnplannedWork)
                                    Button("1-minute break") { model.takeOverlayBreak(minutes: 1) }
                                        .disabled(model.isStartingUnplannedWork)
                                }
                            }
                        } else {
                            HStack(spacing: 10) {
                                if status != nil {
                                    Button("Start without a plan · \(remaining) left this block") {
                                        askingIntention = true
                                        model.focusUnplannedWorkPrompt()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(!available || model.isStartingUnplannedWork)
                                }
                                Button("1-minute break") { model.takeOverlayBreak(minutes: 1) }
                            }
                            .buttonStyle(.bordered)
                        }
                        if let issue = model.unplannedWorkIssue {
                            Text(issue).font(.caption).foregroundStyle(.orange)
                        } else if askingIntention && available {
                            Text("This uses one of your \(remaining) remaining cycles. Regular screen breaks still apply.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    DashboardView()
                        .environmentObject(model)
                        .background(Color(red: 0.075, green: 0.08, blue: 0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.16)))
                }
                .padding(.horizontal, 34)
                .padding(.bottom, 28)
                .padding(.top, 38)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "checklist")
                        .font(.system(size: 48))
                        .foregroundStyle(.orange)
                    Text("Plan required").font(.largeTitle.bold())
                    Text("Start unplanned work or save Today on the main display.")
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.white)
            }
        }
    }

}

struct RestGateOverlayView: View {
    @EnvironmentObject private var model: AppModel
    let isPrimary: Bool

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.04, blue: 0.055).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(.green)
                Text("REST")
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .tracking(4)
                    .foregroundStyle(.green)
                Text(isPrimary ? "Step away from the screen" : "Rest is active on the main display.")
                    .font(.title2.bold())
                if isPrimary {
                    OverlayBreakButtons(prominent: true)
                }
            }
            .foregroundStyle(.white)
        }
    }
}

private struct OverlayBreakButtons: View {
    @EnvironmentObject private var model: AppModel
    var prominent = false

    var body: some View {
        HStack(spacing: 8) {
            ForEach(TemporaryBreakPolicy.allowedMinutes, id: \.self) { minutes in
                breakButton(minutes: minutes)
            }
        }
    }

    @ViewBuilder
    private func breakButton(minutes: Int) -> some View {
        if prominent {
            Button("\(minutes)-min break") { model.takeOverlayBreak(minutes: minutes) }
                .buttonStyle(.borderedProminent)
        } else {
            Button("\(minutes)-min break") { model.takeOverlayBreak(minutes: minutes) }
                .buttonStyle(.bordered)
        }
    }
}

private struct TodayPlanPanel: View {
    @EnvironmentObject private var model: AppModel
    @State private var isEditing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Today").font(.title2.bold())
                    Spacer()
                    if isEditing {
                        Button("Cancel") {
                            model.cancelEditingPlan()
                            isEditing = false
                        }
                        Button("Add Task") { model.addTask() }
                        Button(model.isSavingPlan ? "Saving…" : "Save Changes") { model.savePlan() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!model.isPlanReady || model.isSavingPlan || !model.planIsDirty)
                    } else {
                        Button("Edit Today") {
                            model.beginEditingPlan()
                            isEditing = true
                        }
                    }
                    Button {
                        model.toggleAllTasksCollapsed(isEditing ? model.tasks : model.executionTasks)
                    } label: {
                        let visibleTasks = isEditing ? model.tasks : model.executionTasks
                        Image(systemName: model.allTasksCollapsed(visibleTasks) ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                            .frame(width: 34, height: 32)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if !isEditing {
                        Toggle("Hide Completed", isOn: $model.hideCompleted)
                            .toggleStyle(.checkbox).font(.caption)
                            .fixedSize(horizontal: true, vertical: false)
                        Text(model.executionCycleSummaryText).foregroundStyle(.secondary)
                    }
                }
                if isEditing && !model.validationIssues.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(model.validationIssues.enumerated()), id: \.offset) { _, issue in
                            Label(issue.description, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(model.isBlocking(issue) ? .red : .yellow)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        (model.validationIssues.contains(where: model.isBlocking) ? Color.red : Color.yellow).opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                }
                if model.executionTasks.isEmpty && model.unplannedWorkStatus?.intentions.isEmpty != false {
                    Text("Today has not been planned.").font(.headline)
                    Text("Work is locked. Schedule a task in this block and save Today first.")
                        .foregroundStyle(.secondary)
                } else if isEditing {
                    let unscheduledTasks = model.tasks.filter { !$0.hasScheduledTime }
                    if !unscheduledTasks.isEmpty {
                        UnscheduledBlockHeader(taskCount: unscheduledTasks.count)
                        ForEach(unscheduledTasks) { task in
                            TaskEditorRow(
                                task: taskBinding(for: task),
                                cyclesChanged: { oldCycles in model.taskCyclesChanged(task.id, previousCycles: oldCycles) },
                                delete: { model.removeTask(id: task.id) },
                                addSubtask: { model.addSubtask(to: task.id) },
                                removeSubtask: { model.removeSubtask(taskID: task.id, subtaskID: $0) },
                                saveTemplate: { model.saveTaskAsTemplate(task) }
                            )
                            .id(task.id)
                            .padding(.horizontal, 14)
                            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    let midnightTasks = model.tasks.filter(isMidnightTask)
                    if !midnightTasks.isEmpty {
                        MidnightBlockHeader(taskCount: midnightTasks.count) {
                            model.addTask(startingAt: 0, before: PlanningSegment.morning.startMinute)
                        }
                        ForEach(midnightTasks) { task in
                            TaskEditorRow(
                                task: taskBinding(for: task),
                                cyclesChanged: { oldCycles in model.taskCyclesChanged(task.id, previousCycles: oldCycles) },
                                delete: { model.removeTask(id: task.id) },
                                addSubtask: { model.addSubtask(to: task.id) },
                                removeSubtask: { model.removeSubtask(taskID: task.id, subtaskID: $0) },
                                saveTemplate: { model.saveTaskAsTemplate(task) }
                            )
                            .id(task.id)
                            .padding(.horizontal, 14)
                            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    ForEach(PlanningSegment.allCases, id: \.self) { segment in
                        let segmentTasks = model.tasks.filter { $0.hasScheduledTime && !isMidnightTask($0) && planningSegment(for: $0) == segment }
                        PlanningBlockHeader(segment: segment, taskCount: segmentTasks.count) {
                            model.addTask(in: segment)
                        }
                        UnplannedIntentionRows(segment: segment)
                        ForEach(segmentTasks) { task in
                            TaskEditorRow(
                                task: taskBinding(for: task),
                                cyclesChanged: { oldCycles in model.taskCyclesChanged(task.id, previousCycles: oldCycles) },
                                delete: { model.removeTask(id: task.id) },
                                addSubtask: { model.addSubtask(to: task.id) },
                                removeSubtask: { model.removeSubtask(taskID: task.id, subtaskID: $0) },
                                saveTemplate: { model.saveTaskAsTemplate(task) }
                            )
                            .id(task.id)
                            .padding(.horizontal, 14)
                            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                } else {
                    let visibleTasks = model.executionTasks.filter { !model.hideCompleted || !$0.isComplete }
                    let unscheduledTasks = visibleTasks.filter { !$0.hasScheduledTime }
                    if !unscheduledTasks.isEmpty {
                        UnscheduledBlockHeader(taskCount: unscheduledTasks.count)
                        ForEach(unscheduledTasks) { task in
                            BreakTaskRow(
                                task: breakTaskBinding(for: task),
                                isExpanded: !model.collapsedTaskIDs.contains(task.id),
                                isCurrent: false,
                                toggleExpanded: { model.toggleCollapsed(task.id) },
                                toggleComplete: { model.toggleTaskCompletion(task.id) }
                            )
                        }
                    }
                    let midnightTasks = visibleTasks.filter(isMidnightTask)
                    if !midnightTasks.isEmpty {
                        MidnightBlockHeader(taskCount: midnightTasks.count)
                        ForEach(midnightTasks) { task in
                            let isCurrent = task.id == model.currentTask?.id
                            BreakTaskRow(
                                task: breakTaskBinding(for: task),
                                isExpanded: isCurrent || !model.collapsedTaskIDs.contains(task.id),
                                isCurrent: isCurrent,
                                toggleExpanded: {
                                    if !isCurrent { model.toggleCollapsed(task.id) }
                                },
                                toggleComplete: { model.toggleTaskCompletion(task.id) }
                            )
                        }
                    }
                    ForEach(PlanningSegment.allCases, id: \.self) { segment in
                        let segmentTasks = visibleTasks.filter { $0.hasScheduledTime && !isMidnightTask($0) && planningSegment(for: $0) == segment }
                        PlanningBlockHeader(segment: segment, taskCount: segmentTasks.count)
                        UnplannedIntentionRows(segment: segment)
                        ForEach(segmentTasks) { task in
                            let isCurrent = task.id == model.currentTask?.id
                            BreakTaskRow(
                                task: breakTaskBinding(for: task),
                                isExpanded: isCurrent || !model.collapsedTaskIDs.contains(task.id),
                                isCurrent: isCurrent,
                                toggleExpanded: {
                                    if !isCurrent { model.toggleCollapsed(task.id) }
                                },
                                toggleComplete: { model.toggleTaskCompletion(task.id) }
                            )
                        }
                    }
                }
            }
            .padding(28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: model.planIsDirty) { _, dirty in
            if !dirty { isEditing = false }
        }
    }

    private func taskBinding(for task: PlanTask) -> Binding<PlanTask> {
        Binding(
            get: { model.tasks.first(where: { $0.id == task.id }) ?? task },
            set: { model.updateTodayTask($0) }
        )
    }

    private func breakTaskBinding(for task: PlanTask) -> Binding<PlanTask> {
        Binding(
            get: { model.tasks.first(where: { $0.id == task.id }) ?? task },
            set: { model.updateBreakTask($0) }
        )
    }
}

private struct BreakTaskRow: View {
    @Binding var task: PlanTask
    let isExpanded: Bool
    let isCurrent: Bool
    let toggleExpanded: () -> Void
    let toggleComplete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Button(action: toggleComplete) {
                    Image(systemName: task.isComplete ? "checkmark.circle.fill" : "circle")
                }
                .buttonStyle(.plain)
                Text(task.title).font(.headline)
                Spacer()
                Text("\(MarkdownPlanCodec.time(task.startMinute))–\(MarkdownPlanCodec.time(task.endMinute))")
                    .monospacedDigit().foregroundStyle(.secondary)
                Button(action: toggleExpanded) {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .frame(width: 56, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    breakField("Task name") {
                        TextField("Task name", text: $task.title, axis: .vertical)
                            .textFieldStyle(.plain)
                    }
                    breakField("MVP") {
                        TextField("Shortest acceptable finish", text: $task.mvp, axis: .vertical)
                            .textFieldStyle(.plain)
                    }
                    breakField("Description") {
                        TextEditor(text: descriptionBinding)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 72)
                    }
                    ForEach(0..<3, id: \.self) { index in
                        HStack(spacing: 9) {
                            Button {
                                subtaskCompleteBinding(index).wrappedValue.toggle()
                            } label: {
                                Image(systemName: subtaskCompleteBinding(index).wrappedValue ? "checkmark.square.fill" : "square")
                            }
                            .buttonStyle(.plain)
                            TextField("Subtask \(index + 1)", text: subtaskTitleBinding(index), axis: .vertical)
                                .textFieldStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding()
        .background(isCurrent ? Color.orange.opacity(0.2) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    private func breakField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            content()
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var descriptionBinding: Binding<String> {
        Binding(
            get: { task.description ?? "" },
            set: { task.description = $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        )
    }

    private func subtaskTitleBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { task.coreTasks.indices.contains(index) ? task.coreTasks[index].title : "" },
            set: { value in
                ensureSubtask(index)
                task.coreTasks[index].title = value
            }
        )
    }

    private func subtaskCompleteBinding(_ index: Int) -> Binding<Bool> {
        Binding(
            get: { task.coreTasks.indices.contains(index) ? task.coreTasks[index].isComplete : false },
            set: { value in
                ensureSubtask(index)
                task.coreTasks[index].isComplete = value
            }
        )
    }

    private func ensureSubtask(_ index: Int) {
        while task.coreTasks.count <= index { task.coreTasks.append(CoreTask(title: "")) }
    }
}
