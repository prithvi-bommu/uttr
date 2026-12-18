import Foundation
import Testing
@testable import Uttr

@Suite("WhisperModelStorage")
struct WhisperModelStorageTests {
    @Test("models live in Uttr's Application Support folder, not ~/Documents")
    func location() {
        let path = WhisperModelStorage.downloadBase.path
        #expect(path.hasSuffix("/Library/Application Support/Uttr/Models"))
        #expect(!path.contains("/Documents/"))
    }

    @Test("the folder is created owner-only")
    func createsPrivateDirectory() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("uttr-model-storage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let models = root.appendingPathComponent("Uttr/Models", isDirectory: true)

        try WhisperModelStorage.ensureDirectory(at: models)
        try WhisperModelStorage.ensureDirectory(at: models)   // idempotent

        let attributes = try FileManager.default.attributesOfItem(atPath: models.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    }
}
