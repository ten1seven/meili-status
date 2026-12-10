import AppKit
import SwiftUI

/// Command-line debug aids, run before the UI starts:
/// - `--snapshot <dir>` renders the menu, menu bar label and settings with sample data to PNGs, then exits.
/// - `--dump <dir>` writes the raw Management API responses for the stored token to files, then exits.
///   Useful because the API is undocumented: it shows the real field names and units.
/// - `--live-snapshot <dir>` renders the menu from the real accounts during startup and after switching
///   accounts, printing the model state at each step, then exits.
@MainActor
enum DebugModes {
    static func runIfRequested() {
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--snapshot"), index + 1 < args.count {
            snapshot(to: URL(fileURLWithPath: args[index + 1], isDirectory: true))
        }
        if let index = args.firstIndex(of: "--dump"), index + 1 < args.count {
            dump(to: URL(fileURLWithPath: args[index + 1], isDirectory: true))
        }
        if let index = args.firstIndex(of: "--live-snapshot"), index + 1 < args.count {
            liveSnapshot(to: URL(fileURLWithPath: args[index + 1], isDirectory: true))
        }
    }

    /// Renders the menu from the real accounts at a few points during startup, to catch states that only
    /// show up with live data.
    private static func liveSnapshot(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        MenuView.maxContentHeight = 4000
        let model = AppModel()
        for seconds in [0.5, 3, 8, 15] {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds == 0.5 ? 0.5 : 4))
            let state = "t=\(seconds) refreshing=\(model.isRefreshing) active=\(model.activeWorkspace?.id ?? "-") cost=\(String(describing: model.accountCost)) data=\(model.accountData.mapValues { $0.costs.count })"
            print(state)
            render(MenuView().environment(model).environment(Updater(enabled: false)), name: "live-\(seconds)", width: 380, directory: directory)
            if seconds == 15 {
                print("trend: \(model.trafficTrend.map { "\($0.label) yesterday=\($0.searches) avg=\($0.average) days=\($0.baselineDays)" } ?? "none")")
                render(MenuBarLabel(model: model).padding(4), name: "live-menubar", width: nil, directory: directory)
            }
        }
        let first = model.activeWorkspace?.id ?? ""
        for (step, id) in [("switched", model.otherSummaries.first?.id ?? ""), ("back", first)] {
            model.selectWorkspace(id)
            print("\(step) immediately: refreshing=\(model.isRefreshing) active=\(model.activeWorkspace?.id ?? "-") cost=\(String(describing: model.accountCost))")
            render(MenuView().environment(model).environment(Updater(enabled: false)), name: "live-\(step)-0", width: 380, directory: directory)
            RunLoop.main.run(until: Date().addingTimeInterval(5))
            print("\(step) after 5s: refreshing=\(model.isRefreshing) cost=\(String(describing: model.accountCost)) projects=\(model.projects.count) costs=\(model.costs.count)")
            render(MenuView().environment(model).environment(Updater(enabled: false)), name: "live-\(step)-5", width: 380, directory: directory)
        }
        // The exports, for both months, without the save dialog.
        for period in [ShareReport.Period.current, .previous] {
            var report: ShareReport?
            Task { report = try? await model.shareReport(period) }
            let deadline = Date().addingTimeInterval(20)
            while report == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
            guard let report else { print("share \(period): failed"); continue }
            let name = period == .current ? "share-current" : "share-previous"
            try? ShareExporter.png(report)?.write(to: directory.appendingPathComponent("\(name).png"))
            try? report.csv.write(to: directory.appendingPathComponent("\(name).csv"), atomically: true, encoding: .utf8)
            print("share \(period): \(report.fileName) cost=\(report.totalCost ?? -1) days=\(report.usage?.days.count ?? 0)")
        }
        exit(0)
    }

    // MARK: Dump

    private static func dump(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let semaphore = DispatchSemaphore(value: 0)
        let accounts = UserDefaults.standard.data(forKey: "accounts")
            .flatMap { try? JSONDecoder().decode([CloudAccount].self, from: $0) } ?? []
        if accounts.isEmpty { print("No accounts. Open the app and sign in first."); exit(1) }
        Task.detached {
          for (number, account) in accounts.enumerated() {
            // One folder per account: account-1, account-2… (emails are kept out of file names).
            let folder = directory.appendingPathComponent("account-\(number + 1)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let token = try? await OAuthClient.shared.accessToken(for: account.id) else {
                print("account-\(number + 1): signed out, skipped"); continue
            }
            let api = ManagementAPI(token: token)
            func write(_ name: String, _ path: String, _ query: [String: String] = [:]) async {
                do {
                    let data = try await api.raw(path, query)
                    try data.write(to: folder.appendingPathComponent("\(name).json"))
                    print("account-\(number + 1)/\(name): \(data.count) bytes")
                } catch {
                    print("account-\(number + 1)/\(name): \(error.localizedDescription)")
                }
            }
            let month = Formatting.billingMonth()
            let from = Formatting.day.string(from: month.start), to = Formatting.day.string(from: Date())
            await write("me", "me")
            await write("teams", "teams")
            await write("regions", "regions")
            await write("projects", "projects", ["limit": "100"])
            if let projects = try? await api.projects() {
                for project in projects where !project.isTerminated {
                    await write("usage-\(project.id)", "projects/\(project.id)/usage", ["from": from, "to": to])
                    await write("cost-\(project.id)", "projects/\(project.id)/cost", ["from": from, "to": to])
                }
            }
          }
            semaphore.signal()
        }
        while semaphore.wait(timeout: .now()) == .timedOut {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        print("Wrote \(directory.path). Project master keys are never requested.")
        exit(0)
    }

    // MARK: Snapshot

    private static func snapshot(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "com.jeremyfields.MeiliStatus.snapshot"
        let scratch = UserDefaults(suiteName: suite)!
        scratch.removePersistentDomain(forName: suite)

        MenuView.maxContentHeight = 4000
        let model = AppModel(startPolling: false, defaults: scratch)
        loadSample(into: model)
        render(MenuView().environment(model).environment(Updater(enabled: false)), name: "menu", width: 380, directory: directory)
        render(MenuBarLabel(model: model).padding(4), name: "menubar-label", width: nil, directory: directory)
        render(SettingsView().environment(model).environment(Updater(enabled: false)), name: "settings", width: 460, directory: directory)
        let breakdown: ProjectCost = decode(#"{"currency":"usd","total":61.90,"items":[{"kind":"document","quantity":4183,"unit":"document-month","amount":1.26},{"kind":"search","quantity":93271,"unit":"search","amount":37.31},{"kind":"base","quantity":0.78,"unit":"month","amount":23.33}]}"#)
        render(CostBreakdown(items: breakdown.items ?? [], total: breakdown.totalValue, code: "USD", title: "Share of this month's cost",
                             quantity: { $0.quantity.map { Formatting.count($0.value) } })
                   .padding(16).background(Color.black).environment(\.colorScheme, .dark).foregroundStyle(.white),
               name: "cost-breakdown", width: 380, directory: directory)
        if let usage = model.usage {
            let values = usage.days.map { Optional($0.searches?.value ?? 0) }
            render(DailyChart(values: values, daysInMonth: 30, accent: GaugeStyle.brand, label: "Searches per day (UTC)",
                              monthStart: model.month.start, reference: 50_000 / 30, previewHover: 0).padding(16).background(Color.black),
                   name: "chart-hover", width: 380, directory: directory)
        }

        model.monthlyBudget = 0
        render(MenuBarLabel(model: model).padding(4), name: "menubar-label-searches", width: nil, directory: directory)
        render(MenuView().environment(model).environment(Updater(enabled: false)), name: "menu-no-budget", width: 380, directory: directory)

        let empty = AppModel(startPolling: false, defaults: scratch)
        render(MenuView().environment(empty).environment(Updater(enabled: false)), name: "menu-no-token", width: 380, directory: directory)

        scratch.removePersistentDomain(forName: suite)
        exit(0)
    }

    private static func decode<T: Decodable>(_ json: String, as type: T.Type = T.self) -> T {
        try! JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    static func loadSample(into model: AppModel) {
        // Three logins: the agency's own (one team), an agency login that can see two client teams, and one
        // whose session has lapsed.
        model.accounts = [
            CloudAccount(id: "acct-1", email: "jeremy@example.com", name: "Jeremy Fields", nickname: "Northwind"),
            CloudAccount(id: "acct-2", email: "jeremy@clients.example.com", name: "Jeremy Fields"),
            CloudAccount(id: "acct-3", email: "ops@initech.example.com", name: nil, nickname: "Initech"),
        ]
        let regions: [CloudRegion] = decode(#"[{"id":1,"name":"US West (N. California)","awsRegion":"us-west-1","countryCode":"US"}]"#)
        var own = AccountData()
        own.user = decode(#"{"id":"u1","name":"Jeremy Fields","email":"jeremy@example.com"}"#)
        own.regions = regions
        own.teams = decode(#"[{"id":12,"name":"Northwind"}]"#)
        own.projects = decode(#"""
        [{"id":344,"name":"marketing-search","projectUid":"ms-abc","url":"https://ms-def.sfo.meilisearch.io","teamId":12,"msVersion":"v1.58.0","status":"running","paused":false,"createdAt":"2026-03-14T10:00:00Z","resource":{"id":3,"name":"build","displayName":"Build","plan":"build_plan","regionId":1}},
         {"id":345,"name":"docs-search","projectUid":"ms-ghi","url":"https://ms-jkl.nyc.meilisearch.io","teamId":12,"status":"running","paused":false,"resource":{"id":5,"name":"s","displayName":"S","plan":"resource_based_plan","regionId":1}}]
        """#)
        var clients = AccountData()
        clients.regions = regions
        clients.teams = decode(#"[{"id":40,"name":"Acme Co"},{"id":41,"name":"Globex"}]"#)
        clients.projects = decode(#"""
        [{"id":900,"name":"acme-catalog","url":"https://ms-1.nyc.meilisearch.io","teamId":40,"status":"running","resource":{"displayName":"M","plan":"resource_based_plan","regionId":1}},
         {"id":901,"name":"globex-help","url":"https://ms-2.lon.meilisearch.io","teamId":41,"status":"running","resource":{"displayName":"Build","plan":"build_plan","regionId":1}}]
        """#)
        clients.costs = [
            "900": decode(#"{"currency":"usd","total":44.10,"items":[]}"#),
            "901": decode(#"{"currency":"usd","total":31.75,"items":[]}"#),
        ]
        var lapsed = AccountData()
        lapsed.signedOut = true
        lapsed.error = OAuthError.notSignedIn.errorDescription
        model.accountData = ["acct-1": own, "acct-2": clients, "acct-3": lapsed]
        // Acme has a budget it's on pace to pass; Globex is a Build project past its included searches.
        model.selectWorkspace(Workspace.key("acct-2", "40"))
        model.monthlyBudget = 50
        model.projectUsage["acct-2|901"] = decode(#"{"projectId":901,"from":"x","to":"y","days":[{"date":"2026-11-01","runtime":[],"searches":52300}]}"#)
        model.selectWorkspace(Workspace.key("acct-1", nil))
        model.selectProject("344")
        model.monthlyBudget = 150
        model.hasInstanceKey = true

        let month = Formatting.billingMonth()
        let today = Formatting.utc.component(.day, from: Date())
        var days: [String] = []
        var searchesSoFar = 0.0
        for day in 1...max(1, today) {
            let date = Formatting.utc.date(byAdding: .day, value: day - 1, to: month.start)!
            let weekday = Formatting.utc.component(.weekday, from: date)
            let searches = (weekday == 1 || weekday == 7 ? 650.0 : 1_900.0) + Double((day * 37) % 400)
            searchesSoFar += searches
            days.append(#"{"date":"\#(Formatting.day.string(from: date))","runtime":[],"storageGb":1.4,"bandwidthBytes":\#(Int(searches * 5_200)),"documents":\#(61_000 + day * 420),"searches":\#(searches),"chatTokens":null}"#)
        }
        model.usage = decode(#"{"projectId":344,"from":"x","to":"y","days":[\#(days.joined(separator: ","))]}"#)
        let overage = max(0, searchesSoFar - 50_000) / 1000 * 0.4
        model.accountData["acct-1"]?.costs = [
            "344": decode(#"{"projectId":344,"currency":"usd","total":\#(30 + overage),"items":[{"kind":"base","quantity":1,"unit":"month","unitPrice":30,"amount":30},{"kind":"search","quantity":\#(searchesSoFar),"unit":"search","unitPrice":0.0004,"amount":\#(overage)}]}"#),
            "345": decode(#"{"projectId":345,"currency":"usd","total":24.12,"items":[{"kind":"instance_runtime","quantity":580,"unit":"hour","unitPrice":0.0401,"amount":23.26},{"kind":"storage","quantity":32,"unit":"GB-month","unitPrice":0.165,"amount":0.86}]}"#),
        ]
        model.health = "available"
        model.instanceVersion = "1.58.0"
        model.stats = decode(#"""
        {"databaseSize":412000000,"usedDatabaseSize":298000000,"lastUpdate":"\#(Formatting.isoNoFraction.string(from: Date().addingTimeInterval(-2400)))","indexes":{
          "pages":{"numberOfDocuments":41200,"isIndexing":false},
          "articles":{"numberOfDocuments":18950,"isIndexing":true},
          "people":{"numberOfDocuments":2310,"isIndexing":false},
          "offices":{"numberOfDocuments":12,"isIndexing":false}}}
        """#)
        model.pendingTaskTotal = 2
        model.failedTasks = decode(#"""
        [{"uid":9812,"indexUid":"articles","status":"failed","type":"documentAdditionOrUpdate","error":{"message":"Document identifier `post-12/a` is invalid.","code":"invalid_document_id"},"finishedAt":"\#(Formatting.isoNoFraction.string(from: Date().addingTimeInterval(-5400)))"}]
        """#)
        model.failedTaskTotal = 1
        model.platformStatus = decode(#"""
        {"data":{"attributes":{"aggregate_state":"maintenance"}},"included":[
          {"id":"r1","type":"status_page_resource","attributes":{"public_name":"SFO Cluster","status":"operational"}},
          {"id":"s1","type":"status_report","attributes":{"title":"SFO infrastructure maintenance","report_type":"maintenance","starts_at":"\#(Formatting.isoNoFraction.string(from: Date().addingTimeInterval(86_400)))","ends_at":"\#(Formatting.isoNoFraction.string(from: Date().addingTimeInterval(90_000)))","aggregate_state":"maintenance"}}]}
        """#)
        model.lastRefresh = Date().addingTimeInterval(-90)
        model.rebuildMessages()
    }

    private static func render<V: View>(_ view: V, name: String, width: CGFloat?, directory: URL) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        host.sizingOptions = [.intrinsicContentSize]
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: width ?? 10, height: 10),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        for _ in 0..<3 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            var size = host.fittingSize
            if let width { size.width = width }
            window.setContentSize(size)
            host.frame = NSRect(origin: .zero, size: size)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: directory.appendingPathComponent("\(name).png"))
        }
        print("\(name): \(Int(host.bounds.width))x\(Int(host.bounds.height))")
        window.orderOut(nil)
    }
}
