import SwiftUI

@main
struct MixerBarApp: App {
    @StateObject private var model = MixerModel()

    var body: some Scene {
        MenuBarExtra {
            MixerView(model: model)
        } label: {
            Image(systemName: "slider.vertical.3")
                .accessibilityLabel("MixerBar")
        }
        .menuBarExtraStyle(.window)
    }
}
