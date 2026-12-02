import Foundation

/// Yesterday's searches (the last complete UTC day) against the average of the 30 days before it.
/// Shown for accounts with no budget and no included amounts, where there's no limit to measure against.
struct TrafficTrend {
    let day: Date
    let searches: Double
    let average: Double
    /// Days with data behind the average (up to 30).
    let baselineDays: Int

    /// +0.42 for 42% above average.
    var change: Double { average > 0 ? searches / average - 1 : 0 }

    /// "↑42%", "↓18%", "±0%"
    var label: String {
        let percent = Int((change * 100).rounded())
        if percent == 0 { return "±0%" }
        return "\(percent > 0 ? "↑" : "↓")\(abs(percent))%"
    }

    /// Needs a week of history so a new project isn't compared against a day or two.
    static let minimumBaselineDays = 7

    /// The 31 UTC days ending yesterday, which is what `init?(usage:)` needs.
    static func window(now: Date = Date()) -> (from: String, to: String) {
        let today = Formatting.utc.startOfDay(for: now)
        let yesterday = Formatting.utc.date(byAdding: .day, value: -1, to: today)!
        let start = Formatting.utc.date(byAdding: .day, value: -30, to: yesterday)!
        return (Formatting.day.string(from: start), Formatting.day.string(from: yesterday))
    }

    init?(usage: ProjectUsage, now: Date = Date()) {
        let today = Formatting.utc.startOfDay(for: now)
        guard let yesterday = Formatting.utc.date(byAdding: .day, value: -1, to: today),
              let start = Formatting.utc.date(byAdding: .day, value: -30, to: yesterday) else { return nil }
        var latest: Double?
        var baseline: [Double] = []
        for entry in usage.days {
            guard let date = Formatting.day.date(from: entry.date), let value = entry.searches?.value else { continue }
            if date == yesterday { latest = value }
            else if date >= start && date < yesterday { baseline.append(value) }
        }
        guard let latest, baseline.count >= Self.minimumBaselineDays else { return nil }
        day = yesterday
        searches = latest
        average = baseline.reduce(0, +) / Double(baseline.count)
        baselineDays = baseline.count
        guard average > 0 else { return nil }
    }
}
