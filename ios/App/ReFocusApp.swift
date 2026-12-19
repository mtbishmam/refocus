import FamilyControls
import ManagedSettings
import SwiftUI
import UIKit

@main
struct ReFocusApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
        }
    }
}

struct HomeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var authorization = AuthorizationCenter.shared
    @State private var session = ScreenTimeState()
    @State private var social = FamilyActivitySelection(includeEntireCategory: false)
    @State private var opera = FamilyActivitySelection(includeEntireCategory: false)
    @State private var showSocialPicker = false
    @State private var showOperaPicker = false
    @State private var working = false
    @State private var errorText: String?
    @State private var loadedPicks = false

    private let accent = Color(red: 0.75, green: 0.89, blue: 0.98)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("ReFocus")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)

                statusCard

                if let problem = errorText ?? session.monitoringError {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }

                if !authorized {
                    Button("Allow Screen Time Access", action: authorize)
                        .buttonStyle(.borderedProminent)
                    Text("ReFocus needs Screen Time access to count usage and block the apps you choose.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    appGroups
                    controls
                }
            }
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color(red: 0.06, green: 0.08, blue: 0.12).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(accent)
        .buttonBorderShape(.roundedRectangle(radius: 12))
        .controlSize(.large)
        .familyActivityPicker(isPresented: $showSocialPicker, selection: $social)
        .familyActivityPicker(isPresented: $showOperaPicker, selection: $opera)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if authorized {
                refresh()
            } else if !loadedPicks {
                if let stored = try? ScreenTimeStateStore().load() {
                    loadPicks(from: stored)
                    if stored.cycle != nil {
                        authorize()
                    }
                }
            }
        }
        .task(id: session.cycle) {
            guard let cycle = session.cycle, cycle.phase == .cooldown else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, cycle.startsAt.timeIntervalSinceNow)))
                if scenePhase == .active && authorized { refresh() }
            } catch is CancellationError {
                // The view or cooldown changed while waiting.
            } catch {
                errorText = error.localizedDescription
            }
        }
        .onChange(of: authorized) { wasAuthorized, isAuthorized in
            if wasAuthorized && !isAuthorized {
                perform { try ScreenTimeController().disable(authorizationRevoked: true) }
                social = FamilyActivitySelection(includeEntireCategory: false)
                opera = FamilyActivitySelection(includeEntireCategory: false)
                loadedPicks = false
            }
        }
    }

    private var authorized: Bool {
        authorization.authorizationStatus == .approved || authorization.authorizationStatus == .approvedWithDataAccess
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: statusIcon)
                .font(.title2)
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            switch session.cycle?.phase {
            case .available:
                Text("Monitoring").font(.title2.bold())
                Text("Usage counts automatically when you open any of your selected apps.")
            case .operaOnly:
                Text("Continue in Opera").font(.title2.bold())
                Text("Your shared 20 minutes are up. Opera stays available for the remainder of its 15 minutes.")
            case .cooldown:
                Text("Cooling down").font(.title2.bold())
                if let end = session.cycle?.startsAt {
                    Text("All four apps are blocked until \(end.formatted(date: .omitted, time: .shortened)).")
                    Text(timerInterval: (end - UsageCycle.cooldownDuration)...end, countsDown: true)
                        .font(.system(.title, design: .monospaced).bold())
                        .monospacedDigit()
                        .foregroundStyle(accent)
                        .accessibilityLabel("Cooldown time remaining")
                }
            case nil:
                Text("Set up your session").font(.title2.bold())
                Text("Choose the apps for your shared 20 minutes and your 15 minutes in Opera.")
            }
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 20))
    }

    private var statusIcon: String {
        switch session.cycle?.phase {
        case .cooldown: "lock.fill"
        case .operaOnly: "arrow.up.right"
        case .available: "timer"
        case nil: "hourglass"
        }
    }

    private var appGroups: some View {
        VStack(spacing: 0) {
            appGroup(
                "Shared allowance", duration: "20 min", expected: "Opera GX, X, Reddit",
                button: "Choose Social Apps", tokens: social.applicationTokens,
                select: { showSocialPicker = true }
            )
            Divider()
            appGroup(
                "Opera allowance", duration: "15 min", expected: "Opera",
                button: "Choose Opera", tokens: opera.applicationTokens,
                select: { showOperaPicker = true }
            )
            Divider()
            HStack {
                Text("Cooldown").font(.headline)
                Spacer()
                Text("1 hour").foregroundStyle(.secondary)
            }
            .padding(16)
        }
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
    }

    private func appGroup(
        _ title: String, duration: String, expected: String, button: String,
        tokens: Set<ApplicationToken>, select: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text(duration).foregroundStyle(.secondary)
            }
            if tokens.isEmpty {
                Text(expected).foregroundStyle(.secondary)
            } else {
                ForEach(Array(tokens), id: \.self) { token in
                    Label(token)
                }
            }
            if session.cycle == nil {
                Button(button, action: select)
                    .font(.subheadline)
                    .disabled(working)
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private var controls: some View {
        if session.cycle == nil {
            Button {
                guard let selectedApps else { return }
                perform { try ScreenTimeController().enable(with: selectedApps) }
            } label: {
                Text("Enable Monitoring").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(working || selectedApps == nil)

            if selectedApps == nil && (!social.applicationTokens.isEmpty || !opera.applicationTokens.isEmpty ||
                                      !picksContainOnlyApps) {
                Text("Select exactly Opera GX, X, and Reddit in the first group and regular Opera in the second.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else {
            if session.cycle?.phase == .operaOnly {
                Button("Open Opera", action: openOpera)
                    .buttonStyle(.borderedProminent)
            }
            if session.monitoringError != nil || session.cycle?.phase == .cooldown {
                Button("Refresh Monitoring", action: refresh)
                    .disabled(working)
            }
            if session.cycle?.phase == .available {
                Button("Turn Off Monitoring") {
                    perform { try ScreenTimeController().disable() }
                }
                .disabled(working)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var picksContainOnlyApps: Bool {
        social.categoryTokens.isEmpty && social.webDomainTokens.isEmpty &&
        opera.categoryTokens.isEmpty && opera.webDomainTokens.isEmpty
    }

    private var selectedApps: SelectedApps? {
        guard picksContainOnlyApps, opera.applicationTokens.count == 1,
              let operaToken = opera.applicationTokens.first else { return nil }
        let apps = SelectedApps(social: social.applicationTokens, opera: operaToken)
        return apps.isValid ? apps : nil
    }

    private func loadPicks(from state: ScreenTimeState) {
        guard !loadedPicks else { return }
        loadedPicks = true
        if let apps = state.apps {
            social.applicationTokens = apps.social
            opera.applicationTokens = [apps.opera]
        }
    }

    private func authorize() {
        guard !working else { return }
        working = true
        errorText = nil
        Task { @MainActor in
            do {
                try await authorization.requestAuthorization(for: .individual)
                working = false
                if authorized { refresh() }
            } catch {
                errorText = error.localizedDescription
                working = false
            }
        }
    }

    private func refresh() {
        perform { try ScreenTimeController().refresh() }
    }

    private func perform(_ work: @escaping @Sendable () throws -> ScreenTimeState) {
        guard !working else { return }
        working = true
        errorText = nil
        Task { @MainActor in
            defer { working = false }
            do {
                let state = try await Task.detached {
                    try work()
                }.value
                session = state
                loadPicks(from: state)
                if scenePhase == .active && state.cycle?.phase == .operaOnly,
                   try ScreenTimeController().consumeOperaHandoff() {
                    openOpera()
                }
            } catch {
                if let stored = try? ScreenTimeStateStore().load() {
                    session = stored
                    loadPicks(from: stored)
                }
                errorText = error.localizedDescription
            }
        }
    }

    private func openOpera() {
        guard authorized, session.cycle?.phase == .operaOnly,
              let url = URL(string: "touch-https://www.opera.com/") else { return }
        UIApplication.shared.open(url) { opened in
            if !opened {
                errorText = "ReFocus couldn’t open Opera. Open regular Opera from your Home Screen."
            }
        }
    }
}
