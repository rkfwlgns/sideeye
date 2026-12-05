import Foundation
import Network

// One encrypted (TLS) connection to a mail server: sends a tagged command, then reads responses
// until the server answers that tag. Framing and parsing live in IMAPProtocol.swift.

public enum IMAPError: Error, LocalizedError, Equatable {
    case connectionFailed(String)
    case authenticationFailed(String)
    case commandFailed(command: String, message: String)
    case timedOut
    case closed
    case invalidInput(String)
    case oauthRejected

    public var errorDescription: String? {
        switch self {
        case .connectionFailed(let detail): "Couldn't reach the mail server. \(detail)"
        case .authenticationFailed(let detail):
            "The mail server didn't accept that email and app password. Check both, and make sure it's an app password, not your regular password." + (detail.isEmpty ? "" : " (Server said: \(detail))")
        case .commandFailed(let command, let message): "The mail server refused \(command): \(message)"
        case .timedOut: "The mail server took too long to answer."
        case .closed: "The mail server closed the connection."
        case .invalidInput(let what): "\(what) contains characters SideEye can't send to the mail server."
        case .oauthRejected: "Microsoft didn't accept SideEye's sign-in."
        }
    }
}

/// One TLS connection to an IMAP server. Commands must not overlap; `IMAPMailService` serializes them.
/// Never logs anything: commands can carry passwords and responses carry mail.
actor IMAPConnection {
    private let connection: NWConnection
    private var buffer: [UInt8] = []
    private var nextTag = 1

    struct Result {
        var untagged: [IMAP.Response]
        var status: IMAP.Status
        var text: String
    }

    init(host: String, port: Int) {
        connection = NWConnection(host: NWEndpoint.Host(host),
                                  port: NWEndpoint.Port(integerLiteral: UInt16(clamping: port)),
                                  using: .tls)
    }

    /// Connects, completes TLS, and reads the server greeting.
    func open() async throws {
        let once = ResumeOnce()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.run { continuation.resume() }
                case .failed(let error), .waiting(let error):
                    once.run { continuation.resume(throwing: IMAPError.connectionFailed(error.localizedDescription)) }
                case .cancelled:
                    once.run { continuation.resume(throwing: IMAPError.closed) }
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
        }
        switch try await readResponse() {
        case .untaggedStatus(.ok, _), .untaggedStatus(.preauth, _): return
        case .untaggedStatus(.bye, let text): throw IMAPError.connectionFailed(text)
        default: throw IMAPError.connectionFailed("Unexpected greeting.")
        }
    }

    func cancel() {
        connection.cancel()
    }

    /// Sends one command (without tag or CRLF) and collects responses until its tagged completion.
    func run(_ command: String) async throws -> Result {
        let tag = "S\(nextTag)"
        nextTag += 1
        try await send(Data("\(tag) \(command)\r\n".utf8))
        var untagged: [IMAP.Response] = []
        while true {
            let response = try await readResponse()
            switch response {
            case .tagged(let t, let status, let text) where t == tag:
                return Result(untagged: untagged, status: status, text: text)
            case .continuation:
                // Only AUTHENTICATE gets here: after a failed XOAUTH2 the server sends a base64 error
                // as a continuation and waits. An empty line ends the exchange, and the tagged NO follows.
                try await send(Data("\r\n".utf8))
            case .untaggedStatus(.bye, _):
                // Servers send BYE before LOGOUT's OK; anywhere else it means the connection is ending.
                if !command.uppercased().hasPrefix("LOGOUT") { throw IMAPError.closed }
                untagged.append(response)
            default:
                untagged.append(response)
            }
        }
    }

    private func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: IMAPError.connectionFailed(error.localizedDescription)) }
                else { continuation.resume() }
            })
        }
    }

    private func readResponse() async throws -> IMAP.Response {
        while true {
            if let length = try IMAP.completeResponseLength(in: buffer) {
                let response = Array(buffer[..<length])
                buffer.removeFirst(length)
                return try IMAP.parseResponse(response)
            }
            buffer.append(contentsOf: try await receive())
        }
    }

    private func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: IMAPError.connectionFailed(error.localizedDescription))
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(throwing: IMAPError.closed)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }
}

/// Makes sure a continuation is resumed only once when a callback can fire repeatedly.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        body()
    }
}
