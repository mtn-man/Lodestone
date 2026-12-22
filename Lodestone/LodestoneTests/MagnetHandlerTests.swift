//
//  MagnetHandlerTests.swift
//  LodestoneTests
//
//  The case that matters most is the one that must never read as "all
//  good" when it isn't: Settings disables its "Set Default Application"
//  button for .lodestone, so a false match would leave magnet links going
//  elsewhere with no way to take them back.
//
//  As with MagnetParserTests, this bundle has no TEST_HOST (see that file
//  for why), so MagnetHandler.swift is a member of this target directly.
//

import Foundation
import Testing

@Suite("MagnetHandlerStatus")
nonisolated struct MagnetHandlerTests {
    static let ownID = "com.example.Lodestone"
    static let installed = URL(fileURLWithPath: "/Applications/Lodestone.app")
    static let transmission = URL(fileURLWithPath: "/Applications/Transmission.app")

    @Test func sameBundleIDIsLodestone() {
        let status = MagnetHandlerStatus(
            handlerURL: Self.installed, handlerBundleID: Self.ownID, ownBundleID: Self.ownID)
        #expect(status == .lodestone)
    }

    @Test func anotherCopyWithTheSameBundleIDIsLodestone() {
        let derived = URL(fileURLWithPath: "/Users/someone/Library/Developer/Xcode/DerivedData/Build/Products/Debug/Lodestone.app")
        let status = MagnetHandlerStatus(
            handlerURL: derived, handlerBundleID: Self.ownID, ownBundleID: Self.ownID)
        #expect(status == .lodestone)
    }

    @Test func otherAppIsNamed() {
        let status = MagnetHandlerStatus(
            handlerURL: Self.transmission,
            handlerBundleID: "org.m0k.transmission",
            ownBundleID: Self.ownID)
        #expect(status == .other(appName: "Transmission"))
    }

    @Test func noHandlerIsNone() {
        let status = MagnetHandlerStatus(handlerURL: nil, handlerBundleID: nil, ownBundleID: Self.ownID)
        #expect(status == .none)
    }

    @Test func sameNameDifferentBundleIDIsOther() {
        let status = MagnetHandlerStatus(
            handlerURL: Self.installed, handlerBundleID: "com.someone-else.Lodestone", ownBundleID: Self.ownID)
        #expect(status == .other(appName: "Lodestone"))
    }

    @Test func missingHandlerBundleIDIsOther() {
        let status = MagnetHandlerStatus(
            handlerURL: Self.installed, handlerBundleID: nil, ownBundleID: Self.ownID)
        #expect(status == .other(appName: "Lodestone"))
    }

    @Test func missingOwnBundleIDIsOther() {
        let status = MagnetHandlerStatus(handlerURL: Self.installed, handlerBundleID: nil, ownBundleID: nil)
        #expect(status == .other(appName: "Lodestone"))
    }
}
