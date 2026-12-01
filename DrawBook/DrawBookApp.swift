import SwiftUI

@main
struct DrawBookApp: App {
    @StateObject private var store = NotebookStore()
    @StateObject private var aiSettings = AISettings()
    @AppStorage(AppearanceMode.preferenceKey) private var appearance: AppearanceMode = .system

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(store)
                .environmentObject(aiSettings)
                .tint(Theme.accent)
                .onAppear { appearance.apply() }
                .onChange(of: appearance) { _, mode in mode.apply() }
        }
    }
}
