import SwiftUI

@main
struct MeiliStatusApp: App {
    @State private var model: AppModel
    @State private var updater: Updater

    init() {
        DebugModes.runIfRequested()
        _model = State(initialValue: AppModel())
        _updater = State(initialValue: Updater())
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environment(model)
                .environment(updater)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
                .environment(updater)
        }
    }
}

struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        // The menu bar label only reliably renders one Image plus Text, so glyph and gauge are one template image.
        HStack(spacing: 5) {
            Image(nsImage: GaugeStyle.menuBarImage(fraction: model.primaryMetric?.fraction, alert: model.menuBarIsAlert))
            if model.showPercentInMenuBar, let text = model.primaryMetric.map({ Formatting.percent($0.fraction) }) ?? model.trafficTrend?.label {
                // A gauge percentage, or for accounts with no limit, yesterday's searches against the 30-day average.
                Text(text)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
            }
        }
    }
}
