import Foundation
import SussurroCore
import Testing

struct StreamingPCM16ResamplerTests {
    private static func makePCM16Data(_ samples: [Int16]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            var le = sample.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        return data
    }

    @Test func decodePCM16HandlesExtremesAndOddTrailingByte() {
        var bytes = Self.makePCM16Data([Int16.min, 0, Int16.max, -16_384])
        bytes.append(0xAA)

        let decoded = StreamingPCM16Resampler.decodePCM16(bytes)
        #expect(decoded.count == 4)
        #expect(abs(decoded[0] + 1.0) < 0.0001)
        #expect(abs(decoded[1]) < 0.0001)
        #expect(abs(decoded[2] - 1.0) < 0.0001)
        #expect(abs(decoded[3] + 0.5) < 0.0001)
    }

    @Test func invalidRatesCannotCorruptTheNextAudioChunk() {
        for rate in [Double.nan, .infinity, -.infinity, 0, -1, 1, 1e30] {
            var converter = StreamingPCM16Resampler()
            let samples: [Float] = [0.5, -0.2, 0.25, -0.75]
            let invalid = converter.appendSamples(samples, inputSampleRate: rate)
            #expect(invalid.isEmpty)
            #expect(converter.appendSamples(samples, inputSampleRate: 48_000) == [0.5])
        }
    }

    @Test func passesThroughSixteenKilohertzUnchanged() {
        var resampler = StreamingPCM16Resampler(targetSampleRate: 16_000)
        let pcm = Self.makePCM16Data([0, 8192, -8192, 16384])
        let out = resampler.appendPCM16(pcm, inputSampleRate: 16_000)
        #expect(out.count == 4)
        #expect(abs(out[1] - (8192.0 / 32_767.0)) < 0.0001)
    }

    @Test func resamples48kHzSineAcrossStreamingChunksWithoutBoundaryGlitches() {
        var resampler = StreamingPCM16Resampler(targetSampleRate: 16_000)
        let inputRate = 48_000
        let frequency = 440.0
        var totalInput = [Int16]()
        totalInput.reserveCapacity(inputRate)
        for i in 0..<inputRate {
            let value = sin(2.0 * Double.pi * frequency * Double(i) / Double(inputRate)) * 0.7
            totalInput.append(Int16(value * 32_767.0))
        }

        let chunkSize = 4096
        var resampled = [Float]()
        var offset = 0
        while offset < totalInput.count {
            let end = min(totalInput.count, offset + chunkSize)
            let chunk = Array(totalInput[offset..<end])
            let out = resampler.appendPCM16(Self.makePCM16Data(chunk), inputSampleRate: Double(inputRate))
            resampled.append(contentsOf: out)
            offset = end
        }

        // Expect ~16,000 samples (within 2 samples due to tail boundary hold)
        #expect(abs(resampled.count - 16_000) <= 2)
        #expect(resampled.allSatisfy { $0.isFinite && abs($0) <= 0.75 })

        // Verify 440 Hz positive zero-crossings over 1 second (~440 cycles)
        var risingZeroCrossings = 0
        for i in 1..<resampled.count {
            if resampled[i - 1] < 0 && resampled[i] >= 0 {
                risingZeroCrossings += 1
            }
        }
        #expect(abs(risingZeroCrossings - 440) <= 2)
    }

    @Test func resamples44100HzOddChunksAndResetClearsState() {
        var resampler = StreamingPCM16Resampler(targetSampleRate: 16_000)
        let inputRate = 44_100
        let samples = (0..<inputRate).map { i -> Int16 in
            let v = sin(2.0 * Double.pi * 220.0 * Double(i) / Double(inputRate)) * 0.5
            return Int16(v * 32_767.0)
        }

        var output = [Float]()
        var idx = 0
        let strideSize = 1117
        while idx < samples.count {
            let end = min(samples.count, idx + strideSize)
            output.append(contentsOf: resampler.appendPCM16(Self.makePCM16Data(Array(samples[idx..<end])), inputSampleRate: Double(inputRate)))
            idx = end
        }

        #expect(abs(output.count - 16_000) <= 3)
        #expect(output.allSatisfy { $0.isFinite })

        resampler.reset()
        let fresh = resampler.appendPCM16(Self.makePCM16Data([0, 16_384, 0, -16_384, 0, 16_384]), inputSampleRate: 48_000)
        #expect(fresh.count == 2)
        #expect(abs(fresh[0]) < 0.0001)
    }
}
