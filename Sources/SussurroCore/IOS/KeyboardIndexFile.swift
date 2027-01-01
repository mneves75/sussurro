import Darwin
import Foundation
import MachO
import zlib

/// Immutable backing memory for a keyboard index: either a heap buffer owned by this process
/// or a read-only `mmap` mapping whose clean pages do not count against iOS Jetsam dirty RAM.
final class IndexMemory: Sendable {
    nonisolated(unsafe) let base: UnsafeMutableRawPointer
    let length: Int
    private let isMapped: Bool

    init(allocated base: UnsafeMutableRawPointer, length: Int) {
        self.base = base
        self.length = length
        self.isMapped = false
    }

    /// Maps a regular file (never following symlinks) for reading. Clean pages stay outside Jetsam dirty RAM.
    init?(mapping path: String) {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 0,
              let start = mmap(nil, Int(info.st_size), PROT_READ, MAP_PRIVATE, fd, 0),
              start != MAP_FAILED else { return nil }
        self.base = start
        self.length = Int(info.st_size)
        self.isMapped = true
    }

    deinit {
        if isMapped { munmap(base, length) } else { base.deallocate() }
    }
}

/// Immutable typed view over an `IndexMemory` slice. Bounds-checked just like `Array`.
struct IndexColumn<Element: BitwiseCopyable & Sendable>: Sendable {
    nonisolated(unsafe) private let buffer: UnsafeBufferPointer<Element>
    private let memory: IndexMemory

    init(taking start: UnsafeMutablePointer<Element>, count: Int) {
        self.memory = IndexMemory(allocated: UnsafeMutableRawPointer(start), length: count * MemoryLayout<Element>.stride)
        self.buffer = UnsafeBufferPointer(start: start, count: count)
    }

    init(copying array: [Element]) {
        let n = array.count
        let ptr = UnsafeMutablePointer<Element>.allocate(capacity: max(n, 1))
        if n > 0 {
            array.withUnsafeBufferPointer { src in
                if let base = src.baseAddress {
                    ptr.initialize(from: base, count: n)
                }
            }
        }
        self.init(taking: ptr, count: n)
    }

    fileprivate init(_ memory: IndexMemory, offset: Int, count: Int) {
        self.memory = memory
        self.buffer = UnsafeBufferPointer(
            start: (memory.base + offset).bindMemory(to: Element.self, capacity: count),
            count: count
        )
    }

    var count: Int { buffer.count }
    var isEmpty: Bool { buffer.isEmpty }

    @inline(__always) subscript(index: Int) -> Element {
        precondition(UInt(bitPattern: index) < UInt(bitPattern: buffer.count))
        return withExtendedLifetime(memory) { buffer[index] }
    }

    @inline(__always) func withUnsafeBufferPointer<R>(_ body: (UnsafeBufferPointer<Element>) -> R) -> R {
        withExtendedLifetime(memory) { body(buffer) }
    }
}

/// Persists and memory-maps the compiled `KeyboardLexicon` columns in the extension's Caches directory.
/// Keyed by format version, Mach-O `LC_UUID`, and the length + CRC-32 of both word lists;
/// payload length and CRC-32 are validated before any column is bound.
enum KeyboardIndexFile {
    static let version: UInt32 = 2
    private static let magic = Array("SRKBIDX\0".utf8)

    private static let binaryUUID: [UInt8]? = {
        let header = #dsohandle.assumingMemoryBound(to: mach_header_64.self)
        var command = #dsohandle + MemoryLayout<mach_header_64>.size
        for _ in 0..<header.pointee.ncmds {
            let load = command.load(as: load_command.self)
            if load.cmd == LC_UUID {
                return withUnsafeBytes(of: command.load(as: uuid_command.self).uuid) { Array($0) }
            }
            command += Int(load.cmdsize)
        }
        return nil
    }()

    static func key(portuguese: Data, english: Data) -> Data? {
        guard let binaryUUID else { return nil }
        var key = Data(magic)
        func append<T: BitwiseCopyable>(_ value: T) { withUnsafeBytes(of: value) { key.append(contentsOf: $0) } }
        append(version)
        append(UInt32(0))
        key.append(contentsOf: binaryUUID)
        for list in [portuguese, english] {
            append(UInt64(list.count))
            append(list.withUnsafeBytes { checksum($0) })
            append(UInt32(0))
        }
        return key
    }

    private static func checksum(_ bytes: UnsafeRawBufferPointer, after start: UInt32 = 0) -> UInt32 {
        guard let base = bytes.baseAddress, !bytes.isEmpty else { return start }
        return UInt32(crc32_z(uLong(start), base.assumingMemoryBound(to: Bytef.self), bytes.count))
    }

    static func read(_ url: URL, key: Data) -> Reader? {
        let header = key.count + 16
        guard let memory = IndexMemory(mapping: url.path), memory.length >= header,
              UnsafeRawBufferPointer(start: memory.base, count: key.count).elementsEqual(key),
              memory.base.load(fromByteOffset: key.count, as: UInt64.self) == UInt64(memory.length - header),
              memory.base.load(fromByteOffset: key.count + 8, as: UInt32.self)
                  == checksum(UnsafeRawBufferPointer(start: memory.base + header, count: memory.length - header))
        else { return nil }
        return Reader(memory: memory, offset: header)
    }

    /// Writes beside `url` and renames atomically, so a reader sees a whole file or none.
    @discardableResult
    static func write(to url: URL, key: Data, _ body: (inout Writer) -> Void) -> Bool {
        let folder = url.deletingLastPathComponent(), name = url.lastPathComponent
        // Clean stale unfinished temp files from a killed extension while leaving recent writes intact.
        for entry in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where entry.hasPrefix(name + ".") && entry.hasSuffix(".tmp") {
            var info = stat()
            let path = folder.appendingPathComponent(entry).path
            if lstat(path, &info) == 0, time(nil) - info.st_mtimespec.tv_sec > 3_600 { unlink(path) }
        }
        let temporary = folder.appendingPathComponent("\(name).\(UUID().uuidString).tmp").path
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return false }
        var writer = Writer(descriptor: fd)
        let header = key.count + 16
        writer.failed = lseek(fd, off_t(header), SEEK_SET) != off_t(header)
        body(&writer)
        var head = key
        withUnsafeBytes(of: UInt64(writer.length)) { head.append(contentsOf: $0) }
        withUnsafeBytes(of: writer.checksum) { head.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(0)) { head.append(contentsOf: $0) }
        let wroteHeader = head.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) == $0.count }
        let closed = close(fd) == 0
        guard !writer.failed, wroteHeader, closed, rename(temporary, url.path) == 0 else {
            unlink(temporary)
            return false
        }
        return true
    }

    struct Writer {
        fileprivate let descriptor: Int32
        fileprivate var failed = false
        fileprivate var length = 0
        fileprivate var checksum: UInt32 = 0

        private mutating func put(_ bytes: UnsafeRawBufferPointer) {
            var done = 0
            while !failed, done < bytes.count {
                let written = Darwin.write(descriptor, bytes.baseAddress! + done, bytes.count - done)
                if written > 0 { done += written } else if written == 0 || errno != EINTR { failed = true }
            }
            checksum = KeyboardIndexFile.checksum(bytes, after: checksum)
            length += bytes.count
        }

        mutating func append<T: BitwiseCopyable>(_ elements: UnsafeBufferPointer<T>) {
            withUnsafeBytes(of: UInt64(elements.count)) { put($0) }
            let bytes = UnsafeRawBufferPointer(elements)
            put(bytes)
            let pad = (8 - bytes.count % 8) % 8
            if pad > 0 {
                withUnsafeBytes(of: UInt64(0)) { put(UnsafeRawBufferPointer(rebasing: $0[..<pad])) }
            }
        }
    }

    struct Reader {
        fileprivate let memory: IndexMemory
        fileprivate var offset: Int

        mutating func column<T: BitwiseCopyable & Sendable>(_ type: T.Type = T.self) -> IndexColumn<T>? {
            guard memory.length - offset >= 8 else { return nil }
            let count = memory.base.load(fromByteOffset: offset, as: UInt64.self)
            offset += 8
            let stride = MemoryLayout<T>.stride
            guard count <= UInt64((memory.length - offset) / stride) else { return nil }
            let padded = (Int(count) * stride + 7) & ~7
            guard padded <= memory.length - offset else { return nil }
            defer { offset += padded }
            return IndexColumn(memory, offset: offset, count: Int(count))
        }

        var isAtEnd: Bool { offset == memory.length }
    }
}
