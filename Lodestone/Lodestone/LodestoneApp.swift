//
//  LodestoneApp.swift
//  Lodestone
//

import SwiftUI

@main
struct LodestoneApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    @AppStorage(Preferences.hideMenuBarIconKey) private var hideMenuBarIcon = false

    var body: some Scene {
        // The setter matters: the user can also Command-drag the icon out
        // of the menu bar, which arrives here as isInserted = false and
        // should persist as "hidden" just like the Settings toggle.
        MenuBarExtra(isInserted: Binding(
            get: { !hideMenuBarIcon },
            set: { hideMenuBarIcon = !$0 }
        )) {
            MenuBarMenuView()
        } label: {
            MenuBarLabel()
        }

        // A Settings scene rather than a hand-rolled NSWindowController.
        // The old README rationale ("Settings scenes are fragile in
        // MenuBarExtra-only apps, needing decoy windows and timing hacks")
        // described the situation before macOS 14, which added SettingsLink
        // for exactly this case. The scene also supplies the standard
        // window title and frame autosave, which the controller never had.
        Settings {
            SettingsView()
        }
        // .contentSize takes the window's minimum AND maximum from the
        // content. SettingsView pins the width and lets the height shrink
        // from its default to a floor, so the window is resizable vertically
        // only, and only smaller. (.contentMinSize looks equivalent but sets
        // no maximum: the window could be dragged wider, and a fresh one
        // opened at SwiftUI's 900x450 Settings default.) SwiftUI never marks
        // a Settings window resizable itself; SettingsWindowRaiser.
        // keepResizable adds the flag. A window the user shrank is put back
        // to the default size on every open (SettingsWindowRaiser.resetSize).
        .windowResizability(.contentSize)
    }
}

/// The menu-bar icon, and the listener for "show Settings" requests from
/// AppDelegate (a re-launch of the already-running app). The label is used
/// because it lives as long as the icon does, whereas the menu content is
/// not necessarily built while the menu is closed -- and openSettings is
/// only available from inside a view.
private struct MenuBarLabel: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Label("Lodestone", systemImage: "link.circle")
            .onReceive(NotificationCenter.default.publisher(for: .lodestoneShowSettings)) { _ in
                openSettings()
                // openSettings opens a closed window, but does nothing for
                // one that is already open behind other windows, and
                // SettingsView's onAppear does not fire again in that case.
                SettingsWindowRaiser.raise()
            }
    }
}
