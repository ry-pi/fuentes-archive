import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum RumbleError: LocalizedError {
    case cloudflare
    case http(Int)
    case noStream
    case members
    case encrypted
    case diskSpace

    var errorDescription: String? {
        switch self {
        case .cloudflare:
            return "Rumble asked for a browser check (Cloudflare). Open the app again on Wi-Fi, or pull to refresh."
        case .http(let status):
            return "Rumble returned HTTP \(status)."
        case .noStream:
            return "No public video stream was published for this upload."
        case .members:
            return "Members-only. This app only saves public Videos-tab uploads."
        case .encrypted:
            return "The stream is encrypted, so it was not saved."
        case .diskSpace:
            return "Not enough free space for this quality. Pick a lower quality in Settings."
        }
    }
}

struct RumbleClient {
    var session: URLSession = .shared
    var userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    func fetchListing(_ url: URL) async throws -> String {
        let data = try await fetch(url, accept: "text/html")
        return String(decoding: data, as: UTF8.self)
    }

    /// Listing `eid` values are not embed ids. oEmbed returns the real `/embed/{id}`.
    func variants(for watch: URL) async throws -> [Variant] {
        try await loadVariants(watch: watch)
    }

    func describe(watch: URL) async throws -> RemoteVideo {
        guard var components = URLComponents(string: "https://rumble.com/api/Media/oembed.json") else { throw RumbleError.noStream }
        components.queryItems = [URLQueryItem(name: "url", value: watch.absoluteString)]
        guard let oembedURL = components.url else { throw RumbleError.noStream }
        let payload = try await jsonObject(oembedURL)
        guard let remote = StreamResolver.remoteVideo(from: payload, watch: watch) else { throw RumbleError.noStream }
        return remote
    }

    func resolve(watch: URL, capHeight: Int?) async throws -> Variant {
        var components = URLComponents(string: "https://rumble.com/api/Media/oembed.json")!
        components.queryItems = [URLQueryItem(name: "url", value: watch.absoluteString)]
        guard let oembedURL = components.url else { throw RumbleError.noStream }
        let payload = try await jsonObject(oembedURL)
        guard let embed = StreamResolver.embedID(fromOEmbed: payload) else { throw RumbleError.noStream }
        let variants = try await variants(embedID: embed)
        guard let chosen = StreamResolver.select(variants, capHeight: capHeight) else { throw RumbleError.noStream }
        return chosen
    }

    private func loadVariants(watch: URL) async throws -> [Variant] {
        var components = URLComponents(string: "https://rumble.com/api/Media/oembed.json")!
        components.queryItems = [URLQueryItem(name: "url", value: watch.absoluteString)]
        guard let oembedURL = components.url else { throw RumbleError.noStream }
        let payload = try await jsonObject(oembedURL)
        guard let embed = StreamResolver.embedID(fromOEmbed: payload) else { throw RumbleError.noStream }
        return try await variants(embedID: embed)
    }

    private func variants(embedID embed: String) async throws -> [Variant] {
        var player: [String: Any]?
        if let endpoint = URL(string: "https://rumble.com/embedJS/u3/?request=video&ver=2&v=\(embed)") {
            let data = try? await fetch(endpoint, accept: "application/json")
            if let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], object["ua"] != nil {
                player = object
            }
        }
        if player == nil {
            let html = try await fetchListing(URL(string: "https://rumble.com/embed/\(embed)")!)
            if HTMLScanner.challenged(html) { throw RumbleError.cloudflare }
            player = StreamResolver.playerObject(from: html)
        }
        guard let player else { throw RumbleError.noStream }
        let found = StreamResolver.variants(from: player)
        if StreamResolver.select(found, capHeight: nil) != nil || found.contains(where: { $0.audioOnly && !$0.url.isEmpty }) {
            return found
        }
        let message = ((player["sys"] as? [String: Any])?["msg"] as? String)?.lowercased() ?? ""
        if message.contains("subscriber") || message.contains("premium") || message.contains("members") {
            throw RumbleError.members
        }
        throw RumbleError.noStream
    }

    func text(_ url: URL) async throws -> String {
        String(decoding: try await fetch(url, accept: "*/*"), as: UTF8.self)
    }

    func contentLength(_ url: URL) async -> Int64? {
        guard DownloadOffers.isDirectFile(url.absoluteString) else { return nil }
        guard let result = try? await perform(url, method: "HEAD", accept: "*/*", timeout: 20),
              (200..<300).contains(result.status) else { return nil }
        return result.length > 0 ? result.length : nil
    }

    private func jsonObject(_ url: URL) async throws -> [String: Any] {
        let data = try await fetch(url, accept: "application/json")
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RumbleError.noStream
        }
        return object
    }

    private struct HTTPResult {
        var data: Data
        var status: Int
        var mime: String
        var length: Int64
        var finalURL: String
    }

    private func fetch(_ url: URL, accept: String) async throws -> Data {
        let result = try await perform(url, method: "GET", accept: accept, timeout: 45)
        if result.status == 410 { throw RumbleError.http(410) }
        if !(200..<300).contains(result.status) { throw RumbleError.http(result.status) }
        return result.data
    }

    private func perform(_ url: URL, method: String, accept: String, timeout: TimeInterval) async throws -> HTTPResult {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("https://rumble.com/", forHTTPHeaderField: "Referer")
        let started = Date()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            DebugLog.detail("HTTP \(method) \(LogRedaction.url(url.absoluteString)) error \(error.localizedDescription) \(elapsed)ms")
            throw error
        }
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        let mime = http?.value(forHTTPHeaderField: "Content-Type") ?? ""
        let headerLength = Int64(http?.value(forHTTPHeaderField: "Content-Length") ?? "") ?? 0
        let length = headerLength > 0 ? headerLength : max(http?.expectedContentLength ?? -1, 0)
        let finalURL = http?.url?.absoluteString ?? response.url?.absoluteString ?? url.absoluteString
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        DebugLog.detail("HTTP \(method) \(LogRedaction.url(url.absoluteString)) -> \(status) \(mime) length=\(length) final=\(LogRedaction.url(finalURL)) \(elapsed)ms")
        return HTTPResult(data: data, status: status, mime: mime, length: length, finalURL: finalURL)
    }
}
