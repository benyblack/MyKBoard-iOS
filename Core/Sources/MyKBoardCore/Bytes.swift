import Foundation

/// Read-only bytes that stay where they are. A file is mapped rather than loaded: the system reads the parts
/// that are used and can drop them again, so they don't count towards the little memory a keyboard may use.
final class Bytes: @unchecked Sendable {
    let raw: UnsafeRawBufferPointer
    private let mapped: Bool

    init(file: URL) throws {
        let fd = open(file.path, O_RDONLY)
        guard fd >= 0 else { throw CocoaError(.fileNoSuchFile) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_size > 0,
              let start = mmap(nil, Int(info.st_size), PROT_READ, MAP_PRIVATE, fd, 0), start != MAP_FAILED
        else { throw CocoaError(.fileReadUnknown) }
        raw = UnsafeRawBufferPointer(start: start, count: Int(info.st_size))
        mapped = true
    }

    init(copying bytes: [UInt8]) {
        let copy = UnsafeMutableRawBufferPointer.allocate(byteCount: max(1, bytes.count), alignment: 8)
        copy.copyBytes(from: bytes)
        raw = UnsafeRawBufferPointer(rebasing: copy[0..<bytes.count])
        mapped = false
    }

    deinit {
        if mapped { munmap(UnsafeMutableRawPointer(mutating: raw.baseAddress!), raw.count) }
        else { UnsafeMutableRawPointer(mutating: raw.baseAddress!).deallocate() }
    }

    // The tables are big-endian.
    @inline(__always) func int32(_ at: Int) -> Int { Int(Int32(bigEndian: raw.loadUnaligned(fromByteOffset: at, as: Int32.self))) }
    @inline(__always) func uint16(_ at: Int) -> Int { Int(UInt16(bigEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt16.self))) }
    @inline(__always) func uint8(_ at: Int) -> Int { Int(raw[at]) }
}

public enum TableError: Error { case wrongFormat(String) }
