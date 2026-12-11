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

        // The borderless, launch-suppressed window this needs only exists from macOS 15.
        if #available(macOS 15.0, *) {
            Window("Meili Status", id: MenuPopup.windowID) {
                MenuPopup()
                    .environment(model)
                    .environment(updater)
            }
            .windowStyle(.plain)
            .windowResizability(.contentSize)
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            // Top centre of the display, just under the menu bar: where the dropdown would hang beside a notch.
            .defaultWindowPlacement { content, context in
                let size = content.sizeThatFits(.unspecified)
                let visible = context.defaultDisplay.visibleRect
                return WindowPlacement(CGPoint(x: visible.midX - size.width / 2, y: visible.minY + 6))
            }
        }
    }
}

struct MenuBarLabel: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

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
        // meilistatus://open, which Notchbar opens when its row is clicked. See MenuPopup.
        .onOpenURL { url in
            guard url.host() == "open" else { return }
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: MenuPopup.windowID)
        }
    }
}
