import SwiftUI

@main
struct MeiliStatusApp: App {
    @State private var model = AppModel()

    init() {
        DebugModes.runIfRequested()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environment(model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        // The menu bar label only reliably renders one Image plus Text, so glyph and gauge are one template image.
        HStack(spacing: 5) {
            Image(nsImage: GaugeStyle.menuBarImage(fraction: model.primaryMetric?.fraction, alert: model.menuBarIsAlert))
            if let metric = model.primaryMetric, model.showPercentInMenuBar {
                Text(Formatting.percent(metric.fraction))
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
            }
        }
    }
}
