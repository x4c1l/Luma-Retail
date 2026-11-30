import SwiftUI

@main
struct LumaRetailApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

/// Switches between the D01 welcome placeholder and the tab shell.
/// Onboarding persistence arrives in LR-1.4.
struct RootView: View {
    @State private var hasStarted = false

    var body: some View {
        if hasStarted {
            RootTabView()
        } else {
            WelcomeView(onStart: { hasStarted = true })
        }
    }
}
