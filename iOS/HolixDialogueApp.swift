import SwiftUI

@main
struct HolixDialogueIOSApp: App {
    init() {
        // The CarPlay scene is named from Info.plist. Keep the class in the binary.
        _ = CarPlaySceneDelegate.self
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
