import Foundation

/// Publishes the active workspace's gauge to Notchbar, a separate app that shows menu bar items hidden
/// behind the notch. Notchbar reads one small JSON file per app from a folder it creates itself.
@MainActor
enum NotchbarBridge {
    private static let fileName = "meili-status.json"

    private static var lastWritten: Data?
    private static var lastWriteDate = Date.distantPast

    private struct Payload: Encodable {
        var bundleId: String?
        var title = "Meili Status"
        var text: String
        var detail: String
        /// Notchbar ignores the file this long after its last write, so a crash doesn't leave old data on show.
        var ttl: TimeInterval
    }

    /// Notchbar's folder, or nil when Notchbar isn't installed. We never create it: without Notchbar this
    /// app should leave nothing behind. Checked on every publish, so installing Notchbar later just works.
    private static var folder: URL? {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Notchbar/items", directoryHint: .isDirectory)
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue ? url : nil
    }

    /// Called after every refresh and when the workspace changes. Writes when the data changed, and often
    /// enough otherwise to stay inside the ttl.
    static func publish(_ model: AppModel) {
        guard let folder else { return }
        var detail = [model.activeWorkspace?.title].compactMap { $0 }
        let text: String
        // The same readout as the menu bar: the gauge percentage, or with no limit, the traffic trend.
        if let workspace = model.activeWorkspace, let metric = model.primaryMetric {
            text = "\(Formatting.percent(metric.fraction))\(model.summary(of: workspace).risk >= .near ? " ⚠︎" : "")"
            detail.append("\(metric.usedLabel) \(metric.limitLabel) \(metric.kind == .budget ? "budget" : "searches")")
            if let title = model.messages.first?.title {
                detail.append(title)
            } else if let projected = metric.projectedFraction {
                detail.append("Projected \(Formatting.percent(projected)) by month end")
            }
        } else if let trend = model.trafficTrend {
            text = trend.label
            detail.append("\(Formatting.count(trend.searches)) searches yesterday, 30-day avg \(Formatting.count(trend.average))")
            if let title = model.messages.first?.title {
                detail.append(title)
            } else if let cost = model.accountCost {
                detail.append("\(Formatting.currency(cost, code: model.currency)) this month")
            }
        } else {
            // Nothing to read out (signed out, or still loading): let Notchbar read the menu bar item itself.
            remove()
            return
        }
        // At least three refreshes, so one slow or failed refresh doesn't blank the row.
        let ttl = TimeInterval(max(300, model.refreshInterval * 3))
        let payload = Payload(bundleId: Bundle.main.bundleIdentifier, text: text,
                              detail: detail.joined(separator: " · "), ttl: ttl)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        guard data != lastWritten || lastWriteDate < .now.addingTimeInterval(-ttl / 3) else { return }
        do {
            try data.write(to: folder.appending(path: fileName), options: .atomic)
            lastWritten = data
            lastWriteDate = .now
        } catch {
            NSLog("Meili Status: couldn't publish to Notchbar: \(error.localizedDescription)")
        }
    }

    /// On quit, so Notchbar falls back to reading the menu bar item straight away.
    static func remove() {
        lastWritten = nil
        guard let folder else { return }
        try? FileManager.default.removeItem(at: folder.appending(path: fileName))
    }
}
