import CryptoKit
import Foundation

private let maxRequestSize: UInt32 = 64 * 1024 * 1024

private struct Request: Decodable {
    let protocolVersion: Int
    let requestId: UUID
    let type: Kind
    let payload: SnapshotPayload?

    enum Kind: String, Decodable {
        case ping
        case snapshot
    }
}

private struct Bookmark: Decodable {
    let id: String
    let url: String?
    let children: [Bookmark]?

    var nodeCount: Int { 1 + (children ?? []).reduce(0) { $0 + $1.nodeCount } }
    var bookmarkCount: Int { (url == nil ? 0 : 1) + (children ?? []).reduce(0) { $0 + $1.bookmarkCount } }
}

private struct SnapshotPayload: Decodable {
    let nodes: [Bookmark]
}

private struct Response: Encodable {
    let protocolVersion = 1
    let requestId: UUID
    let type: String
    let origin: String
    let nodeCount: Int?
    let bookmarkCount: Int?
    let requestSHA256: String?
}

private enum HostError: Error {
    case missingOrigin
    case incompleteFrame
    case invalidLength
    case unsupportedVersion
    case missingSnapshot
}

private func readExactly(_ count: Int) throws -> Data {
    var bytes = Data()
    while bytes.count < count {
        guard let chunk = try FileHandle.standardInput.read(upToCount: count - bytes.count),
            !chunk.isEmpty
        else {
            throw HostError.incompleteFrame
        }
        bytes.append(chunk)
    }
    return bytes
}

private func reply() throws {
    guard let origin = CommandLine.arguments.dropFirst().first else {
        throw HostError.missingOrigin
    }

    let header = try readExactly(MemoryLayout<UInt32>.size)
    let size = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    guard size > 0, size <= maxRequestSize else {
        throw HostError.invalidLength
    }

    let body = try readExactly(Int(size))
    let request = try JSONDecoder().decode(Request.self, from: body)
    guard request.protocolVersion == 1 else { throw HostError.unsupportedVersion }

    let response: Response
    switch request.type {
    case .ping:
        response = Response(
            requestId: request.requestId, type: "pong", origin: origin,
            nodeCount: nil, bookmarkCount: nil, requestSHA256: nil
        )
    case .snapshot:
        guard let tree = request.payload?.nodes else { throw HostError.missingSnapshot }
        let digest = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        response = Response(
            requestId: request.requestId, type: "snapshotReceived", origin: origin,
            nodeCount: tree.reduce(0) { $0 + $1.nodeCount },
            bookmarkCount: tree.reduce(0) { $0 + $1.bookmarkCount },
            requestSHA256: digest
        )
    }

    let encoded = try JSONEncoder().encode(response)
    var responseSize = UInt32(encoded.count)
    try withUnsafeBytes(of: &responseSize) { try FileHandle.standardOutput.write(contentsOf: Data($0)) }
    try FileHandle.standardOutput.write(contentsOf: encoded)
}

do {
    try reply()
} catch {
    FileHandle.standardError.write(Data("NativeHost: invalid or unsupported message\n".utf8))
    exit(1)
}
