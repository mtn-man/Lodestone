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
            // Everything that needs attention, gathered at the very top and
            // shown only when something is wrong. The window is fitted to
            // the normal working state, so a row anywhere lower would open
            // out of view, with no scroll bar shown until the user scrolls.
            // Errors come first, as the result of something just clicked;
            // they push the form down when they appear, which is accepted
            // as the price of being seen at once. Save and Check
            // Connection report inline on their own rows instead.
            if hasAttentionItems {
                Section {
                    if let text = handlerClaimStatus.text {
                        errorText(text)
                    }
                    if let text = loginItemStatus.text {
                        errorText(text)
                    }
                    if let notificationWarning {
                        Label(notificationWarning, systemImage: "bell.slash")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Notification Settings…") {
                            NotificationFeedback.openNotificationSettings()
                        }
                    }
                    if loginItemNeedsApproval {
                        Label("Approve Lodestone in System Settings to finish enabling Launch at login.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Login Items Settings…") {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    }
                }
            }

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
            }

            Section {
                TextField("Host", text: $host, prompt: Text("192.168.1.50:9091"))
                TextField("Username", text: $username, prompt: Text("optional"))
                SecureField("Password", text: $password, prompt: Text("optional"))

                // Check Connection tests the config already saved; Save tests
                // the fields above before persisting them. Check comes first
                // because it is usually the first thing done here, and Save
                // last as the form's closing action. Each reports on its own
                // row, at the far right, so a result never adds or removes a
                // row and the form does not jump.
                HStack(spacing: 8) {
                    Button("Check Connection", action: checkConnection)
                        .disabled(isCheckingConnection)
                    Spacer()
                    if isCheckingConnection {
                        ProgressView()
                            .controlSize(.small)
                    } else if let text = connectionStatus.text {
                        statusText(text, color: connectionStatus.isError ? .red : .green)
                    }
                }

                HStack(spacing: 8) {
                    Button("Save", action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(isChecking || host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Spacer()
                    if isChecking {
                        ProgressView()
                            .controlSize(.small)
                    }
                    if let text = saveStatus.text {
                        statusText(text, color: saveStatus.isError ? .red : (isChecking ? .secondary : .green))
                    }
                }
            } header: {
                Text("Transmission Server")
            } footer: {
                // The link lives in a footer, not in the section's rows: a
                // grouped section draws a full-width grey box around its
                // rows that cannot be narrowed or hidden, but footers are
                // drawn without one. (Moving the link outside the Form
                // instead breaks the window's content-sizing.) Here it also
                // sits under the server it opens, with no section of its own.
                if let savedWebURL {
                    HStack {
                        Spacer()
                        Link(destination: savedWebURL) {
                            Label("Open Transmission Web Portal", systemImage: "arrow.up.forward.app")
                        }
                        Spacer()
                    }
                }
            }

            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: setLaunchAtLogin
                ))
                Toggle("Hide menu bar icon", isOn: $hideMenuBarIcon)
            }
        }
        .formStyle(.grouped)
        // A fixed size: minimum, ideal and maximum are all equal, so with
        // the scene's .contentSize resizability the window is not resizable
        // and SwiftUI disables the zoom button itself. A fixed frame also
        // sidesteps the grouped Form's habit of reporting an ideal height
        // shorter than its content.
        .frame(width: SettingsLayout.width, height: SettingsLayout.height)
        // Captured once (the scene reuses one NSWindow), then raised on
        // every open -- onAppear fires each time, makeNSView does not.
        .background(WindowAccessor { window in
            SettingsWindowRaiser.window = window
            SettingsWindowRaiser.raise()
        })
        .onAppear {
            // The window is not attached yet at onAppear time.
            DispatchQueue.main.async {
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

    private var hasAttentionItems: Bool {
        handlerClaimStatus.text != nil || loginItemStatus.text != nil
            || notificationWarning != nil || loginItemNeedsApproval
    }

    /// An error in the attention section at the top. It sits away from the
    /// control that caused it, so its text names that control.
    private func errorText(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(Color.red)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A result shown at the trailing end of its button's row. Long errors
    /// wrap rather than truncate, right-aligned to stay with the edge.
    private func statusText(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(color)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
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
                handlerClaimStatus.show("Could not set the default application: \(error.localizedDescription)", isError: true)
                refreshMagnetHandler()
                return
            }
            refreshMagnetHandler()
            // Success needs no message: the button greys out. A call that
            // returns without error but leaves another app in place would
            // otherwise look like a button that did nothing.
            if case .other(let appName) = magnetHandler {
                handlerClaimStatus.show("Could not set the default application: macOS kept \(appName) as the handler for magnet links.", isError: true)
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
            loginItemStatus.show("Could not change Launch at login: \(error.localizedDescription)", isError: true)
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
/// An accessory app is not activated on its own behalf. Measured on a cold
/// launch with another app frontmost (Ghostty, or Finder for a double-click):
/// NSApp.activate() and NSRunningApplication.activate(options:) both leave
/// the app inactive -- the latter returns false -- so the window appears with
/// a grey title bar and takes no input until clicked. The deprecated
/// activate(ignoringOtherApps:) worked, and was what this used until macOS
/// 14's cooperative activation proved to work as well: asking to be
/// activated *from* the frontmost app. It returned true and gave an active,
/// key window within half a second on every path tested -- cold launch from
/// the shell, Finder and Spotlight, the menu-bar Settings item and
/// Command-comma, and a re-launch while running -- including a launch from
/// a shell while an uninvolved app (Safari) was frontmost. Why the
/// frontmost app is taken to have agreed, when it never called
/// yieldActivation, is not known. Worth re-checking on a new macOS release.
/// (Still untried: asking Launch Services to reopen the app with
/// activates = true. The last resort, briefly switching to the .regular
/// activation policy, would flash a Dock icon.)
///
/// When Lodestone is already frontmost (a re-launch, which macOS activates
/// itself) there is no app to activate from, and plain activate() is enough.
/// orderFrontRegardless raises the window without needing a grant, and
/// makeKey then lets it take input.
///
/// raise() is only reached for Settings opens the user asked for: a launch
/// for a magnet: link or a login item never opens the window (see
/// AppDelegate.shouldShowSettingsOnLaunch), so this never steals focus from
/// the browser that was clicked in.
enum SettingsWindowRaiser {
    static weak var window: NSWindow?

    static func raise() {
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost != NSRunningApplication.current {
            NSRunningApplication.current.activate(from: frontmost, options: [])
        } else {
            NSApp.activate()
        }
        window?.orderFrontRegardless()
        window?.makeKey()
    }
}

/// Window geometry for the Settings window, which is fixed-size.
enum SettingsLayout {
    static let width: CGFloat = 420
    /// The area below the 32 pt title bar: a SwiftUI frame on this
    /// full-size-content window excludes the title bar, so the window is
    /// 497 pt tall in all. Fitted exactly to the normal working state (host
    /// saved, no warnings or errors), measured at 465 pt of content, so
    /// there is no blank space below it. Warnings and errors appear in a
    /// section at the top, pushing the rest down to scroll (measured as
    /// rows elsewhere: notification warning +107 pt, login-approval warning
    /// +98, all four error rows at once +116).
    /// Re-measure if rows are added.
    static let height: CGFloat = 465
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
