import AppKit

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
        /// Opened when the Notchbar row is clicked; handled by `MenuBarLabel`.
        var action = "meilistatus://open"
        /// Notchbar ignores the file this long after its last write, so a crash doesn't leave old data on show.
        var ttl: TimeInterval
        /// The menu bar glyph as a base64 PNG; Notchbar draws it as a template in place of the app icon.
        var icon: String?
        /// 0...1, drawn as a bar on the Notchbar card.
        var progress: Double?
        /// The bar's colour, as a system colour name.
        var tint: String?
        /// Something worth interrupting for. Notchbar opens by itself to show each `id` once.
        var alert: Alert?

        struct Alert: Encodable {
            var id: String
            var text: String
            var detail: String?
            var actions: [Button] = [.init(title: "Got it")]

            struct Button: Encodable {
                var title: String
                /// Absent on a button that only closes the moment.
                var url: String?
            }
        }
    }

    private static var lastAlert: Payload.Alert?
    private static var lastLevel: (key: String, fraction: Double)?

    /// Raises an alert the first time a gauge is seen at or past 90% or 100%, having been seen below
    /// it. Nothing is raised on the first reading, or when the gauge switches to another limit.
    private static func noteLevel(_ fraction: Double, of key: String, detail: String?) {
        defer { lastLevel = (key, fraction) }
        guard let last = lastLevel, last.key == key,
              let crossed = [1.0, 0.9].first(where: { last.fraction < $0 && fraction >= $0 }) else { return }
        lastAlert = .init(id: "\(key)-\(Int(crossed * 100))-\(Int(Date().timeIntervalSince1970))",
                          text: crossed >= 1 ? "\(key) limit reached" : "\(key) at 90%", detail: detail)
    }

    /// The gauges' own thresholds, as a colour name Notchbar understands.
    private static func tint(for fraction: Double) -> String {
        fraction < 0.6 ? "green" : fraction < 0.9 ? "orange" : "red"
    }

    private static func png(_ image: NSImage) -> String? {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])?.base64EncodedString()
    }

    /// Whether Notchbar is still installed. Its folder outlives it, so the folder alone would keep
    /// this app writing files for nobody after Notchbar has been removed.
    private static var notchbarInstalled: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.jeremyfields.Notchbar") else { return false }
        return !app.path.contains("/.Trash/")
    }

    /// Notchbar's folder, or nil when Notchbar isn't installed. We never create it: without Notchbar this
    /// app should leave nothing behind. Checked on every publish, so installing Notchbar later just works.
    private static var folder: URL? {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Notchbar/items", directoryHint: .isDirectory)
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue && notchbarInstalled ? url : nil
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
        var payload = Payload(bundleId: Bundle.main.bundleIdentifier, text: text,
                              detail: detail.joined(separator: " · "), ttl: ttl)
        // Without the gauge: Notchbar draws its own bar.
        payload.icon = png(GaugeStyle.menuBarImage(fraction: nil, alert: model.menuBarIsAlert))
        if let fraction = model.primaryMetric?.fraction {
            payload.progress = min(max(fraction, 0), 1)
            payload.tint = tint(for: fraction)
        }
        if let metric = model.primaryMetric {
            noteLevel(metric.fraction, of: metric.kind == .budget ? "Budget" : "Searches",
                      detail: "\(metric.usedLabel) \(metric.limitLabel)")
        }
        payload.alert = lastAlert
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
