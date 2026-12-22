//
//  AppDelegate.swift
//  Lodestone
//
//  Receives magnet: opens handed off by Launch Services. application(_:open:)
//  is the reliable path for a MenuBarExtra-only app (no WindowGroup) --
//  SwiftUI's .onOpenURL is documented-unreliable in that configuration, and
//  registering an NSAppleEventManager handler for kAEGetURL directly would
//  suppress this delegate method from firing at all, so this is the only
//  URL-receiving hook in the app.
//

import Cocoa

extension Notification.Name {
    /// Asks the SwiftUI side to open and focus the Settings window.
    static let lodestoneShowSettings = Notification.Name("LodestoneShowSettings")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NotificationFeedback.start()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if shouldShowSettingsOnLaunch(notification) {
            // One run-loop turn, so the MenuBarExtra label that acts on this
            // has had the chance to subscribe.
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .lodestoneShowSettings, object: nil)
            }
        }
    }

    // A launch the user made themselves opens Settings, the same as
    // launching the app again while it runs (see
    // applicationShouldHandleReopen). That is also what puts Settings'
    // "Accept magnet links: Set Default Application" button in front of the
    // user right after install, should another app hold magnet:. Two kinds
    // of launch are not that and must stay quiet:
    //  - Launched to handle a magnet: link. The window would take focus from
    //    the browser the user just clicked in, and the add's notification is
    //    the only feedback they are waiting for.
    //  - Launched as a login item. Launch at login keeps the menu-bar icon
    //    present; a window at every login would defeat the point of it.
    private func shouldShowSettingsOnLaunch(_ notification: Notification) -> Bool {
        let isDefaultLaunch = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool
        let event = NSAppleEventManager.shared().currentAppleEvent
        let launchedAsLoginItem = event?
            .paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?
            .enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        return isDefaultLaunch != false && !launchedAsLoginItem
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // Launching the app again while it is already running (Finder, Spotlight,
    // Launchpad, `open -a`) is delivered here as a reopen event rather than
    // starting a second copy. Treat it as "show me the settings" -- with no
    // Dock icon, and a menu-bar icon macOS may hide when the bar is crowded,
    // this is the one reliable way back in. Magnet clicks arrive through
    // application(_:open:) instead, so they do not pop the window. A first
    // launch sends no reopen; that case is handled in
    // applicationDidFinishLaunching.
    //
    // openSettings is a SwiftUI environment action, so the delegate only
    // posts a request; the MenuBarExtra label in LodestoneApp acts on it.
    // Returning false suppresses AppKit's default reopen handling, which
    // would look for a main window this app does not have.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NotificationCenter.default.post(name: .lodestoneShowSettings, object: nil)
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleMagnetURL(url)
        }
    }

    private func handleMagnetURL(_ url: URL) {
        Task {
            guard let info = try? MagnetParser.parse(url.absoluteString) else {
                await NotificationFeedback.post(success: false, message: "Not a valid magnet link")
                return
            }
            let config: TransmissionConfig
            do {
                config = try TransmissionConfig(
                    host: Preferences.transmissionHost, auth: KeychainStore.load() ?? "")
            } catch {
                await NotificationFeedback.post(success: false, message: error.localizedDescription)
                return
            }
            do {
                try await TransmissionClient.shared.addMagnet(uri: info.uri, config: config)
                await NotificationFeedback.post(success: true, message: "")
            } catch {
                await NotificationFeedback.post(success: false, message: error.localizedDescription)
            }
        }
    }
}
