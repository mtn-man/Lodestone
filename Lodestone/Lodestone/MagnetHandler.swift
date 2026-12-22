//
//  MagnetHandler.swift
//  Lodestone
//
//  Classifies whichever app Launch Services currently routes magnet: links
//  to. Lodestone no longer claims the scheme on its own (that silently
//  overrode a handler the user may have chosen on purpose); Settings shows
//  this status and offers a button instead. The lookup and the claim live
//  with that UI (MagnetDefaultHandler in SettingsView.swift); this file is
//  only the decision, kept Foundation-only so the host-less test bundle can
//  compile it directly.
//

import Foundation

nonisolated enum MagnetHandlerStatus: Equatable, Sendable {
    case lodestone
    case other(appName: String)
    case none

    /// Identity is the bundle ID, not the path: a Debug build in DerivedData
    /// and the copy installed in /Applications share one, and while the
    /// installed copy is the handler, running a Debug build should not
    /// report a problem. Nor is it the name -- another app called
    /// "Lodestone" is someone else's. A missing ID on either side never
    /// counts as a match, so an unreadable bundle cannot pass as Lodestone.
    init(handlerURL: URL?, handlerBundleID: String?, ownBundleID: String?) {
        guard let handlerURL else {
            self = .none
            return
        }
        if let handlerBundleID, let ownBundleID, handlerBundleID == ownBundleID {
            self = .lodestone
        } else {
            self = .other(appName: handlerURL.deletingPathExtension().lastPathComponent)
        }
    }
}
