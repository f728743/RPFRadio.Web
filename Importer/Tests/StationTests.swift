import Foundation
import Testing
@testable import ImporterCore

@Test(arguments: [
    ("http://radio.example:80/live?x=1", "", ["https://radio.example/live?x=1"]),
    ("http://radio.example:8000/a","https://cdn.example/b",["https://cdn.example/b","https://radio.example:8000/a"]),
    ("https://radio.example/a","http://radio.example/a",["https://radio.example/a"]),
    ("file:///tmp/song","ftp://example.com/a",[])
])
func addresses(raw: String, resolved: String, expected: [String]) throws {
    let data = try JSONEncoder().encode(["url":raw,"url_resolved":resolved,"name":"Radio","stationuuid":"x"])
    let station = try JSONDecoder().decode(Station.self, from:data)
    #expect(station.candidates.map(\.absoluteString) == expected)
    #expect(!station.report(working:nil).ios_playable)
    #expect(station.report(working:station.candidates.first).url == raw)
}

@Test(arguments: [(-1202,"certificate_untrusted"),(-1200,"tls"),(-1001,"timeout"),(-1009,"offline"),(-1003,"dns")])
func nestedErrors(code: Int, status: String) throws {
    let cause = NSError(domain:NSURLErrorDomain, code:code)
    let outer = NSError(domain:"AVFoundationErrorDomain",code:-11800,userInfo:[NSUnderlyingErrorKey:cause])
    let url = try #require(URL(string:"https://radio.example/live"))
    let attempt = Attempt.failure(url,error:outer)
    #expect(attempt.status == status)
    #expect(attempt.code == code)
}
