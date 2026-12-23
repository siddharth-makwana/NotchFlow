import Foundation
import Network
import Security

/// A minimal read-only IMAP client: it opens the inbox with EXAMINE, so nothing is marked or changed.
struct IMAPClient {
    var host = "imap.gmail.com"
    var port: UInt16 = 993
    var tls = true

    struct Inbox {
        let unread: Int
        let messages: [MailSummary]
    }

    func inbox(user: String, password: String, limit: Int = 4) async throws -> Inbox {
        guard let user = IMAPParse.quoted(user), let password = IMAPParse.quoted(password) else {
            throw DocumentIO.Failure("The address or password contains characters that are not allowed.")
        }
        let connection = Connection(host: host, port: port, tls: tls)
        defer { connection.close() }
        // Give up on a stalled server rather than waiting forever.
        let timeout = Task { try await Task.sleep(nanoseconds: 25_000_000_000); connection.close() }
        defer { timeout.cancel() }
        try await connection.open()
        _ = try await connection.readLine()
        do {
            _ = try await connection.command("LOGIN \(user) \(password)")
        } catch is Connection.Refused {
            throw DocumentIO.Failure("Gmail refused the sign-in. Check the address and use an app password, not your normal password.")
        }
        _ = try await connection.command("EXAMINE INBOX")
        let search = try await connection.command("UID SEARCH UNSEEN")
        let ids = IMAPParse.searchResult(String(decoding: search, as: UTF8.self))
        var messages: [MailSummary] = []
        if !ids.isEmpty {
            let wanted = ids.suffix(limit).joined(separator: ",")
            let data = try await connection.command("UID FETCH \(wanted) (BODY.PEEK[HEADER.FIELDS (FROM SUBJECT MESSAGE-ID)])")
            messages = IMAPParse.fetchResult(data).sorted { (UInt64($0.uid) ?? 0) > (UInt64($1.uid) ?? 0) }
        }
        _ = try? await connection.command("LOGOUT")
        return Inbox(unread: ids.count, messages: messages)
    }

    private final class Connection {
        struct Refused: Error {}
        private let connection: NWConnection
        private var buffer = Data()
        private var tag = 0
        private let queue = DispatchQueue(label: "app.notchflow.imap")   // serial: guards `done`

        init(host: String, port: UInt16, tls: Bool) {
            connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!,
                                      using: tls ? .tls : .tcp)
        }

        func open() async throws {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let once = Once(continuation)
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: once.finish(.success(()))
                    case .failed(let error), .waiting(let error): once.finish(.failure(error))
                    case .cancelled: once.finish(.failure(DocumentIO.Failure("The mail server did not answer.")))
                    default: break
                    }
                }
                connection.start(queue: queue)
            }
        }

        private func receive() async throws {
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, error in
                    if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else {
                        continuation.resume(throwing: error ?? DocumentIO.Failure("The mail connection closed."))
                    }
                }
            }
            buffer.append(chunk)
            guard buffer.count < 2_000_000 else { throw DocumentIO.Failure("The mail server sent too much data.") }
        }

        func readLine() async throws -> String {
            while true {
                if let range = buffer.range(of: Data("\r\n".utf8)) {
                    let line = String(decoding: buffer[buffer.startIndex..<range.lowerBound], as: UTF8.self)
                    buffer.removeSubrange(buffer.startIndex..<range.upperBound)
                    return line
                }
                try await receive()
            }
        }

        /// Sends one command and returns everything up to and including its tagged reply.
        func command(_ text: String) async throws -> Data {
            tag += 1
            let name = "n\(tag)"
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                connection.send(content: Data("\(name) \(text)\r\n".utf8), completion: .contentProcessed { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                })
            }
            let crlf = Data("\r\n".utf8)
            while true {
                if buffer.suffix(2) == crlf {
                    let body = buffer.dropLast(2)
                    let start = body.range(of: crlf, options: .backwards)?.upperBound ?? body.startIndex
                    let last = String(decoding: body[start...], as: UTF8.self)
                    if last.hasPrefix(name + " ") {
                        let response = buffer
                        buffer = Data()
                        guard last.hasPrefix(name + " OK") else { throw Refused() }
                        return response
                    }
                }
                try await receive()
            }
        }

        func close() { connection.cancel() }
    }
}

/// Resumes a continuation once. Only used from one serial queue.
private final class Once: @unchecked Sendable {
    private var continuation: CheckedContinuation<Void, Error>?
    init(_ continuation: CheckedContinuation<Void, Error>) { self.continuation = continuation }
    func finish(_ result: Result<Void, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}

/// Passwords and API keys live in the Keychain, never in a settings file.
enum Keychain {
    static let mail = "app.notchflow.gmail"
    static let assistant = "app.notchflow.assistant"

    private static func query(_ account: String, _ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func save(_ password: String, account: String, service: String = mail) -> Bool {
        SecItemDelete(query(account, service) as CFDictionary)
        var item = query(account, service)
        item[kSecValueData as String] = Data(password.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func password(account: String, service: String = mail) -> String? {
        var item = query(account, service)
        item[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String, service: String = mail) { SecItemDelete(query(account, service) as CFDictionary) }
}

final class MailService: ObservableObject {
    @Published private(set) var unread: Int?
    @Published private(set) var messages: [MailSummary] = []
    @Published private(set) var problem: String?
    private let testing: Bool
    private var busy = false
    private var fetched = Date.distantPast
    /// Read from the Keychain once per launch: every read can put a password prompt on screen.
    private var secret: (account: String, password: String)?
    private var refused = false

    init(testing: Bool) { self.testing = testing }

    /// Sample content for the self-test's snapshots.
    func preview(unread: Int, messages: [(String, String)]) {
        self.unread = unread
        self.messages = messages.enumerated().map { MailSummary(uid: String($0.offset), sender: $0.element.0, subject: $0.element.1, messageID: "") }
    }

    func reset() {
        unread = nil; messages = []; problem = nil; fetched = .distantPast
        secret = nil; refused = false
    }

    func refresh(address: String) {
        guard !testing, !busy, Date().timeIntervalSince(fetched) > 30 else { return }
        guard let password = password(for: address) else { return }
        busy = true
        fetched = Date()
        Task { @MainActor in
            do {
                let inbox = try await IMAPClient().inbox(user: address, password: password)
                unread = inbox.unread
                messages = inbox.messages
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
            busy = false
        }
    }

    private func password(for address: String) -> String? {
        if let secret, secret.account == address { return secret.password }
        guard !refused else { return nil }
        guard let password = Keychain.password(account: address) else {
            refused = true
            problem = "The Gmail password could not be read. Quit and reopen to try again, or reconnect in Dashboard Settings."
            return nil
        }
        secret = (address, password)
        // Saving it again makes this build the item's owner, so the next launch is not asked.
        _ = Keychain.save(password, account: address)
        return password
    }

    static func link(to message: MailSummary, account: String) -> URL {
        let allowed = CharacterSet.alphanumerics
        let user = account.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        let base = "https://mail.google.com/mail/?authuser=\(user)"
        if let id = message.messageID.addingPercentEncoding(withAllowedCharacters: allowed), !id.isEmpty,
           let url = URL(string: base + "#search/rfc822msgid%3A" + id) {
            return url
        }
        return URL(string: base + "#inbox")!
    }
}
