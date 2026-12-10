import AppKit

/// A frozen copy of one workspace's stats for one UTC month, for exporting as an image or CSV.
/// Holds only what's safe to hand to a client: no emails, keys, instance URLs or other accounts.
struct ShareReport {
    enum Period { case current, previous }

    let workspaceTitle: String
    let project: CloudProject?
    let projects: [CloudProject]
    let monthStart: Date
    let monthEnd: Date
    /// False while the month is still running.
    let isComplete: Bool
    let costs: [String: ProjectCost]
    let usage: ProjectUsage?
    let generatedAt: Date

    var currency: String { costs.values.compactMap(\.currency).first?.uppercased() ?? "USD" }
    var totalCost: Double? { costs.isEmpty ? nil : costs.values.reduce(0) { $0 + $1.totalValue } }
    var projectCost: ProjectCost? { project.flatMap { costs[$0.id.value] } }
    var allowance: (searches: Double, documents: Double)? { project?.includedAllowance }

    var daysInMonth: Int { Formatting.utc.range(of: .day, in: .month, for: monthStart)?.count ?? 30 }

    /// Fraction of the month covered, at least a day, for the straight-line projection.
    var elapsedFraction: Double {
        guard !isComplete else { return 1 }
        let total = monthEnd.timeIntervalSince(monthStart)
        return min(1, max(86_400, generatedAt.timeIntervalSince(monthStart)) / total)
    }

    var projectedCost: Double? {
        guard !isComplete, !costs.isEmpty else { return nil }
        let month = (start: monthStart, end: monthEnd)
        return projects.reduce(0) { sum, project in
            guard let cost = costs[project.id.value] else { return sum }
            return sum + Projection.monthEnd(project, cost: cost, month: month, now: generatedAt)
        }
    }

    /// "December 2026"
    var monthTitle: String {
        var style = Date.FormatStyle.dateTime.month(.wide).year()
        style.timeZone = Formatting.utc.timeZone
        return monthStart.formatted(style)
    }

    /// "Dec 1–15, 2026 (UTC), month to date" or "Nov 1–30, 2026 (UTC)"
    var rangeLine: String {
        let last = isComplete ? monthEnd.addingTimeInterval(-1) : generatedAt
        var month = Date.FormatStyle.dateTime.month(.abbreviated)
        month.timeZone = Formatting.utc.timeZone
        let firstDay = Formatting.utc.component(.day, from: monthStart)
        let lastDay = Formatting.utc.component(.day, from: last)
        let year = Formatting.utc.component(.year, from: last)
        let range = "\(monthStart.formatted(month)) \(firstDay)–\(lastDay), \(year) (UTC)"
        return isComplete ? range : "\(range), month to date"
    }

    /// Searches per UTC day, nil for days with no reading (or still to come).
    var dailySearches: [Double?] {
        var values = [Double?](repeating: nil, count: daysInMonth)
        for day in usage?.days ?? [] {
            guard let date = Formatting.day.date(from: day.date) else { continue }
            let index = Formatting.utc.component(.day, from: date) - 1
            if values.indices.contains(index) { values[index] = day.searches?.value ?? 0 }
        }
        return values
    }

    /// "Meilisearch Northwind December 2026"
    var fileName: String {
        let safe = workspaceTitle.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: "-")
        return "Meilisearch \(safe) \(monthTitle)"
    }

    // MARK: CSV

    /// Two tables: daily usage for the featured project, then the cost line items for every project.
    var csv: String {
        func field(_ value: String) -> String {
            value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\"" : value
        }
        func number(_ value: Double?) -> String {
            guard let value else { return "" }
            return value == value.rounded() ? String(Int(value)) : String(format: "%.4f", value)
        }
        var lines: [String] = []
        lines.append(field("Daily usage: \(project?.name ?? "no project") (\(rangeLine))"))
        lines.append("date_utc,searches,documents,storage_gb,bandwidth_bytes,chat_tokens")
        for day in usage?.days ?? [] {
            lines.append([day.date, number(day.searches?.value), number(day.documents?.value), number(day.storageGb?.value),
                          number(day.bandwidthBytes?.value), number(day.chatTokens?.value)].joined(separator: ","))
        }
        lines.append("")
        lines.append(field("Estimated cost by item (\(currency)), \(rangeLine)"))
        lines.append("project,item,quantity,unit,unit_price,amount")
        for project in projects {
            guard let cost = costs[project.id.value] else { continue }
            for item in cost.items ?? [] {
                lines.append([field(project.name), field(item.title), number(item.quantity?.value), field(item.unit ?? ""),
                              number(item.unitPrice?.value), number(item.amount?.value)].joined(separator: ","))
            }
            lines.append([field(project.name), "Total", "", "", "", number(cost.totalValue)].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

enum ShareError: LocalizedError {
    case noAccount
    var errorDescription: String? { "Choose an account first." }
}

extension AppModel {
    /// The active workspace's stats for this month (from what's already loaded) or last month (fetched now).
    func shareReport(_ period: ShareReport.Period) async throws -> ShareReport {
        guard let workspace = activeWorkspace else { throw ShareError.noAccount }
        let projects = activeProjects
        let project = selectedProject
        let now = Date()

        guard period == .previous else {
            let month = self.month
            return ShareReport(workspaceTitle: workspace.title, project: project, projects: projects,
                               monthStart: month.start, monthEnd: month.end, isComplete: false,
                               costs: costs, usage: usage, generatedAt: now)
        }

        let current = Formatting.billingMonth(containing: now)
        let start = Formatting.utc.date(byAdding: .month, value: -1, to: current.start)!
        let from = Formatting.day.string(from: start)
        let to = Formatting.day.string(from: current.start.addingTimeInterval(-1))
        let token = try await OAuthClient.shared.accessToken(for: workspace.accountId)
        let api = ManagementAPI(token: token)

        let costTasks = projects.map { project in
            let id = project.id
            return (id.value, Task { try await api.cost(projectId: id, from: from, to: to) })
        }
        let usageTask = project.map { project in
            let id = project.id
            return Task { try await api.usage(projectId: id, from: from, to: to) }
        }
        var costs: [String: ProjectCost] = [:]
        for (key, task) in costTasks { costs[key] = try await task.value }
        let usage = try await usageTask?.value
        return ShareReport(workspaceTitle: workspace.title, project: project, projects: projects,
                           monthStart: start, monthEnd: current.start, isComplete: true,
                           costs: costs, usage: usage, generatedAt: now)
    }
}

enum ShareAction { case saveImage, copyImage, saveCSV }

extension AppModel {
    /// "December so far" / "November"
    func shareMenuTitle(_ period: ShareReport.Period) -> String {
        let current = Formatting.billingMonth()
        switch period {
        case .current: return "\(Formatting.monthName(current.start)) so far"
        case .previous: return Formatting.monthName(Formatting.utc.date(byAdding: .month, value: -1, to: current.start)!)
        }
    }

    func share(_ period: ShareReport.Period, _ action: ShareAction) {
        guard !isExporting else { return }
        isExporting = true
        exportNote = nil
        Task {
            defer { isExporting = false }
            do {
                let report = try await shareReport(period)
                switch action {
                case .copyImage:
                    try ShareExporter.copy(report)
                    flashExport("Image copied")
                case .saveImage, .saveCSV:
                    if let url = try ShareExporter.save(report, as: action == .saveCSV ? .csv : .image) {
                        flashExport("Saved \(url.lastPathComponent)")
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            } catch {
                flashExport(error.localizedDescription, failed: true)
            }
        }
    }

    private func flashExport(_ note: String, failed: Bool = false) {
        exportNote = note
        exportFailed = failed
        Task {
            try? await Task.sleep(for: .seconds(failed ? 8 : 4))
            if exportNote == note { exportNote = nil }
        }
    }
}
