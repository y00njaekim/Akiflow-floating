import AppKit
import CryptoKit
import Network
import os
import Security

typealias JSON = [String: Any]
struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

let resource = "https://mcp.akiflow.com/mcp"

func json(_ data: Data) throws -> JSON {
    guard let value = try JSONSerialization.jsonObject(with: data) as? JSON else {
        throw AppError("The server returned an unexpected response.")
    }
    return value
}

func https(_ value: Any?) throws -> URL {
    guard let text = value as? String, let url = URL(string: text), url.scheme == "https", url.host != nil else {
        throw AppError("The sign-in server address is invalid.")
    }
    return url
}

func form(_ fields: [String: String]) -> String {
    let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
    return fields.map { key, value in
        (key.addingPercentEncoding(withAllowedCharacters: safe) ?? "") + "=" +
        (value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
    }.joined(separator: "&")
}

func request(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let (data, response) = try await URLSession.shared.data(for: req)
    guard let http = response as? HTTPURLResponse else { throw AppError("Could not connect to the server.") }
    return (data, http)
}

func checked(_ req: URLRequest) async throws -> JSON {
    let (data, http) = try await request(req)
    guard (200..<300).contains(http.statusCode) else {
        let code = (try? json(data))?["error"] as? String
        throw AppError("Server request failed (HTTP \(http.statusCode)) " + (code ?? ""))
    }
    return try json(data)
}

// Listen only on the loopback interface. A random path and OAuth state bind the reply to this login.
final class Callback: @unchecked Sendable {
    let listener: NWListener
    let queue = DispatchQueue(label: "floating.oauth")
    let path = "/callback/" + UUID().uuidString
    let state = UUID().uuidString
    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }
    func start() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let pending = OSAllocatedUnfairLock(initialState: true)
            listener.stateUpdateHandler = { status in
                switch status {
                case .ready:
                    guard pending.withLock({ value in let old = value; value = false; return old }) else { return }
                    continuation.resume(returning: "http://127.0.0.1:\(self.listener.port!.rawValue)\(self.path)")
                case .failed(let error):
                    guard pending.withLock({ value in let old = value; value = false; return old }) else { return }
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { $0.cancel() }
            listener.start(queue: queue)
        }
    }
    func authorize(_ url: URL) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            var pending = true
            func finish(_ result: Result<String, Error>) {
                guard pending else { return }
                pending = false
                listener.cancel()
                continuation.resume(with: result)
            }
            listener.newConnectionHandler = { connection in
                connection.start(queue: self.queue)
                func read(_ previous: Data) {
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, ended, error in
                        let bytes = previous + (data ?? Data())
                        guard let lineEnd = bytes.range(of: Data([13,10])) else {
                            if !ended && error == nil && bytes.count < 8192 { read(bytes) }
                            else { connection.cancel() }
                            return
                        }
                        let line = String(decoding: bytes[..<lineEnd.lowerBound], as: UTF8.self)
                        let fields = line.split(separator: " ")
                        guard fields.count == 3, fields[0] == "GET",
                              let parts = URLComponents(string: String(fields[1])), parts.path == self.path,
                              parts.queryItems?.first(where: { $0.name == "state" })?.value == self.state
                        else { connection.cancel(); return }
                        let code = parts.queryItems?.first(where: { $0.name == "code" })?.value
                        let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nConnection: close\r\n\r\nYou can now return to the Akiflow Floating app."
                        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                        if let code { finish(.success(code)) }
                        else { finish(.failure(AppError("Sign-in was canceled."))) }
                    }
                }
                read(Data())
            }
            queue.asyncAfter(deadline: .now() + 180) { finish(.failure(AppError("Sign-in timed out. Connect to Akiflow to try again."))) }
            DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        }
    }
}

struct Credential: Codable {
    var client: String
    var endpoint: URL
    var access: String
    var refresh: String?
    var expires: Date
    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.akiflow-floating.oauth", kSecAttrAccount as String: "user"]
    }
    static func load() -> Self? {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
    func save() throws {
        let values = [kSecValueData as String: try JSONEncoder().encode(self)]
        var status = SecItemUpdate(Self.query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(Self.query.merging(values) { _, b in b } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw AppError("Could not save credentials to Keychain (\(status))") }
    }
}

@MainActor final class Connection {
    var credential = Credential.load()
    var session: String?
    var initialized = false
    var version = "2025-03-26"

    func login() async throws {
        let root = "https://mcp.akiflow.com"
        var metadata: JSON?
        for path in ["/.well-known/oauth-protected-resource/mcp", "/.well-known/oauth-protected-resource"] {
            if let found = try? await checked(URLRequest(url: URL(string: root + path)!)) { metadata = found; break }
        }
        let issuer = try https((metadata?["authorization_servers"] as? [String])?.first ?? root)
        let base = issuer.scheme! + "://" + issuer.host! + (issuer.port.map { ":\($0)" } ?? "")
        let path = issuer.path == "/" ? "" : issuer.path
        var server: JSON?
        for candidate in [base + "/.well-known/oauth-authorization-server" + path, base + path + "/.well-known/openid-configuration"] {
            if let found = try? await checked(URLRequest(url: try https(candidate))) { server = found; break }
        }
        let auth = try https(server?["authorization_endpoint"])
        let token = try https(server?["token_endpoint"])
        let register = try https(server?["registration_endpoint"])
        let callback = try Callback()
        let redirect = try await callback.start()
        defer { callback.listener.cancel() }
        var reg = URLRequest(url: register)
        reg.httpMethod = "POST"
        reg.setValue("application/json", forHTTPHeaderField: "Content-Type")
        reg.httpBody = try JSONSerialization.data(withJSONObject: ["client_name":"Akiflow Floating","redirect_uris":[redirect],"token_endpoint_auth_method":"none","grant_types":["authorization_code","refresh_token"],"response_types":["code"]] as JSON)
        guard let client = try await checked(reg)["client_id"] as? String else { throw AppError("Could not register the app with Akiflow.") }
        let verifier = UUID().uuidString + UUID().uuidString
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        var fields = ["response_type":"code","client_id":client,"redirect_uri":redirect,"state":callback.state,"code_challenge":challenge,"code_challenge_method":"S256","resource":resource]
        if let scopes = metadata?["scopes_supported"] as? [String], !scopes.isEmpty { fields["scope"] = scopes.joined(separator: " ") }
        guard var parts = URLComponents(url: auth, resolvingAgainstBaseURL: false) else { throw AppError("The sign-in URL is invalid.") }
        parts.queryItems = (parts.queryItems ?? []) + fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts.url else { throw AppError("The sign-in URL is invalid.") }
        let code = try await callback.authorize(url)
        try await exchange(token, client, ["grant_type":"authorization_code","code":code,"redirect_uri":redirect,"code_verifier":verifier], previous: nil)
        initialized = false
        session = nil
    }

    func exchange(_ endpoint: URL, _ client: String, _ fields: [String:String], previous: String?) async throws {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(form(fields.merging(["client_id":client,"resource":resource]) { a,_ in a }).utf8)
        let result = try await checked(req)
        guard let access = result["access_token"] as? String else { throw AppError("The sign-in server did not return an access token.") }
        let value = Credential(client: client, endpoint: endpoint, access: access, refresh: result["refresh_token"] as? String ?? previous, expires: Date().addingTimeInterval(result["expires_in"] as? Double ?? 3600))
        try value.save()
        credential = value
    }

    func rpc(_ method: String, _ params: JSON, notification: Bool = false) async throws -> JSON {
        guard let auth = credential else { throw AppError("Connect to Akiflow to continue.") }
        if auth.expires.timeIntervalSinceNow < 15 {
            guard let refresh = auth.refresh else { throw AppError("Sign in again from the menu bar.") }
            try await exchange(auth.endpoint, auth.client, ["grant_type":"refresh_token","refresh_token":refresh], previous: refresh)
        }
        var req = URLRequest(url: URL(string: resource)!)
        req.httpMethod = "POST"
        req.setValue("Bearer " + credential!.access, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue(session, forHTTPHeaderField: "Mcp-Session-Id")
        req.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version")
        let id = UUID().uuidString
        var body: JSON = ["jsonrpc":"2.0","method":method,"params":params]
        if !notification { body["id"] = id }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, http) = try await request(req)
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 404 { initialized = false; session = nil }
            throw AppError("Could not connect to Akiflow (HTTP \(http.statusCode))")
        }
        if let next = http.value(forHTTPHeaderField: "Mcp-Session-Id") { session = next }
        if notification { return [:] }
        var reply = try? json(data)
        if reply == nil {
            for line in String(decoding: data, as: UTF8.self).components(separatedBy: .newlines) where line.hasPrefix("data:") {
                if let event = try? json(Data(line.dropFirst(5).utf8)), event["id"] as? String == id { reply = event; break }
            }
        }
        guard reply?["id"] as? String == id, let result = reply?["result"] as? JSON, result["isError"] as? Bool != true else {
            throw AppError("Akiflow could not process the request. Refresh and try again.")
        }
        return result
    }

    func tool(_ name: String, _ arguments: JSON) async throws -> JSON {
        if !initialized {
            let result = try await rpc("initialize", ["protocolVersion":version,"capabilities":JSON(),"clientInfo":["name":"Akiflow Floating","version":"1.0"]])
            if let negotiated = result["protocolVersion"] as? String { version = negotiated }
            _ = try await rpc("notifications/initialized", [:], notification: true)
            initialized = true
        }
        return try await rpc("tools/call", ["name":name,"arguments":arguments])
    }
}
