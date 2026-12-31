import Foundation
import Testing
@testable import UttrMobile

@MainActor
@Suite("SetupModel")
struct SetupModelTests {
    private let settings = DictationSettings(defaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)"))
    private let store = KeychainStore(service: "tests.\(UUID().uuidString)", accessGroup: nil)

    private func model(
        microphone: MicrophoneAccess = .allowed,
        checkKey: @escaping (APIKeyProvider, String) async throws -> Void = { _, _ in }
    ) -> SetupModel {
        SetupModel(
            store: store, settings: settings, checkKey: checkKey,
            microphoneAccess: { microphone }, askForMicrophone: {})
    }

    private func saveReadyKey() throws {
        try store.setKey("k", for: .openAI)
        settings.consentedProvider = .openAI
    }

    private func settle(_ model: SetupModel) async throws {
        for _ in 0..<400 where model.keyCheck == .checking { try await Task.sleep(for: .milliseconds(5)) }
    }

    @Test("A new user starts at the welcome screen, then resumes where they left off")
    func resumes() throws {
        #expect(model().screen == .setup(.welcome))
        try saveReadyKey()
        settings.setupStep = "keyboard"
        #expect(model().screen == .setup(.keyboard))
        #expect(model(microphone: .denied).screen == .setup(.microphone))
        try store.setKey("", for: .openAI)
        #expect(model().screen == .setup(.key))
    }

    @Test("Someone who set up before the walkthrough goes straight home")
    func existingUser() throws {
        try saveReadyKey()
        #expect(model().screen == .home)
        #expect(settings.setupDone)
    }

    @Test("Ready only after a dictation has really worked")
    func issues() throws {
        #expect(model(microphone: .notAsked).issues == [.key, .microphone, .keyboardNotSeen])
        try store.setKey("k", for: .openAI)
        #expect(model().issues == [.consent(.openAI), .keyboardNotSeen])
        settings.consentedProvider = .openAI
        settings.keyboardSeenAt = Date()
        #expect(model().issues == [.notTried])
        settings.dictatedAt = Date()
        #expect(model().issues.isEmpty)
    }

    @Test("A working key is saved, and agreeing moves on")
    func goodKey() async throws {
        let model = model()
        model.next()
        model.choose(.meta)
        model.submit(" abc ")
        #expect(model.keyCheck == .checking)
        try await settle(model)
        #expect(model.keyCheck == .saved)
        #expect(try store.key(for: .meta) == "abc")
        #expect(settings.consentedProvider == nil)
        model.agree()
        #expect(settings.consentedProvider == .meta)
        #expect(model.screen == .setup(.microphone))
    }

    @Test("A rejected key is not saved")
    func badKey() async throws {
        let model = model { _, _ in throw ModelCatalog.FetchError.requestFailed(status: 401) }
        model.submit("abc")
        try await settle(model)
        #expect(model.keyCheck == .rejected)
        #expect(try store.key(for: .openAI).isEmpty)
    }

    @Test("A key that could not be checked can still be saved", arguments: [403, 429, 500])
    func uncheckedKey(status: Int) async throws {
        let model = model { _, _ in throw ModelCatalog.FetchError.requestFailed(status: status) }
        model.submit("abc")
        try await settle(model)
        guard case .unchecked = model.keyCheck else {
            Issue.record("Expected unchecked, got \(model.keyCheck)")
            return
        }
        #expect(try store.key(for: .openAI).isEmpty)
        model.saveKey()
        #expect(model.keyCheck == .saved)
        #expect(try store.key(for: .openAI) == "abc")
    }

    @Test("Switching provider drops the check in progress")
    func switchWhileChecking() async throws {
        let model = model { _, _ in try await Task.sleep(for: .milliseconds(50)) }
        model.submit("abc")
        model.choose(.meta)
        try await Task.sleep(for: .milliseconds(120))
        #expect(model.keyCheck == .empty)
        #expect(try store.allKeys() == APIKeys())
    }

    @Test("Fixing one thing from home returns home; the keyboard is tried first")
    func visiting() throws {
        try saveReadyKey()
        let model = model()
        model.visit(.microphone)
        model.next()
        #expect(model.screen == .home)
        model.visit(.keyboard)
        model.next()
        #expect(model.screen == .setup(.tryIt))
        model.back()
        #expect(model.screen == .home)
        #expect(settings.setupStep == nil)
    }

    @Test("Agreeing to another provider from home switches to it")
    func reviewProvider() throws {
        try saveReadyKey()
        try store.setKey("m", for: .meta)
        settings.preferredProvider = .meta
        settings.setupDone = true
        let model = model()
        #expect(model.issues.first == .consent(.meta))
        model.choose(.meta)
        model.visit(.key)
        #expect(model.keyCheck == .saved)
        model.agree()
        #expect(model.screen == .home)
        #expect(model.readiness == .ready(.meta))
    }

    @Test("Trying it counts only what the keyboard did since the step opened")
    func trial() {
        settings.keyboardSeenAt = Date(timeIntervalSinceNow: -60)
        settings.dictatedAt = Date(timeIntervalSinceNow: -60)
        let model = model()
        model.visit(.tryIt)
        model.checkTrial()
        #expect(!model.keyboardIsUp && !model.didDictate)
        settings.keyboardSeenAt = Date()
        model.checkTrial()
        #expect(model.keyboardIsUp && !model.didDictate)
        settings.dictatedAt = Date()
        model.checkTrial()
        #expect(model.didDictate)
    }

    @Test("Trying it still works after the app was closed at that step")
    func resumedTrial() throws {
        try saveReadyKey()
        settings.setupStep = "tryIt"
        let model = model()
        #expect(model.screen == .setup(.tryIt))
        settings.keyboardSeenAt = Date()
        settings.dictatedAt = Date()
        model.checkTrial()
        #expect(model.keyboardIsUp && model.didDictate)
    }

    @Test("Finishing later keeps setup closed, and starting over reopens it")
    func finishLater() {
        let first = model()
        first.goHome()
        #expect(model().screen == .home)
        first.startOver()
        #expect(model().screen == .setup(.welcome))
    }

    @Test("The keyboard notes a dictation only when text was inserted")
    func notesInsertion() async throws {
        let rig = Rig()
        rig.upload = { "" }
        try await rig.dictate()
        #expect(rig.insertions == 0)
        rig.upload = { "hello there" }
        try await rig.dictate()
        #expect(rig.insertions == 1)
    }
}
