import Foundation

enum Formatting {
    static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static let isoNoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// UTC calendar, which the Management API uses for usage and cost days.
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.calendar = utc
        f.timeZone = utc.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func parseISO(_ string: String?) -> Date? {
        guard let string else { return nil }
        return iso.date(from: string) ?? isoNoFraction.date(from: string) ?? day.date(from: string)
    }

    static func relativeString(_ date: Date) -> String {
        if abs(date.timeIntervalSinceNow) < 60 { return "just now" }
        return relative.localizedString(for: date, relativeTo: Date())
    }

    static func currency(_ value: Double, code: String = "USD") -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = code.uppercased()
        f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: value)) ?? String(format: "$%.2f", value)
    }

    /// Compact count: 1,234 → "1.2K", 178,000 → "178K".
    static func count(_ value: Double) -> String {
        value < 1_000 ? String(Int(value.rounded())) : value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }

    static func bytes(_ value: Double) -> String {
        // Decimal units (1 GB = 1,000 MB), matching how Meilisearch bills bandwidth and how Finder shows sizes.
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .decimal)
    }

    static func percent(_ fraction: Double) -> String {
        let value = fraction * 100
        if value > 0 && value < 1 { return "<1%" }
        return "\(Int(value.rounded()))%"
    }

    static func shortDate(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// Month name of a UTC date ("November"), so the 1st at 00:00 UTC isn't read as the previous month locally.
    static func monthName(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.month(.wide)
        style.timeZone = utc.timeZone
        return date.formatted(style)
    }

    /// Calendar month in UTC containing `date`: the window the Management API defaults to.
    static func billingMonth(containing date: Date = Date()) -> (start: Date, end: Date) {
        let start = utc.date(from: utc.dateComponents([.year, .month], from: date))!
        let end = utc.date(byAdding: .month, value: 1, to: start)!
        return (start, end)
    }

    /// Billed quantity of a cost line, e.g. "93.3K searches"; nil for the flat monthly fee.
    static func quantity(_ item: ProjectCost.Item) -> String? {
        guard let quantity = item.quantity?.value else { return nil }
        // Bandwidth is billed in MB; show it the way the Bandwidth tile does.
        switch item.unit?.lowercased() {
        case "mb": return bytes(quantity * 1_000_000)
        case "gb": return bytes(quantity * 1_000_000_000)
        default: break
        }
        let unit: String
        switch item.unit {
        case "hour": unit = "hr"
        case "search": unit = "searches"
        case "document-month": unit = "doc-mo"
        case "token": unit = "tokens"
        case "month": return nil
        case let other?: unit = other
        case nil: unit = ""
        }
        return "\(count(quantity)) \(unit)".trimmingCharacters(in: .whitespaces)
    }

    /// "4 days", "1 day", "5 hr", "40 min".
    static func countdown(to date: Date, from now: Date = Date()) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(now)))
        let days = seconds / 86_400, hours = (seconds % 86_400) / 3_600, minutes = (seconds % 3_600) / 60
        if days > 0 { return "\(days) day\(days == 1 ? "" : "s")" }
        if hours > 0 { return "\(hours) hr" }
        return "\(max(1, minutes)) min"
    }
}
