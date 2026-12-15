import Foundation

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum Transport {
    static func stations(offset: Int, limit: Int) async throws -> [Station] {
        var last: any Error = URLError(.cannotConnectToHost)
        for mirror in ["de1","at1","nl1"] {
            try Task.checkCancellation()
            let path = "https://\(mirror).api.radio-browser.info/json/stations/search?order=name&offset=\(offset)&limit=\(limit)&hidebroken=false"
            guard let url = URL(string: path) else { throw URLError(.badURL) }
            var request = URLRequest(url: url, timeoutInterval: 25)
            request.setValue("RPFRadioImporter/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                return try JSONDecoder().decode([Station].self, from: data)
            } catch { last = error }
        }
        throw last
    }

    static func send(_ batch: [Check], token: String) async throws {
        struct Receipt: Decodable { let success: Bool; let received: Int }
        guard let url = URL(string: "https://rpfradio.ru/api/import") else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(batch)
        let (data, response) = try await URLSession.shared.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw NSError(domain: "Import", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "Сервер отклонил пакет. HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"])
        }
        let receipt = try JSONDecoder().decode(Receipt.self, from: data)
        guard receipt.success, receipt.received == batch.count else { throw URLError(.cannotParseResponse) }
    }
}
