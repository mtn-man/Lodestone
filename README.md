# Lodestone

Menu-bar-only macOS app: handles `magnet:` links, once set as their default app, and forwards them to a remote Transmission daemon's JSON-RPC endpoint (`/transmission/rpc`).

Personal tool, no App Store distribution -- self-signed locally via a free Apple ID. Add-only; not a Transmission control UI.

## Requirements

- macOS + Xcode
- Reachable Transmission daemon with RPC enabled

## Build

Open `Lodestone/Lodestone.xcodeproj` in Xcode, confirm the signing team on the `Lodestone` target is set to your free-tier team, signing certificate **Development** -- not "Sign to Run Locally": its ad-hoc signature has no stable identity, so macOS's Local Network permission grant doesn't survive a rebuild, and Transmission's RPC endpoint is exactly the kind of LAN connection that gate covers. Cmd+R to build and run -- a small icon appears in the menu bar, no Dock icon. Command-line builds also work: `xcodebuild -project Lodestone/Lodestone.xcodeproj -scheme Lodestone -configuration Debug build`.

Lodestone never takes over `magnet:` on its own. The top row of the Settings window, "Accept magnet links:", has a "Set Default Application" button, the same control Transmission.app uses: it is enabled while another app -- e.g. Transmission.app -- is the default handler, and greyed out once Lodestone is. There's no System Settings picker for custom URL schemes the way there is for browsers/mail, so that button is the way to choose. A first launch you start yourself opens Settings, so this is in front of you right after install.

## Configure

Click the menu-bar icon -> Settings... (or simply launch Lodestone from Finder, Spotlight or `open -a Lodestone`, whether or not it is already running -- which opens and focuses the same window, handy if macOS has hidden the menu-bar icon; launches triggered by a magnet link or by "Launch at login" deliberately stay quiet): Host (`host:port`, saved in `UserDefaults`), and an optional Username and Password (stored together in the macOS Keychain as `user:pass`). Save runs a live RPC connectivity check -- an unreachable host or bad auth is rejected with an error instead of being saved silently; Check Connection tests the settings already saved. Once a host is saved, the Settings window also shows a link to Transmission's own web portal (`http://<host>/transmission/web/`). If anything needs attention -- notifications that won't show, a login item awaiting approval, or a failed change -- a section at the top of the window says so. A "Launch at login" toggle registers Lodestone as a login item via `SMAppService`; it's optional, since macOS starts the app on demand when a magnet link is clicked, and its state is read from the system rather than stored by the app. A "Hide menu bar icon" toggle removes the icon from the menu bar (Command-dragging it out does the same); Lodestone keeps running and handling magnet links, and launching it again reopens Settings.

## Layout

```
Lodestone/
  Lodestone.xcodeproj/
  Lodestone/
    LodestoneApp.swift            -- @main SwiftUI App, MenuBarExtra scene
    AppDelegate.swift             -- receives magnet: opens, routes user launches to Settings
    MagnetParser.swift            -- magnet: URI parsing/validation
    MagnetHandler.swift           -- classifies the current magnet: handler (Lodestone / other app / none)
    TransmissionConfig.swift      -- validated host + auth (the only place either is parsed)
    TransmissionClient.swift      -- RPC client (CSRF handshake, basic auth, 10s timeout)
    Preferences.swift             -- UserDefaults (host, hide-icon toggle)
    KeychainStore.swift           -- Keychain (auth credential); both read and write report failure
    NotificationFeedback.swift    -- local notification on add success/failure; reports when it can't be seen
    MenuBarMenuView.swift         -- Settings.../Quit menu
    SettingsView.swift            -- Settings window, its focus handling, magnet: handler lookup/claim
    Assets.xcassets/
design/
  icon.svg + generate-icons.sh    -- app icon only; icon-toolbar.svg is historical (see script comment)
                                     and stays unused: the menu-bar icon is the SF Symbol link.circle by choice
```

## Dev

Run the tests with Cmd+U in Xcode, or:

```
xcodebuild test -project Lodestone/Lodestone.xcodeproj -scheme Lodestone -destination 'platform=macOS'
```

`LodestoneTests` covers `MagnetParser`, `MagnetHandlerStatus`, `TransmissionConfig` and `TransmissionClient`, written with Swift Testing. Two things about it are deliberate and worth knowing before you extend it:

- **The bundle has no test host.** The default Xcode template would set `TEST_HOST` to the app, which launches the whole app to inject the tests -- the notification permission request, a menu-bar icon and, on a default launch, the Settings window -- for tests that need none of it. `MagnetParser.swift`, `MagnetHandler.swift`, `TransmissionConfig.swift` and `TransmissionClient.swift` are direct members of the test target instead, which works because none of them touch anything beyond Foundation at parse time. `TransmissionClient` stays inside that constraint by reaching the network only through the `TransmissionTransport` protocol, which the tests satisfy with a scripted in-memory `MockTransport` -- no real requests are made. A test for anything that touches AppKit, Keychain or a live `URLSession` will need a different arrangement.
- **The reject cases matter as much as the accept cases.** Several are links that look valid but which Transmission itself refuses; "fixing" the parser to accept them would only move the failure to the daemon.

`xcodebuild test` prints `Executed 0 tests` at the end. That is the legacy XCTest counter, which does not see Swift Testing tests -- check the result-bundle summary, or Xcode's test navigator, for real counts.

`MagnetParser.swift` is no longer a port of the old JS -- it is written against `libtransmission/magnet-metainfo.cc` (`tr_magnet_metainfo::parseMagnet`), since Lodestone forwards the URI to Transmission verbatim and so should accept exactly what Transmission accepts, no more and no less. The non-obvious parts of that contract, each annotated in the source: every query entry is scanned (not just the first `xt`), the `xt` key is matched exactly (`xt.1`/`xt.2` are *not* recognized, though `tr.1` is) and its `urn:btih:` prefix case-sensitively, the hash must be exactly 40 hex or 32 base32 characters, `xt` is compared percent-encoded while `dn`/`tr` are decoded, and a v2-only `urn:btmh:` link is rejected because upstream sets its `got_hash` flag only in the v1 branch.

`KeychainStore` uses the file-based keychain, not the data-protection keychain (`kSecUseDataProtectionKeychain`). Switching would be the more modern choice, but it is a different store: an already-saved credential would become invisible and have to be re-entered, and it depends on entitlements this app only gets from a free-Apple-ID provisioning profile. Worth revisiting deliberately, not as a drive-by.

`TransmissionConfig` is the one place the host and auth strings are interpreted. Constructing one either yields a usable `rpcURL`/`webURL`/`authHeader` or throws -- there is no fallback endpoint, deliberately: the previous code resolved an unparseable host (`::1:9091`, or anything with a space in it) to a literal host named `invalid`, which failed later as "could not reach transmission at ...", indistinguishable from a daemon that was simply down. Credentials typed into the host field are rejected rather than dropped, for the same reason. It is also where the cleartext rule lives: `http://` is accepted only for loopback, RFC 1918, CGNAT (`100.64.0.0/10`), link-local, IPv6 unique-local, `localhost`, `.local`, `.ts.net`, and unqualified single-label names -- anything routable must be `https://`, since Transmission's Basic auth header rides on every RPC request. `TransmissionClient` takes a config rather than raw strings, so it has nothing left to validate.

The RPC mechanics in `TransmissionClient.swift` began as a direct port of the old `extension/lib/transmission-client.js`. `TransmissionClientTests` is now the behavioral spec for the request/retry path: the 409 session-ID retry (with and without the refreshed header), non-200 and auth failures, malformed JSON, a non-`success` result, timeouts, and the magnet URI being sent verbatim. `URLSessionTransport`, the one production transport, is the untested seam.

## Gotchas

- **App Sandbox blocks the default-handler claim.** The "Set Default Application" button's call (`MagnetDefaultHandler` in `SettingsView.swift`) fails under App Sandbox -- there's no entitlement that allows a sandboxed app to mutate the system-wide Launch Services default-handler database. App Sandbox is disabled for this target (`ENABLE_APP_SANDBOX = NO`); this is fine for a non-App-Store personal tool, but re-enabling sandbox would silently break default-handler registration again. Switching from the deprecated `LSSetDefaultHandlerForURLScheme` (which reported this as OSStatus `-54`, `permErr`) to `NSWorkspace.setDefaultApplication(at:toOpenURLsWithScheme:)` changes only how the failure is reported, not the restriction. There is no user-facing fallback either: macOS has no chooser UI for custom URL schemes (see below), and Finder's Open With applies to file types, not schemes -- so a sandboxed build has no way to become the `magnet:` handler at all.
- **App Transport Security blocks plain HTTP by default.** Transmission's RPC is unencrypted `http://`, so `NSAppTransportSecurity` / `NSAllowsArbitraryLoads` is set in Info.plist. The narrower `NSAllowsLocalNetworking` exception was considered but rejected -- it only covers RFC 1918 private ranges, not CGNAT/Tailscale-style `100.64.0.0/10` addresses, and the host is user-configured so it could be anywhere -- which also rules out an `NSExceptionDomains` list, since there is no domain to name at build time. The narrowing lives in `TransmissionConfig` instead, which refuses cleartext to anything it cannot place inside a network the user controls. ATS stays open; the app is the one enforcing the rule, and it can do so against the host as actually typed.
- **Other apps can also claim `magnet:`.** Transmission.app's own GUI client registers for the scheme too, and macOS silently picks one as default with no chooser UI for custom schemes (unlike the browser/mail picker in System Settings). Lodestone never claims it on its own, since that would silently override a handler chosen on purpose: Settings looks up the current handler (`NSWorkspace.urlForApplication(toOpen:)`) each time it opens or the app becomes active, and enables its "Set Default Application" button only when the handler isn't Lodestone. Tradeoff: if another app re-registers itself (an update, say), magnet clicks go there until you open Settings and notice. "Lodestone" means the bundle ID, not the path -- and Launch Services stores the default handler by bundle ID too, so with several copies registered (the DerivedData Debug and Release builds, `/Applications`) it resolves to one of them by its own choice, the button stays greyed out whichever it is, and `setDefaultApplication` pointed at a specific copy cannot pick it. To make the `/Applications` copy the one that opens magnet links, unregister the others with `lsregister -u <path>` (`/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister`; `lsregister -dump | grep 'path:.*Lodestone.app'` lists them). Building or running from Xcode registers the DerivedData copy again.
- **Local notifications default to a silent "None" alert style** for a newly-permissioned app in System Settings -- `UNUserNotificationCenter` reporting `authorizationStatus = .authorized` doesn't mean a banner will actually show; the per-app Alert Style (System Settings -> Notifications -> Lodestone) needs to be set to Banners or Alerts. The Settings window detects both this and an outright denied prompt and says so, with a link to the right pane, since notifications are the app's only output -- without that, either state leaves an app that works perfectly and appears to do nothing.
- **The Settings window is fixed-size, and its SwiftUI height excludes the title bar.** `SettingsView` gives a fixed `.frame(width:height:)` and the scene uses `.windowResizability(.contentSize)`, so the window is not resizable and SwiftUI disables the zoom button itself. The window has a full-size content view: the form runs under the 32 pt title bar, so `SettingsLayout.height` (465) is the area below it and the window is 497 pt tall in all -- whereas an AppKit `setContentSize` on the same window counts the title bar in, which is easy to mix up (setting the SwiftUI height to 616 once opened a 648 pt window). 465 is the measured content height of the normal working state (host saved, no warnings or errors), so the window fits it with no blank space. Warnings and errors (notification, login-item approval, and the default-handler and login-item errors) appear in a section at the very top, shown only when something is wrong, and push the rest of the form down to scroll -- a row anywhere lower would open out of view with no scroll bar showing (measured as rows elsewhere: notification warning +107 pt, login-approval warning +98, all four error rows at once +116). Save and Check Connection report inline on their own rows instead. Any fixed height must stay under the smallest supported screen, the MacBook Neo's 1204 x 753 mode at about 640 pt usable. Re-measure if rows are added (a temporary `os.Logger` logging the form's `NSScrollView` document height, with states forced on, is how these were taken).
- **Plain `NSApp.activate()` does not activate this app.** With no Dock icon, a user-launched Lodestone opens Settings in front of the current app but inactive -- grey title bar, not key, taking no input until clicked (measured via `NSApp.isActive` on a cold launch with Ghostty or Finder frontmost). `NSRunningApplication.current.activate(options:)` fails the same way and returns `false`. The deprecated `NSApp.activate(ignoringOtherApps:)` worked, but `SettingsWindowRaiser.raise()` now uses macOS 14's cooperative activation instead: `NSRunningApplication.current.activate(from: <frontmost app>, options: [])`, with plain `activate()` when Lodestone is already frontmost. It returned `true` and gave an active, key window within half a second on every path tested -- cold launch from the shell, Finder and Spotlight, the menu-bar Settings item and Command-comma, a re-launch while running, and a launch from a shell while an uninvolved app (Safari) was frontmost. Why the frontmost app is treated as having agreed, when it never called `yieldActivation(to:)`, is not known, so re-check on each new macOS release. Untried fallbacks if it ever stops working: asking Launch Services to reopen the app with `NSWorkspace.OpenConfiguration.activates = true` (guarded so the resulting reopen event does not re-raise Settings in a loop), and as a last resort briefly switching to `.regular` activation policy, which can flash a Dock icon. (Checking which app is frontmost via System Events' `frontmost` from AppleScript reported the previous app even while Lodestone visibly had focus -- use `NSWorkspace.frontmostApplication` from inside the app instead.)

## Companion: mintmedia

[github.com/mtn-man/mintmedia](https://github.com/mtn-man/mintmedia) handles the next stage -- managing the download -> sorted library layer. Not merged; separate concern.

## License

MIT -- see [LICENSE.txt](LICENSE.txt).
