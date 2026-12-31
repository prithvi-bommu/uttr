import Foundation

/// Uploads a finished recording. The request is assembled in a file, because
/// five minutes of audio copied several times would not fit in a keyboard.
struct RecordingUploader: Sendable {
    typealias Send = @Sendable (URLRequest, URL) async throws -> (Data, Int)

    var send: Send = { request, file in
        let (data, response) = try await URLSession.shared.upload(for: request, fromFile: file)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    func transcribe(_ recording: URL, config: CloudTranscriptionConfig) async throws -> String {
        let empty = CapturedAudio(samples: [], sampleRate: CapturedAudio.liveSampleRate)
        let timeout = TimeInterval(config.timeoutSeconds)
        // The shared Mac clients describe the request; only the audio differs.
        let request: URLRequest
        let extract: (Data) throws -> String
        switch config.provider {
        case .openAI:
            request = try OpenAICloudTranscriber(config: config.openAI, timeout: timeout).makeRequest(empty)
            extract = OpenAICloudTranscriber.extractText
        case .meta:
            request = try MetaMuseTranscriber(config: config.meta, timeout: timeout).makeRequest(empty)
            extract = MetaMuseTranscriber.extractText
        case .gemini:
            throw CloudTranscriptionError.invalidModel
        }

        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".upload")
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.writeBody(template: request.httpBody ?? Data(), recording: recording, to: file)
        var upload = request
        upload.httpBody = nil
        let (data, status) = try await send(upload, file)
        guard (200...299).contains(status) else { throw CloudTranscriptionError.requestFailed(status: status) }
        return try extract(data)
    }

    /// Replaces the empty WAV inside `template` with the recording, padded to
    /// the shortest clip the models handle well.
    static func writeBody(template: Data, recording: URL, to file: URL) throws {
        let headerSize = 44
        guard let start = template.range(of: Data("RIFF".utf8), options: .backwards)?.lowerBound,
              template.count >= start + headerSize else { throw CloudTranscriptionError.invalidResponse }
        let input = try FileHandle(forReadingFrom: recording)
        defer { try? input.close() }
        // Whole samples only, in case iOS closed the keyboard mid-write.
        let recorded = Int(try input.seekToEnd()) / 2 * 2
        try input.seek(toOffset: 0)
        let size = max(recorded, Int(AudioPolicy.minimumDecodeWindow * CapturedAudio.liveSampleRate) * 2)

        var header = Data(template[start..<start + headerSize])
        header.replaceSubrange(4..<8, with: littleEndian(36 + size))
        header.replaceSubrange(40..<44, with: littleEndian(size))

        try Data(template[..<start] + header).write(to: file, options: .completeFileProtectionUnlessOpen)
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        try output.seekToEnd()
        var left = recorded
        while left > 0, let chunk = try input.read(upToCount: min(left, 256 * 1024)), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
            left -= chunk.count
        }
        try output.write(contentsOf: Data(count: size - recorded + left))
        try output.write(contentsOf: Data(template[(start + headerSize)...]))
    }

    private static func littleEndian(_ value: Int) -> Data {
        withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) }
    }
}
