import Foundation

// The Management API (api.meilisearch.com/api/v2) is undocumented; these shapes follow the types the
// official CLI generates from it (github.com/meilisearch/cli). Decoding is deliberately lenient: every
// field that is not needed to identify a record is optional, and ids/numbers accept strings too.

/// An id the API might send as a number or a string.
struct FlexID: Decodable, Hashable, CustomStringConvertible {
    let value: String
    var description: String { value }

    init(_ value: String) { self.value = value }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let int = try? container.decode(Int.self) {
            value = String(int)
        } else {
            value = try container.decode(String.self)
        }
    }
}

/// A number the API might send as a JSON number or a decimal string.
struct FlexDouble: Decodable, Hashable {
    let value: Double

    init(_ value: Double) { self.value = value }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let double = try? container.decode(Double.self) {
            value = double
        } else if let string = try? container.decode(String.self), let double = Double(string) {
            value = double
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected a number")
        }
    }
}

struct ListEnvelope<T: Decodable>: Decodable {
    let results: [T]
    let total: Int?
}

struct CloudUser: Decodable {
    let id: FlexID?
    let name: String?
    let email: String?
}

struct CloudTeam: Decodable, Identifiable {
    let id: FlexID
    let name: String?
}

struct CloudRegion: Decodable, Identifiable {
    let id: FlexID
    let name: String?
    let awsRegion: String?
    let countryCode: String?
}

struct CloudProject: Decodable, Identifiable {
    let id: FlexID
    let name: String
    let projectUid: String?
    let url: String?
    let teamId: FlexID?
    let msVersion: String?
    let status: String?
    let paused: Bool?
    let readOnly: Bool?
    let createdAt: String?
    let terminatedAt: String?
    let freeTrialEndsAt: String?
    let resource: Resource?

    struct Resource: Decodable {
        let id: FlexID?
        let name: String?
        let displayName: String?
        let plan: String?
        let regionId: FlexID?
        let vcpu: FlexDouble?
        let memory: FlexDouble?
        let storage: FlexDouble?
        let fullPlan: FullPlan?
    }

    struct FullPlan: Decodable {
        let name: String?
        let code: String?
        let features: [PlanFeature]?
    }

    struct PlanFeature: Decodable {
        let name: String?
        let kind: String?
        let enabled: Bool?
        let unitPrice: FlexDouble?
        let monthlyEstimation: FlexDouble?
    }

    var isTerminated: Bool { terminatedAt != nil }
    var isRunning: Bool { status == "running" && paused != true }

    /// "Build", "Pro", "XS"… from the resource's display name, falling back to the plan enum.
    var planName: String? {
        if let display = resource?.displayName, !display.isEmpty { return display }
        if let name = resource?.fullPlan?.name, !name.isEmpty { return name }
        return resource?.plan.map(Self.planLabel)
    }

    static func planLabel(_ plan: String) -> String {
        switch plan {
        case "build_plan": return "Build"
        case "pro_plan": return "Pro"
        case "grow_plan": return "Grow"
        case "custom_plan": return "Custom"
        case "free_trial": return "Free trial"
        case "enterprise_plan": return "Enterprise"
        case "resource_based_plan": return "Resource-based"
        case "legacy": return "Legacy"
        default: return plan.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// Searches and documents included each month, when the plan is the usage-based Build plan.
    /// The API returns prices but not the included quotas, so these follow the public pricing page.
    var includedAllowance: (searches: Double, documents: Double)? {
        resource?.plan == "build_plan" ? (50_000, 100_000) : nil
    }

    /// Cluster code from the instance URL, e.g. "sfo" from https://ms-abc.sfo.meilisearch.io.
    var clusterCode: String? {
        guard let host = url.flatMap(URL.init(string:))?.host else { return nil }
        let parts = host.split(separator: ".")
        guard parts.count >= 4 else { return nil }
        return String(parts[1]).lowercased()
    }

    var humanStatus: String {
        if paused == true { return "Paused" }
        guard let status else { return "Unknown" }
        switch status {
        case "running": return "Running"
        case "waiting_for_end_of_dns_ttl": return "Waiting for DNS"
        case "health_checking": return "Health checking"
        case "changing_plan": return "Changing plan"
        case "update_failed": return "Update failed"
        default: return status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

struct ProjectUsage: Decodable {
    let projectId: FlexID?
    let from: String?
    let to: String?
    let days: [Day]

    struct Day: Decodable {
        let date: String
        let runtime: [Runtime]?
        let storageGb: FlexDouble?
        let bandwidthBytes: FlexDouble?
        let documents: FlexDouble?
        let searches: FlexDouble?
        let chatTokens: FlexDouble?

        struct Runtime: Decodable {
            let resourceId: FlexID?
            let hours: FlexDouble?
        }
    }

    var totalSearches: Double { days.reduce(0) { $0 + ($1.searches?.value ?? 0) } }
    var totalBandwidthBytes: Double { days.reduce(0) { $0 + ($1.bandwidthBytes?.value ?? 0) } }
    var totalChatTokens: Double { days.reduce(0) { $0 + ($1.chatTokens?.value ?? 0) } }
    /// Documents are a stock, not a flow: the latest day with a reading.
    var latestDocuments: Double? { days.last { $0.documents != nil }?.documents?.value }
    var latestStorageGb: Double? { days.last { $0.storageGb != nil }?.storageGb?.value }
    /// Highest document count in the period, which is what document-month billing tends to track.
    var peakDocuments: Double? { days.compactMap { $0.documents?.value }.max() }
}

struct ProjectCost: Decodable {
    let projectId: FlexID?
    let from: String?
    let to: String?
    let currency: String?
    let total: FlexDouble?
    let items: [Item]?

    struct Item: Decodable {
        let kind: String
        let resourceId: FlexID?
        let quantity: FlexDouble?
        let unit: String?
        let unitPrice: FlexDouble?
        let amount: FlexDouble?

        var title: String {
            switch kind {
            case "instance_runtime": return "Instance runtime"
            case "storage": return "Storage"
            case "bandwidth": return "Bandwidth"
            case "document": return "Documents"
            case "search": return "Searches"
            case "chat_token": return "Chat tokens"
            case "base": return "Base fee"
            default: return kind.replacingOccurrences(of: "_", with: " ").capitalized
            }
        }
    }

    var totalValue: Double {
        total?.value ?? (items ?? []).reduce(0) { $0 + ($1.amount?.value ?? 0) }
    }
}

struct ManagementErrorBody: Decodable {
    let message: String?
    let code: String?
}
