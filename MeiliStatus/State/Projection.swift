import Foundation

/// Month-end cost estimates that follow how each plan bills.
///
/// - Resource-based plans bill the instance by the hour, so the rest of the month is the hourly rate
///   times the hours left, plus bandwidth, storage and chat tokens at the pace seen since the plan started.
///   Costs already billed this month (including Build-plan charges from before a plan change) are kept as is.
/// - Everything else (Build's searches and documents) is projected in a straight line from the month so far.
enum Projection {
    /// Line items that grow with traffic or data rather than with the clock.
    private static let variableKinds: Set<String> = ["bandwidth", "storage", "chat_token"]

    static func isResourceBased(_ project: CloudProject?) -> Bool {
        project?.resource?.plan == "resource_based_plan"
    }

    /// The instance's price per hour: from this month's runtime charge, or from the plan's price list.
    static func hourlyRate(_ project: CloudProject?, cost: ProjectCost?) -> Double? {
        let resourceId = project?.resource?.id
        let runtime = cost?.items?.filter { $0.kind == "instance_runtime" } ?? []
        if let item = runtime.first(where: { resourceId != nil && $0.resourceId == resourceId }) ?? runtime.last,
           let price = item.unitPrice?.value, price > 0 {
            return price
        }
        return project?.resource?.fullPlan?.features?
            .first { $0.kind == "instance_runtime" && $0.enabled != false }?.unitPrice?.value
    }

    /// Hours the current instance size has run this month, from the daily usage.
    static func runtimeHours(_ project: CloudProject?, usage: ProjectUsage?) -> Double? {
        guard let resourceId = project?.resource?.id, let usage else { return nil }
        return usage.days.reduce(0) { total, day in
            total + (day.runtime ?? []).filter { $0.resourceId == resourceId }.reduce(0) { $0 + ($1.hours?.value ?? 0) }
        }
    }

    /// Estimated cost of one project for the whole month containing `now`.
    static func monthEnd(_ project: CloudProject?, cost: ProjectCost, month: (start: Date, end: Date), now: Date = Date()) -> Double {
        let total = cost.totalValue
        let remainingHours = max(0, month.end.timeIntervalSince(now)) / 3600
        if isResourceBased(project), let rate = hourlyRate(project, cost: cost) {
            let resourceId = project?.resource?.id
            let items = cost.items ?? []
            // Hours on this plan so far, from the runtime charge for the current instance size.
            let hoursOnPlan = items.filter { $0.kind == "instance_runtime" && (resourceId == nil || $0.resourceId == nil || $0.resourceId == resourceId) }
                .reduce(0) { $0 + ($1.quantity?.value ?? 0) }
            let variable = items.filter { variableKinds.contains($0.kind) }.reduce(0) { $0 + ($1.amount?.value ?? 0) }
            // At least a day, so a few hours of traffic right after a plan change isn't scaled up wildly.
            let variablePerHour = variable / max(24, hoursOnPlan)
            return total + remainingHours * (rate + variablePerHour)
        }
        let length = month.end.timeIntervalSince(month.start)
        let elapsed = min(1, max(86_400, now.timeIntervalSince(month.start)) / length)
        return total / elapsed
    }

    /// One line on how the estimate was made, when it isn't a plain straight line.
    static func basis(_ projects: [CloudProject], costs: [String: ProjectCost], code: String) -> String? {
        let rates = projects.filter(isResourceBased).compactMap { hourlyRate($0, cost: costs[$0.id.value]) }
        guard !rates.isEmpty else { return nil }
        let rate = rates.count == 1 ? "\(Formatting.currency(rates[0], code: code))/hr" : "its hourly rate"
        return "Assumes the instance keeps running at \(rate), with bandwidth and storage at their recent pace."
    }
}
