import Foundation

/// Stateful streaming PCM16-to-Float32 mono decoder and resampler targeting 16 kHz.
/// Preserves phase and tail boundary sample across consecutive chunks so WebKit audio
/// captures at 44.1 kHz or 48 kHz downsample cleanly to 16 kHz without boundary clicks.
public struct StreamingPCM16Resampler: Sendable {
    public let targetSampleRate: Double

    private var phase: Double = 0
    private var previousSample: Float = 0
    private var hasPrevious: Bool = false
    private var activeInputSampleRate: Double = 0

    public init(targetSampleRate: Double = 16_000) {
        self.targetSampleRate = max(1, targetSampleRate)
    }

    /// Resets inter-chunk interpolation state for a new recording session.
    public mutating func reset() {
        phase = 0
        previousSample = 0
        hasPrevious = false
        activeInputSampleRate = 0
    }

    /// Decodes little-endian signed 16-bit PCM bytes into normalized Float32 samples in `[-1, 1]`.
    public static func decodePCM16(_ data: Data) -> [Float] {
        let count = data.count / 2
        guard count > 0 else { return [] }
        var output = [Float](repeating: 0, count: count)
        let negScale: Float = 1.0 / 32_768.0
        let posScale: Float = 1.0 / 32_767.0
        data.withUnsafeBytes { raw in
            guard raw.baseAddress != nil else { return }
            output.withUnsafeMutableBufferPointer { dst in
                guard let dstBase = dst.baseAddress else { return }
                for i in 0..<count {
                    let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
                    dstBase[i] = sample < 0 ? Float(sample) * negScale : Float(sample) * posScale
                }
            }
        }
        return output
    }

    /// Decodes a little-endian PCM16 chunk and resamples it to `targetSampleRate`.
    public mutating func appendPCM16(_ data: Data, inputSampleRate: Double) -> [Float] {
        let decoded = Self.decodePCM16(data)
        return appendSamples(decoded, inputSampleRate: inputSampleRate)
    }

    /// Resamples normalized mono Float32 samples from `inputSampleRate` to `targetSampleRate`.
    public mutating func appendSamples(_ input: [Float], inputSampleRate: Double) -> [Float] {
        guard !input.isEmpty else { return [] }
        guard (8_000...384_000).contains(inputSampleRate),
              (8_000...384_000).contains(targetSampleRate) else { return [] }

        if abs(inputSampleRate - targetSampleRate) < 1.0 {
            previousSample = input[input.count - 1]
            hasPrevious = true
            phase = 0
            activeInputSampleRate = inputSampleRate
            return input
        }

        if activeInputSampleRate > 0, abs(activeInputSampleRate - inputSampleRate) >= 1.0 {
            reset()
        }
        activeInputSampleRate = inputSampleRate

        let step = inputSampleRate / targetSampleRate
        var output = [Float]()
        let estimated = Double(input.count) / step
        let capacity = estimated.isFinite && estimated > 0 ? min(Int.max - 2, Int(estimated)) + 2 : input.count + 2
        output.reserveCapacity(capacity)

        while phase < Double(input.count) {
            if phase < 0 {
                let frac = Float(phase + 1.0)
                let s0 = hasPrevious ? previousSample : input[0]
                let s1 = input[0]
                output.append(s0 + frac * (s1 - s0))
                phase += step
                continue
            }

            let idx0 = Int(phase)
            let idx1 = idx0 + 1
            if idx1 >= input.count {
                break
            }
            let frac = Float(phase - Double(idx0))
            let s0 = input[idx0]
            let s1 = input[idx1]
            output.append(s0 + frac * (s1 - s0))
            phase += step
        }

        phase -= Double(input.count)
        previousSample = input[input.count - 1]
        hasPrevious = true
        return output
    }
}
