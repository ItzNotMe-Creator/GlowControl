import SwiftUI

@main
struct GlowControlApp: App {
    var body: some Scene {
        WindowGroup {
            LocalControlView()
                .preferredColorScheme(.dark)
        }
    }
}
