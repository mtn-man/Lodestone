//
//  SettingsView.swift
//  Lodestone
//
//  A plain SwiftUI Form in the system appearance. This deliberately no
//  longer reproduces the old extension/popup.html dark theme: that palette
//  was a web popup's, hardcoded in hex, and it forced a dark window on a
//  machine in Light Mode and overrode the user's accent colour. Every
//  colour here is semantic, so the window follows the system.
//
//  The save flow is unchanged and is the reason this isn't a live-applying
//  settings pane: validate locally -> test connectivity against the daemon
//  -> persist only on success.
//

import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @State private var host: String = Preferences.transmissionHost
    @State private var username: String
    @State private var password: String
    @State private var saveStatus = TransientStatus()
    @State private var isChecking: Bool = false
    /// The web-portal URL for the currently persisted host, or nil if none
    /// is configured. Derived from the saved host rather than tracked as a
    /// second copy of it, so the link is shown exactly when it resolves.
    @State private var savedWebURL: URL? = Preferences.transmissionWebURL
    /// Result of "Check Connection", kept separate from `saveStatus`/
    /// `isChecking` above -- those describe the Save flow (which tests the
    /// form fields before persisting them), this describes a check against
    /// the config that's actually persisted and in use for magnet adds.
    /// Deliberately not run automatically on window appear: opening
    /// Settings is far more frequent than wanting to know the daemon's
    /// reachability, so an explicit button avoids a network round-trip on
    /// every open.
    @State private var isCheckingConnection = false
    @State private var connectionStatus = TransientStatus()
    /// Set only when notification feedback won't be visible. Notifications
    /// are the app's only output, so that state otherwise leaves a working
    /// app that appears to do nothing, with no hint as to why.
    @State private var notificationWarning: String?
    /// Mirrors `SMAppService.mainApp.status` rather than persisting a copy:
    /// the user can also change the login item in System Settings, so the
    /// system is the source of truth and this is re-read on appear.
    @State private var launchAtLogin = false
    /// Registered, but the user has to approve it in System Settings
    /// (Login Items) before it takes effect.
    @State private var loginItemNeedsApproval = false
    @State private var loginItemStatus = TransientStatus()
    /// Which app magnet: links open in. Read from Launch Services rather
    /// than remembered, for the same reason as the login item: the user or
    /// another app can change it at any time. Initialised synchronously so
    /// the button does not flicker between enabled and disabled on open.
    @State private var magnetHandler = MagnetDefaultHandler.current()
    @State private var isClaimingHandler = false
    @State private var handlerClaimStatus = TransientStatus()
    @AppStorage(Preferences.hideMenuBarIconKey) private var hideMenuBarIcon = false

    init() {
        // A failed keychain read must not present as "no credential set":
        // the fields would come up blank and the obvious reading is that
        // one was never configured, which sends the user to the wrong
        // problem.
        do {
            let stored = try KeychainStore.load() ?? ""
            let parts = Self.split(stored)
            _username = State(initialValue: parts.user)
            _password = State(initialValue: parts.password)
        } catch {
            _username = State(initialValue: "")
            _password = State(initialValue: "")
            _saveStatus = State(initialValue: TransientStatus(text: error.localizedDescription, isError: true))
        }
    }

    var body: some View {
        Form {
            // A permanent row, modelled on Transmission.app's own setting:
            // the button is the state. Enabled means magnet links go
            // elsewhere; disabled means Lodestone already has them. First,
            // because nothing else here matters while links go to another
            // app.
            Section {
                LabeledContent("Accept magnet links:") {
                    HStack(spacing: 8) {
                        if isClaimingHandler {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Button("Set Default Application", action: makeMagnetDefault)
                            .disabled(isClaimingHandler || magnetHandler == .lodestone)
                    }
                }
                if let text = handlerClaimStatus.text {
                    Text(text)
                        .font(.callout)
                        .foregroundStyle(Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section {
                TextField("Host", text: $host, prompt: Text("192.168.1.50:9091"))
                TextField("Username", text: $username, prompt: Text("optional"))
                SecureField("Password", text: $password, prompt: Text("optional"))

                HStack(spacing: 8) {
                    Spacer()
                    Button("Save", action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(isChecking || host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if isChecking {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Spacer()
                }

                if let text = saveStatus.text {
                    Text(text)
                        .font(.callout)
                        .foregroundStyle(saveStatus.isError ? Color.red : (isChecking ? Color.secondary : Color.green))
                        .fixedSize(horizontal: false, vertical: true)
                }

            } header: {
                Text("Transmission Server")
            } footer: {
                Text("Magnet links you click are sent here instead of opening in a local torrent app.")
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack(spacing: 8) {
                    Button("Check Connection", action: checkConnection)
                        .disabled(isCheckingConnection)
                    Spacer()
                    if isCheckingConnection {
                        ProgressView()
                            .controlSize(.small)
                    } else if let text = connectionStatus.text {
                        Text(text)
                            .font(.callout)
                            .foregroundStyle(connectionStatus.isError ? Color.red : Color.green)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: setLaunchAtLogin
                ))

                if loginItemNeedsApproval {
                    Label("Approve Lodestone in System Settings to finish enabling this.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Login Items Settings…") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }

                if let text = loginItemStatus.text {
                    Text(text)
                        .font(.callout)
                        .foregroundStyle(loginItemStatus.isError ? Color.red : Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } footer: {
                Text("Not required for magnet links to work -- macOS starts Lodestone on demand. Launching at login keeps the menu-bar icon present.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Hide menu bar icon", isOn: $hideMenuBarIcon)
            } footer: {
                Text("Launch Lodestone again from Finder or Spotlight to bring Settings back while the icon is hidden. Magnet links keep working either way.")
                    .foregroundStyle(.secondary)
            }

            // The link lives in a footer, not in the section's rows: a
            // grouped section draws a full-width grey box around its rows
            // that cannot be narrowed or hidden, but footers are drawn
            // without one. (Moving the link outside the Form instead breaks
            // the window's content-sizing.)
            if let savedWebURL {
                Section {
                } footer: {
                    HStack {
                        Spacer()
                        Link(destination: savedWebURL) {
                            Label("Open Transmission Web Portal", systemImage: "arrow.up.forward.app")
                        }
                        Spacer()
                    }
                }
            }

            if let notificationWarning {
                Section {
                    Label(notificationWarning, systemImage: "bell.slash")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Notification Settings…") {
                        NotificationFeedback.openNotificationSettings()
                    }
                }
            }
        }
        .formStyle(.grouped)
        // Width is pinned; height can only shrink: the default already shows
        // the whole typical layout, so a taller window would just be blank
        // space. idealHeight is what a fresh window opens at -- a grouped
        // Form is scroll-view backed and reports an ideal height shorter than
        // its content, so content-sizing alone opened it too short to show
        // the typical layout without scrolling.
        .frame(
            minWidth: SettingsLayout.width,
            idealWidth: SettingsLayout.width,
            maxWidth: SettingsLayout.width,
            minHeight: SettingsLayout.minHeight,
            idealHeight: SettingsLayout.defaultHeight,
            maxHeight: SettingsLayout.defaultHeight
        )
        // Captured once (the scene reuses one NSWindow), then raised on
        // every open -- onAppear fires each time, makeNSView does not.
        .background(WindowAccessor { window in
            SettingsWindowRaiser.window = window
            SettingsWindowRaiser.keepResizable(window)
            // On a cold start the window does not exist yet when onAppear's
            // reset below runs (it is a no-op), so the first open is sized
            // here.
            SettingsWindowRaiser.resetSize()
            SettingsWindowRaiser.raise()
        })
        .onAppear {
            // The window is not attached yet at onAppear time. The size
            // reset lives here, not in raise(): raise() also runs when the
            // app is launched again while Settings is already open, and
            // that must not undo a resize the user is in the middle of.
            DispatchQueue.main.async {
                SettingsWindowRaiser.resetSize()
                SettingsWindowRaiser.raise()
            }
        }
        .task {
            notificationWarning = await NotificationFeedback.unavailableReason()
        }
        .onAppear(perform: refreshLoginItem)
        // onAppear covers a fresh open; becoming active covers the rest: a
        // re-launch while the window is already open (raise() activates the
        // app, but the view does not appear again), and coming back from
        // another app that may just have taken the scheme.
        .onAppear(perform: refreshMagnetHandler)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshMagnetHandler()
        }
    }

    private func refreshMagnetHandler() {
        magnetHandler = MagnetDefaultHandler.current()
    }

    private func makeMagnetDefault() {
        isClaimingHandler = true
        Task {
            defer { isClaimingHandler = false }
            do {
                try await MagnetDefaultHandler.makeLodestoneDefault()
            } catch {
                handlerClaimStatus.show(error.localizedDescription, isError: true)
                refreshMagnetHandler()
                return
            }
            refreshMagnetHandler()
            // Success needs no message: the button greys out. A call that
            // returns without error but leaves another app in place would
            // otherwise look like a button that did nothing.
            if case .other(let appName) = magnetHandler {
                handlerClaimStatus.show("macOS kept \(appName) as the handler.", isError: true)
            }
        }
    }

    private func refreshLoginItem() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled || status == .requiresApproval
        loginItemNeedsApproval = status == .requiresApproval
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginItemStatus.show(error.localizedDescription, isError: true)
        }
        refreshLoginItem()
    }

    /// The credential is stored as the single "user:pass" string that basic
    /// auth wants, but presented as two fields because that is what a macOS
    /// credential form looks like -- and because a password belongs in a
    /// SecureField, not in plain text on screen. Splitting on the first
    /// colon only keeps a colon-bearing password intact.
    private static func split(_ auth: String) -> (user: String, password: String) {
        guard let separator = auth.firstIndex(of: ":") else { return (auth, "") }
        return (String(auth[..<separator]), String(auth[auth.index(after: separator)...]))
    }

    private var combinedAuth: String {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if user.isEmpty && password.isEmpty { return "" }
        return "\(user):\(password)"
    }

    private func save() {
        let auth = combinedAuth
        let config: TransmissionConfig
        do {
            config = try TransmissionConfig(host: host, auth: auth)
        } catch {
            saveStatus.show(error.localizedDescription, isError: true)
            return
        }

        saveStatus.showInProgress("Checking connection…")
        isChecking = true

        // This Task mutates @State directly, which is only safe because the
        // project sets SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor: the closure
        // inherits main-actor isolation. Dropping that build setting would
        // make every assignment here a main-thread violation, so it is not a
        // tidy-up candidate.
        Task {
            defer { isChecking = false }

            do {
                try await TransmissionClient.shared.testConnection(config: config)
            } catch {
                saveStatus.show(error.localizedDescription, isError: true)
                return
            }

            // The credential is persisted before the host, so a keychain
            // failure leaves the saved configuration as it was rather than
            // stranding a new host next to a stale credential.
            do {
                try KeychainStore.save(auth)
            } catch {
                saveStatus.show("Connected, but \(error.localizedDescription)", isError: true)
                return
            }

            Preferences.transmissionHost = config.host
            savedWebURL = config.webURL
            saveStatus.show("Saved.", isError: false)
        }
    }

    /// Tests the persisted config -- Preferences.transmissionHost plus the
    /// saved Keychain credential -- not the (possibly unsaved) form fields
    /// above, which is what "Save" tests instead.
    private func checkConnection() {
        isCheckingConnection = true

        Task {
            defer { isCheckingConnection = false }

            let host = Preferences.transmissionHost
            guard !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                connectionStatus.show("No server configured", isError: true)
                return
            }

            let auth: String
            do {
                auth = try KeychainStore.load() ?? ""
            } catch {
                connectionStatus.show(error.localizedDescription, isError: true)
                return
            }

            let config: TransmissionConfig
            do {
                config = try TransmissionConfig(host: host, auth: auth)
            } catch {
                connectionStatus.show(error.localizedDescription, isError: true)
                return
            }

            do {
                try await TransmissionClient.shared.testConnection(config: config)
                connectionStatus.show("Connected", isError: false)
            } catch {
                connectionStatus.show(error.localizedDescription, isError: true)
            }
        }
    }
}

/// Brings the Settings window forward and makes it the active, key window.
///
/// An accessory app is not activated on its own behalf. Measured on a user
/// launch: with Ghostty frontmost, NSApp.activate() leaves the app inactive
/// (isActive = false, window not key, title bar grey) even once the app has
/// become the frontmost one, so the window sat in front but needed a click
/// before it took input -- and from the Settings scene's built-in
/// Command-comma it is not granted activation at all. The deprecated
/// activate(ignoringOtherApps:) is the call that works for this app, with no
/// Dock icon and no activation-policy switch, so it is used deliberately
/// despite the deprecation warning. orderFrontRegardless raises the window
/// without needing a grant, and makeKey then lets it take input.
///
/// raise() is only reached for Settings opens the user asked for: a launch
/// for a magnet: link or a login item never opens the window (see
/// AppDelegate.shouldShowSettingsOnLaunch), so this never steals focus from
/// the browser that was clicked in.
enum SettingsWindowRaiser {
    static weak var window: NSWindow?

    static func raise() {
        NSApp.activate(ignoringOtherApps: true)
        window?.orderFrontRegardless()
        window?.makeKey()
    }

    /// SwiftUI creates the Settings window without .resizable and puts the
    /// flag back to that state when it lays out, so setting it once does not
    /// stick (measured: set, then cleared again within a second). Observing
    /// the style mask and re-adding the flag is what keeps the window
    /// resizable. The size limits SwiftUI derives from the content frame are
    /// already right (width pinned, height 360 to 640), so only the flag is
    /// ours.
    private static var styleMaskObservation: NSKeyValueObservation?

    static func keepResizable(_ window: NSWindow) {
        func ensureResizable() {
            if !window.styleMask.contains(.resizable) {
                window.styleMask.insert(.resizable)
            }
        }
        ensureResizable()
        styleMaskObservation = window.observe(\.styleMask, options: [.new]) { _, _ in
            ensureResizable()
        }
    }

    /// Puts the window back to its default size. The scene reuses one
    /// NSWindow across close and reopen, so a size the user dragged to would
    /// otherwise stick for the rest of the session.
    static func resetSize() {
        window?.setContentSize(NSSize(width: SettingsLayout.width, height: SettingsLayout.defaultHeight))
    }
}

/// Window geometry for the Settings window. One place, because the SwiftUI
/// frame and the per-open reset in SettingsWindowRaiser must agree.
enum SettingsLayout {
    static let width: CGFloat = 420
    static let minHeight: CGFloat = 360
    /// Tall enough to show the typical state (host saved, no warnings)
    /// without scrolling: the form's content measured 582 pt against 608 pt
    /// of room at this height. Re-measure if rows are added. It is also the
    /// maximum, since a taller window only adds blank space -- which means
    /// the rarer notification and login-item warning rows (about +100 pt
    /// each) scroll and cannot be made to fit by resizing. The 582 pt
    /// predates the permanent "Accept magnet links:" row at the top, which
    /// takes most of the 26 pt that was left -- re-measure.
    static let defaultHeight: CGFloat = 640
}

/// Reads and sets the system-wide magnet: handler. Lodestone never calls
/// makeLodestoneDefault() on its own: it once re-claimed the scheme on every
/// launch, which silently overrode a handler the user may have picked on
/// purpose -- and protected less than it seemed to, since a magnet click
/// routed to another app never launches Lodestone at all.
private enum MagnetDefaultHandler {
    /// A real magnet link rather than a bare "magnet:", so the lookup is the
    /// one a click makes. (Both resolve to the same app; checked against
    /// Launch Services with Transmission.app installed alongside.)
    private static let probeURL = URL(string: "magnet:?xt=urn:btih:0000000000000000000000000000000000000000")!

    static func current() -> MagnetHandlerStatus {
        let handlerURL = NSWorkspace.shared.urlForApplication(toOpen: probeURL)
        return MagnetHandlerStatus(
            handlerURL: handlerURL,
            handlerBundleID: handlerURL.flatMap { Bundle(url: $0)?.bundleIdentifier },
            ownBundleID: Bundle.main.bundleIdentifier)
    }

    // Other installed apps (e.g. Transmission.app itself) can also register
    // CFBundleURLSchemes for magnet:, and macOS silently picks one as
    // default with no chooser UI for custom schemes (unlike browsers/mail,
    // which get a System Settings picker). This is the only way to change
    // it, so the Settings button is the user's way to choose Lodestone.
    //
    // NSWorkspace replaces LSSetDefaultHandlerForURLScheme, deprecated since
    // macOS 12. It identifies the app by bundle URL rather than bundle ID,
    // and reports failure by throwing rather than by an OSStatus -- the
    // failure worth recognizing is still the sandbox one (formerly -54 /
    // permErr), since no entitlement permits a sandboxed app to mutate the
    // system-wide default-handler database (see README). This is why
    // ENABLE_APP_SANDBOX = NO in the target's build settings is deliberate,
    // not an oversight -- re-enabling it breaks this call.
    static func makeLodestoneDefault() async throws {
        try await NSWorkspace.shared.setDefaultApplication(
            at: Bundle.main.bundleURL, toOpenURLsWithScheme: "magnet")
    }
}

/// Runs a closure with the NSWindow hosting this view, once it exists.
/// SwiftUI offers no first-class way to reach it. Note makeNSView runs only
/// when the representable is first created, not on every reopen.
private struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window { onWindow(window) }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// A status message that clears itself a few seconds after being shown,
/// guarded by a token so a slower, earlier `show` can't clear a status a
/// later one just set. Backs both the Save flow's result and the "Check
/// Connection" result in `SettingsView` -- previously two hand-rolled copies
/// of this same pattern.
@Observable
private final class TransientStatus {
    private(set) var text: String?
    private(set) var isError: Bool
    private var token = UUID()

    init(text: String? = nil, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }

    /// Shows a terminal result (a success message or an error) and clears
    /// it after a few seconds.
    func show(_ text: String, isError: Bool) {
        let token = UUID()
        self.token = token
        self.text = text
        self.isError = isError

        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if self?.token == token { self?.text = nil }
        }
    }

    /// Shows a non-terminal message (e.g. "Checking connection…") that
    /// stays until superseded by a `show`. Still bumps the token, so a
    /// clear timer from an earlier `show` can't wipe this out.
    func showInProgress(_ text: String) {
        token = UUID()
        self.text = text
        isError = false
    }
}
