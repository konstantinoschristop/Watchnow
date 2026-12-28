//
//  SettingsView.swift
//  Watchnow
//
//  The app's first settings screen. Presented as a sheet from the Watchlist
//  tab, because that is where the things it governs live.
//
//  Built as a plain `Form` rather than from the app's card vocabulary on
//  purpose: a settings list is a system-shaped screen, and the system shape
//  is already correct at every Dynamic Type size and under VoiceOver without
//  a line of layout code. The design tokens exist for content surfaces —
//  posters, briefings, swipe decks — and this is not one.
//
//  It gathers three things that until now had nowhere to live: the new alert
//  switches, the iCloud sync state, and the data-source attributions TMDB's
//  terms require.
//

import SwiftUI

struct SettingsView: View {

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var permission = NotificationPermission.shared
    @ObservedObject private var syncStatus = SyncStatus.shared

    /// Mirrors of the persisted switches. `@UserDefault` is not observable,
    /// so the view holds the working copy and writes through on change —
    /// the same shape as `isReminderOn` and `isLiked` on the details screen.
    @State private var episodeAlerts = true
    @State private var streamingAlerts = true
    /// The Friday reminder's stored preference. Shown as on only while iOS
    /// would actually deliver it, so a user who later turns notifications off
    /// in iOS Settings sees an honest switch — and finds it on again, without
    /// having to re-choose, if they turn them back on.
    @State private var weeklyReminder = false

    @State private var providers: [WatchProvider] = []
    @State private var selectedProviderIDs: Set<Int> = []

    var body: some View {
        NavigationStack {
            Form {
                alertsSection
                servicesSection
                languageSection
                syncSection
                aboutSection
                #if DEBUG
                SettingsDebugSection()
                #endif
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task {
            episodeAlerts = AlertPreferences.episodeAlertsEnabled
            streamingAlerts = AlertPreferences.streamingAlertsEnabled
            weeklyReminder = AlertPreferences.weeklyMovieNightReminderEnabled
            selectedProviderIDs = Set(StreamingPreferences.providerIDs)
            await permission.refreshStatus()
            providers = await StreamingProviderCatalog.load(
                region: Locale.current.region?.identifier ?? "US")
        }
        .onChange(of: episodeAlerts) { _, value in
            AlertPreferences.episodeAlertsEnabled = value
        }
        .onChange(of: streamingAlerts) { _, value in
            AlertPreferences.streamingAlertsEnabled = value
        }
    }

    // MARK: - Alerts

    private var alertsSection: some View {
        Section {
            Toggle("Episode alerts", isOn: $episodeAlerts)
                .accessibilityHint("Tells you the day the next episode of a saved series airs")

            Toggle("Now streaming alerts", isOn: $streamingAlerts)
                .accessibilityHint("Tells you when a saved title lands on a service you have")

            weeklyReminderToggle

            permissionRow
        } header: {
            Text("Alerts")
        } footer: {
            Text(alertsFooter)
        }
    }

    private var weeklyReminderIsOn: Binding<Bool> {
        Binding(
            get: { weeklyReminder && permission.isAuthorized },
            set: { newValue in
                weeklyReminder = newValue
                Task {
                    let result = await WeeklyMovieNightReminder.setEnabled(newValue)
                    await permission.refreshStatus()
                    // A refusal puts the switch back; the row below says why.
                    weeklyReminder = result == .enabled
                }
            }
        )
    }

    /// Opt-in, and separate from the alert switches above: it is not about a
    /// title the user saved, and having allowed notifications for those is
    /// not consent to a weekly nudge.
    @ViewBuilder
    private var weeklyReminderToggle: some View {
        Toggle(isOn: weeklyReminderIsOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Weekly Movie Night Reminder")
                Text("Get a little reminder every Friday at 20:00.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityHint("Opens Movie Night when you tap the notification on Friday evening.")

        // Denied in iOS Settings: say so, and the "Open iOS Settings" row
        // below is the way there. (Not yet asked is handled by the switch
        // itself — flipping it is what raises the system prompt.)
        if permission.status == .denied {
            Text("Notifications are turned off for WatchNow in iOS Settings, so this reminder can’t be delivered.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// Only shown when iOS is the thing standing in the way. When permission
    /// is granted the switches above are the whole story, and a row saying
    /// "notifications: on" would be noise.
    @ViewBuilder
    private var permissionRow: some View {
        if !permission.isAuthorized {
            Button {
                Task { await permission.requestFromSettings() }
            } label: {
                HStack {
                    Text(permission.canStillAsk ? "Turn on notifications" : "Open iOS Settings")
                        .foregroundStyle(Color.accentColor)
                    Spacer(minLength: 0)
                    Image(systemName: permission.canStillAsk ? "bell.badge" : "arrow.up.right.square")
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var alertsFooter: String {
        if permission.isAuthorized {
            return String(localized: "Alerts cover titles you have saved. Mute a single title with the bell on its page.")
        }
        if permission.canStillAsk {
            return String(localized: "Notifications are off for Watchnow, so nothing will be delivered yet.")
        }
        return String(localized: "Notifications are turned off for Watchnow in iOS Settings, so nothing will be delivered.")
    }

    // MARK: - Services

    /// Until now this question could only be answered inside Movie Night's
    /// setup screen, which made it invisible to anyone who had not played a
    /// round. It decides what "a service you have" means for every
    /// now-streaming alert, so it belongs somewhere a user would think to
    /// look.
    @ViewBuilder
    private var servicesSection: some View {
        if !providers.isEmpty {
            Section {
                ProviderPickerGrid(providers: providers,
                                   selectedIDs: selectedProviderIDs,
                                   onToggle: toggleProvider)
                    .padding(.vertical, 4)
            } header: {
                Text("Your services")
            } footer: {
                Text(selectedProviderIDs.isEmpty
                     ? "Pick the services you subscribe to and Watchnow will tell you when a saved title lands on one."
                     : "Used for now-streaming alerts and for Movie Night.")
            }
        }
    }

    private func toggleProvider(_ id: Int) {
        if selectedProviderIDs.contains(id) { selectedProviderIDs.remove(id) }
        else { selectedProviderIDs.insert(id) }
        StreamingPreferences.save(selectedProviderIDs)
    }

    // MARK: - Language

    /// The app's language is chosen where iOS keeps it: on Watchnow's page in
    /// Settings, which lists every language the app is translated into and
    /// relaunches it in the new one. An in-app picker would have to override
    /// `AppleLanguages` behind the system's back and still need a restart.
    /// TMDB requests read the same preference, so titles and synopses follow.
    private var languageSection: some View {
        Section {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                HStack {
                    Text("Language", comment: "Settings row: the app's language")
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Text(currentLanguageName)
                        .foregroundStyle(.secondary)
                    Image(systemName: "arrow.up.right.square")
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Opens iOS Settings", comment: "Accessibility hint: the Language row opens the iOS Settings app"))
        } footer: {
            Text("Choose Watchnow's language in iOS Settings. Titles and synopses follow it too.",
                 comment: "Settings footer under the Language row")
        }
    }

    /// The language the app is running in, named in that language and
    /// capitalised as a list value ("Français", not "français").
    private var currentLanguageName: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        let name = Locale.current.localizedString(forIdentifier: code) ?? code
        return name.prefix(1).uppercased(with: .current) + name.dropFirst()
    }

    // MARK: - Sync

    @ViewBuilder
    private var syncSection: some View {
        if syncStatus.isAvailable {
            Section {
                HStack {
                    Label("iCloud", systemImage: "checkmark.icloud")
                    Spacer(minLength: 0)
                    Text(syncCaption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } header: {
                Text("Sync")
            } footer: {
                Text("Your watchlist, folders, taste and alert settings follow you to your other devices.")
            }
        }
    }

    private var syncCaption: String {
        guard let date = syncStatus.lastSyncedAt else { return String(localized: "Synced", comment: "iCloud sync status") }
        if Date().timeIntervalSince(date) < 5 { return String(localized: "Just now", comment: "iCloud sync status: synced a moment ago") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: - About

    private var aboutSection: some View {
        Section {
            HStack {
                Text("Version")
                Spacer(minLength: 0)
                Text(versionString)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } header: {
            Text("About")
        } footer: {
            // TMDB's terms require this wording in-app, and their licensing
            // of the availability data requires the JustWatch credit beside
            // it. Both already appear on the details screen; this is the
            // app-level home for them.
            Text("This product uses the TMDB API but is not endorsed or certified by TMDB. Streaming availability provided by JustWatch.")
        }
    }

    private var versionString: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        return short
    }
}
