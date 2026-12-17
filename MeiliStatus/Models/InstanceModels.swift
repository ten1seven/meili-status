import Foundation

// Shapes from a Meilisearch instance's own API (documented at meilisearch.com/docs/reference/api).

struct InstanceHealth: Decodable {
    let status: String
}

struct InstanceVersion: Decodable {
    let pkgVersion: String?
}

struct InstanceStats: Decodable {
    let databaseSize: Double?
    let usedDatabaseSize: Double?
    let lastUpdate: String?
    let indexes: [String: IndexStats]

    struct IndexStats: Decodable {
        let numberOfDocuments: Double?
        let isIndexing: Bool?
        let numberOfEmbeddedDocuments: Double?
    }

    var totalDocuments: Double { indexes.values.reduce(0) { $0 + ($1.numberOfDocuments ?? 0) } }
    var indexingCount: Int { indexes.values.filter { $0.isIndexing == true }.count }

    /// Indexes, largest first.
    var sortedIndexes: [(uid: String, documents: Double, isIndexing: Bool)] {
        indexes.map { ($0.key, $0.value.numberOfDocuments ?? 0, $0.value.isIndexing ?? false) }
            .sorted { $0.documents == $1.documents ? $0.uid < $1.uid : $0.documents > $1.documents }
    }
}

struct TaskList: Decodable {
    let results: [InstanceTask]
    let total: Int?
}

struct InstanceTask: Decodable, Identifiable {
    let uid: Int
    let indexUid: String?
    let status: String
    let type: String
    let error: TaskError?
    let enqueuedAt: String?
    let finishedAt: String?

    var id: Int { uid }

    struct TaskError: Decodable {
        let message: String?
        let code: String?
        let link: String?
    }

    /// "documentAdditionOrUpdate" → "Document addition or update".
    var humanType: String {
        var words: [String] = []
        var current = ""
        for char in type {
            if char.isUppercase, !current.isEmpty { words.append(current); current = "" }
            current.append(char)
        }
        if !current.isEmpty { words.append(current) }
        let sentence = words.joined(separator: " ").lowercased()
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }
}

/// Meilisearch's public status page, hosted on Better Stack (`/en/index.json`, JSON:API style).
struct BetterStackStatus: Decodable {
    let data: Page
    let included: [Included]?

    struct Page: Decodable {
        let attributes: Attributes
        struct Attributes: Decodable {
            let aggregate_state: String?
            let announcement: String?
        }
    }

    struct Included: Decodable {
        let id: String
        let type: String
        let attributes: Attributes

        struct Attributes: Decodable {
            // status_page_resource
            let public_name: String?
            let status: String?
            // status_report
            let title: String?
            let report_type: String?
            let starts_at: String?
            let ends_at: String?
            let aggregate_state: String?
        }
    }

    var aggregateState: String { data.attributes.aggregate_state ?? "unknown" }

    var resources: [(name: String, status: String)] {
        (included ?? []).filter { $0.type == "status_page_resource" }
            .compactMap { item in item.attributes.public_name.map { ($0, item.attributes.status ?? "unknown") } }
    }

    /// Reports that are not resolved yet (open incidents and current or upcoming maintenance).
    var activeReports: [Included] {
        (included ?? []).filter { item in
            guard item.type == "status_report" else { return false }
            let state = item.attributes.aggregate_state ?? ""
            if state == "resolved" { return false }
            if let end = Formatting.parseISO(item.attributes.ends_at), end < Date() { return false }
            return true
        }
    }

    /// Status of the cluster serving a project, matched by its URL code ("sfo" → "SFO Cluster").
    func clusterStatus(code: String?) -> (name: String, status: String)? {
        guard let code else { return nil }
        return resources.first { $0.name.lowercased().hasPrefix(code.lowercased() + " ") }
    }

    var headline: String {
        switch aggregateState {
        case "operational": return "All systems operational"
        case "degraded": return "Degraded performance"
        case "downtime": return "Outage in progress"
        case "maintenance": return "Maintenance in progress"
        default: return aggregateState.capitalized
        }
    }
}
