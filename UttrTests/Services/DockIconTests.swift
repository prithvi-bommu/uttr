import AppKit
import Foundation
import Testing
@testable import Uttr

@Suite("The Dock icon")
@MainActor
struct DockIconTests {
    @Test("follows the setting, except that setup always shows it")
    func policy() {
        #expect(DockIcon.policy(showInDock: true, isSettingUp: false) == .regular)
        #expect(DockIcon.policy(showInDock: false, isSettingUp: false) == .accessory)
        #expect(DockIcon.policy(showInDock: false, isSettingUp: true) == .regular)
    }

    @Test("is on by default, also for settings saved before it existed, and stays off once off")
    func setting() throws {
        #expect(UttrSettings.default.showInDock)
        #expect(try JSONDecoder().decode(UttrSettings.self, from: Data("{}".utf8)).showInDock)
        var settings = UttrSettings.default
        settings.showInDock = false
        let saved = try JSONDecoder().decode(UttrSettings.self, from: JSONEncoder().encode(settings))
        #expect(!saved.showInDock)
    }
}
