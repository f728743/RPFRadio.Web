import Foundation

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

enum Transport {
    static func snapshot(sample: Bool) async throws -> Data {
        let limit = sample ? 6 : 100_000
        var last: any Error = URLError(.cannotConnectToHost)
        for mirror in ["de1", "at1", "nl1"] {
            try Task.checkCancellation()
            let path =
                "https://\(mirror).api.radio-browser.info/json/stations/search?order=name&offset=0&limit=\(limit)&hidebroken=false"
            guard let url = URL(string: path) else { throw URLError(.badURL) }
            var request = URLRequest(url: url, timeoutInterval: 120)
            request.setValue("RPFRadioImporter/2.0 (iOS)", forHTTPHeaderField: "User-Agent")
            do {
                let (file, response) = try await URLSession.shared.download(for: request)
                defer { try? FileManager.default.removeItem(at: file) }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                return try Data(contentsOf: file, options: .mappedIfSafe)
            } catch { last = error }
        }
        throw last
    }

    private static let ephemeral: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: config)
    }()

    // Only conclusive failures of the initial TLS handshake can bypass AVPlayer.
    // HTTP errors, unsupported HEAD and timeouts are not proof of unplayability.
    static func tlsFailure(_ url: URL) async throws -> Attempt? {
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "HEAD"
        do {
            _ = try await ephemeral.data(for: request, delegate: NoRedirect())
            return nil
        } catch {
            try Task.checkCancellation()
            let attempt = Attempt.failure(url, error: error as NSError)
            if attempt.status == "offline" { throw error }
            return attempt.sslFailure ? attempt : nil
        }
    }

    static func send(_ batch: [Check], token: String) async throws {
        struct Receipt: Decodable {
            let success: Bool
            let received: Int
        }
        guard let url = URL(string: "https://rpfradio.ru/api/import") else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(batch)
        let (data, response) = try await URLSession.shared.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw NSError(
                domain: "Import", code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Сервер отклонил пакет. HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
                ])
        }
        let receipt = try JSONDecoder().decode(Receipt.self, from: data)
        guard receipt.success, receipt.received == batch.count else {
            throw URLError(.cannotParseResponse)
        }
    }
}
