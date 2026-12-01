import SwiftUI

/// The exportable summary: one account's cost and usage for one month, styled like the menu.
struct ShareCard: View {
    let report: ShareReport

    static let width: CGFloat = 560

    var body: some View {
        let code = report.currency
        VStack(alignment: .leading, spacing: 20) {
            header

            VStack(alignment: .leading, spacing: 12) {
                CardLabel(report.isComplete ? "Estimated cost" : "Estimated cost so far")
                if let total = report.totalCost {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Formatting.currency(total, code: code))
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        if let projected = report.projectedCost {
                            Text("On pace for about \(Formatting.currency(projected, code: code)) by month end.")
                                .font(.system(size: 12)).foregroundStyle(CardTheme.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardPanel(cornerRadius: 16, padding: 18)

                    if report.projects.count > 1 {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(report.projects) { project in
                                let value = report.costs[project.id.value]?.totalValue ?? 0
                                ShareRow(title: project.name, value: Formatting.currency(value, code: code),
                                         detail: project.planName, fraction: total > 0 ? value / total : 0,
                                         color: project.id == report.project?.id ? GaugeStyle.brand : .white.opacity(0.45))
                            }
                        }
                    }
                    if let items = report.projectCost?.items?.filter({ ($0.amount?.value ?? 0) > 0 }), !items.isEmpty {
                        let name = report.projects.count > 1 ? report.project?.name : nil
                        CostBreakdown(items: items, total: report.projectCost?.totalValue ?? 0, code: code,
                                      title: name.map { "\($0) · share of cost" } ?? "Share of cost",
                                      quantity: Formatting.quantity)
                    }
                } else {
                    Text("No cost estimate for this month.").font(.system(size: 12)).foregroundStyle(CardTheme.secondary)
                }
            }

            if let usage = report.usage {
                CardHairline()
                VStack(alignment: .leading, spacing: 12) {
                    CardLabel(report.projects.count > 1 ? "Usage · \(report.project?.name ?? "")" : "Usage")
                    let allowance = report.allowance
                    HStack(spacing: 10) {
                        StatTile(title: "Searches", value: Formatting.count(usage.totalSearches),
                                 detail: allowance.map { "of \(Formatting.count($0.searches)) included" } ?? "this month",
                                 bar: allowance.map { (usage.totalSearches / $0.searches, GaugeStyle.color(for: usage.totalSearches / $0.searches)) })
                        StatTile(title: "Documents", value: usage.latestDocuments.map(Formatting.count) ?? "–",
                                 detail: allowance.map { "of \(Formatting.count($0.documents)) included" } ?? "latest count",
                                 bar: allowance.flatMap { a in usage.latestDocuments.map { ($0 / a.documents, GaugeStyle.color(for: $0 / a.documents)) } })
                        // Left out when Meilisearch reports nothing for them, rather than showing "Zero KB" or a dash.
                        if usage.totalBandwidthBytes > 0 {
                            StatTile(title: "Bandwidth", value: Formatting.bytes(usage.totalBandwidthBytes), detail: "outbound")
                        }
                        if let storage = usage.latestStorageGb, storage > 0 {
                            StatTile(title: "Storage", value: String(format: "%.1f GB", storage), detail: "provisioned")
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    DailyChart(values: report.dailySearches, daysInMonth: report.daysInMonth, accent: GaugeStyle.brand,
                               label: "Searches per day (UTC)", monthStart: report.monthStart,
                               reference: allowance.map { $0.searches / Double(report.daysInMonth) }, showsLocalNote: false)
                }
            }

            CardHairline()
            Text(footer)
                .font(.system(size: 10))
                .foregroundStyle(CardTheme.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: Self.width, alignment: .leading)
        .background(CardBackground(accent: GaugeStyle.brand, glowRadius: 520, glowOpacity: 0.18))
        .environment(\.colorScheme, .dark)
        .foregroundStyle(CardTheme.primary)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(nsImage: GaugeStyle.menuBarImage(fraction: nil, alert: false))
                .renderingMode(.template)
                .foregroundStyle(GaugeStyle.brand)
            VStack(alignment: .leading, spacing: 4) {
                Text(report.workspaceTitle)
                    .font(.system(size: 22, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let project = report.project, report.projects.count == 1 {
                        Text("Meilisearch Cloud · \(report.monthTitle) · \(project.name)")
                        if let plan = project.planName { CardChip(plan) }
                    } else {
                        Text("Meilisearch Cloud · \(report.monthTitle)")
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(CardTheme.emphasis)
                Text(report.rangeLine)
                    .font(.system(size: 11))
                    .foregroundStyle(CardTheme.tertiary)
            }
            Spacer()
        }
    }

    private var footer: String {
        let generated = report.generatedAt.formatted(date: .abbreviated, time: .shortened)
        return "Costs are Meilisearch's own estimate; the invoice is final. Days are UTC calendar days. Generated \(generated) with Meili Status."
    }
}
