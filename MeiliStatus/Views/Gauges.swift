import SwiftUI
import AppKit

enum GaugeStyle {
    /// Green below 60%, orange to 90%, red above.
    static func color(for fraction: Double) -> Color {
        switch fraction {
        case ..<0.6: return .green
        case ..<0.9: return .orange
        default: return .red
        }
    }

    /// Meilisearch-ish pink, used when there's no gauge to colour by.
    static let brand = Color(red: 1.0, green: 0.36, blue: 0.67)

    /// Template image for the menu bar: a glyph of three slanted bars (or a warning sign), then an optional
    /// rounded gauge track. Drawn into a 2x bitmap; only alpha matters in a template image.
    static func menuBarImage(fraction: Double?, alert: Bool) -> NSImage {
        let scale: CGFloat = 2
        let glyphWidth: CGFloat = 17
        let showBar = fraction != nil
        let bar = CGRect(x: glyphWidth + 2, y: 4, width: 30, height: 8)
        let size = CGSize(width: showBar ? bar.maxX : glyphWidth, height: 16)

        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!
        }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(gray: 0, alpha: 1))

        if alert, let symbol = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular)) {
            let box = CGRect(x: 0, y: 1, width: 16, height: 14)
            let factor = min(box.width / symbol.size.width, box.height / symbol.size.height)
            let fitted = CGSize(width: symbol.size.width * factor, height: symbol.size.height * factor)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            symbol.draw(in: CGRect(x: box.midX - fitted.width / 2, y: box.midY - fitted.height / 2, width: fitted.width, height: fitted.height))
            NSGraphicsContext.restoreGraphicsState()
        } else {
            // Three parallelograms leaning right, evoking a search engine's speed lines.
            for index in 0..<3 {
                let x = 1 + CGFloat(index) * 5
                let path = CGMutablePath()
                path.move(to: CGPoint(x: x, y: 2))
                path.addLine(to: CGPoint(x: x + 3, y: 2))
                path.addLine(to: CGPoint(x: x + 6.5, y: 14))
                path.addLine(to: CGPoint(x: x + 3.5, y: 14))
                path.closeSubpath()
                context.addPath(path)
            }
            context.fillPath()
        }

        if let fraction {
            context.setFillColor(CGColor(gray: 0, alpha: 0.3))
            context.addPath(CGPath(roundedRect: bar, cornerWidth: 4, cornerHeight: 4, transform: nil))
            context.fillPath()
            let clamped = max(0, min(1, fraction))
            if clamped > 0 {
                let inset = bar.insetBy(dx: 1.5, dy: 1.5)
                let fill = CGRect(x: inset.minX, y: inset.minY, width: max(inset.height, inset.width * clamped), height: inset.height)
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.addPath(CGPath(roundedRect: fill, cornerWidth: inset.height / 2, cornerHeight: inset.height / 2, transform: nil))
                context.fillPath()
            }
        }

        guard let cgImage = context.makeImage() else { return NSImage(size: size) }
        let image = NSImage(cgImage: cgImage, size: size)
        image.isTemplate = true
        return image
    }
}

/// Big number, caption, and a bar with an optional pace tick.
struct HeroGauge: View {
    let metric: GaugeMetric
    let accent: Color
    var marker: Double? = nil
    var footnote: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Formatting.percent(metric.fraction))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                VStack(alignment: .leading, spacing: 1) {
                    Text(metric.caption)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(CardTheme.emphasis)
                    Text("\(metric.usedLabel) \(metric.limitLabel)")
                        .font(.system(size: 11))
                        .foregroundStyle(CardTheme.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            CardBar(fraction: metric.fraction, color: accent, height: 10, marker: marker)
                .help(marker == nil ? "" : "The tick marks how far through the month we are.")
            if let footnote {
                Text(footnote)
                    .font(.system(size: 11))
                    .foregroundStyle(CardTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .cardPanel(cornerRadius: 16, padding: 16)
    }
}

struct StatTile: View {
    let title: String
    let value: String
    let detail: String
    var bar: (fraction: Double, color: Color)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CardLabel(title, size: 9).lineLimit(1)
            Text(value)
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(CardTheme.label)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            if let bar {
                CardBar(fraction: bar.fraction, color: bar.color, height: 3).padding(.top, 3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardPanel(cornerRadius: 12, padding: 11)
    }
}

/// Label, value, and a thin bar showing its share of the whole.
struct ShareRow: View {
    let title: String
    let value: String
    var detail: String? = nil
    let fraction: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer()
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(CardTheme.label).monospacedDigit()
                }
                Text(value)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .frame(minWidth: 52, alignment: .trailing)
            }
            CardBar(fraction: fraction, color: color, height: 5)
        }
    }
}

/// One bar per day of the month; days still to come are empty slots. Hovering a day shows its exact value.
struct DailyChart: View {
    let values: [Double?]
    let daysInMonth: Int
    let accent: Color
    let label: String
    /// First day of the month (UTC), for naming the hovered day.
    var monthStart: Date? = nil
    /// What the values count, e.g. "searches".
    var unit: String = "searches"
    /// A dashed line at this value, e.g. the plan's included searches spread evenly over the month.
    var reference: Double? = nil
    /// What the dashed line is, for its legend and the hover text.
    var referenceLabel = "limit pace"
    /// The "your time" note. Off for exported images, whose viewers may be in another time zone.
    var showsLocalNote = true
    /// Snapshots only: draw as if this day were hovered.
    var previewHover: Int? = nil

    @State private var hoverIndex: Int?
    private var hovered: Int? { hoverIndex ?? previewHover }
    @State private var width: CGFloat = 0

    private static let gap: CGFloat = 2

    /// The dashed line, when it fits: one far above every bar would squash them flat, so it's left off
    /// (callers say what it was elsewhere, as the traffic trend line does).
    private var drawnReference: Double? {
        guard let reference, reference > 0 else { return nil }
        let peak = values.compactMap { $0 }.max() ?? 0
        return peak > 0 && reference > peak * 2 ? nil : reference
    }
    private var slots: Int { max(daysInMonth, values.count) }

    private func slot(at x: CGFloat) -> Int? {
        guard width > 0, slots > 0 else { return nil }
        let index = Int(x / (width / CGFloat(slots)))
        return (0..<slots).contains(index) ? index : nil
    }

    var body: some View {
        let known = values.compactMap { $0 }
        let peak = values.enumerated().compactMap { index, value in value.map { (index, $0) } }.max { $0.1 < $1.1 }
        VStack(alignment: .leading, spacing: 6) {
            Canvas { context, size in
                let gap = Self.gap
                let barWidth = max(1, (size.width - gap * CGFloat(slots - 1)) / CGFloat(slots))
                // Leave headroom so the reference line and its label stay inside the chart.
                let top = max(known.max() ?? 0, (drawnReference ?? 0) * 1.15, 1)
                for slot in 0..<slots {
                    let x = CGFloat(slot) * (barWidth + gap)
                    let isHovered = slot == hovered
                    if isHovered {
                        context.fill(Path(roundedRect: CGRect(x: x - 1, y: 0, width: barWidth + 2, height: size.height), cornerRadius: 2),
                                     with: .color(.white.opacity(0.08)))
                    }
                    if slot < values.count, let value = values[slot] {
                        let height = value > 0 ? max(2, size.height * CGFloat(value / top)) : 1
                        let opacity = hovered == nil ? 0.85 : (isHovered ? 1 : 0.45)
                        context.fill(Path(roundedRect: CGRect(x: x, y: size.height - height, width: barWidth, height: height), cornerRadius: min(2, barWidth / 2)),
                                     with: .color(accent.opacity(opacity)))
                    } else {
                        context.fill(Path(roundedRect: CGRect(x: x, y: size.height - 2, width: barWidth, height: 2), cornerRadius: 1),
                                     with: .color(.white.opacity(isHovered ? 0.25 : 0.1)))
                    }
                }
                if let reference = drawnReference {
                    let y = (size.height - size.height * CGFloat(reference / top)).rounded() + 0.5
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(line, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .frame(height: 48)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hoverIndex = slot(at: point.x)
                case .ended: hoverIndex = nil
                }
            }
            .accessibilityElement()
            .accessibilityLabel(label)

            HStack {
                if let hovered {
                    Text(dayName(hovered)).foregroundStyle(CardTheme.emphasis)
                    Spacer()
                    Text(hoverValue(hovered)).foregroundStyle(CardTheme.emphasis).monospacedDigit()
                } else {
                    Text(label)
                    Spacer()
                    if let peak, peak.1 > 0 {
                        Text("peak \(Formatting.count(peak.1)) on day \(peak.0 + 1)")
                    }
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(CardTheme.tertiary)

            // Legend for the dashed line, and which local hours each UTC bar covers.
            // Only a line that's actually drawn gets a legend.
            let legend = hovered == nil ? drawnReference : nil
            if legend != nil || localNote != nil {
                HStack(spacing: 6) {
                    if let legend {
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: 0.5))
                            path.addLine(to: CGPoint(x: 14, y: 0.5))
                        }
                        .stroke(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(width: 14, height: 1)
                        Text("\(Formatting.count(legend))/day \(referenceLabel)")
                    }
                    Spacer(minLength: 8)
                    if let note = localNote { Text(note) }
                }
                .font(.system(size: 10))
                .foregroundStyle(CardTheme.tertiary)
                .lineLimit(1)
            }
        }
    }

    private var localNote: String? {
        guard showsLocalNote, monthStart != nil else { return nil }
        let offset = TimeZone.current.secondsFromGMT()
        if let hovered, let range = localRange(hovered) {
            return "Your time: \(range)"
        }
        guard offset != 0, let start = monthStart else { return nil }
        let time = localTime(start, withDate: false)
        return "UTC days: \(time)–\(time) your time"
    }

    /// "5 PM Nov 30 – 5 PM Dec 1" for the UTC day at `index`, in the Mac's time zone.
    private func localRange(_ index: Int) -> String? {
        guard let monthStart, let start = Formatting.utc.date(byAdding: .day, value: index, to: monthStart),
              let end = Formatting.utc.date(byAdding: .day, value: 1, to: start) else { return nil }
        return "\(localTime(start, withDate: true)) – \(localTime(end, withDate: true))"
    }

    private func localTime(_ date: Date, withDate: Bool) -> String {
        var style = Date.FormatStyle.dateTime.hour(.defaultDigits(amPM: .abbreviated))
        if TimeZone.current.secondsFromGMT(for: date) % 3600 != 0 { style = style.minute() }
        if withDate { style = style.month(.abbreviated).day() }
        style.timeZone = .current
        return date.formatted(style)
    }

    private func dayName(_ index: Int) -> String {
        guard let monthStart, let date = Formatting.utc.date(byAdding: .day, value: index, to: monthStart) else { return "Day \(index + 1)" }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        style.timeZone = Formatting.utc.timeZone
        return date.formatted(style) + " (UTC)"
    }

    private func hoverValue(_ index: Int) -> String {
        guard index < values.count, let value = values[index] else { return "no data yet" }
        var text = "\(Int(value.rounded()).formatted()) \(unit)"
        if let reference, reference > 0 { text += " · \(Formatting.percent(value / reference)) of \(referenceLabel)" }
        return text
    }
}
