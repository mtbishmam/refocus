import SwiftUI
import RefocusCore

struct WorkspaceSettings: View {
    @ObservedObject var model: WorkspaceModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Workspace", selection: $model.page) {
                    ForEach(WorkspaceModel.Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Spacer()
                Button("Save Workspace Now") { model.save() }.disabled(model.busy)
                Button("Restore Last Workspace") { model.restoreLatest() }.disabled(model.busy || model.snapshots.isEmpty)
            }
            .padding(16)
            Divider()
            switch model.page {
            case .settings: settings
            case .profiles: profiles
            case .history: history
            case .diagnostics: diagnostics
            }
            Divider()
            HStack {
                if model.busy { ProgressView().controlSize(.small) }
                Text(model.message).font(.callout).textSelection(.enabled)
                Spacer()
            }
            .padding(12)
        }
        .frame(minWidth: 655, minHeight: 500)
    }

    private var settings: some View {
        Form {
            Section("Applications") {
                TextField("Included bundle IDs", text: $model.options.applications)
                Text("Defaults: Obsidian, Notion, and Codex. Separate IDs with commas. Removing an ID excludes that app from saving and restoring.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Excluded app window title fragments", text: $model.options.excludedTitles)
                Toggle("Reopen missing local documents", isOn: $model.options.reopenDocuments)
                Toggle("Back up Brave and Chrome tabs", isOn: $model.options.browser)
                Text("Off by default: both browsers can restore their own sessions. If enabled, Workspace only adds missing web links; it never reads browser profiles or closes tabs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Saving and restoration") {
                Toggle("Automatic workspace saving", isOn: $model.options.automatic)
                Picker("Snapshot interval", selection: $model.options.interval) {
                    Text("1 hour").tag(3_600)
                    Text("3 hours").tag(10_800)
                    Text("6 hours").tag(21_600)
                }
                Toggle("Restore automatically after a Mac restart", isOn: $model.options.restoreAtRestart)
                Stepper("Startup delay: \(model.options.delay) seconds", value: $model.options.delay, in: 5...120, step: 5)
                Stepper("\(model.options.retention) total snapshot slots", value: $model.options.retention, in: 2...50)
                if let capacity = model.automaticCapacity {
                    Text("\(capacity) slot(s) available for automatic history. Named profiles and manually saved layouts are never rotated out.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if model.hold && model.options.automatic {
                    Button("Resume Automatic Saving") { model.resumeAutomaticSaving() }.disabled(model.busy)
                }
                Toggle("Restore existing Mission Control Desktops (experimental)", isOn: $model.options.experimentalSpaces)
                Text("Workspace starts with ReFocus. To run it at login, enable Launch at Login in ReFocus Settings. Save your first layout with Save Workspace Now.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Permissions and shortcuts") {
                LabeledContent("Accessibility", value: model.trusted ? "Granted" : "Required for app windows")
                Button("Grant Accessibility…") { model.requestAccess() }
                if !model.trusted {
                    Text("If ReFocus Workspace already shows On after an update, remove its old entry in Privacy & Security, then add the installed helper again. Turning it off and on can keep the old signature.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Show Workspace Helper in Finder") { model.revealAccessHelper() }
                }
                Button("Open Automation Settings") { model.systemSettings("Privacy_Automation") }
                Toggle("Enable global shortcuts (⌃⌥⌘S to save, ⌃⌥⌘R to restore)", isOn: $model.options.shortcuts)
                Text("Workspace data stays on this Mac. No Screen Recording permission is needed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }

    private var profiles: some View {
        VStack(alignment: .leading) {
            HStack {
                Button("Create from Current Workspace…") { model.createProfile() }
                Button("Import Profile…") { model.importProfile() }
                Spacer()
            }
            .disabled(model.busy || model.profileIssue != nil)
            .padding([.top, .horizontal])
            if let issue = model.profileIssue { Text(issue).foregroundStyle(.orange).padding(.horizontal) }
            List(model.profiles) { profile in
                HStack {
                    VStack(alignment: .leading) {
                        Text(profile.name).font(.headline)
                        snapshotLabel(profile.snapshot)
                    }
                    Spacer()
                    Button("Restore") { model.restore(profile.snapshot, fromProfile: true) }.disabled(model.busy)
                    Menu("Actions") {
                        Button("Rename…") { model.rename(profile) }
                        Button("Update from Current Workspace") { model.update(profile) }
                        Button("Duplicate") { model.duplicate(profile) }
                        Button("Export…") { model.export(profile) }
                        Divider()
                        Button("Delete…", role: .destructive) { model.remove(profile) }
                    }.fixedSize().disabled(model.busy)
                }
            }
        }
    }

    private var history: some View {
        List {
            if model.snapshots.isEmpty { Text("No snapshots yet. Save once while your windows are arranged the way you want.") }
            ForEach(model.snapshots) { snapshot in
                HStack {
                    snapshotLabel(snapshot)
                    Spacer()
                    Button("Restore") { model.restore(snapshot) }.disabled(model.busy)
                }
            }
        }
    }

    private func snapshotLabel(_ snapshot: RefocusCore.WorkspaceSnapshot) -> some View {
        VStack(alignment: .leading) {
            Text(snapshot.capturedAt.formatted(date: .abbreviated, time: .shortened))
            Text("\(snapshot.apps.count) app(s) · \(snapshot.apps.reduce(0) { $0 + $1.windows.count + ($1.browser?.count ?? 0) }) window(s)")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var diagnostics: some View {
        Form {
            Section("Status") {
                LabeledContent("Accessibility", value: model.trusted ? "Granted" : "Not granted")
                LabeledContent("Automatic saving", value: model.hold ? "Held to protect the last snapshot" : model.options.automatic ? "On" : "Off")
                Toggle("Include technical counts in diagnostics", isOn: $model.options.diagnostics)
                Text("Diagnostics do not include titles, paths or URLs and are not uploaded.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Last operation") {
                ForEach(Array(model.details.enumerated()), id: \.offset) { _, issue in Text(issue).textSelection(.enabled) }
                if model.details.isEmpty { Text("No issues reported.").foregroundStyle(.secondary) }
            }
        }.formStyle(.grouped)
    }
}
