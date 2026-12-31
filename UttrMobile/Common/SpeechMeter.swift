import Foundation

/// Follows how loud a recording is, how long it is, and how long it has been
/// quiet. Sound level only: OpenAI's live model does not detect silence.
struct SpeechMeter {
    /// About -45 dB. With voice processing on, speech near the phone measured
    /// around -19 dB and a quiet room around -71 dB.
    static let speechRMS: Float = 0.0056

    private(set) var duration: TimeInterval = 0
    private(set) var silence: TimeInterval = 0
    private(set) var speech: TimeInterval = 0
    private(set) var loudest: Float = 0

    mutating func add(_ samples: [Float]) -> Float {
        let rms = AudioPolicy.rootMeanSquare(samples)
        let seconds = Double(samples.count) / CapturedAudio.liveSampleRate
        duration += seconds
        loudest = max(loudest, rms)
        if rms >= Self.speechRMS {
            silence = 0
            speech += seconds
        } else {
            silence += seconds
        }
        return rms
    }

    /// Clearly someone talking, so the transcript can be trusted as it is.
    var heardSpeech: Bool { speech >= 0.2 }

    /// Worth sending: long enough, and not pure silence.
    var isUsable: Bool {
        duration >= AudioPolicy.minimumDuration && loudest >= AudioPolicy.silenceRMSThreshold
    }

    /// 0...1 for the wave, from -50 dB to -14 dB.
    static func displayLevel(rms: Float) -> Double {
        guard rms > 0 else { return 0 }
        return min(1, max(0, (20 * log10(Double(rms)) + 50) / 36))
    }
}
