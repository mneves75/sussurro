import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import SussurroCore

struct AudioFileDecoderTests {
    struct Fixture: CustomTestStringConvertible, Sendable {
        let name: String
        var codec = kAudioFormatLinearPCM
        var rate = 48_000.0
        var channels = 1
        var bigEndian = false
        var testDescription: String { "\(name) \(Int(rate)) Hz \(channels) ch" }
    }

    /// Writes a 440 Hz tone of amplitude 0.2 on every channel, or on the first one only.
    private static func write(
        _ fixture: Fixture,
        in directory: URL,
        seconds: Double = 10,
        firstChannelOnly: Bool = false
    ) throws -> URL {
        let url = directory.appendingPathComponent(fixture.name)
        let format: AVAudioFormat
        if fixture.channels > 2 {
            let layout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_Quadraphonic))
            format = AVAudioFormat(standardFormatWithSampleRate: fixture.rate, channelLayout: layout)
        } else {
            format = try #require(AVAudioFormat(standardFormatWithSampleRate: fixture.rate, channels: AVAudioChannelCount(fixture.channels)))
        }
        var settings = format.settings
        settings[AVFormatIDKey] = fixture.codec
        if fixture.codec == kAudioFormatLinearPCM {
            settings[AVLinearPCMBitDepthKey] = 16
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = fixture.bigEndian
            settings[AVLinearPCMIsNonInterleaved] = false
        }
        let frames = Int(fixture.rate * seconds)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = buffer.frameCapacity
        let channels = try #require(buffer.floatChannelData)
        for channel in 0..<fixture.channels {
            for frame in 0..<frames {
                let tone = Float(0.2 * sin(2 * .pi * 440 * Double(frame) / fixture.rate))
                channels[channel][frame] = firstChannelOnly && channel > 0 ? 0 : tone
            }
        }
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
        file.close()
        return url
    }

    private static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sussurro-decode-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func decodeRecordingProgress(_ url: URL) async -> (result: Result<[Float], any Error>, progress: [Double]) {
        let progress = Mutex<[Double]>([])
        let result: Result<[Float], any Error>
        do {
            result = .success(try await AudioFileDecoder.decode16kMonoFloat(url: url) { fraction in
                progress.withLock { $0.append(fraction) }
            })
        } catch {
            result = .failure(error)
        }
        return (result, progress.withLock { $0 })
    }

    private static func primary(_ url: URL) async throws -> [Float]? {
        try await AudioFileDecoder.decodeWithAVAudioFile(
            url: url,
            maxDecodedSamples: AudioFileDecoder.defaultMaxDecodedSamples,
            onProgress: nil
        )
    }

    private static func truncate(_ url: URL, to fraction: Double) throws -> Int {
        let data = try Data(contentsOf: url)
        let kept = Int(Double(data.count) * fraction)
        try data.prefix(kept).write(to: url)
        return kept
    }

    @Test(arguments: [
        Fixture(name: "mono16.wav", rate: 16_000),
        Fixture(name: "stereo44.wav", rate: 44_100, channels: 2),
        Fixture(name: "stereo48.wav", channels: 2),
        Fixture(name: "mono48.aiff", bigEndian: true),
        Fixture(name: "stereo44.caf", rate: 44_100, channels: 2),
        Fixture(name: "aac.m4a", codec: kAudioFormatMPEG4AAC, rate: 44_100, channels: 2),
        Fixture(name: "clip.m4a", codec: kAudioFormatMPEG4AAC, rate: 16_000),
        Fixture(name: "alac.m4a", codec: kAudioFormatAppleLossless),
    ])
    func aWholeFileIsDecodedOnceToItsExactLength(_ fixture: Fixture) async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.write(fixture, in: directory)

        // A result here means the asset reader never runs.
        let once = try #require(try await Self.primary(url))
        #expect(once.count == 160_000)

        // The asset reader defines the right audio. Its resampler differs by up to 91 µs, which is 0.07 on
        // the louder stereo tone. Encoder padding left in, or a silent end, differs by more.
        let reference = try await AudioFileDecoder.decodeWithAssetReader(
            url: url, maxDecodedSamples: AudioFileDecoder.defaultMaxDecodedSamples, onProgress: nil
        )
        #expect(abs(reference.count - once.count) <= 16)
        let worst = zip(once, reference).map { abs($0 - $1) }.dropFirst(32).dropLast(32).max() ?? 1
        #expect(worst < 0.08)

        let (result, progress) = await Self.decodeRecordingProgress(url)
        #expect(try result.get() == once)
        #expect(progress == progress.sorted())
        #expect(progress.last == 1)
    }

    @Test func repeatedDecodesReturnTheSameSamples() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.write(Fixture(name: "long.wav", channels: 2), in: directory, seconds: 60)

        let first = try await AudioFileDecoder.decode16kMonoFloat(url: url)
        for _ in 0..<3 {
            #expect(try await AudioFileDecoder.decode16kMonoFloat(url: url) == first)
        }
    }

    /// The asset reader sums two channels at -3 dB, and both paths must sound the same to the recognizer.
    @Test(arguments: [(1, 0.2), (2, 0.2 * 2.0.squareRoot())])
    func theMixKeepsTheAssetReaderLevel(channels: Int, peak: Double) async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.write(Fixture(name: "level.wav", channels: channels), in: directory, seconds: 1)

        let samples = try await AudioFileDecoder.decode16kMonoFloat(url: url)
        let loudest = samples[1_000..<15_000].map(abs).max() ?? 0
        #expect(abs(Double(loudest) - peak) < 0.002)
    }

    @Test(arguments: [
        Fixture(name: "quad.wav", channels: 4),
        Fixture(name: "music.flac", codec: kAudioFormatFLAC),
        Fixture(name: "stream.aac", codec: kAudioFormatMPEG4AAC, rate: 44_100),
    ])
    func aFileAVAudioFileWouldGetWrongGoesToTheAssetReader(_ fixture: Fixture) async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // AVAudioConverter turns quadraphonic input into silence, so the tone sits on one channel.
        let url = try Self.write(fixture, in: directory, firstChannelOnly: true)

        #expect(try await Self.primary(url) == nil)
        let (result, progress) = await Self.decodeRecordingProgress(url)
        let samples = try result.get()
        #expect(samples.count > 155_000)
        #expect(samples[16_000..<32_000].map(abs).max() ?? 0 > 0.15)
        #expect(progress == progress.sorted())
        #expect(progress.last == 1)
    }

    @Test func anEditListKeepsItsLeadingSilence() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.write(Fixture(name: "late.m4a", codec: kAudioFormatMPEG4AAC, rate: 44_100), in: directory)
        // Nothing for two seconds, then the media from its start.
        try Self.insertEdits(in: url, addedSeconds: 2) { duration, delay in [[delay, .max, 0x10000], [duration, 0, 0x10000]] }

        #expect(try await Self.primary(url) == nil)
        let samples = try await AudioFileDecoder.decode16kMonoFloat(url: url)
        #expect(samples.count > 185_000)
        #expect(samples[..<24_000].map(abs).max() ?? 1 < 0.01)
        #expect(samples[48_000..<64_000].map(abs).max() ?? 0 > 0.15)
    }

    /// One edit as long as the media, but it plays only the first half, at half speed.
    @Test func anEditThatChangesTheSpeedGoesToTheAssetReader() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.write(Fixture(name: "slow.m4a", codec: kAudioFormatAppleLossless), in: directory)
        try Self.insertEdits(in: url) { duration, _ in [[duration, 0, 0x8000]] }

        #expect(try await Self.primary(url) == nil)
    }

    @Test func aTruncatedWAVKeepsEveryRemainingFrame() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.write(Fixture(name: "cut.wav"), in: directory)
        _ = try Self.truncate(url, to: 0.37)
        let frames = try AVAudioFile(forReading: url).length

        let (result, progress) = await Self.decodeRecordingProgress(url)
        // 48 kHz to 16 kHz, rounded up by the converter.
        #expect(try result.get().count == Int((frames + 2) / 3))
        #expect(progress == progress.sorted())
        #expect(progress.last == 1)
    }

    /// The header still promises ten seconds, so AVAudioFile fails halfway and the asset reader takes over.
    @Test func progressNeverGoesBackWhenTheAssetReaderTakesOver() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.write(Fixture(name: "cut.aiff", bigEndian: true), in: directory)
        _ = try Self.truncate(url, to: 0.5)

        await #expect(throws: (any Error).self) { _ = try await Self.primary(url) }
        let (result, progress) = await Self.decodeRecordingProgress(url)
        // The asset reader refuses this file too, so the import ends with an error.
        #expect(throws: (any Error).self) { try result.get() }
        #expect(!progress.isEmpty)
        #expect(progress == progress.sorted())
    }

    @Test(arguments: [Fixture(name: "cancel.wav"), Fixture(name: "cancel.flac", codec: kAudioFormatFLAC)])
    func cancellingStopsADecodeHalfway(_ fixture: Fixture) async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.write(fixture, in: directory, seconds: 60)

        let reports = Mutex<[Double]>([])
        let task = Task {
            try await AudioFileDecoder.decode16kMonoFloat(url: url) { fraction in
                reports.withLock { $0.append(fraction) }
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(reports.withLock { $0.count } == 1)
        #expect(reports.withLock { $0.first ?? 1 } < 0.5)
    }

    @Test(arguments: [Fixture(name: "limit.wav", channels: 2), Fixture(name: "limit.flac", codec: kAudioFormatFLAC)])
    func theSampleLimitHoldsOnBothPaths(_ fixture: Fixture) async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Self.write(fixture, in: directory)

        await #expect(throws: AudioDecodeError.self) {
            _ = try await AudioFileDecoder.decode16kMonoFloat(url: url, maxDecodedSamples: 159_000)
        }
        let samples = try await AudioFileDecoder.decode16kMonoFloat(url: url, maxDecodedSamples: 161_000)
        #expect(samples.count <= 161_000)
    }

    /// Adds an edit list. Each entry holds its length in movie time, its start in media time and its speed.
    /// Apple leaves a `free` box after `moov`, so shrinking it keeps every chunk offset in place.
    private static func insertEdits(
        in url: URL,
        addedSeconds: UInt32 = 0,
        entries: (_ duration: UInt32, _ added: UInt32) -> [[UInt32]]
    ) throws {
        var data = try Data(contentsOf: url)
        func number(at offset: Int) -> UInt32 {
            data[offset..<offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
        }
        func bytes(_ values: [UInt32]) -> Data {
            values.reduce(into: Data()) { out, value in
                withUnsafeBytes(of: value.bigEndian) { out.append(contentsOf: $0) }
            }
        }
        func box(_ name: String, from start: Int, to end: Int) throws -> Range<Int> {
            var offset = start
            while offset + 8 <= end {
                let size = Int(number(at: offset))
                if data[offset + 4..<offset + 8] == Data(name.utf8) { return offset..<offset + size }
                try #require(size >= 8)
                offset += size
            }
            return try #require(nil as Range<Int>?, "no \(name) box")
        }
        let moov = try box("moov", from: 0, to: data.count)
        let header = try box("mvhd", from: moov.lowerBound + 8, to: moov.upperBound)
        let track = try box("trak", from: moov.lowerBound + 8, to: moov.upperBound)
        let trackHeader = try box("tkhd", from: track.lowerBound + 8, to: track.upperBound)
        let free = try box("free", from: moov.upperBound, to: data.count)
        try #require(free.lowerBound == moov.upperBound)

        let added = addedSeconds * number(at: header.lowerBound + 20)
        let duration = number(at: trackHeader.lowerBound + 28)
        let list = entries(duration, added)
        let listSize = UInt32(16 + 12 * list.count)
        var edit = bytes([listSize + 8]) + Data("edts".utf8) + bytes([listSize]) + Data("elst".utf8)
        edit += bytes([0, UInt32(list.count)] + list.flatMap(\.self))
        try #require(free.count >= edit.count + 8)

        for (offset, value) in [
            (header.lowerBound + 24, number(at: header.lowerBound + 24) + added),
            (trackHeader.lowerBound + 28, duration + added),
            (track.lowerBound, UInt32(track.count + edit.count)),
            (moov.lowerBound, UInt32(moov.count + edit.count)),
        ] {
            data.replaceSubrange(offset..<offset + 4, with: bytes([value]))
        }
        data.replaceSubrange(free, with: bytes([UInt32(free.count - edit.count)]) + data[free.lowerBound + 4..<free.upperBound - edit.count])
        data.insert(contentsOf: edit, at: trackHeader.upperBound)
        try data.write(to: url)
    }
}
