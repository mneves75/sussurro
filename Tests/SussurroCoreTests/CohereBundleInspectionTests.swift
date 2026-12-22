import Foundation
import SussurroCore
import Testing

struct CohereBundleInspectionTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-bundle-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func touch(_ url: URL, data: Data = Data("{}".utf8)) throws {
        try data.write(to: url)
    }

    @Test func inspectsStandardFP16WithAndWithoutAlignmentHeads() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let indexJSON = """
        {
          "config": { "encoder": { "layers": 24, "dim": 768 } },
          "tensors": {
            "enc.0.ff1.gu.w": { "dtype": "f16" },
            "dec.0.self.qkv.w": { "dtype": "f16" },
            "align.ctc.w": { "dtype": "f16" }
          }
        }
        """
        try touch(dir.appendingPathComponent("weights.bin"), data: Data([0x00]))
        try touch(dir.appendingPathComponent("vocab.json"), data: Data("[]".utf8))
        try touch(dir.appendingPathComponent("index.json"), data: Data(indexJSON.utf8))

        // Without alignment.json (--skip-alignment style): still valid, timestamps disabled.
        let withoutAlign = CohereMetalActor.inspectModelFolder(dir)
        #expect(withoutAlign.hasRequiredWeights)
        #expect(withoutAlign.missingFiles.isEmpty)
        #expect(withoutAlign.bundleKind == .standardFP16)
        #expect(withoutAlign.hasWordTimestamps == false)
        #expect(withoutAlign.supportsDecoderPrecisionSelection)

        // With alignment.json: timestamps enabled.
        try touch(dir.appendingPathComponent("alignment.json"), data: Data("{}".utf8))
        let withAlign = CohereMetalActor.inspectModelFolder(dir)
        #expect(withAlign.hasRequiredWeights)
        #expect(withAlign.bundleKind == .standardFP16)
        #expect(withAlign.hasWordTimestamps)
    }

    @Test func inspectsQuantizedNanoBundleAndLocksDecoderSelection() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let indexJSON = """
        {
          "config": { "encoder": { "layers": 24, "dim": 768 } },
          "tensors": {
            "enc.0.ff1.gu.w": { "dtype": "i8" },
            "dec.0.self.qkv.w": { "dtype": "q4" },
            "align.ctc.w": { "dtype": "f16" }
          }
        }
        """
        try touch(dir.appendingPathComponent("weights.bin"), data: Data([0x00]))
        try touch(dir.appendingPathComponent("vocab.json"), data: Data("[]".utf8))
        try touch(dir.appendingPathComponent("alignment.json"), data: Data("{}".utf8))
        try touch(dir.appendingPathComponent("index.json"), data: Data(indexJSON.utf8))

        let status = CohereMetalActor.inspectModelFolder(dir)
        #expect(status.hasRequiredWeights)
        #expect(status.bundleKind == .quantized)
        #expect(status.hasPreQuantizedDecoder)
        #expect(status.supportsDecoderPrecisionSelection == false)
        #expect(status.hasWordTimestamps)
    }

    @Test func inspectsCompact3BitBundle() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        try touch(dir.appendingPathComponent("compact.json"), data: Data("{}".utf8))
        try touch(dir.appendingPathComponent("weights.compact.bin"), data: Data([0x00]))
        try touch(dir.appendingPathComponent("vocab.json"), data: Data("[]".utf8))

        let status = CohereMetalActor.inspectModelFolder(dir)
        #expect(status.hasRequiredWeights)
        #expect(status.missingFiles.isEmpty)
        #expect(status.bundleKind == .compact3Bit)
        #expect(status.hasWordTimestamps == false)
        #expect(status.supportsNeuralEngine == false)
        #expect(status.supportsDecoderPrecisionSelection == false)
    }

    /// cohere-metal 6a63cfa refuses beam search unless the decoder embedding is Q4 or trellis-coded.
    @Test(arguments: [("q4_g32", true), ("tr3_g64", true), ("nf4_g64", false), ("nf3_g64", false), (nil, false)] as [(String?, Bool)])
    func compactBeamSearchFollowsDecoderFormat(dtype: String?, expected: Bool) throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let manifest = dtype.map { #"{"tensors":{"dec.embed":{"dtype":"\#($0)"}}}"# } ?? "{}"
        try touch(dir.appendingPathComponent("compact.json"), data: Data(manifest.utf8))
        try touch(dir.appendingPathComponent("weights.compact.bin"), data: Data([0x00]))
        try touch(dir.appendingPathComponent("vocab.json"), data: Data("[]".utf8))

        #expect(CohereMetalActor.inspectModelFolder(dir).supportsBeamSearch == expected)
    }

    @Test func inspectsFull215BBundleWithoutAlignmentOrANE() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let indexJSON = """
        {
          "config": { "encoder": { "layers": 48, "dim": 1280 } },
          "tensors": {
            "enc.0.ff1.gu.w": { "dtype": "f16" },
            "dec.0.self.qkv.w": { "dtype": "f16" }
          }
        }
        """
        try touch(dir.appendingPathComponent("weights.bin"), data: Data([0x00]))
        try touch(dir.appendingPathComponent("vocab.json"), data: Data("[]".utf8))
        try touch(dir.appendingPathComponent("index.json"), data: Data(indexJSON.utf8))
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("encoder.mlmodelc", isDirectory: true),
            withIntermediateDirectories: true
        )

        try touch(dir.appendingPathComponent("alignment.json"), data: Data("{}".utf8))
        let status = CohereMetalActor.inspectModelFolder(dir)
        #expect(status.hasRequiredWeights)
        #expect(status.bundleKind == .full215B)
        #expect(status.hasWordTimestamps == false)
        #expect(status.supportsNeuralEngine == false)

        let indexWithAlign = """
        {
          "config": { "encoder": { "layers": 48, "dim": 1280 } },
          "tensors": {
            "enc.0.ff1.gu.w": { "dtype": "f16" },
            "dec.0.self.qkv.w": { "dtype": "f16" },
            "align.ctc.w": { "dtype": "f16" }
          }
        }
        """
        try touch(dir.appendingPathComponent("index.json"), data: Data(indexWithAlign.utf8))
        let statusWithAlign = CohereMetalActor.inspectModelFolder(dir)
        #expect(statusWithAlign.bundleKind == .full215B)
        #expect(statusWithAlign.hasWordTimestamps == true)
        #expect(statusWithAlign.supportsNeuralEngine == false)
        #expect(status.supportsDecoderPrecisionSelection)
    }

    @Test func reportsMissingFilesWhenIncomplete() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        try touch(dir.appendingPathComponent("weights.bin"), data: Data([0x00]))

        let status = CohereMetalActor.inspectModelFolder(dir)
        #expect(status.hasRequiredWeights == false)
        #expect(status.missingFiles.contains("index.json"))
        #expect(status.missingFiles.contains("vocab.json"))
        #expect(!status.missingFiles.contains("alignment.json"))
    }

    @Test func appSettingsBackwardCompatibleDecodeAndRoundTrip() throws {
        let legacyV2JSON = """
        {
          "language": "pt",
          "transcriptMode": "clean",
          "quantization": "int4",
          "encoderPreference": "gpu",
          "polishMode": "off",
          "wordTimestampsEnabled": true,
          "settingsVersion": 2
        }
        """
        let decodedLegacy = try JSONDecoder().decode(AppSettings.self, from: Data(legacyV2JSON.utf8))
        #expect(decodedLegacy.modelVariant == .nano)
        #expect(decodedLegacy.beamSearchEnabled == false)
        #expect(decodedLegacy.quantization == .int4)

        var updated = decodedLegacy
        updated.modelVariant = .nanoCompact
        updated.quantization = .balanced
        updated.beamSearchEnabled = true

        let encoded = try JSONEncoder().encode(updated)
        let roundTripped = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(roundTripped.modelVariant == .nanoCompact)
        #expect(roundTripped.quantization == .balanced)
        #expect(roundTripped.beamSearchEnabled == true)
    }
}
