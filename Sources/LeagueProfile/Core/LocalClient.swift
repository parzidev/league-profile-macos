import Foundation
import Security

struct ClientError: LocalizedError {
    let message: String
    var connectionLost = false
    var statusCode: Int?
    var errorDescription: String? { message }
}

struct LocalConnection: Equatable {
    let port: Int
    let password: String

    init(lockfile: String) throws {
        let fields = lockfile.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 5, fields[0] == "LeagueClient", let pid = Int(fields[1]), pid > 0,
              let port = Int(fields[2]), (1...65535).contains(port), !fields[3].isEmpty,
              fields[4] == "https" else { throw ClientError(message: "İstemci bağlantısı geçersiz.") }
        self.port = port
        self.password = String(fields[3])
    }

    static func discover() throws -> LocalConnection {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = [
            "/Applications/League of Legends.app/Contents/LoL/lockfile",
            home + "/Applications/League of Legends.app/Contents/LoL/lockfile",
            "/Applications/Riot Games/League of Legends.app/Contents/LoL/lockfile",
            home + "/Library/Application Support/Riot Games/League of Legends/lockfile"
        ]
        for path in paths {
            if let text = try? String(contentsOfFile: path, encoding: .utf8),
               let connection = try? LocalConnection(lockfile: text) { return connection }
        }
        throw ClientError(message: "League istemcisi bekleniyor.")
    }
}

private final class LocalSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.host == "127.0.0.1",
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class LocalClient {
    typealias Transport = (URLRequest) async throws -> (Data, HTTPURLResponse)
    private let transport: Transport
    private let session: URLSession?

    init(transport: Transport? = nil) {
        if let transport {
            self.transport = transport
            session = nil
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 8
            config.httpCookieStorage = nil
            config.urlCache = nil
            config.urlCredentialStorage = nil
            let session = URLSession(configuration: config, delegate: LocalSessionDelegate(), delegateQueue: nil)
            self.session = session
            self.transport = { request in
                let (data, response) = try await session.data(for: request)
                guard let response = response as? HTTPURLResponse else { throw ClientError(message: "İstemci yanıtı geçersiz.") }
                return (data, response)
            }
        }
    }

    deinit { session?.invalidateAndCancel() }

    static func validate(path: String) throws {
        // No URL, query, fragments, encoded paths or traversal can change the destination.
        guard path.hasPrefix("/"), !path.contains("//"),
              path.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "/-_.abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").contains($0) }),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw ClientError(message: "API yolu geçersiz.")
        }
        let allowed = ["/lol-summoner/v1/current-summoner", "/lol-summoner/v1/current-summoner/summoner-profile", "/lol-summoner/v1/current-summoner/icon", "/lol-chat/v1/me"]
        guard (allowed + IdentityAPI.reads + [IdentityAPI.preferences]).contains(path) || EternalsRoute.permits(method: "GET", path: path) || EternalsRoute.permits(method: "POST", path: path) else {
            throw ClientError(message: "Bu API yoluna izin verilmiyor.")
        }
    }

    func send(_ connection: LocalConnection, method: String, path: String, body: Data? = nil) async throws -> Data {
        try Task.checkCancellation()
        try Self.validate(path: path)
        guard (method == "GET" && (["/lol-summoner/v1/current-summoner", "/lol-summoner/v1/current-summoner/summoner-profile", "/lol-chat/v1/me"] + IdentityAPI.reads).contains(path)) ||
              (method == "POST" && ["/lol-summoner/v1/current-summoner/summoner-profile", IdentityAPI.preferences].contains(path)) ||
              (method == "PUT" && ["/lol-summoner/v1/current-summoner/icon", "/lol-chat/v1/me", IdentityAPI.regalia, IdentityAPI.equipped].contains(path)) || EternalsRoute.permits(method: method, path: path) else { throw ClientError(message: "HTTP yöntemi geçersiz.") }
        if let body { _ = try JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed]) }
        var request = URLRequest(url: URL(string: "https://127.0.0.1:\(connection.port)\(path)")!)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Basic " + Data("riot:\(connection.password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await transport(request)
        try Task.checkCancellation()
        guard (200...299).contains(response.statusCode) else {
            throw ClientError(message: response.statusCode == 403 ? "İstemci bu işleme izin vermiyor (403)." : "İstemci hatası (\(response.statusCode)).", connectionLost: response.statusCode == 401, statusCode: response.statusCode)
        }
        return data
    }
}
