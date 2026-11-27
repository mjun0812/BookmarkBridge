import Darwin
import Foundation

enum FramedTransport {
    static let requestLimit = 64 * 1024 * 1024
    static let responseLimit = 1024 * 1024

    static func receive(from fd: Int32, limit: Int) throws -> Data {
        let header = try readExactly(4, from: fd)
        let length = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        guard length > 0, length <= limit else { throw AcquisitionError.transport }
        return try readExactly(Int(length), from: fd)
    }

    private static func readExactly(_ count: Int, from fd: Int32) throws -> Data {
        var bytes = Data(count: count)
        try bytes.withUnsafeMutableBytes { buffer in
            var offset = 0
            while offset < count {
                let size = Darwin.read(fd, buffer.baseAddress!.advanced(by: offset), count - offset)
                if size < 0, errno == EINTR { continue }
                guard size > 0 else { throw AcquisitionError.transport }
                offset += size
            }
        }
        return bytes
    }

    static func send(_ body: Data, to fd: Int32, limit: Int) throws {
        guard !body.isEmpty, body.count <= limit else { throw AcquisitionError.transport }
        var size = UInt32(body.count)
        let frame = withUnsafeBytes(of: &size) { Data($0) } + body
        try frame.withUnsafeBytes { buffer in
            var offset = 0
            while offset < frame.count {
                let size = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), frame.count - offset)
                if size < 0, errno == EINTR { continue }
                guard size > 0 else { throw AcquisitionError.transport }
                offset += size
            }
        }
    }

    static func socketAddress(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { throw AcquisitionError.transport }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: Array(path.utf8) + [0])
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }

    static func configure(_ fd: Int32) throws {
        guard fd >= 0 else { throw AcquisitionError.transport }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
    }

    static func checkPeer(_ fd: Int32) throws {
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { throw AcquisitionError.transport }
    }

    static func connect(to path: String) throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        do {
            try configure(fd)
            var address = try socketAddress(path)
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard result == 0 else { throw AcquisitionError.transport }
            try checkPeer(fd)
            return fd
        } catch { if fd >= 0 { Darwin.close(fd) }; throw error }
    }
}

final class IPCServer {
    private let fd: Int32
    private let path: String

    init(path: String) throws {
        self.path = path
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attrs = try FileManager.default.attributesOfItem(atPath: directory.path)
        guard (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else { throw AcquisitionError.transport }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        do {
            try FramedTransport.configure(fd)
            var address = try FramedTransport.socketAddress(path)
            func bindSocket() -> Int32 {
                withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                    }
                }
            }
            if bindSocket() != 0 {
                guard errno == EADDRINUSE else { throw AcquisitionError.transport }
                if let live = try? FramedTransport.connect(to: path) {
                    Darwin.close(live)
                    throw AcquisitionError.transport
                }
                guard errno == ECONNREFUSED || errno == ENOENT else { throw AcquisitionError.transport }
                Darwin.unlink(path)
                guard bindSocket() == 0 else { throw AcquisitionError.transport }
            }
            guard Darwin.chmod(path, 0o600) == 0, Darwin.listen(fd, 4) == 0 else { throw AcquisitionError.transport }
        } catch { Darwin.close(fd); throw error }
    }

    /// A nil reply hands the connection over to the handler, which keeps it open to write to later and closes it itself.
    func run(handle: @escaping @Sendable (Data, IPCConnection) async -> Data?) {
        let listeningFD = fd
        DispatchQueue(label: "BookmarkBridge.IPC").async {
            while true {
                let client = Darwin.accept(listeningFD, nil, nil)
                if client < 0 { return }
                do {
                    let connection = try IPCConnection(fd: client)
                    try FramedTransport.checkPeer(client)
                    let request = try FramedTransport.receive(from: client, limit: FramedTransport.requestLimit)
                    Task {
                        guard let response = await handle(request, connection) else { return }
                        try? connection.send(response)
                        connection.close()
                    }
                } catch {
                    Darwin.close(client)
                }
            }
        }
    }

    func stop() {
        Darwin.shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
        Darwin.unlink(path)
    }
}

/// One accepted connection. A connection kept open is written to from another thread than the one that accepted it,
/// so writing and closing are serialized, and closing twice does nothing. The socket options are set here, so writing
/// after the other side closed fails instead of raising SIGPIPE, whoever made the socket.
final class IPCConnection: @unchecked Sendable {
    private let fd: Int32
    private let lock = NSLock()
    private var closed = false

    init(fd: Int32) throws {
        try FramedTransport.configure(fd)
        self.fd = fd
    }

    func send(_ body: Data) throws {
        try lock.withLock {
            guard !closed else { throw AcquisitionError.transport }
            try FramedTransport.send(body, to: fd, limit: FramedTransport.responseLimit)
        }
    }

    func close() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            Darwin.close(fd)
        }
    }
}
