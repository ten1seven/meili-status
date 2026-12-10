import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Updater.self) private var updater
    @Environment(\.openURL) private var openURL
    @State private var keyField = ""
    @State private var savedNote: String?

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Accounts") {
                ForEach(model.accounts) { account in
                    AccountRow(account: account)
                }
                HStack {
                    Button(model.isSigningIn ? "Waiting for sign-in…" : "Add Account…") { model.addAccount() }
                        .disabled(model.isSigningIn)
                    Menu("More") {
                        Button("Add Using Default Browser…") { model.addAccount(privateWindow: false) }
                        Button("Open Dashboard…") { openURL(URL(string: "https://cloud.meilisearch.com")!) }
                    }
                    .fixedSize()
                    Spacer()
                    if let note = savedNote ?? model.signInNote {
                        Label(note, systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.caption).lineLimit(1)
                    }
                }
                Text("Add Account opens Meilisearch sign-in in a private window, so you can use a different login than the one your browser remembers. Each account gets read-only access; sessions are stored in the Keychain and renew themselves. A login that can see several teams shows each team separately in the switcher.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let error = model.signInError {
                    Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
            }

            Section(model.activeWorkspace.map { "Project · \($0.title)" } ?? "Project") {
                Picker("Project", selection: Binding(get: { model.selectedProject?.id.value ?? "" }, set: { model.selectProject($0) })) {
                    if model.projects.isEmpty { Text(model.isRefreshing ? "Loading…" : "No projects").tag("") }
                    ForEach(model.projects) { project in
                        Text(project.planName.map { "\(project.name) · \($0)" } ?? project.name).tag(project.id.value)
                    }
                }
                .disabled(model.projects.isEmpty)

                SecureField("Instance API key", text: $keyField, prompt: Text(model.hasInstanceKey ? "Saved. Paste to replace" : "Default Read-Only Admin API Key"))
                    .onSubmit(saveKey)
                    .disabled(model.selectedProject == nil)
                HStack {
                    Button("Save Key", action: saveKey).disabled(keyField.trimmingCharacters(in: .whitespaces).isEmpty)
                    if model.hasInstanceKey {
                        Button("Remove Key", role: .destructive) { keyField = ""; model.saveInstanceKey("") }
                    }
                }
                Text("Optional. Use the project's Default Read-Only Admin API Key (or any key with *.get on all indexes) to show indexes, document counts and failed tasks. Saved per project in the Keychain.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            Section(model.activeWorkspace.map { "Budget · \($0.title)" } ?? "Menu bar gauge") {
                TextField("Monthly budget", value: $model.monthlyBudget, format: .currency(code: model.currency))
                Text("Budgets are saved per account (or team), so each client can have its own. The gauge tracks the selected one's estimated monthly cost against it. Set to 0 to track included searches on the Build plan instead.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Show percentage next to the gauge", isOn: $model.showPercentInMenuBar)
            }

            Section("Behavior") {
                Picker("Refresh every", selection: $model.refreshInterval) {
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                    Text("15 minutes").tag(900)
                    Text("1 hour").tag(3600)
                }
                .onChange(of: model.refreshInterval) { _, _ in model.startPolling() }
                Toggle("Notify when an account nears its limit", isOn: $model.notifyOnUsage)
                Text("Covers every signed-in account: a notification when one is on pace to pass its budget (or included searches), again at 90%, and again past 100%. Each fires once a month.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if model.notifyOnUsage {
                    HStack {
                        Button("Send Test Notification") { model.sendTestNotification() }
                        if model.notificationsDenied {
                            Button("Open Notification Settings…") {
                                openURL(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                            }
                        }
                    }
                    if model.notificationsDenied {
                        Text("Notifications are turned off for Meili Status in System Settings.")
                            .font(.caption).foregroundStyle(.red)
                    }
                }
                Toggle("Launch at login", isOn: $model.launchAtLogin)
                if let error = model.launchAtLoginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Updates") {
                if updater.isAvailable {
                    Toggle("Check for updates automatically", isOn: Binding(
                        get: { updater.automaticallyChecks },
                        set: { updater.automaticallyChecks = $0 }))
                }
                HStack {
                    Text("Version \(Updater.currentVersion)").foregroundStyle(.secondary)
                    Spacer()
                    Button("Check for Updates…") { updater.checkForUpdates() }
                        .disabled(!updater.canCheckForUpdates)
                }
                if !updater.isAvailable {
                    Text("Updates are off in development builds.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("About") {
                Text("Cost and usage come from Meilisearch Cloud's Management API, which the official `meili` CLI uses but which isn't publicly documented, so fields may change. Costs are Meilisearch's month-to-date estimate per UTC calendar month; invoices live in the Billing tab of the dashboard.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .modifier(ContentHeightReader(height: $contentHeight))
        // As tall as the form, but never taller than the screen above the Dock; the form scrolls the rest.
        .frame(width: 460, height: min(contentHeight > 0 ? contentHeight : Self.fallbackHeight, Self.maxHeight))
    }

    @State private var contentHeight: CGFloat = 0

    private static let fallbackHeight: CGFloat = 1_200

    /// The usable screen height (macOS excludes the menu bar and Dock), less the window's title bar and a margin.
    private static var maxHeight: CGFloat {
        let screen = NSScreen.main ?? NSScreen.screens.first
        return max(320, (screen?.visibleFrame.height ?? 800) - 48)
    }

    private func saveKey() {
        let key = keyField.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        model.saveInstanceKey(key)
        keyField = ""
        flash("Key saved to Keychain")
    }

    private func flash(_ note: String) {
        savedNote = note
        Task {
            try? await Task.sleep(for: .seconds(3))
            savedNote = nil
        }
    }
}

/// One signed-in account: an editable label, its login, and sign-in/remove actions.
struct AccountRow: View {
    @Environment(AppModel.self) private var model
    let account: CloudAccount
    @State private var confirmRemove = false

    private var detail: String {
        if model.isSignedOut(account.id) { return "Signed out" }
        var parts: [String] = []
        if let email = account.email { parts.append(email) }
        if let data = model.accountData[account.id] {
            let teams = Set(data.projects.compactMap { $0.teamId?.value }).count
            parts.append("\(data.projects.count) project\(data.projects.count == 1 ? "" : "s")")
            if teams > 1 { parts.append("\(teams) teams") }
            if let error = data.error { parts.append(error) }
        } else {
            parts.append("Loading…")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: model.activeAccount?.id == account.id ? "person.crop.circle.fill" : "person.crop.circle")
                .font(.system(size: 18))
                .foregroundStyle(model.activeAccount?.id == account.id ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                TextField("Label", text: Binding(get: { account.nickname ?? "" }, set: { model.rename(account.id, to: $0) }),
                          prompt: Text(account.name ?? account.email ?? "Label, e.g. client name"))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .font(.body.weight(.medium))
                    .help("Label shown in the switcher, e.g. the client's name")
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(model.isSignedOut(account.id) ? .red : .secondary)
                    .lineLimit(1)
            }
            Spacer()
            if model.isSignedOut(account.id) {
                Button("Sign In Again") { model.addAccount(reauthorizing: account.id) }
                    .disabled(model.isSigningIn)
            }
            Button("Remove", role: .destructive) { confirmRemove = true }
        }
        .confirmationDialog("Remove \(account.displayName)?", isPresented: $confirmRemove) {
            Button("Remove Account", role: .destructive) { model.removeAccount(account.id) }
        } message: {
            Text("Signs this account out of Meili Status and forgets its budgets. Instance API keys you saved for its projects stay in the Keychain.")
        }
    }
}

/// Reports the form's scrollable content height, so the window can fit it exactly when there's room.
private struct ContentHeightReader: ViewModifier {
    @Binding var height: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self, of: { $0.contentSize.height }) { _, value in
                if abs(value - height) > 1 { height = value }
            }
        } else {
            content
        }
    }
}
