import SwiftUI

/// The usage tiles for one project, ordered by what its plan bills for:
/// Build leads with searches and documents against the included amounts; resource-based plans lead with
/// instance runtime and bandwidth, which drive their cost.
struct UsageTiles: View {
    let usage: ProjectUsage
    let project: CloudProject?
    let cost: ProjectCost?
    let daysInMonth: Int
    let currency: String
    /// Leave out bandwidth and storage when Meilisearch reports nothing for them (for exports).
    var hidesEmpty = false

    var body: some View {
        let resourceBased = Projection.isResourceBased(project)
        VStack(spacing: 10) {
            if resourceBased {
                row { runtime; bandwidth }
                row { searches; documents; storage; chat }
            } else {
                row { searches; documents }
                row { bandwidth; storage; chat }
            }
        }
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 10) { content() }.fixedSize(horizontal: false, vertical: true)
    }

    private var allowance: (searches: Double, documents: Double)? { project?.includedAllowance }

    private var searches: some View {
        let total = usage.totalSearches
        return StatTile(title: "Searches", value: Formatting.count(total),
                        detail: allowance.map { "of \(Formatting.count($0.searches)) included" } ?? "month to date",
                        bar: allowance.map { (total / $0.searches, GaugeStyle.color(for: total / $0.searches)) })
    }

    private var documents: some View {
        StatTile(title: "Documents", value: usage.latestDocuments.map(Formatting.count) ?? "–",
                 detail: allowance.map { "of \(Formatting.count($0.documents)) included" } ?? "latest count",
                 bar: allowance.flatMap { a in usage.latestDocuments.map { ($0 / a.documents, GaugeStyle.color(for: $0 / a.documents)) } })
    }

    @ViewBuilder private var bandwidth: some View {
        if !hidesEmpty || usage.totalBandwidthBytes > 0 {
            StatTile(title: "Bandwidth", value: Formatting.bytes(usage.totalBandwidthBytes), detail: "outbound")
        }
    }

    @ViewBuilder private var storage: some View {
        let gb = usage.latestStorageGb ?? project?.resource?.storage?.value
        if !hidesEmpty || (gb ?? 0) > 0 {
            StatTile(title: "Storage", value: gb.map { String(format: "%.0f GB", $0) } ?? "–", detail: "provisioned")
        }
    }

    @ViewBuilder private var chat: some View {
        if usage.totalChatTokens > 0 {
            StatTile(title: "Chat", value: Formatting.count(usage.totalChatTokens), detail: "tokens")
        }
    }

    /// Hours the current instance size has run this month, with its hourly and full-month price.
    @ViewBuilder private var runtime: some View {
        let hours = Projection.runtimeHours(project, usage: usage) ?? 0
        let rate = Projection.hourlyRate(project, cost: cost)
        StatTile(title: "Runtime", value: "\(hours < 10 ? String(format: "%.1f", hours) : String(Int(hours.rounded()))) hr",
                 detail: rate.map { "\(Formatting.currency($0, code: currency))/hr · \(Formatting.currency($0 * 24 * Double(daysInMonth), code: currency))/mo" }
                     ?? (project?.planName ?? "this month"))
    }
}
