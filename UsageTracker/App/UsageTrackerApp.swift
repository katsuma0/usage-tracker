import SwiftUI

@main
struct UsageTrackerApp: App {
    @StateObject private var store = UsageStore()

    var body: some Scene {
        MenuBarExtra {
            DashboardView()
                .environmentObject(store)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.menuIcon)
                Text(store.menuTitle)
            }
        }
        .menuBarExtraStyle(.window)
    }
}
