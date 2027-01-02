import Foundation
import MachO
import zlib

/// Memory behind the columns of a keyboard index: one array this process built, or the mapped index file.
final class IndexMemory: Sendable {
    nonisolated(unsafe) let base: UnsafeMutableRawPointer
    let length: Int
    private let isMapped: Bool

    init(allocated base: UnsafeMutableRawPointer, length: Int) {
        (self.base, self.length, isMapped) = (base, length, false)
    }

    /// Maps a regular file for reading. Its pages stay clean, so iOS does not count them against the memory limit.
    init?(mapping path: String) {
        let descriptor = open(path, O_RDONLY | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0,
              let start = mmap(nil, Int(info.st_size), PROT_READ, MAP_PRIVATE, descriptor, 0), start != MAP_FAILED
        else { return nil }
        (base, length, isMapped) = (start, Int(info.st_size), true)
    }

    deinit {
        if isMapped { munmap(base, length) } else { base.deallocate() }
    }
}

/// Immutable elements of a keyboard index. Reading past the end traps, as it does for an array.
struct IndexColumn<Element: BitwiseCopyable & Sendable>: Sendable {
    nonisolated(unsafe) private let buffer: UnsafeBufferPointer<Element>
    private let memory: IndexMemory

    /// Takes over memory from `UnsafeMutablePointer.allocate` whose first `count` elements are written.
    init(taking start: UnsafeMutablePointer<Element>, count: Int) {
        memory = IndexMemory(allocated: UnsafeMutableRawPointer(start), length: count * MemoryLayout<Element>.stride)
        buffer = UnsafeBufferPointer(start: start, count: count)
    }

    /// The caller checks that the elements lie inside `memory` and are aligned.
    fileprivate init(_ memory: IndexMemory, offset: Int, count: Int) {
        self.memory = memory
        buffer = UnsafeBufferPointer(start: (memory.base + offset).bindMemory(to: Element.self, capacity: count), count: count)
    }

    var count: Int { buffer.count }
    var isEmpty: Bool { buffer.isEmpty }

    @inline(__always) subscript(index: Int) -> Element {
        precondition(UInt(bitPattern: index) < UInt(bitPattern: buffer.count))
        return buffer[index]
    }

    subscript(range: Range<Int>) -> Slice<UnsafeBufferPointer<Element>> {
        precondition(range.lowerBound >= 0 && range.upperBound <= buffer.count)
        return buffer[range]
    }

    @inline(__always) func withUnsafeBufferPointer<R>(_ body: (UnsafeBufferPointer<Element>) -> R) -> R {
        withExtendedLifetime(memory) { body(buffer) }
    }
}

/// The keyboard index, saved by one launch so that the next ones map it instead of building it.
///
/// A header names the layout, the binary and both word lists, then gives the length and CRC-32 of the rest. The rest is
/// a sequence of counted arrays, each padded to 8 bytes. A file that differs in any of this is ignored and replaced.
enum KeyboardIndexFile {
    static let version: UInt32 = 2
    private static let magic = Array("SRKBIDX\0".utf8)
    /// The linker derives it from the code, so an index saved by another build is never read.
    private static let binary: [UInt8]? = {
        let header = #dsohandle.assumingMemoryBound(to: mach_header_64.self)
        var command = #dsohandle + MemoryLayout<mach_header_64>.size
        for _ in 0..<header.pointee.ncmds {
            let load = command.load(as: load_command.self)
            if load.cmd == LC_UUID { return withUnsafeBytes(of: command.load(as: uuid_command.self).uuid) { Array($0) } }
            command += Int(load.cmdsize)
        }
        return nil
    }()

    /// The part of the header that must match, or nil when this binary cannot be told apart from others.
    static func key(portuguese: Data, english: Data) -> Data? {
        guard let binary else { return nil }
        var key = Data(magic)
        func append<T: BitwiseCopyable>(_ value: T) { withUnsafeBytes(of: value) { key.append(contentsOf: $0) } }
        append(version)
        append(UInt32(0))
        key.append(contentsOf: binary)
        for list in [portuguese, english] {
            append(UInt64(list.count))
            append(list.withUnsafeBytes { checksum($0) })
            append(UInt32(0))
        }
        return key
    }

    private static func checksum(_ bytes: UnsafeRawBufferPointer, after start: UInt32 = 0) -> UInt32 {
        guard let base = bytes.baseAddress else { return start }
        return UInt32(crc32_z(uLong(start), base.assumingMemoryBound(to: Bytef.self), bytes.count))
    }

    /// The file’s arrays, or nil unless the header matches `key` and the rest is intact.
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

    /// Writes beside `url` and renames, so a reader sees a whole file or none. A failure leaves `url` as it was.
    @discardableResult
    static func write(to url: URL, key: Data, _ body: (inout Writer) -> Void) -> Bool {
        let folder = url.deletingLastPathComponent(), name = url.lastPathComponent
        // A keyboard that was killed while writing leaves its unfinished file behind. A recent one may still be in use.
        for entry in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where entry.hasPrefix(name + ".") && entry.hasSuffix(".tmp") {
            var info = stat()
            let path = folder.appendingPathComponent(entry).path
            if lstat(path, &info) == 0, time(nil) - info.st_mtimespec.tv_sec > 3_600 { unlink(path) }
        }
        let temporary = folder.appendingPathComponent("\(name).\(UUID().uuidString).tmp").path
        let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { return false }
        var writer = Writer(descriptor: descriptor)
        let header = key.count + 16
        writer.failed = lseek(descriptor, off_t(header), SEEK_SET) != off_t(header)
        body(&writer)
        var head = key
        withUnsafeBytes(of: UInt64(writer.length)) { head.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt64(writer.checksum)) { head.append(contentsOf: $0) }
        let wroteHeader = head.withUnsafeBytes { pwrite(descriptor, $0.baseAddress, $0.count, 0) == $0.count }
        let closed = close(descriptor) == 0
        guard !writer.failed, wroteHeader, closed, rename(temporary, url.path) == 0 else {
            unlink(temporary)
            return false
        }
        return true
    }

    /// Streams arrays to the file without a second copy of them in memory.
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
            withUnsafeBytes(of: UInt64(0)) { put(UnsafeRawBufferPointer(rebasing: $0[..<((8 - bytes.count % 8) % 8)])) }
        }
    }

    struct Reader {
        fileprivate let memory: IndexMemory
        fileprivate var offset: Int

        /// The next array, or nil when it does not fit in the file.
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
