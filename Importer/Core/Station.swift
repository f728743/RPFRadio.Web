import Foundation

struct Station: Decodable, Sendable {
    let stationuuid: String
    let name: String
    let url: String
    let url_resolved: String?
    let favicon: String?
    let country: String?
    let language: String?
    let tags: String?

    var candidates: [URL] {
        var result: [URL] = []
        for raw in [url_resolved ?? "", url] {
            guard var parts = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let scheme = parts.scheme?.lowercased(), ["https","http"].contains(scheme),
                  let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { continue }
            parts.scheme = "https"
            if scheme == "http" && parts.port == 80 { parts.port = nil }
            if let address = parts.url, !result.contains(address) { result.append(address) }
        }
        return result
    }

    func report(working: URL?, attempts: [Attempt] = []) -> Check {
        Check(stationuuid: stationuuid, name: String(name.prefix(500)), url: url,
              url_resolved: url_resolved ?? "", tested_url: working?.absoluteString ?? "",
              favicon: favicon ?? "", country: country ?? "", language: language ?? "",
              tags: tags ?? "", ios_playable: working != nil, checked_at: Int(Date().timeIntervalSince1970),
              attempts: attempts)
    }
}

struct Check: Encodable, Sendable {
    let stationuuid, name, url, url_resolved, tested_url, favicon, country, language, tags: String
    let ios_playable: Bool
    let checked_at: Int
    let attempts: [Attempt]
}
