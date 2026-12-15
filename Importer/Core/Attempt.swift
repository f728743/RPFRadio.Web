import Foundation

struct Attempt: Codable, Sendable {
    let url: String
    let status: String
    let code: Int?
    let domain: String?

    init(_ url: URL, _ status: String, _ error: NSError? = nil) {
        self.url = url.absoluteString
        self.status = status
        code = error?.code
        domain = error?.domain
    }

    static func failure(_ url: URL, error: NSError?) -> Attempt {
        var current = error
        for _ in 0..<10 {
            guard let e = current else { break }
            if [NSURLErrorDomain,"kCFErrorDomainCFNetwork"].contains(e.domain) {
                switch e.code {
                case -1204: return Attempt(url,"certificate_early",e)
                case -1203: return Attempt(url,"certificate_root",e)
                case -1202: return Attempt(url,"certificate_untrusted",e)
                case -1201: return Attempt(url,"certificate_date",e)
                case -1206 ... -1205, -1200: return Attempt(url,"tls",e)
                case -1022: return Attempt(url,"ats",e)
                case -1001: return Attempt(url,"timeout",e)
                case -1009: return Attempt(url,"offline",e)
                case -1006, -1003: return Attempt(url,"dns",e)
                case -1005, -1004: return Attempt(url,"connection",e)
                default: break
                }
            }
            if e.domain == NSOSStatusErrorDomain && (-9899 ... -9800).contains(e.code) {
                return Attempt(url,"tls",e)
            }
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return Attempt(url,"playback",error)
    }

    var sslFailure: Bool { status == "tls" || status.hasPrefix("certificate_") }
}
