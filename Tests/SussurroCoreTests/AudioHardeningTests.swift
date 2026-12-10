import AVFoundation
import Foundation
import SussurroCore
import Testing

struct AudioHardeningTests {
    private func makeSineSamples(count: Int, sampleRate: Double, freq: Double = 440.0, amplitude: Float = 0.5) -> [Float] {
        (0..<count).map { i in
            amplitude * sin(Float(2.0 * .pi * freq * Double(i) / sampleRate))
        }
    }

    private func measurePeak(_ samples: [Float]) -> Float {
        samples.reduce(0) { max($0, abs($1)) }
    }

    @Test func convertsInt16InterleavedStereoToNonEmpty16kMono() throws {
        let sampleRate = 48_000.0
        let frames = 4_800
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 2, interleaved: true)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)

        let sine = makeSineSamples(count: frames, sampleRate: sampleRate)
        let mData = buffer.audioBufferList.pointee.mBuffers.mData!.assumingMemoryBound(to: Int16.self)
        for i in 0..<frames {
            let quantized = Int16(max(-32767, min(32767, sine[i] * 32767.0)))
            mData[i * 2] = quantized
            mData[i * 2 + 1] = quantized
        }

        let converted = try AudioCaptureEngine.convertBufferTo16kMono(buffer)
        let allFinite = converted.allSatisfy(\.isFinite)
        #expect(converted.count >= 1_500 && converted.count <= 1_700)
        #expect(allFinite)
        #expect(measurePeak(converted) > 0.35)
    }

    @Test func convertsInt16PlanarMonoToNonEmpty16kMono() throws {
        let sampleRate = 44_100.0
        let frames = 4_410
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)

        let sine = makeSineSamples(count: frames, sampleRate: sampleRate)
        let ch0 = buffer.int16ChannelData![0]
        for i in 0..<frames {
            ch0[i] = Int16(max(-32767, min(32767, sine[i] * 32767.0)))
        }

        let converted = try AudioCaptureEngine.convertBufferTo16kMono(buffer)
        let allFinite = converted.allSatisfy(\.isFinite)
        #expect(converted.count >= 1_500 && converted.count <= 1_700)
        #expect(allFinite)
        #expect(measurePeak(converted) > 0.35)
    }

    @Test func convertsInt32InterleavedAndPlanarWithoutSilentDrop() throws {
        let sampleRate = 48_000.0
        let frames = 4_800
        let sine = makeSineSamples(count: frames, sampleRate: sampleRate)

        let interleavedFormat = AVAudioFormat(commonFormat: .pcmFormatInt32, sampleRate: sampleRate, channels: 2, interleaved: true)!
        let interleavedBuf = AVAudioPCMBuffer(pcmFormat: interleavedFormat, frameCapacity: AVAudioFrameCount(frames))!
        interleavedBuf.frameLength = AVAudioFrameCount(frames)
        let rawInterleaved = interleavedBuf.audioBufferList.pointee.mBuffers.mData!.assumingMemoryBound(to: Int32.self)
        for i in 0..<frames {
            let val = Int32(Double(sine[i]) * Double(Int32.max))
            rawInterleaved[i * 2] = val
            rawInterleaved[i * 2 + 1] = val
        }
        let convertedInterleaved = try AudioCaptureEngine.convertBufferTo16kMono(interleavedBuf)
        #expect(measurePeak(convertedInterleaved) > 0.35)

        let planarFormat = AVAudioFormat(commonFormat: .pcmFormatInt32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        let planarBuf = AVAudioPCMBuffer(pcmFormat: planarFormat, frameCapacity: AVAudioFrameCount(frames))!
        planarBuf.frameLength = AVAudioFrameCount(frames)
        let ch0 = planarBuf.int32ChannelData![0]
        for i in 0..<frames {
            ch0[i] = Int32(Double(sine[i]) * Double(Int32.max))
        }
        let convertedPlanar = try AudioCaptureEngine.convertBufferTo16kMono(planarBuf)
        #expect(measurePeak(convertedPlanar) > 0.35)
    }

    @Test func convertsFloat32Stereo48kHzCorrectly() throws {
        let sampleRate = 48_000.0
        let frames = 4_800
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)

        let sine = makeSineSamples(count: frames, sampleRate: sampleRate)
        let left = buffer.floatChannelData![0]
        let right = buffer.floatChannelData![1]
        for i in 0..<frames {
            left[i] = sine[i]
            right[i] = sine[i]
        }

        let converted = try AudioCaptureEngine.convertBufferTo16kMono(buffer)
        #expect(converted.count >= 1_500 && converted.count <= 1_700)
        #expect(measurePeak(converted) > 0.35)
    }

    @Test func retirementDrainExecutesOffMainAndRespectsSerialBarrier() async {
        let drain = AudioEngineRetirementDrain()
        final class Counter: Sendable {
            private let lock = NSLock()
            private nonisolated(unsafe) var values: [Int] = []
            func append(_ v: Int) { lock.withLock { values.append(v) } }
            func snapshot() -> [Int] { lock.withLock { values } }
        }
        let log = Counter()
        let onMain = Counter()

        await drain.enqueueWork {
            onMain.append(Thread.isMainThread ? 1 : 0)
            log.append(1)
        }
        await drain.enqueueWork {
            onMain.append(Thread.isMainThread ? 1 : 0)
            log.append(2)
        }
        let count = await drain.waitForPendingRetirements()
        #expect(count == 2)
        #expect(log.snapshot() == [1, 2])
        #expect(onMain.snapshot() == [0, 0])
    }
}
