import Accelerate
import Foundation

/// A silence-aware audio segment ready for chunked streaming inference.
public struct AudioChunk: Equatable, Sendable {
    public let index: Int
    public let range: Range<Int>
    public let startSeconds: Double
    public let durationSeconds: Double

    public init(index: Int, range: Range<Int>, startSeconds: Double, durationSeconds: Double) {
        self.index = index
        self.range = range
        self.startSeconds = startSeconds
        self.durationSeconds = durationSeconds
    }
}

/// Splits long 16 kHz PCM buffers on low-energy pauses so long recordings stream chunk-by-chunk with cancellation.
public enum AudioChunker {
    public static func split(
        samples: [Float],
        sampleRate: Double = 16_000,
        maxChunkSeconds: Double = 30.0,
        overlapSearchSeconds: Double = 5.0,
        energyWindowSamples: Int = 1_600
    ) -> [AudioChunk] {
        guard !samples.isEmpty else { return [] }

        let maxSamples = max(1, Int((maxChunkSeconds * sampleRate).rounded()))
        if samples.count <= maxSamples {
            let duration = Double(samples.count) / sampleRate
            return [AudioChunk(index: 0, range: 0..<samples.count, startSeconds: 0, durationSeconds: duration)]
        }

        let searchSamples = max(energyWindowSamples, Int((overlapSearchSeconds * sampleRate).rounded()))
        let win = max(1, energyWindowSamples)
        var chunks: [AudioChunk] = []
        chunks.reserveCapacity((samples.count / maxSamples) + 2)

        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            var idx = 0
            while idx < samples.count {
                let remaining = samples.count - idx
                if remaining <= maxSamples {
                    let startSec = Double(idx) / sampleRate
                    let durSec = Double(remaining) / sampleRate
                    chunks.append(AudioChunk(
                        index: chunks.count,
                        range: idx..<samples.count,
                        startSeconds: startSec,
                        durationSeconds: durSec
                    ))
                    break
                }

                let hardEnd = idx + maxSamples
                let searchStart = max(idx + (maxSamples / 2), hardEnd - searchSamples)
                var bestSplit = hardEnd

                if hardEnd - searchStart > win {
                    var bestEnergy = Float.infinity
                    var cursor = searchStart
                    while cursor + win <= hardEnd {
                        var energy: Float = 0
                        vDSP_svesq(base.advanced(by: cursor), 1, &energy, vDSP_Length(win))
                        if energy < bestEnergy {
                            bestEnergy = energy
                            bestSplit = cursor + (win / 2)
                        }
                        cursor += win
                    }
                }

                bestSplit = max(idx + 1, min(bestSplit, samples.count))
                let startSec = Double(idx) / sampleRate
                let durSec = Double(bestSplit - idx) / sampleRate
                chunks.append(AudioChunk(
                    index: chunks.count,
                    range: idx..<bestSplit,
                    startSeconds: startSec,
                    durationSeconds: durSec
                ))
                idx = bestSplit
            }
        }

        return chunks
    }

    /// Uses Accelerate peak magnitude (`vDSP_maxmgv`) to skip completely silent chunks before dispatching GPU work.
    public static func isSilent(_ slice: ArraySlice<Float>, threshold: Float = 1e-3) -> Bool {
        guard !slice.isEmpty else { return true }
        var peak: Float = 0
        slice.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            vDSP_maxmgv(base, 1, &peak, vDSP_Length(buf.count))
        }
        return peak < threshold
    }
}
