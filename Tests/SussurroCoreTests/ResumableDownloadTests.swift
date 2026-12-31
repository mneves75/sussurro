import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import SussurroCore

/// Answers HTTPS requests for `*.archive.test` from a script, and records each GET.
final class ArchiveServer: URLProtocol {
    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        var failure: URLError.Code?
        /// The failure waits until the client has written this many bytes, so it cannot overtake the body.
        var written: (file: URL, bytes: Int)?
        var stalls = false
        var redirect: String?
    }

    typealias Script = @Sendable (_ get: Int, _ offset: Int) -> Reply

    struct Host: Sendable {
        var script: Script
        var ranges: [String?] = []
        var sent = 0
    }

    private static let hosts = Mutex<[String: Host]>([:])

    /// Registers a script under a new host name, so tests cannot see each other's requests.
    static func url(_ script: @escaping Script) -> URL {
        let name = "\(UUID().uuidString.lowercased()).archive.test"
        hosts.withLock { $0[name] = Host(script: script) }
        return URL(string: "https://\(name)/model.zip")!
    }

    static func host(_ url: URL) -> Host {
        hosts.withLock { $0[url.host!]! }
    }

    /// Serves `archive` like a storage server with Range support, dropping the connection at each of `drops`.
    static func serving(
        _ archive: Data,
        into partial: URL? = nil,
        drops: [Int] = [],
        acceptsRanges: Bool = true,
        code: URLError.Code = .networkConnectionLost
    ) -> Script {
        { get, offset in
            var reply = Reply()
            let end = get <= drops.count ? max(drops[get - 1], offset) : archive.count
            reply.body = archive.subdata(in: offset..<end)
            reply.headers["Content-Length"] = "\(archive.count - offset)"
            // Without a type, URLSession holds the first bytes back to guess one.
            reply.headers["Content-Type"] = "application/zip"
            if acceptsRanges {
                reply.headers["Accept-Ranges"] = "bytes"
            }
            if offset > 0 {
                reply.status = 206
                reply.headers["Content-Range"] = "bytes \(offset)-\(archive.count - 1)/\(archive.count)"
            }
            reply.failure = end < archive.count ? code : nil
            reply.written = partial.map { ($0, end) }
            return reply
        }
    }

    static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ArchiveServer.self]
        return configuration
    }

    static func download(_ url: URL, _ expected: Int, to partial: URL) async throws {
        try await VerifiedArchiveInstaller.downloadVerifiedArchive(
            from: url,
            expectedBytes: Int64(expected),
            to: partial,
            configuration: configuration,
            retryDelay: .zero
        )
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.hasSuffix(".archive.test") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let name = url.host else { return }
        let range = request.value(forHTTPHeaderField: "Range")
        let offset = range.flatMap { Int($0.dropFirst("bytes=".count).dropLast()) } ?? 0
        let isHead = request.httpMethod == "HEAD"
        let reply: Reply? = Self.hosts.withLock { hosts in
            guard var host = hosts[name], !isHead else { return nil }
            host.ranges.append(range)
            let reply = host.script(host.ranges.count, offset)
            host.sent += reply.body.count
            hosts[name] = host
            return reply
        }
        let answer = reply ?? Reply()
        let response = HTTPURLResponse(
            url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers
        )!
        if let target = answer.redirect.flatMap(URL.init(string:)) {
            // Drop Range, so the test sees the client put it back.
            var next = URLRequest(url: target)
            next.httpMethod = request.httpMethod
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            // A followed redirect ends here. A refused one needs the 302 below.
            if target.scheme == "https" {
                return
            }
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        var sent = 0
        while sent < answer.body.count {
            let step = min(65_536, answer.body.count - sent)
            client?.urlProtocol(self, didLoad: answer.body.subdata(in: sent..<(sent + step)))
            sent += step
        }
        if answer.stalls {
            return
        }
        guard let failure = answer.failure else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if let written = answer.written {
            let deadline = ContinuousClock.now + .seconds(2)
            while (try? Data(contentsOf: written.file).count) ?? 0 < written.bytes, ContinuousClock.now < deadline {
                Thread.sleep(forTimeInterval: 0.001)
            }
        }
        client?.urlProtocol(self, didFailWithError: URLError(failure))
    }

    override func stopLoading() {}
}

struct ResumableDownloadTests {
    private static let archive: Data = {
        var random = SplitMix64(seed: 41)
        return Data((0..<200_003).map { _ in UInt8(truncatingIfNeeded: random.next()) })
    }()

    private func scratch() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-resume-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func bytes(_ file: URL) -> Int? {
        (try? Data(contentsOf: file))?.count
    }

    @Test func nextAttemptAsksOnlyForTheMissingBytes() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let partial = folder.appendingPathComponent("kept")
        let archive = Self.archive
        // Without Accept-Ranges there is no automatic retry, as when a person has to tap again.
        let url = ArchiveServer.url(
            ArchiveServer.serving(archive, into: partial, drops: [180_000], acceptsRanges: false)
        )

        await #expect(throws: URLError.self) {
            try await ArchiveServer.download(url, archive.count, to: partial)
        }
        #expect(bytes(partial) == 180_000)

        try await ArchiveServer.download(url, archive.count, to: partial)
        #expect(try Data(contentsOf: partial) == archive)
        #expect(ArchiveServer.host(url).ranges == [nil, "bytes=180000-"])
        #expect(ArchiveServer.host(url).sent == archive.count)

        // A finished file, as after a kill during unpacking, needs no request.
        try await ArchiveServer.download(url, archive.count, to: partial)
        #expect(ArchiveServer.host(url).ranges.count == 2)
    }

    @Test(arguments: [URLError.Code.networkConnectionLost, .timedOut])
    func threeDropsFinishWithinOneAttempt(code: URLError.Code) async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let partial = folder.appendingPathComponent("kept")
        let archive = Self.archive
        let url = ArchiveServer.url(
            ArchiveServer.serving(archive, into: partial, drops: [20_000, 100_000, 198_000], code: code)
        )

        try await ArchiveServer.download(url, archive.count, to: partial)

        #expect(try Data(contentsOf: partial) == archive)
        #expect(ArchiveServer.host(url).ranges == [nil, "bytes=20000-", "bytes=100000-", "bytes=198000-"])
        #expect(ArchiveServer.host(url).sent == archive.count)
    }

    @Test func automaticRetriesAreBoundedAndNeedProgress() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = Self.archive
        let cases: [(name: String, drops: [Int], code: URLError.Code, requests: Int, kept: Int)] = [
            ("often", [1_000, 2_000, 3_000, 4_000, 5_000], .networkConnectionLost, 4, 4_000),
            ("stuck", [0, 0], .networkConnectionLost, 1, 0),
            ("offline", [1_000], .notConnectedToInternet, 1, 1_000),
        ]

        for (name, drops, code, requests, kept) in cases {
            let partial = folder.appendingPathComponent(name)
            let url = ArchiveServer.url(ArchiveServer.serving(archive, into: partial, drops: drops, code: code))
            await #expect(throws: URLError.self) {
                try await ArchiveServer.download(url, archive.count, to: partial)
            }
            #expect(ArchiveServer.host(url).ranges.count == requests, "\(name)")
            #expect(bytes(partial) == kept, "\(name)")
        }
    }

    enum Unusable: CaseIterable, Sendable {
        case rangeIgnored, rangeNotSatisfiable, otherRange, otherTotal, keptTooLong
    }

    @Test(arguments: Unusable.allCases)
    func unusableKeptBytesStartOver(_ fault: Unusable) async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let partial = folder.appendingPathComponent("kept")
        let archive = Self.archive
        // Bytes that do not belong to the archive, so appending to them cannot go unnoticed.
        try Data(repeating: 7, count: fault == .keptTooLong ? archive.count + 1 : 50_000).write(to: partial)
        let full = ArchiveServer.serving(archive)
        let url = ArchiveServer.url { get, offset in
            var reply = full(get, fault == .rangeIgnored ? 0 : offset)
            guard offset > 0 else { return reply }
            switch fault {
            case .rangeIgnored, .keptTooLong: break
            case .rangeNotSatisfiable: reply = ArchiveServer.Reply(status: 416)
            case .otherRange: reply.headers["Content-Range"] = "bytes 0-\(archive.count - 1)/\(archive.count)"
            case .otherTotal: reply.headers["Content-Range"] = "bytes \(offset)-\(archive.count)/\(archive.count + 1)"
            }
            return reply
        }

        try await ArchiveServer.download(url, archive.count, to: partial)

        #expect(try Data(contentsOf: partial) == archive)
        let expected: [String?] = switch fault {
        case .keptTooLong: [nil]
        case .rangeIgnored: ["bytes=50000-"]
        default: ["bytes=50000-", nil]
        }
        #expect(ArchiveServer.host(url).ranges == expected)
    }

    enum WrongSize: CaseIterable, Sendable {
        case declared, tooLong, tooShort
    }

    @Test(arguments: WrongSize.allCases)
    func wrongSizeDeletesTheFileAndIsNotRetried(_ fault: WrongSize) async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let partial = folder.appendingPathComponent("kept")
        let archive = Self.archive
        let url = ArchiveServer.url { _, _ in
            var reply = ArchiveServer.Reply(headers: ["Accept-Ranges": "bytes"])
            switch fault {
            case .declared:
                reply.headers["Content-Length"] = "\(archive.count + 1)"
                reply.body = archive
            case .tooLong: reply.body = archive + Data([0])
            case .tooShort: reply.body = archive.dropLast()
            }
            return reply
        }

        await #expect {
            try await ArchiveServer.download(url, archive.count, to: partial)
        } throws: { error in
            if case .sizeMismatch = error as? VerifiedArchiveInstaller.InstallError { true } else { false }
        }
        #expect(!FileManager.default.fileExists(atPath: partial.path))
        #expect(ArchiveServer.host(url).ranges.count == 1)
    }

    /// A folder that refuses deletion must not turn a refused range into endless requests.
    @Test func refusedRangeStartsOverOnceWithoutDeletingTheFile() async throws {
        let folder = try scratch()
        let partial = folder.appendingPathComponent("kept")
        let archive = Self.archive
        try Data(repeating: 7, count: 50_000).write(to: partial)
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer {
            try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? manager.removeItem(at: folder)
        }
        let full = ArchiveServer.serving(archive)
        let url = ArchiveServer.url { get, offset in
            // The third answer ends a client that repeats itself.
            offset > 0 && get < 3 ? ArchiveServer.Reply(status: 416) : full(get, offset)
        }

        try await ArchiveServer.download(url, archive.count, to: partial)

        #expect(try Data(contentsOf: partial) == archive)
        #expect(ArchiveServer.host(url).ranges == ["bytes=50000-", nil])
    }

    @Test(arguments: [URLError.Code.networkConnectionLost, .notConnectedToInternet])
    func dropAfterTheLastByteKeepsTheWholeArchive(code: URLError.Code) async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let partial = folder.appendingPathComponent("kept")
        let archive = Self.archive
        let url = ArchiveServer.url { _, offset in
            guard offset == 0 else { return ArchiveServer.Reply(status: 416) }
            var reply = ArchiveServer.serving(archive)(1, 0)
            reply.failure = code
            reply.written = (partial, archive.count)
            return reply
        }

        try await ArchiveServer.download(url, archive.count, to: partial)

        #expect(try Data(contentsOf: partial) == archive)
        #expect(ArchiveServer.host(url).ranges == [nil])
    }

    @Test func badStatusKeepsTheBytesAndIsNotRetried() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let partial = folder.appendingPathComponent("kept")
        try Self.archive.prefix(50_000).write(to: partial)
        let url = ArchiveServer.url { _, _ in ArchiveServer.Reply(status: 503) }

        await #expect(throws: VerifiedArchiveInstaller.InstallError.badStatus(503)) {
            try await ArchiveServer.download(url, Self.archive.count, to: partial)
        }
        #expect(bytes(partial) == 50_000)
        #expect(ArchiveServer.host(url).ranges == ["bytes=50000-"])
    }

    @Test func cancelDeletesTheFileAndIsNotRetried() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let partial = folder.appendingPathComponent("kept")
        let archive = Self.archive
        let url = ArchiveServer.url { _, _ in
            ArchiveServer.Reply(headers: ["Accept-Ranges": "bytes"], body: archive.prefix(100_000), stalls: true)
        }

        let download = Task { try await ArchiveServer.download(url, archive.count, to: partial) }
        for _ in 0..<1_000 where bytes(partial) != 100_000 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(bytes(partial) == 100_000)
        download.cancel()

        await #expect(throws: (any Error).self) { try await download.value }
        #expect(!FileManager.default.fileExists(atPath: partial.path))
        #expect(ArchiveServer.host(url).ranges.count == 1)
    }

    @Test func cancelAtAnyMomentEndsWithTheArchiveOrNothing() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = Self.archive
        var random = SplitMix64(seed: 2_026_123_002)
        for round in 0..<200 {
            let url = ArchiveServer.url(ArchiveServer.serving(archive))
            let partial = folder.appendingPathComponent("\(round)")
            let download = Task { try await ArchiveServer.download(url, archive.count, to: partial) }
            try await Task.sleep(for: .microseconds(Int(random.next() % 3_000)))
            download.cancel()
            do {
                try await download.value
                #expect(try Data(contentsOf: partial) == archive, "round \(round)")
            } catch {
                #expect(!FileManager.default.fileExists(atPath: partial.path), "round \(round)")
            }
        }
    }

    @Test func redirectKeepsTheRangeAndRefusesPlainHTTP() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let partial = folder.appendingPathComponent("kept")
        let archive = Self.archive
        let storage = ArchiveServer.url(ArchiveServer.serving(archive))
        let signed = "\(storage.absoluteString)?signature=synthetic"
        let origin = ArchiveServer.url { _, _ in ArchiveServer.Reply(status: 302, redirect: signed) }
        try archive.prefix(50_000).write(to: partial)

        try await ArchiveServer.download(origin, archive.count, to: partial)

        #expect(try Data(contentsOf: partial) == archive)
        #expect(ArchiveServer.host(storage).ranges == ["bytes=50000-"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["kept"])

        let downgrade = ArchiveServer.url { _, _ in
            ArchiveServer.Reply(status: 302, redirect: "http://\(storage.host!)/model.zip")
        }
        await #expect(throws: VerifiedArchiveInstaller.InstallError.invalidBundle("download redirected to non-HTTPS URL")) {
            try await ArchiveServer.download(downgrade, archive.count, to: folder.appendingPathComponent("other"))
        }
        #expect(ArchiveServer.host(storage).ranges.count == 1)
    }

    /// Random drops, offsets and server faults. The result is either the exact archive or a prefix of it.
    @Test func randomSchedulesNeverProduceWrongBytes() async throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        var random = SplitMix64(seed: 2_026_123_001)
        for round in 0..<200 {
            let archive = Self.archive.prefix(1 + Int(random.next() % 9_000))
            let drops = (0..<Int(random.next() % 6)).map { _ in Int(random.next() % UInt64(archive.count)) }.sorted()
            let ranged = random.next() % 4 != 0
            let fault = random.next() % 4
            let advertises = random.next() % 2 == 0
            let kept = Int(random.next() % UInt64(archive.count))
            let partial = folder.appendingPathComponent("\(round)")
            let inner = ArchiveServer.serving(Data(archive), into: partial, drops: drops, acceptsRanges: advertises)
            let url = ArchiveServer.url { get, offset in
                var reply = inner(get, ranged ? offset : 0)
                if offset > 0, fault == 1 { reply = ArchiveServer.Reply(status: 416) }
                if offset > 0, fault == 2 {
                    reply.headers["Content-Range"] = "bytes */\(archive.count)"
                    reply.written = nil  // the client refuses this body
                }
                return reply
            }
            try archive.prefix(kept).write(to: partial)

            var finished = false
            for _ in 0..<8 where !finished {
                do {
                    try await ArchiveServer.download(url, archive.count, to: partial)
                    finished = true
                } catch is URLError {
                    let onDisk = try Data(contentsOf: partial)
                    #expect(archive.starts(with: onDisk), "round \(round)")
                }
            }
            #expect(finished, "round \(round)")
            #expect(try Data(contentsOf: partial) == Data(archive), "round \(round)")
        }
    }

    enum Model: CaseIterable, Sendable {
        case cohere, kirinki

        var folderName: String {
            self == .cohere ? CohereCoreMLModelStore.folderName : KirinkiCoreMLModelStore.folderName
        }

        static func sha256(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }

        func keptFile(for archive: Data, in root: URL) -> URL {
            VerifiedArchiveInstaller.keptDownloadURL(folder: folderName, sha256: Self.sha256(archive), in: root)
        }

        func lockKey(in root: URL) -> String {
            "\(root.standardizedFileURL.path)#\(folderName)"
        }

        func hasKeptDownload(in root: URL) -> Bool {
            switch self {
            case .cohere: CohereCoreMLInstaller.hasKeptDownload(in: root)
            case .kirinki: KirinkiCoreMLInstaller.hasKeptDownload(in: root)
            }
        }

        /// Installs a release of `archive`. It is not a ZIP, so `invalidBundle` means download and checksum passed.
        func install(_ archive: Data, from url: URL, in root: URL) async throws {
            let sha = Self.sha256(archive)
            let size = Int64(archive.count)
            let fetch: @Sendable (URL) async throws -> Void = {
                try await ArchiveServer.download(url, archive.count, to: $0)
            }
            switch self {
            case .cohere:
                let release = CohereCoreMLModelStore.Release(id: "r", asset: "r.zip", bytes: size, sha256: sha)
                _ = try await CohereCoreMLInstaller.install(release: release, root: root, fetch: fetch)
            case .kirinki:
                let release = KirinkiCoreMLModelStore.Release(id: "r", asset: "r.zip", bytes: size, sha256: sha)
                _ = try await KirinkiCoreMLInstaller.install(release: release, root: root, fetch: fetch)
            }
        }

        func discard(in root: URL) async throws {
            switch self {
            case .cohere: try await CohereCoreMLInstaller.discardKeptDownload(in: root)
            case .kirinki: try await KirinkiCoreMLInstaller.discardKeptDownload(in: root)
            }
        }

        func remove(in root: URL) async throws {
            switch self {
            case .cohere: try await CohereCoreMLInstaller.removeInstalled(in: root)
            case .kirinki: try await KirinkiCoreMLInstaller.removeInstalled(in: root)
            }
        }
    }

    private func names(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
    }

    private func isUnzipFailure(_ error: any Error) -> Bool {
        if case .invalidBundle = error as? VerifiedArchiveInstaller.InstallError { true } else { false }
    }

    @Test(arguments: Model.allCases)
    func installerKeepsOneDownloadPerReleaseUntilItIsUseless(_ model: Model) async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = Self.archive
        let newer = Data(archive.reversed())
        func dropped(_ data: Data) -> URL {
            let kept = model.keptFile(for: data, in: root)
            return ArchiveServer.url(ArchiveServer.serving(data, into: kept, drops: [150_000], acceptsRanges: false))
        }

        // A dropped connection leaves one file, and the next attempt uses it and then deletes it.
        let url = dropped(archive)
        await #expect(throws: URLError.self) { try await model.install(archive, from: url, in: root) }
        #expect(try names(root) == [model.keptFile(for: archive, in: root).lastPathComponent])
        await #expect { try await model.install(archive, from: url, in: root) } throws: { isUnzipFailure($0) }
        #expect(ArchiveServer.host(url).ranges == [nil, "bytes=150000-"])
        #expect(ArchiveServer.host(url).sent == archive.count)
        #expect(try names(root).isEmpty)

        // Another release replaces the kept file of the old one.
        await #expect(throws: URLError.self) { try await model.install(archive, from: dropped(archive), in: root) }
        await #expect(throws: URLError.self) { try await model.install(newer, from: dropped(newer), in: root) }
        #expect(try names(root) == [model.keptFile(for: newer, in: root).lastPathComponent])

        // Removing the model removes the kept file.
        try await model.remove(in: root)
        #expect(try names(root).isEmpty)
    }

    #if os(macOS)
    /// `flock` belongs to the open file, so a second descriptor here acts like a second copy of the app.
    @Test(arguments: Model.allCases)
    func anotherProcessKeepsItsDownload(_ model: Model) async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = Self.archive
        let kept = model.keptFile(for: archive, in: root)
        try archive.prefix(50_000).write(to: kept)
        let url = ArchiveServer.url(ArchiveServer.serving(archive))
        let lockFile = VerifiedArchiveInstaller.processLockURL(key: model.lockKey(in: root))
        defer { try? FileManager.default.removeItem(at: lockFile) }
        let other = open(lockFile.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        try #require(other >= 0 && flock(other, LOCK_EX | LOCK_NB) == 0)

        let busy = VerifiedArchiveInstaller.InstallError.operationInProgress
        await #expect(throws: busy) { try await model.install(archive, from: url, in: root) }
        await #expect(throws: busy) { try await model.remove(in: root) }
        #expect(bytes(kept) == 50_000)
        #expect(ArchiveServer.host(url).ranges.isEmpty)

        close(other)
        try await model.remove(in: root)
        #expect(try names(root).isEmpty)
    }
    #endif

    @Test(arguments: Model.allCases)
    func keptDownloadIsReportedUntilItIsRemoved(_ model: Model) async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!model.hasKeptDownload(in: root))
        try Data(count: 1).write(to: model.keptFile(for: Self.archive, in: root))
        #expect(model.hasKeptDownload(in: root))
        for other in Model.allCases where other != model {
            #expect(!other.hasKeptDownload(in: root))
        }
        // Another copy of the app may have finished an install meanwhile. Discarding must leave it alone.
        let installed = root.appendingPathComponent(model.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        try await model.discard(in: root)
        #expect(!model.hasKeptDownload(in: root))
        #expect(try names(root) == [model.folderName])
    }

    @Test(arguments: Model.allCases)
    func failedDiscardIsReported(_ model: Model) async throws {
        let root = try scratch()
        try Data(count: 1).write(to: model.keptFile(for: Self.archive, in: root))
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer {
            try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? manager.removeItem(at: root)
        }
        await #expect(throws: CocoaError.self) { try await model.discard(in: root) }
        #expect(model.hasKeptDownload(in: root))
    }

    @Test(arguments: Model.allCases)
    func failedChecksumDeletesTheKeptFileSoTheNextAttemptIsClean(_ model: Model) async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = Self.archive
        try Data(repeating: 7, count: 50_000).write(to: model.keptFile(for: archive, in: root))
        let url = ArchiveServer.url(ArchiveServer.serving(archive))

        await #expect(throws: VerifiedArchiveInstaller.InstallError.checksumMismatch) {
            try await model.install(archive, from: url, in: root)
        }
        #expect(try names(root).isEmpty)
        await #expect { try await model.install(archive, from: url, in: root) } throws: { isUnzipFailure($0) }
        #expect(ArchiveServer.host(url).ranges == ["bytes=50000-", nil])
    }
}
