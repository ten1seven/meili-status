import Foundation
import SwiftUI
import ServiceManagement

struct StatusMessage: Identifiable {
    enum Kind {
        case incident, maintenance, project, usage, tasks, error

        var symbol: String {
            switch self {
            case .incident: return "exclamationmark.triangle.fill"
            case .maintenance: return "wrench.and.screwdriver.fill"
            case .project: return "server.rack"
            case .usage: return "gauge.with.dots.needle.67percent"
            case .tasks: return "xmark.octagon.fill"
            case .error: return "wifi.exclamationmark"
            }
        }
    }

    let id: String
    let kind: Kind
    let title: String
    var detail: String? = nil
    var date: Date? = nil
    var url: URL? = nil
}

/// What the menu bar gauge tracks.
struct GaugeMetric {
    enum Kind: String { case budget, searches }

    let kind: Kind
    let fraction: Double
    let caption: String
    let usedLabel: String
    let limitLabel: String
    /// Straight-line projection of `fraction` to the end of the month.
    var projectedFraction: Double? = nil

    /// "monthly budget" or "included searches", for sentences.
    var noun: String { kind == .budget ? "monthly budget" : "included searches" }
}

/// How close a workspace is to its limit. Ordered, so alerts only fire when it gets worse.
enum UsageRisk: Int, Comparable {
    case ok, atRisk, near, over

    /// Projections are too jumpy to warn on in the first few days of the month.
    static let projectionGrace = 0.15

    init(_ metric: GaugeMetric, monthElapsed: Double) {
        if metric.fraction >= 1 { self = .over }
        else if metric.fraction >= 0.9 { self = .near }
        else if monthElapsed >= Self.projectionGrace, (metric.projectedFraction ?? 0) >= 1 { self = .atRisk }
        else { self = .ok }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var label: String? {
        switch self {
        case .ok: return nil
        case .atRisk: return "On pace to pass"
        case .near: return "Near the limit"
        case .over: return "Over the limit"
        }
    }
}

/// One workspace's headline figures, for the other-accounts strip and notifications.
struct WorkspaceSummary: Identifiable {
    let workspace: Workspace
    let metric: GaugeMetric?
    let risk: UsageRisk
    let cost: Double?
    let currency: String
    let signedOut: Bool

    var id: String { workspace.id }
}

/// A signed-in Meilisearch Cloud login. Its OAuth session lives in the Keychain under its id.
struct CloudAccount: Codable, Identifiable, Hashable {
    let id: String
    var email: String?
    var name: String?
    /// Optional label set in Settings, e.g. the client's name.
    var nickname: String?

    var displayName: String {
        if let nickname, !nickname.trimmingCharacters(in: .whitespaces).isEmpty { return nickname }
        return name ?? email ?? "Meilisearch account"
    }
}

/// Everything fetched for one account on its last refresh. Kept per account so switching is instant
/// and every account stays current in the background.
struct AccountData {
    var user: CloudUser?
    var teams: [CloudTeam] = []
    var regions: [CloudRegion] = []
    var projects: [CloudProject] = []
    var costs: [String: ProjectCost] = [:]
    var error: String?
    var costError: String?
    var signedOut = false
    var fetchedAt: Date?
    /// When user, teams and regions were last fetched; they're refreshed less often than the rest.
    var profileFetchedAt: Date?
}

/// One entry in the switcher: an account, narrowed to a single team when the login can see projects in
/// several teams, so two clients' costs are never added together.
struct Workspace: Identifiable, Hashable {
    let accountId: String
    /// nil means every project the login can see.
    let teamId: String?
    let title: String
    let subtitle: String?

    var id: String { Self.key(accountId, teamId) }
    static func key(_ accountId: String, _ teamId: String?) -> String { "\(accountId)|\(teamId ?? "")" }
}

@MainActor
@Observable
final class AppModel {
    // MARK: Settings

    private let defaults: UserDefaults
    private let usesKeychain: Bool

    var accounts: [CloudAccount] {
        didSet { if let data = try? JSONEncoder().encode(accounts) { defaults.set(data, forKey: "accounts") } }
    }
    private(set) var activeWorkspaceId: String {
        didSet { defaults.set(activeWorkspaceId, forKey: "activeWorkspaceId") }
    }
    /// Selected project per workspace id.
    private var selectedProjects: [String: String] {
        didSet { defaults.set(selectedProjects, forKey: "selectedProjects") }
    }
    /// Monthly budget per workspace id.
    private var budgets: [String: Double] {
        didSet { defaults.set(budgets, forKey: "budgets") }
    }
    var refreshInterval: Int {
        didSet { defaults.set(refreshInterval, forKey: "refreshInterval") }
    }
    var showPercentInMenuBar: Bool {
        didSet { defaults.set(showPercentInMenuBar, forKey: "showPercentInMenuBar") }
    }
    var launchAtLogin: Bool {
        didSet { applyLaunchAtLogin() }
    }
    var notifyOnUsage: Bool {
        didSet {
            defaults.set(notifyOnUsage, forKey: "notifyOnUsage")
            if notifyOnUsage { Task { await setUpNotifications() } }
        }
    }
    /// Last alert level sent per workspace and metric, as "<month start>#<risk>", so each level fires once a month.
    private var notifiedRisks: [String: String] {
        didSet { defaults.set(notifiedRisks, forKey: "notifiedRisks") }
    }
    /// True once macOS has said no to notifications, so Settings can point at System Settings.
    var notificationsDenied = false

    var hasInstanceKey = false

    // MARK: Live data

    var accountData: [String: AccountData] = [:]
    var usage: ProjectUsage?
    /// Yesterday against the 30-day average, for the active project when it has no limit to measure against.
    var trafficTrend: TrafficTrend?
    /// Month-to-date usage of each workspace's featured project, keyed by `usageKey`, so background
    /// workspaces can show their search gauge too.
    var projectUsage: [String: ProjectUsage] = [:]
    private var usageFailure: String?
    var health: String?
    var stats: InstanceStats?
    var instanceVersion: String?
    var failedTasks: [InstanceTask] = []
    var failedTaskTotal = 0
    var pendingTaskTotal = 0
    var instanceError: String?
    var platformStatus: BetterStackStatus?
    var messages: [StatusMessage] = []

    var isRefreshing = false
    var lastRefresh: Date?
    var launchAtLoginError: String?

    /// Export progress and outcome, shown briefly in the menu footer.
    var isExporting = false
    var exportNote: String?
    var exportFailed = false

    var isSigningIn = false
    var signInError: String?
    var signInNote: String?

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var refreshesInFlight = 0
    @ObservationIgnored private var trendFetchedAt = Date.distantPast
    @ObservationIgnored private var versionFetchedAt = Date.distantPast

    /// How long the traffic trend and Meilisearch version are kept before being fetched again.
    private static let slowDataLifetime: TimeInterval = 3600

    /// Failed tasks are counted over this window.
    static let taskWindow: TimeInterval = 24 * 3600

    init(startPolling: Bool = true, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        usesKeychain = startPolling
        accounts = (defaults.data(forKey: "accounts")).flatMap { try? JSONDecoder().decode([CloudAccount].self, from: $0) } ?? []
        activeWorkspaceId = defaults.string(forKey: "activeWorkspaceId") ?? ""
        selectedProjects = defaults.dictionary(forKey: "selectedProjects") as? [String: String] ?? [:]
        budgets = defaults.dictionary(forKey: "budgets") as? [String: Double] ?? [:]
        let interval = defaults.integer(forKey: "refreshInterval")
        refreshInterval = interval == 0 ? 300 : interval
        showPercentInMenuBar = defaults.object(forKey: "showPercentInMenuBar") as? Bool ?? true
        launchAtLogin = SMAppService.mainApp.status == .enabled
        notifyOnUsage = defaults.object(forKey: "notifyOnUsage") as? Bool ?? true
        notifiedRisks = defaults.dictionary(forKey: "notifiedRisks") as? [String: String] ?? [:]
        guard startPolling else { return }
        // Versions up to 1.0.2 cached API responses on disk; nothing uses that cache now.
        URLCache.shared.removeAllCachedResponses()
        migrateSingleAccount()
        hasInstanceKey = instanceKey != nil
        Notifier.shared.onOpen = { [weak self] workspaceId in self?.selectWorkspace(workspaceId) }
        if notifyOnUsage, !accounts.isEmpty { Task { await setUpNotifications() } }
        // There's no app delegate, so quitting is heard here.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NotchbarBridge.remove() }
        }
        self.startPolling()
    }

    /// Before multiple accounts there was one session and one set of settings; carry them over.
    private func migrateSingleAccount() {
        guard accounts.isEmpty, OAuthClient.hasLegacySession() else { return }
        let id = UUID().uuidString
        guard OAuthClient.migrateLegacySession(to: id) else { return }
        accounts = [CloudAccount(id: id)]
        let key = Workspace.key(id, nil)
        activeWorkspaceId = key
        if let project = defaults.string(forKey: "selectedProjectId"), !project.isEmpty { selectedProjects[key] = project }
        if let budget = defaults.object(forKey: "monthlyBudget") as? Double, budget > 0 { budgets[key] = budget }
        defaults.removeObject(forKey: "selectedProjectId")
        defaults.removeObject(forKey: "monthlyBudget")
    }

    // MARK: Workspaces

    var hasToken: Bool { !accounts.isEmpty }

    var workspaces: [Workspace] {
        accounts.flatMap { account -> [Workspace] in
            let data = accountData[account.id]
            let teamIds = Array(Set(data?.projects.compactMap { $0.teamId?.value } ?? []))
            let teamName = { (id: String) in data?.teams.first { $0.id.value == id }?.name }
            guard teamIds.count > 1 else {
                let single = teamIds.first.flatMap(teamName)
                let hasNickname = account.nickname.map { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? false
                let title = hasNickname ? account.displayName : (single ?? account.displayName)
                return [Workspace(accountId: account.id, teamId: nil, title: title, subtitle: account.email)]
            }
            return teamIds
                .map { Workspace(accountId: account.id, teamId: $0, title: teamName($0) ?? "Team \($0)", subtitle: account.displayName) }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    /// The stored choice, or the first workspace of the same account while its teams are still loading.
    var activeWorkspace: Workspace? {
        let all = workspaces
        if let exact = all.first(where: { $0.id == activeWorkspaceId }) { return exact }
        let accountId = activeWorkspaceId.split(separator: "|", omittingEmptySubsequences: false).first.map(String.init)
        return all.first { $0.accountId == accountId } ?? all.first
    }

    var activeAccount: CloudAccount? { activeWorkspace.flatMap { ws in accounts.first { $0.id == ws.accountId } } }

    private var activeData: AccountData? { activeAccount.flatMap { accountData[$0.id] } }

    func projects(in workspace: Workspace) -> [CloudProject] {
        let all = accountData[workspace.accountId]?.projects ?? []
        guard let team = workspace.teamId else { return all }
        return all.filter { $0.teamId?.value == team }
    }

    /// Month-to-date estimated cost of a workspace, for the switcher.
    func cost(of workspace: Workspace) -> Double? {
        guard let data = accountData[workspace.accountId], !data.costs.isEmpty else { return nil }
        return projects(in: workspace).reduce(0) { $0 + (data.costs[$1.id.value]?.totalValue ?? 0) }
    }

    func isSignedOut(_ accountId: String) -> Bool { accountData[accountId]?.signedOut ?? false }

    func currency(of workspace: Workspace) -> String {
        let costs = accountData[workspace.accountId]?.costs ?? [:]
        return projects(in: workspace).compactMap { costs[$0.id.value]?.currency }.first ?? "USD"
    }

    func selectedProject(in workspace: Workspace) -> CloudProject? {
        let list = projects(in: workspace)
        return list.first { $0.id.value == selectedProjects[workspace.id] } ?? list.first
    }

    private func usageKey(_ accountId: String, _ projectId: String) -> String { "\(accountId)|\(projectId)" }

    /// The gauge for any workspace: cost against its budget, or, with no budget, its featured Build-plan
    /// project's searches against the included amount.
    func metric(for workspace: Workspace) -> GaugeMetric? {
        let elapsed = monthElapsedFraction
        let budget = budgets[workspace.id] ?? 0
        if budget > 0, let cost = cost(of: workspace) {
            let code = currency(of: workspace)
            return GaugeMetric(kind: .budget, fraction: cost / budget, caption: "of monthly budget",
                               usedLabel: Formatting.currency(cost, code: code),
                               limitLabel: "of \(Formatting.currency(budget, code: code))",
                               projectedFraction: (projectedCost(of: workspace) ?? cost / elapsed) / budget)
        }
        guard let project = selectedProject(in: workspace), let allowance = project.includedAllowance else { return nil }
        let isActive = workspace.id == activeWorkspace?.id && project.id == selectedProject?.id
        guard let usage = isActive ? usage : projectUsage[usageKey(workspace.accountId, project.id.value)] else { return nil }
        return GaugeMetric(kind: .searches, fraction: usage.totalSearches / allowance.searches, caption: "of included searches",
                           usedLabel: Formatting.count(usage.totalSearches),
                           limitLabel: "of \(Formatting.count(allowance.searches))",
                           projectedFraction: usage.totalSearches / allowance.searches / elapsed)
    }

    func summary(of workspace: Workspace) -> WorkspaceSummary {
        let metric = metric(for: workspace)
        return WorkspaceSummary(workspace: workspace, metric: metric,
                                risk: metric.map { UsageRisk($0, monthElapsed: monthElapsedFraction) } ?? .ok,
                                cost: cost(of: workspace), currency: currency(of: workspace),
                                signedOut: isSignedOut(workspace.accountId))
    }

    /// Every workspace except the one on screen, in switcher order.
    var otherSummaries: [WorkspaceSummary] {
        let active = activeWorkspace?.id
        return workspaces.filter { $0.id != active }.map(summary(of:))
    }

    func selectWorkspace(_ id: String) {
        guard id != activeWorkspace?.id else { return }
        activeWorkspaceId = id
        trafficTrend = nil
        usage = activeWorkspace.flatMap { ws in selectedProject(in: ws).flatMap { projectUsage[usageKey(ws.accountId, $0.id.value)] } }
        usageFailure = nil
        clearInstanceData()
        hasInstanceKey = instanceKey != nil
        rebuildMessages()
        guard usesKeychain else { return }
        Task { await refresh(accountIds: activeAccount.map { [$0.id] } ?? []) }
    }

    // MARK: Derived (active workspace)

    var user: CloudUser? { activeData?.user }
    var regions: [CloudRegion] { activeData?.regions ?? [] }
    var projects: [CloudProject] { activeWorkspace.map(projects(in:)) ?? [] }

    var costs: [String: ProjectCost] {
        guard let data = activeData else { return [:] }
        let ids = Set(projects.map(\.id.value))
        return data.costs.filter { ids.contains($0.key) }
    }

    var lastError: String? { activeData?.error }

    /// Why the cost block is empty, when it is and nothing failed.
    var emptyCostReason: String {
        guard let data = activeData, data.fetchedAt != nil else { return "Not loaded yet. Click refresh to try now." }
        if projects.isEmpty { return "No active projects in this account." }
        return "Meilisearch returned no cost estimate for these projects yet."
    }
    var usageError: String? { usageFailure ?? activeData?.costError.map { "Cost: \($0)" } }

    var selectedProjectId: String {
        activeWorkspace.flatMap { selectedProjects[$0.id] } ?? ""
    }

    /// Monthly budget for the active workspace in its currency. 0 means the gauge tracks included searches.
    var monthlyBudget: Double {
        get { activeWorkspace.flatMap { budgets[$0.id] } ?? 0 }
        set { if let id = activeWorkspace?.id { budgets[id] = newValue } }
    }

    var selectedProject: CloudProject? { projects.first { $0.id.value == selectedProjectId } ?? projects.first }

    var activeProjects: [CloudProject] { projects.filter { !$0.isTerminated } }

    var month: (start: Date, end: Date) { Formatting.billingMonth() }

    var currency: String { costs.values.compactMap(\.currency).first ?? "USD" }

    /// Month-to-date estimated cost across every active project in the workspace.
    var accountCost: Double? {
        costs.isEmpty ? nil : costs.values.reduce(0) { $0 + $1.totalValue }
    }

    /// Fraction of the UTC month elapsed, at least one day so early projections aren't wild.
    var monthElapsedFraction: Double {
        let (start, end) = month
        let total = end.timeIntervalSince(start)
        return min(1, max(86_400, Date().timeIntervalSince(start)) / total)
    }

    /// Straight-line projection of the month-to-date cost to the end of the month.
    var projectedCost: Double? { activeWorkspace.flatMap(projectedCost(of:)) }

    /// Month-end estimate for a workspace, projecting each project the way its plan bills.
    func projectedCost(of workspace: Workspace) -> Double? {
        guard let data = accountData[workspace.accountId], !data.costs.isEmpty else { return nil }
        let month = self.month
        return projects(in: workspace).reduce(0) { sum, project in
            guard let cost = data.costs[project.id.value] else { return sum }
            return sum + Projection.monthEnd(project, cost: cost, month: month)
        }
    }

    /// How the active workspace's projection was made, for plans that bill by the hour.
    var projectionBasis: String? { Projection.basis(activeProjects, costs: costs, code: currency) }

    var selectedCost: ProjectCost? { selectedProject.flatMap { costs[$0.id.value] } }

    var region: CloudRegion? {
        guard let id = selectedProject?.resource?.regionId else { return nil }
        return regions.first { $0.id == id }
    }

    var primaryMetric: GaugeMetric? { activeWorkspace.flatMap(metric(for:)) }

    var menuBarIsAlert: Bool {
        if let state = platformStatus?.aggregateState, state == "downtime" { return true }
        if let health, health != "available" { return true }
        if (primaryMetric?.fraction ?? 0) > 1 { return true }
        // Another account over its limit also earns the warning sign; the menu says which.
        return otherSummaries.contains { $0.risk == .over }
    }

    /// Identifies what the usage and instance data belong to, so late results for a previous
    /// workspace or project are dropped.
    private var activeKey: String { "\(activeWorkspace?.id ?? "")|\(selectedProject?.id.value ?? "")" }

    // MARK: Instance key

    private var instanceKeyAccount: String? {
        guard let project = selectedProject else { return nil }
        return Keychain.instanceAccount(for: project.projectUid ?? project.id.value)
    }

    private var instanceKey: String? {
        guard usesKeychain, let account = instanceKeyAccount else { return nil }
        return Keychain.read(account)
    }

    func saveInstanceKey(_ key: String) {
        guard let account = instanceKeyAccount else { return }
        Keychain.save(key, account: account)
        hasInstanceKey = instanceKey != nil
        clearInstanceData()
        Task { await refresh(accountIds: []) }
    }

    // MARK: Accounts

    /// Signs in a new account, or signs an existing one back in (`reauthorizing`). A login that matches an
    /// account already in the list by email replaces that account's session instead of adding a duplicate.
    func addAccount(privateWindow: Bool = true, reauthorizing accountId: String? = nil) {
        guard !isSigningIn else { return }
        isSigningIn = true
        signInError = nil
        signInNote = nil
        Task {
            defer { isSigningIn = false }
            do {
                let session = try await OAuthClient.shared.signIn(privateWindow: privateWindow)
                let me = try? await ManagementAPI(token: session.accessToken).me()
                let match = accountId.flatMap { id in accounts.first { $0.id == id } }
                    ?? accounts.first { me?.email != nil && $0.email?.lowercased() == me?.email?.lowercased() }
                let id = match?.id ?? UUID().uuidString
                OAuthClient.store(session, for: id)
                if let index = accounts.firstIndex(where: { $0.id == id }) {
                    accounts[index].email = me?.email ?? accounts[index].email
                    accounts[index].name = me?.name ?? accounts[index].name
                    signInNote = "Signed in again as \(accounts[index].displayName)"
                } else {
                    accounts.append(CloudAccount(id: id, email: me?.email, name: me?.name))
                    signInNote = "Added \(me?.email ?? me?.name ?? "account")"
                }
                accountData[id]?.signedOut = false
                accountData[id]?.profileFetchedAt = nil
                NSApp.activate(ignoringOtherApps: true)
                await refresh(accountIds: [id])
                if match == nil, let first = workspaces.first(where: { $0.accountId == id }) { selectWorkspace(first.id) }
            } catch OAuthError.cancelled {
                signInError = nil
            } catch {
                signInError = error.localizedDescription
            }
        }
    }

    func removeAccount(_ accountId: String) {
        Task { await OAuthClient.shared.signOut(accountId) }
        accounts.removeAll { $0.id == accountId }
        accountData[accountId] = nil
        let prefix = "\(accountId)|"
        selectedProjects = selectedProjects.filter { !$0.key.hasPrefix(prefix) }
        budgets = budgets.filter { !$0.key.hasPrefix(prefix) }
        if activeWorkspaceId.hasPrefix(prefix) {
            activeWorkspaceId = workspaces.first?.id ?? ""
            usage = nil
            trafficTrend = nil
            usageFailure = nil
            clearInstanceData()
            hasInstanceKey = instanceKey != nil
        }
        rebuildMessages()
        if usesKeychain, !accounts.isEmpty { Task { await refresh(accountIds: []) } }
    }

    func rename(_ accountId: String, to nickname: String) {
        guard let index = accounts.firstIndex(where: { $0.id == accountId }) else { return }
        // Stored as typed (trailing spaces included, so typing isn't fought); displayName trims.
        accounts[index].nickname = nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : nickname
    }

    // MARK: Actions

    func selectProject(_ id: String) {
        guard let workspace = activeWorkspace, id != selectedProjectId else { return }
        selectedProjects[workspace.id] = id
        usage = nil
        trafficTrend = nil
        usageFailure = nil
        clearInstanceData()
        hasInstanceKey = instanceKey != nil
        if usesKeychain { Task { await refresh(accountIds: []) } }
    }

    private func clearInstanceData() {
        health = nil; stats = nil; instanceVersion = nil; instanceError = nil
        failedTasks = []; failedTaskTotal = 0; pendingTaskTotal = 0
    }

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                try? await Task.sleep(for: .seconds(self.refreshInterval))
            }
        }
    }

    /// Refreshes the given accounts (nil: every account), then the active project's usage and instance.
    func refresh(accountIds: [String]? = nil) async {
        refreshesInFlight += 1
        isRefreshing = true
        defer {
            refreshesInFlight -= 1
            isRefreshing = refreshesInFlight > 0
        }

        async let status = try? StatusPageAPI().summary()

        if usesKeychain {
            let targets = accountIds.map { ids in accounts.filter { ids.contains($0.id) } } ?? accounts
            await withTaskGroup(of: (String, AccountData).self) { group in
                for account in targets {
                    let previous = accountData[account.id]
                    group.addTask { (account.id, await AccountFetcher.fetch(account.id, previous: previous)) }
                }
                for await (id, data) in group {
                    guard let index = accounts.firstIndex(where: { $0.id == id }) else { continue }
                    accountData[id] = data
                    if let user = data.user {
                        if accounts[index].email != user.email { accounts[index].email = user.email }
                        if accounts[index].name != user.name { accounts[index].name = user.name }
                    }
                }
            }
            hasInstanceKey = instanceKey != nil
            async let background: Void = refreshBackgroundUsage()
            await refreshUsage()
            await refreshTrend()
            await background
        }
        if let project = selectedProject {
            await refreshInstance(project)
        }
        if let status = await status { platformStatus = status }
        lastRefresh = Date()
        rebuildMessages()
        checkUsageAlerts()
    }

    /// Whether the active workspace's gauge has nothing to measure against, so the trend stands in for it.
    var showsTrafficTrend: Bool {
        guard let workspace = activeWorkspace else { return false }
        return (budgets[workspace.id] ?? 0) <= 0 && selectedProject?.includedAllowance == nil
    }

    private func refreshTrend() async {
        guard showsTrafficTrend, let account = activeAccount, let project = selectedProject else { trafficTrend = nil; return }
        let key = activeKey
        let window = TrafficTrend.window()
        // It only covers complete days, but check hourly in case yesterday's count is still settling.
        if let trend = trafficTrend, Formatting.day.string(from: trend.day) == window.to,
           Date().timeIntervalSince(trendFetchedAt) < Self.slowDataLifetime { return }
        do {
            let token = try await OAuthClient.shared.accessToken(for: account.id)
            let trailing = try await ManagementAPI(token: token).usage(projectId: project.id, from: window.from, to: window.to)
            guard key == activeKey else { return }
            trafficTrend = TrafficTrend(usage: trailing)
            trendFetchedAt = Date()
        } catch {
            // Leave the last figure; the trend is a glance, not something to report errors on.
        }
    }

    private func refreshUsage() async {
        guard let account = activeAccount, let project = selectedProject else { usage = nil; return }
        let key = activeKey
        let month = self.month
        do {
            let token = try await OAuthClient.shared.accessToken(for: account.id)
            let result = try await ManagementAPI(token: token).usage(
                projectId: project.id, from: Formatting.day.string(from: month.start), to: Formatting.day.string(from: Date()))
            projectUsage[usageKey(account.id, project.id.value)] = result
            guard key == activeKey else { return }
            usage = result
            usageFailure = nil
        } catch {
            if key == activeKey { usageFailure = error.localizedDescription }
        }
    }

    /// Usage for the featured project of every other workspace whose gauge tracks included searches.
    private func refreshBackgroundUsage() async {
        let active = activeWorkspace?.id
        let targets: [(key: String, accountId: String, projectId: FlexID)] = workspaces.compactMap { ws in
            guard ws.id != active, !isSignedOut(ws.accountId), (budgets[ws.id] ?? 0) <= 0,
                  let project = selectedProject(in: ws), project.includedAllowance != nil else { return nil }
            return (usageKey(ws.accountId, project.id.value), ws.accountId, project.id)
        }
        guard !targets.isEmpty else { return }
        let month = self.month
        let from = Formatting.day.string(from: month.start), to = Formatting.day.string(from: Date())
        await withTaskGroup(of: (String, ProjectUsage?).self) { group in
            for target in targets {
                group.addTask {
                    guard let token = try? await OAuthClient.shared.accessToken(for: target.accountId) else { return (target.key, nil) }
                    return (target.key, try? await ManagementAPI(token: token).usage(projectId: target.projectId, from: from, to: to))
                }
            }
            for await (key, result) in group {
                if let result { projectUsage[key] = result }
            }
        }
    }

    private func refreshInstance(_ project: CloudProject) async {
        guard let urlString = project.url, let url = URL(string: urlString) else { return }
        let key = activeKey
        let api = InstanceAPI(baseURL: url, key: instanceKey)
        let healthResult = try? await api.health()
        guard key == activeKey else { return }
        health = healthResult?.status ?? (project.isRunning ? "unreachable" : nil)

        guard api.key != nil else { return }
        do {
            async let statsCall = api.stats()
            async let tasksCall = api.failedTasks(since: Date().addingTimeInterval(-Self.taskWindow))
            async let pendingCall = try? api.pendingTasks()
            let needsVersion = instanceVersion == nil || Date().timeIntervalSince(versionFetchedAt) >= Self.slowDataLifetime
            async let versionCall = needsVersion ? try? api.version() : nil
            let (newStats, tasks) = try await (statsCall, tasksCall)
            let pending = await pendingCall
            let version = await versionCall
            guard key == activeKey else { return }
            stats = newStats
            failedTasks = tasks.results
            failedTaskTotal = tasks.total ?? tasks.results.count
            pendingTaskTotal = pending?.total ?? 0
            if let version {
                instanceVersion = version.pkgVersion
                versionFetchedAt = Date()
            }
            instanceError = nil
        } catch {
            if key == activeKey { instanceError = error.localizedDescription }
        }
    }

    // MARK: Messages

    func rebuildMessages() {
        var list: [StatusMessage] = []
        let statusURL = URL(string: "https://status.meilisearch.com")

        if let status = platformStatus {
            for report in status.activeReports {
                let isMaintenance = report.attributes.report_type == "maintenance"
                let starts = Formatting.parseISO(report.attributes.starts_at)
                list.append(StatusMessage(
                    id: "report-\(report.id)", kind: isMaintenance ? .maintenance : .incident,
                    title: report.attributes.title ?? (isMaintenance ? "Scheduled maintenance" : "Incident"),
                    detail: starts.map { ($0 > Date() ? "Starts " : "Started ") + $0.formatted(date: .abbreviated, time: .shortened) },
                    date: starts, url: statusURL))
            }
            if let cluster = status.clusterStatus(code: selectedProject?.clusterCode), cluster.status != "operational" {
                list.append(StatusMessage(id: "cluster", kind: .incident, title: "\(cluster.name): \(cluster.status.capitalized)",
                                          detail: "The cluster hosting \(selectedProject?.name ?? "this project") isn't fully operational.",
                                          url: statusURL))
            }
        }

        for project in activeProjects where !project.isRunning {
            list.append(StatusMessage(id: "project-\(project.id)", kind: .project, title: "\(project.name) is \(project.humanStatus.lowercased())",
                                      url: URL(string: "https://cloud.meilisearch.com")))
        }
        if let health, health != "available" {
            list.append(StatusMessage(id: "health", kind: .project, title: "Instance health: \(health)",
                                      detail: selectedProject?.url))
        }
        if let trialEnd = Formatting.parseISO(selectedProject?.freeTrialEndsAt), trialEnd > Date() {
            list.append(StatusMessage(id: "trial", kind: .usage, title: "Free trial ends in \(Formatting.countdown(to: trialEnd))",
                                      date: trialEnd))
        }

        if let allowance = selectedProject?.includedAllowance, let usage {
            let fraction = usage.totalSearches / allowance.searches
            if fraction >= 0.75 {
                list.append(StatusMessage(id: "searches", kind: .usage,
                                          title: fraction >= 1 ? "Included searches used up" : "\(Formatting.percent(fraction)) of included searches used",
                                          detail: "\(Formatting.count(usage.totalSearches)) of \(Formatting.count(allowance.searches)) this month. Extra searches are billed per 1,000."))
            }
            if let docs = usage.latestDocuments, docs >= allowance.documents * 0.75 {
                list.append(StatusMessage(id: "documents", kind: .usage,
                                          title: docs >= allowance.documents ? "Over the included documents" : "Near the included documents",
                                          detail: "\(Formatting.count(docs)) of \(Formatting.count(allowance.documents)) documents."))
            }
        }
        if monthlyBudget > 0, let projected = projectedCost, projected > monthlyBudget {
            list.append(StatusMessage(id: "budget", kind: .usage, title: "Projected to pass your \(Formatting.currency(monthlyBudget, code: currency)) budget",
                                      detail: "On pace for \(Formatting.currency(projected, code: currency)) this month."))
        }

        if failedTaskTotal > 0 {
            let latest = failedTasks.first
            list.append(StatusMessage(id: "tasks", kind: .tasks,
                                      title: "\(failedTaskTotal) failed task\(failedTaskTotal == 1 ? "" : "s") in the last 24 hours",
                                      detail: latest.map { "\($0.humanType)\($0.indexUid.map { " on \($0)" } ?? ""): \($0.error?.message ?? "no message")" },
                                      date: Formatting.parseISO(latest?.finishedAt)))
        }

        for (id, error) in [("error-cloud", lastError), ("error-usage", usageError), ("error-instance", instanceError)] {
            if let error { list.append(StatusMessage(id: id, kind: .error, title: error)) }
        }
        // Other accounts only surface when they need attention: a sign-in that has lapsed.
        for account in accounts where account.id != activeAccount?.id && isSignedOut(account.id) {
            list.append(StatusMessage(id: "signed-out-\(account.id)", kind: .error, title: "\(account.displayName) is signed out",
                                      detail: "Sign it in again from Settings to keep tracking it."))
        }
        messages = list
        // Every change to the menu bar's readout ends here, so this is where Notchbar hears about it.
        if usesKeychain { NotchbarBridge.publish(self) }
    }

    // MARK: Notifications

    func setUpNotifications() async {
        guard usesKeychain else { return }
        notificationsDenied = !(await Notifier.shared.requestAuthorization())
    }

    /// Sends a notification when any workspace moves up a level (on pace to pass, 90%, 100%) this month.
    /// Each level fires once per workspace per month; dropping back (say, after raising a budget) re-arms it.
    private func checkUsageAlerts() {
        guard usesKeychain else { return }
        let month = Formatting.day.string(from: self.month.start)
        var record = notifiedRisks
        for ws in workspaces where !isSignedOut(ws.accountId) {
            let summary = summary(of: ws)
            guard let metric = summary.metric else { continue }
            let key = "\(ws.id)#\(metric.kind.rawValue)"
            let parts = record[key]?.split(separator: "#")
            let previous = parts.flatMap { $0.count == 2 && $0[0] == month ? Int($0[1]).flatMap(UsageRisk.init(rawValue:)) : nil } ?? .ok
            guard summary.risk != previous else { continue }
            record[key] = "\(month)#\(summary.risk.rawValue)"
            if summary.risk > previous, notifyOnUsage {
                Notifier.shared.post(id: key, title: alertTitle(ws, summary.risk, metric), body: alertBody(metric), workspaceId: ws.id)
            }
        }
        // Forget entries for workspaces that are gone.
        let ids = Set(workspaces.map(\.id))
        record = record.filter { ids.contains(String($0.key.split(separator: "#").first ?? "")) }
        if record != notifiedRisks { notifiedRisks = record }
    }

    private func alertTitle(_ ws: Workspace, _ risk: UsageRisk, _ metric: GaugeMetric) -> String {
        switch risk {
        case .over: return metric.kind == .budget ? "\(ws.title) is over its monthly budget" : "\(ws.title) has used all its included searches"
        case .near: return "\(ws.title) is at \(Formatting.percent(metric.fraction)) of its \(metric.noun)"
        case .atRisk: return "\(ws.title) is on pace to pass its \(metric.noun)"
        case .ok: return ws.title
        }
    }

    private func alertBody(_ metric: GaugeMetric) -> String {
        var body = "\(metric.usedLabel) \(metric.limitLabel) so far this month (\(Formatting.percent(metric.fraction)))."
        if let projected = metric.projectedFraction, projected > metric.fraction {
            body += " Projected \(Formatting.percent(projected)) by month end."
        }
        if metric.kind == .searches, metric.fraction >= 1 { body += " Extra searches are billed per 1,000." }
        return body
    }

    func sendTestNotification() {
        Task {
            await setUpNotifications()
            Notifier.shared.post(id: "test", title: "Meili Status notifications are on",
                                 body: "You'll hear when an account is on pace to pass its limit, reaches 90%, and passes 100%.",
                                 workspaceId: activeWorkspace?.id ?? "")
        }
    }

    // MARK: Launch at login

    private func applyLaunchAtLogin() {
        do {
            if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
    }
}
