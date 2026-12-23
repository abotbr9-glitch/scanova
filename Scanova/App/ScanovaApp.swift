import SwiftUI

@main
struct ScanovaApp: App {
    @StateObject private var store = DocumentStore()
    @StateObject private var security = SecurityService()
    @StateObject private var subscriptions = SubscriptionService()
    @AppStorage("scanova.language") private var language = "ar"
    @AppStorage("scanova.appearance") private var appearance = "system"
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(security)
                .environmentObject(subscriptions)
                .environment(\.layoutDirection, language == "ar" ? .rightToLeft : .leftToRight)
                .environment(\.locale, Locale(identifier: language == "ar" ? "ar" : "en"))
                // Rebuild the whole hierarchy on language change: flipping
                // layoutDirection on live UIKit-backed views (Form/List)
                // mirrors their text horizontally.
                .id(language)
                .preferredColorScheme(appearance == "dark" ? .dark :
                                      appearance == "light" ? .light : nil)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { security.lockNow() }
                }
        }
    }
}
