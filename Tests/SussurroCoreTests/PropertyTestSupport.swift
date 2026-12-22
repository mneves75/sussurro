import Foundation
import Testing

struct SplitMix64 {
    var state: UInt64

    init(seed: UInt64) { self.state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func nextInt(_ upper: Int) -> Int { Int(next() % UInt64(upper)) }
}

func traceConformanceExitStatus<Step: Encodable>(_ trace: [Step], specName: String, options: [String] = []) throws -> Int32 {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let spec = root.appendingPathComponent("Specs/\(specName).tla")
    let file = FileManager.default.temporaryDirectory
        .appendingPathComponent("sussurro-\(specName)-\(UUID().uuidString).jsonl")
    defer { try? FileManager.default.removeItem(at: file) }

    let encoder = JSONEncoder()
    var data = Data()
    for step in trace {
        data.append(try encoder.encode(step))
        data.append(0x0A)
    }
    try data.write(to: file)

    // Use the same executable as the model check, and let failures print directly to the test log.
    let checker = try Process.run(URL(fileURLWithPath: "/usr/bin/env"),
                                  arguments: ["everystate", "conform"] + options + ["-trace", file.path, spec.path])
    checker.waitUntilExit()
    return checker.terminationStatus
}

func checkTraceConformance<Step: Encodable>(_ trace: [Step], specName: String, options: [String] = []) throws {
    let status = try traceConformanceExitStatus(trace, specName: specName, options: options)
    #expect(status == 0, "everystate conform failed for \(specName)")
}

func checkTraceRejected<Step: Encodable>(_ trace: [Step], specName: String) throws {
    let status = try traceConformanceExitStatus(trace, specName: specName)
    #expect(status != 0, "everystate conform unexpectedly accepted invalid trace for \(specName)")
}
