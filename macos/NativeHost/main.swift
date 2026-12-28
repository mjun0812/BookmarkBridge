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
    guard message.type == .listen else {
        try relayResponse(from: fd, answering: message)
        exit(0)
    }
    // Waiting has no time limit: the socket's receive timeout applies only to a read, which starts once poll finds data.
    var watched = [pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0), pollfd(fd: fd, events: Int16(POLLIN), revents: 0)]
    while true {
        if poll(&watched, nfds_t(watched.count), -1) < 0 {
            if errno == EINTR { continue }
            throw AcquisitionError.transport
        }
        // The extension sends nothing after listen, so anything on standard input means Chrome closed the connection.
        if watched[0].revents != 0 { exit(0) }
        // A closed socket fails the read, which ends the host as any failure does.
        if watched[1].revents != 0 { try relayResponse(from: fd, answering: message) }
    }
} catch {
    FileHandle.standardError.write(Data("BookmarkBridgeNativeHost: request rejected or app unavailable\n".utf8))
    exit(1)
}

func relayResponse(from fd: Int32, answering message: MessageEnvelope) throws {
    let response = try FramedTransport.receive(from: fd, limit: FramedTransport.responseLimit)
    let decoded = try JSONDecoder().decode(MessageResponse.self, from: response)
    guard decoded.protocolVersion == 1, decoded.requestId == message.requestId else { throw AcquisitionError.transport }
    try FramedTransport.send(response, to: STDOUT_FILENO, limit: FramedTransport.responseLimit)
}
