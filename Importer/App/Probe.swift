import AVFoundation

@MainActor
enum Probe {
    private static var players = 0

    static func check(_ station: Station) async throws -> Check {
        var attempts: [Attempt] = []
        for url in station.candidates {
            try Task.checkCancellation()
            let attempt: Attempt
            if let failure = try await Transport.tlsFailure(url) {
                attempt = failure
            } else {
                while players >= 4 { try await Task.sleep(for: .milliseconds(75)) }
                try Task.checkCancellation()
                players += 1
                defer { players -= 1 }
                attempt = try await plays(url)
            }
            if attempt.status == "offline" { throw URLError(.notConnectedToInternet) }
            attempts.append(attempt)
            if attempt.status == "ok" { return station.report(working: url, attempts: attempts) }
        }
        return station.report(working: nil, attempts: attempts)
    }

    private static func plays(_ url: URL) async throws -> Attempt {
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 2
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        defer {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        player.play()
        let deadline = ContinuousClock.now + .seconds(15)
        var start: Double?
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(250))
            if item.status == .failed || player.status == .failed {
                return .failure(url, error: (item.error ?? player.error) as NSError?)
            }
            let now = item.currentTime().seconds
            if player.timeControlStatus == .playing && now.isFinite {
                if let start, now - start >= 1,
                    item.tracks.contains(where: { $0.isEnabled && $0.assetTrack?.mediaType == .audio })
                {
                    return Attempt(url, "ok")
                }
                if start == nil { start = now }
            }
        }
        if let error = item.error { return .failure(url, error: error as NSError) }
        return Attempt(url, "timeout")
    }
}
