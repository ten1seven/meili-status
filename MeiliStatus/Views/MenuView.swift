import SwiftUI

struct MenuView: View {
    @Environment(AppModel.self) private var model
    @Environment(Updater.self) private var updater
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openURL) private var openURL
    @State private var contentHeight: CGFloat = 0

    static let width: CGFloat = 380
    /// Snapshots raise this to render every section.
    static var maxContentHeight: CGFloat = 520

    private var accent: Color {
        model.primaryMetric.map { CardTheme.accent(for: $0.fraction) } ?? GaugeStyle.brand
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            CardHairline()
            if model.hasToken, !model.otherSummaries.isEmpty {
                OtherWorkspacesStrip()
                CardHairline()
            }
            if model.hasToken {
                // A ScrollView in a MenuBarExtra window gets no height proposal, so measure and cap it.
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        CostSection()
                        CardHairline()
                        UsageSection()
                        CardHairline()
                        InstanceSection()
                        CardHairline()
                        MessagesSection()
                    }
                    .padding(16)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .frame(height: min(max(contentHeight, 1), Self.maxContentHeight))
            } else {
                onboarding
            }
            if let version = updater.availableVersion {
                CardHairline()
                updateBanner(version)
            }
            CardHairline()
            footer
        }
        .frame(width: Self.width)
        .background(CardBackground(accent: accent, glowRadius: 420, glowOpacity: 0.2))
        .environment(\.colorScheme, .dark)
        .foregroundStyle(CardTheme.primary)
        .tint(.white)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(nsImage: GaugeStyle.menuBarImage(fraction: nil, alert: false))
                .renderingMode(.template)
                .foregroundStyle(GaugeStyle.brand)
            VStack(alignment: .leading, spacing: 3) {
                if model.hasToken {
                    WorkspaceSwitcher(showSettings: showSettings)
                    ProjectSwitcher()
                } else {
                    Text("Meili Status")
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    StatusDot(state: model.platformStatus?.aggregateState, size: 7)
                    Text(model.platformStatus?.headline ?? "Checking Meilisearch status…")
                        .font(.system(size: 12))
                        .foregroundStyle(CardTheme.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if let error = model.lastError, !model.isRefreshing {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundStyle(.orange)
                    .help("Last refresh failed: \(error)")
            }
            if model.isRefreshing {
                ProgressView().controlSize(.small)
            } else {
                Button { Task { await model.refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CardTheme.secondary)
                }
                .buttonStyle(.borderless)
                .help(model.lastRefresh.map { "Updated \(Formatting.relativeString($0))" } ?? "Refresh")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var onboarding: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Connect Meilisearch Cloud")
                    .font(.system(size: 15, weight: .semibold))
                Text("Sign in with your Meilisearch Cloud account in the browser to see projects, usage and estimated cost.")
                    .font(.system(size: 12))
                    .foregroundStyle(CardTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(model.isSigningIn ? "Waiting for sign-in…" : "Sign In…") { model.addAccount() }
                        .disabled(model.isSigningIn)
                    Button("Open Dashboard") { openURL(URL(string: "https://cloud.meilisearch.com")!) }
                }
                .padding(.top, 4)
                if let error = model.signInError {
                    Text(error).font(.system(size: 11)).foregroundStyle(CardTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardPanel(cornerRadius: 16, padding: 16)
            if !model.messages.isEmpty {
                CardHairline()
                MessagesSection()
            }
        }
        .padding(16)
    }

    private func updateBanner(_ version: String) -> some View {
        Button { updater.checkForUpdates() } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(GaugeStyle.brand)
                Text("Version \(version) is available")
                Spacer()
                Text("Update…").foregroundStyle(CardTheme.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button { showSettings() } label: {
                Image(systemName: "gearshape").font(.system(size: 14, weight: .medium))
            }
            .keyboardShortcut(",")
            .help("Settings")
            .accessibilityLabel("Settings")
            if model.hasToken { ShareMenu() }
            Button("Dashboard") { openURL(URL(string: "https://cloud.meilisearch.com")!) }
            Button("Status") { openURL(URL(string: "https://status.meilisearch.com")!) }
            Spacer()
            if model.isExporting {
                ProgressView().controlSize(.mini)
            } else if let note = model.exportNote {
                Text(note)
                    .font(.system(size: 10))
                    .foregroundStyle(model.exportFailed ? CardTheme.danger : CardTheme.positive)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else if let last = model.lastRefresh {
                Text(Formatting.relativeString(last))
                    .font(.system(size: 10))
                    .foregroundStyle(CardTheme.tertiary)
            }
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(CardTheme.secondary)
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }
}

/// The account (or team) the menu is showing, as a menu of every signed-in workspace with its cost so far.
struct WorkspaceSwitcher: View {
    @Environment(AppModel.self) private var model
    let showSettings: () -> Void

    var body: some View {
        let workspaces = model.workspaces
        Menu {
            ForEach(model.accounts) { account in
                let entries = workspaces.filter { $0.accountId == account.id }
                if entries.count > 1 {
                    Section(account.displayName) { items(entries) }
                } else {
                    items(entries)
                }
            }
            Divider()
            Button(model.isSigningIn ? "Waiting for sign-in…" : "Add Account…") { model.addAccount() }
                .disabled(model.isSigningIn)
            Button("Manage Accounts…") { showSettings() }
        } label: {
            HStack(spacing: 5) {
                Text(model.activeWorkspace?.title ?? "Meilisearch Cloud")
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(CardTheme.secondary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .help(workspaces.count > 1 ? "Switch account" : "Add another account")
    }

    @ViewBuilder
    private func items(_ entries: [Workspace]) -> some View {
        ForEach(entries) { workspace in
            Toggle(isOn: Binding(get: { workspace.id == model.activeWorkspace?.id },
                                 set: { if $0 { model.selectWorkspace(workspace.id) } })) {
                Text(label(for: workspace))
            }
        }
    }

    private func label(for workspace: Workspace) -> String {
        let summary = model.summary(of: workspace)
        if summary.signedOut { return "\(workspace.title) (signed out)" }
        var parts = [workspace.title]
        if let cost = summary.cost { parts.append(Formatting.currency(cost, code: summary.currency)) }
        if let metric = summary.metric { parts.append("\(Formatting.percent(metric.fraction))\(summary.risk >= .near ? " ⚠︎" : "")") }
        return parts.joined(separator: "  ·  ")
    }
}

/// The featured project within the workspace, with its plan.
struct ProjectSwitcher: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            if let project = model.selectedProject {
                if model.projects.count > 1 {
                    Menu {
                        ForEach(model.projects) { item in
                            Toggle(isOn: Binding(get: { item.id == project.id }, set: { if $0 { model.selectProject(item.id.value) } })) {
                                Text(item.planName.map { "\(item.name)  ·  \($0)" } ?? item.name)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(project.name).lineLimit(1)
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                        }
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Switch project")
                } else {
                    Text(project.name).lineLimit(1)
                }
                if let plan = project.planName { CardChip(plan) }
            } else {
                Text(model.isRefreshing ? "Loading projects…" : "No projects")
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(CardTheme.emphasis)
    }
}

struct StatusDot: View {
    let state: String?
    var size: CGFloat = 10

    var color: Color {
        switch state {
        case "operational", "available", "running": return .green
        case "degraded": return .yellow
        case "downtime": return .red
        case "maintenance": return .blue
        case nil: return .gray
        default: return .orange
        }
    }

    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
    }
}

/// Month-to-date estimated cost across all projects, with a straight-line projection.
struct CostSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardLabel("Estimated cost · \(Formatting.monthName(model.month.start))")
                Spacer()
                Text("resets in \(Formatting.countdown(to: model.month.end))")
                    .font(.system(size: 11))
                    .foregroundStyle(CardTheme.tertiary)
            }

            if let cost = model.accountCost {
                let code = model.currency
                if let metric = model.primaryMetric, model.monthlyBudget > 0 {
                    HeroGauge(metric: metric, accent: CardTheme.accent(for: metric.fraction),
                              marker: model.monthElapsedFraction, footnote: projectionLine)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Formatting.currency(cost, code: code))
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        if let line = projectionLine {
                            Text(line).font(.system(size: 11)).foregroundStyle(CardTheme.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardPanel(cornerRadius: 16, padding: 16)
                }

                if model.activeProjects.count > 1 {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(model.activeProjects) { project in
                            let value = model.costs[project.id.value]?.totalValue ?? 0
                            ShareRow(title: project.name, value: Formatting.currency(value, code: code),
                                     detail: project.planName, fraction: cost > 0 ? value / cost : 0,
                                     color: project.id == model.selectedProject?.id ? GaugeStyle.brand : .white.opacity(0.45))
                        }
                    }
                }

                if let items = model.selectedCost?.items?.filter({ ($0.amount?.value ?? 0) > 0 }), !items.isEmpty {
                    let name = model.activeProjects.count > 1 ? model.selectedProject?.name : nil
                    CostBreakdown(items: items, total: model.selectedCost?.totalValue ?? 0, code: code,
                                  title: name.map { "\($0) · share of this month's cost" } ?? "Share of this month's cost",
                                  quantity: quantityLabel)
                }
            } else if model.isRefreshing {
                Text("Loading cost…").font(.system(size: 12)).foregroundStyle(CardTheme.secondary)
            } else {
                Text(model.usageError ?? model.lastError ?? model.emptyCostReason)
                    .font(.system(size: 12))
                    .foregroundStyle(CardTheme.secondary)
            }
        }
    }

    private var projectionLine: String? {
        guard let projected = model.projectedCost else { return nil }
        let pace = "On pace for about \(Formatting.currency(projected, code: model.currency)) by \(Formatting.shortDate(model.month.end.addingTimeInterval(-1)))."
        return [pace, model.projectionBasis, "Estimate from Meilisearch; your invoice is final."].compactMap { $0 }.joined(separator: " ")
    }

    private func quantityLabel(_ item: ProjectCost.Item) -> String? { Formatting.quantity(item) }
}

/// Daily searches and documents for the selected project, against the plan's included amounts.
struct UsageSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardLabel("Usage this month")
            if let usage = model.usage {
                UsageTiles(usage: usage, project: model.selectedProject, cost: model.selectedCost,
                           daysInMonth: daysInMonth, currency: model.currency)
                let pace = model.selectedProject?.includedAllowance.map { $0.searches / Double(daysInMonth) }
                DailyChart(values: dailySearches(usage), daysInMonth: daysInMonth, accent: GaugeStyle.brand, label: "Searches per day (UTC)", monthStart: model.month.start,
                           reference: pace ?? model.trafficTrend?.average,
                           referenceLabel: pace == nil ? "30-day avg" : "limit pace")
                if pace == nil, let trend = model.trafficTrend {
                    TrendLine(trend: trend)
                }
            } else if let error = model.usageError {
                Text(error).font(.system(size: 12)).foregroundStyle(CardTheme.secondary)
            } else {
                Text(model.isRefreshing ? "Loading usage…" : "No usage data yet.")
                    .font(.system(size: 12)).foregroundStyle(CardTheme.secondary)
            }
        }
    }

    private var daysInMonth: Int {
        Formatting.utc.range(of: .day, in: .month, for: model.month.start)?.count ?? 30
    }

    private func dailySearches(_ usage: ProjectUsage) -> [Double?] {
        var values = [Double?](repeating: nil, count: daysInMonth)
        for day in usage.days {
            guard let date = Formatting.day.date(from: day.date) else { continue }
            let index = Formatting.utc.component(.day, from: date) - 1
            if values.indices.contains(index) { values[index] = day.searches?.value ?? 0 }
        }
        return values
    }
}

/// Live instance data: health, version, indexes, task queue. Needs a read-only key for everything but health.
struct InstanceSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardLabel("Instance")
                Spacer()
                if let project = model.selectedProject {
                    HStack(spacing: 5) {
                        StatusDot(state: model.health ?? project.status, size: 6)
                        Text(statusLine(project))
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(CardTheme.tertiary)
                }
            }

            if let stats = model.stats {
                HStack(spacing: 10) {
                    StatTile(title: "Documents", value: Formatting.count(stats.totalDocuments),
                             detail: "\(stats.indexes.count) index\(stats.indexes.count == 1 ? "" : "es")")
                    StatTile(title: "Database", value: stats.databaseSize.map(Formatting.bytes) ?? "–",
                             detail: stats.usedDatabaseSize.map { "\(Formatting.bytes($0)) used" } ?? "")
                    StatTile(title: "Task queue", value: "\(model.pendingTaskTotal)",
                             detail: model.failedTaskTotal > 0 ? "\(model.failedTaskTotal) failed in 24h" : "none failed in 24h")
                }
                .fixedSize(horizontal: false, vertical: true)

                let indexes = stats.sortedIndexes.prefix(6)
                if !indexes.isEmpty {
                    let top = max(indexes.first?.documents ?? 1, 1)
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(indexes), id: \.uid) { index in
                            ShareRow(title: index.uid, value: Formatting.count(index.documents),
                                     detail: index.isIndexing ? "indexing…" : nil,
                                     fraction: index.documents / top, color: .white.opacity(0.45))
                        }
                    }
                }
                if let updated = Formatting.parseISO(stats.lastUpdate) {
                    Text("Last write \(Formatting.relativeString(updated))\(model.instanceVersion.map { " · Meilisearch v\($0)" } ?? "")")
                        .font(.system(size: 10))
                        .foregroundStyle(CardTheme.tertiary)
                }
            } else if !model.hasInstanceKey {
                Text("Add a read-only API key for this project in Settings to see indexes, document counts and failed tasks.")
                    .font(.system(size: 12))
                    .foregroundStyle(CardTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let error = model.instanceError {
                Text(error).font(.system(size: 12)).foregroundStyle(CardTheme.secondary)
            } else {
                Text("Loading instance stats…").font(.system(size: 12)).foregroundStyle(CardTheme.secondary)
            }
        }
    }

    private func statusLine(_ project: CloudProject) -> String {
        var parts = [model.health == "available" ? "Healthy" : project.humanStatus]
        if let region = model.region?.name { parts.append(region) }
        else if let code = project.clusterCode { parts.append(code.uppercased()) }
        return parts.joined(separator: " · ")
    }
}

/// The other signed-in workspaces at a glance: each one's gauge percentage (or cost when it has no gauge),
/// flagged when it's on pace to pass, near, or over its limit. Click one to switch to it.
struct OtherWorkspacesStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardLabel("Other accounts", size: 9)
            ForEach(model.otherSummaries) { summary in
                Button { model.selectWorkspace(summary.id) } label: { row(summary) }
                    .buttonStyle(.plain)
                    .help(help(for: summary))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func row(_ summary: WorkspaceSummary) -> some View {
        HStack(spacing: 8) {
            Text(summary.workspace.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            if summary.risk > .ok {
                Image(systemName: summary.risk == .atRisk ? "chart.line.uptrend.xyaxis" : "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(color(summary))
            }
            Spacer(minLength: 8)
            if summary.signedOut {
                Text("Signed out").font(.system(size: 11)).foregroundStyle(CardTheme.danger)
            } else if let metric = summary.metric {
                Text(metric.kind == .budget ? "budget" : "searches")
                    .font(.system(size: 10))
                    .foregroundStyle(CardTheme.tertiary)
                CardBar(fraction: metric.fraction, color: color(summary), height: 4)
                    .frame(width: 64)
                Text(Formatting.percent(metric.fraction))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .frame(minWidth: 38, alignment: .trailing)
            } else if let cost = summary.cost {
                Text(Formatting.currency(cost, code: summary.currency))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(CardTheme.secondary)
            } else {
                Text("—").foregroundStyle(CardTheme.tertiary)
            }
        }
        .contentShape(Rectangle())
    }

    private func color(_ summary: WorkspaceSummary) -> Color {
        guard let metric = summary.metric else { return CardTheme.secondary }
        if summary.risk == .atRisk { return CardTheme.warning }
        return CardTheme.accent(for: metric.fraction)
    }

    private func help(for summary: WorkspaceSummary) -> String {
        if summary.signedOut { return "Signed out. Sign in again from Settings." }
        guard let metric = summary.metric else { return "No limit to measure against. Click to switch." }
        var text = "\(metric.usedLabel) \(metric.limitLabel) (\(metric.caption))"
        if let projected = metric.projectedFraction { text += ". Projected \(Formatting.percent(projected)) by month end" }
        if let label = summary.risk.label { text += ". \(label)" }
        return text + ". Click to switch."
    }
}

/// A project's cost split by line item: one stacked bar (the whole bill) and a legend with each item's
/// quantity, share and amount.
struct CostBreakdown: View {
    let items: [ProjectCost.Item]
    let total: Double
    let code: String
    let title: String
    let quantity: (ProjectCost.Item) -> String?

    static let palette: [Color] = [
        GaugeStyle.brand,
        Color(red: 0.62, green: 0.48, blue: 1.0),
        Color(red: 0.35, green: 0.72, blue: 1.0),
        Color(red: 0.36, green: 0.85, blue: 0.75),
        Color(red: 1.0, green: 0.74, blue: 0.38),
        Color.white.opacity(0.45),
    ]

    private var sorted: [(item: ProjectCost.Item, amount: Double, color: Color)] {
        items.map { ($0, $0.amount?.value ?? 0) }
            .sorted { $0.1 > $1.1 }
            .enumerated()
            .map { index, entry in (entry.0, entry.1, Self.palette[min(index, Self.palette.count - 1)]) }
    }

    var body: some View {
        let entries = sorted
        let sum = total > 0 ? total : entries.reduce(0) { $0 + $1.amount }
        VStack(alignment: .leading, spacing: 10) {
            CardLabel(title, size: 9)
            GeometryReader { proxy in
                let gap: CGFloat = 2
                let usable = proxy.size.width - gap * CGFloat(max(0, entries.count - 1))
                HStack(spacing: gap) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                        Rectangle()
                            .fill(entry.color)
                            .frame(width: max(2, usable * (sum > 0 ? entry.amount / sum : 0)))
                            .help("\(entry.item.title): \(Formatting.currency(entry.amount, code: code))")
                    }
                }
            }
            .frame(height: 10)
            .clipShape(Capsule())

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    HStack(spacing: 8) {
                        Circle().fill(entry.color).frame(width: 7, height: 7)
                        Text(entry.item.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        if let detail = quantity(entry.item) {
                            Text(detail).font(.system(size: 11)).foregroundStyle(CardTheme.label).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Text(Formatting.percent(sum > 0 ? entry.amount / sum : 0))
                            .font(.system(size: 11))
                            .foregroundStyle(CardTheme.secondary)
                            .monospacedDigit()
                            .frame(minWidth: 34, alignment: .trailing)
                        Text(Formatting.currency(entry.amount, code: code))
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(minWidth: 52, alignment: .trailing)
                    }
                }
            }
        }
        .cardPanel(cornerRadius: 14, padding: 14)
    }
}

/// Export the active account's stats as an image or CSV, for this month or last.
struct ShareMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            ForEach([ShareReport.Period.current, .previous], id: \.self) { period in
                Section(model.shareMenuTitle(period)) {
                    Button("Save Image…") { model.share(period, .saveImage) }
                    Button("Copy Image") { model.share(period, .copyImage) }
                    Button("Save CSV…") { model.share(period, .saveCSV) }
                }
            }
        } label: {
            Image(systemName: "square.and.arrow.up").font(.system(size: 13, weight: .medium))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(model.isExporting || model.activeWorkspace == nil)
        .help("Export \(model.activeWorkspace?.title ?? "this account")'s stats")
        .accessibilityLabel("Export")
    }
}

/// "Yesterday: 22.5K searches, 83% below the 30-day average of 136K."
struct TrendLine: View {
    let trend: TrafficTrend

    var body: some View {
        let percent = Formatting.percent(abs(trend.change))
        let direction = trend.change >= 0.005 ? "\(percent) above" : trend.change <= -0.005 ? "\(percent) below" : "level with"
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(trend.label)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(CardTheme.emphasis)
            Text("Yesterday: \(Formatting.count(trend.searches)) searches, \(direction) the \(trend.baselineDays)-day average of \(Formatting.count(trend.average)).")
                .font(.system(size: 11))
                .foregroundStyle(CardTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
