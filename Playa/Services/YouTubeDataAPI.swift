import Foundation

/// Thin wrapper around the official YouTube Data API v3 — used only for search
/// and metadata (titles, channel names, thumbnails, durations). This part is
/// fully within YouTube's terms: it's the same public API any website uses.
///
/// Setup: create a free API key in Google Cloud Console (enable "YouTube Data
/// API v3"), then set `apiKey` below or load it from a local, gitignored
/// Secrets.plist — don't hardcode it if you ever plan to share this code.
struct YouTubeDataAPI {
    static let shared = YouTubeDataAPI()

    private let apiKey: String = {
        Bundle.main.object(forInfoDictionaryKey: "YOUTUBE_API_KEY") as? String ?? "YOUR_API_KEY_HERE"
    }()

    private let baseURL = URL(string: "https://www.googleapis.com/youtube/v3/")!

    enum APIError: Error { case badResponse, decodingFailed, missingAPIKey }

    func search(query: String, maxResults: Int = 25) async throws -> [Track] {
        guard apiKey != "YOUR_API_KEY_HERE" else { throw APIError.missingAPIKey }

        var components = URLComponents(url: baseURL.appendingPathComponent("search"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "part", value: "snippet"),
            .init(name: "type", value: "video"),
            .init(name: "videoCategoryId", value: "10"), // Music category
            .init(name: "maxResults", value: "\(maxResults)"),
            .init(name: "q", value: query),
            .init(name: "key", value: apiKey)
        ]

        let (data, response) = try await URLSession.shared.data(from: components.url!)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw APIError.badResponse }

        let decoded = try JSONDecoder().decode(SearchResponse.self, from: data)
        return decoded.items.compactMap { item in
            guard let videoID = item.id.videoId else { return nil }
            return Track(
                id: videoID,
                title: item.snippet.title.htmlDecoded,
                artistName: item.snippet.channelTitle,
                artistID: item.snippet.channelId,
                thumbnailURL: URL(string: item.snippet.thumbnails.high?.url ?? item.snippet.thumbnails.defaultThumb.url),
                duration: 0
            )
        }
    }

    /// Autocomplete suggestions for the search bar. Uses Google's public
    /// suggest endpoint scoped to YouTube (ds=yt) — the Data API has no
    /// suggestions endpoint. Best-effort: any failure returns [].
    func searchSuggestions(for query: String) async -> [String] {
        var components = URLComponents(string: "https://suggestqueries.google.com/complete/search")
        components?.queryItems = [
            .init(name: "client", value: "firefox"),
            .init(name: "ds", value: "yt"),
            .init(name: "hl", value: "en"),
            .init(name: "q", value: query)
        ]
        guard let url = components?.url,
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let top = try? JSONSerialization.jsonObject(with: data) as? [Any],
              top.count > 1,
              let list = top[1] as? [String]
        else { return [] }
        return list
    }

    func fetchVideoMetadata(videoID: String) async throws -> Track {
        guard apiKey != "YOUR_API_KEY_HERE" else { throw APIError.missingAPIKey }

        var components = URLComponents(url: baseURL.appendingPathComponent("videos"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "part", value: "snippet,contentDetails"),
            .init(name: "id", value: videoID),
            .init(name: "key", value: apiKey)
        ]

        let (data, response) = try await URLSession.shared.data(from: components.url!)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw APIError.badResponse }

        let decoded = try JSONDecoder().decode(VideoResponse.self, from: data)
        guard let item = decoded.items.first else { throw APIError.decodingFailed }

        return Track(
            id: videoID,
            title: item.snippet.title.htmlDecoded,
            artistName: item.snippet.channelTitle,
            artistID: item.snippet.channelId,
            thumbnailURL: URL(string: item.snippet.thumbnails.high?.url ?? item.snippet.thumbnails.defaultThumb.url),
            duration: ISO8601DurationParser.parse(item.contentDetails.duration)
        )
    }
}

// MARK: - Response models (subset of the YouTube Data API v3 schema)

private struct SearchResponse: Decodable { let items: [SearchItem] }
private struct SearchItem: Decodable { let id: VideoIDContainer; let snippet: Snippet }
private struct VideoIDContainer: Decodable { let videoId: String? }

private struct VideoResponse: Decodable { let items: [VideoItem] }
private struct VideoItem: Decodable { let snippet: Snippet; let contentDetails: ContentDetails }
private struct ContentDetails: Decodable { let duration: String }

private struct Snippet: Decodable {
    let title: String
    let channelTitle: String
    let channelId: String
    let thumbnails: Thumbnails
}
private struct Thumbnails: Decodable {
    let defaultThumb: Thumbnail
    let high: Thumbnail?
    enum CodingKeys: String, CodingKey { case defaultThumb = "default"; case high }
}
private struct Thumbnail: Decodable { let url: String }

private enum ISO8601DurationParser {
    /// Parses YouTube's ISO-8601 style durations, e.g. "PT4M13S" -> 253 seconds.
    static func parse(_ raw: String) -> TimeInterval {
        var hours = 0, minutes = 0, seconds = 0
        var number = ""
        for char in raw {
            if char.isNumber { number.append(char); continue }
            switch char {
            case "H": hours = Int(number) ?? 0
            case "M": minutes = Int(number) ?? 0
            case "S": seconds = Int(number) ?? 0
            default: break
            }
            number = ""
        }
        return TimeInterval(hours * 3600 + minutes * 60 + seconds)
    }
}

private extension String {
    var htmlDecoded: String {
        guard let data = self.data(using: .utf8) else { return self }
        let attributed = try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
            documentAttributes: nil
        )
        return attributed?.string ?? self
    }
}
