import Darwin
import Foundation

umask(0o077)

do {
    guard CommandLine.arguments.count >= 2, CommandLine.arguments[1] == BridgePaths.origin else {
        throw AcquisitionError.transport
    }
    let body = try FramedTransport.receive(from: STDIN_FILENO, limit: FramedTransport.requestLimit)
    let message = try JSONDecoder().decode(MessageEnvelope.self, from: body)
    try message.validate()
    let fd = try FramedTransport.connect(to: BridgePaths.socket)
    defer { Darwin.close(fd) }
    try FramedTransport.send(body, to: fd, limit: FramedTransport.requestLimit)
    let response = try FramedTransport.receive(from: fd, limit: FramedTransport.responseLimit)
    let decoded = try JSONDecoder().decode(MessageResponse.self, from: response)
    guard decoded.protocolVersion == 1, decoded.requestId == message.requestId else { throw AcquisitionError.transport }
    try FramedTransport.send(response, to: STDOUT_FILENO, limit: FramedTransport.responseLimit)
} catch {
    FileHandle.standardError.write(Data("BookmarkBridgeNativeHost: request rejected or app unavailable\n".utf8))
    exit(1)
}
