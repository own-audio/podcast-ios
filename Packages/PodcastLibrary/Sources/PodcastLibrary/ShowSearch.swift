import CryptoKit
import FeedKit
import Foundation

/// A show found by searching, before anyone follows it.
public struct ShowSearchResult: Sendable, Equatable, Identifiable, Hashable {
    public var id: String { feedURL.absoluteString }
    public var title: String
    public var author: String?
    public var feedURL: URL
    public var imageURL: URL?
    public var episodeCount: Int?
    public var genre: String?

    public init(title: String, author: String? = nil, feedURL: URL, imageURL: URL? = nil, episodeCount: Int? = nil, genre: String? = nil) {
        self.title = title
        self.author = author
        self.feedURL = feedURL
        self.imageURL = imageURL
        self.episodeCount = episodeCount
        self.genre = genre
    }
}

/// Apple's public iTunes Search: no key and no account, and it knows nearly every show, with
/// the feed URL in each answer. The listener's own Podcast Index key comes in P9.
public struct ITunesShowSearch: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// `country` is the store to search, by default the phone's region: a Czech show is found in
    /// the Czech store first.
    public func search(_ term: String, country: String? = Locale.current.region?.identifier, limit: Int = 30) async throws -> [ShowSearchResult] {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "term", value: trimmed),
            URLQueryItem(name: "limit", value: String(limit)),
        ] + (country.map { [URLQueryItem(name: "country", value: $0.lowercased())] } ?? [])
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(from: components.url!)
        } catch {
            throw SourceError.network
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SourceError.network }
        struct Answer: Decodable {
            struct Item: Decodable {
                let collectionName: String?
                let artistName: String?
                let feedUrl: String?
                let artworkUrl600: String?
                let artworkUrl100: String?
                let trackCount: Int?
                let primaryGenreName: String?
            }
            let results: [Item]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw SourceError.server("unreadable search answer") }
        var seen = Set<String>()
        // A show without a feed URL (Apple-exclusive, or withdrawn) can't be followed; it is left out.
        return answer.results.compactMap { item in
            guard let feed = item.feedUrl.flatMap(URL.init(string:)), let title = item.collectionName, seen.insert(feed.absoluteString).inserted else { return nil }
            return ShowSearchResult(title: title, author: item.artistName, feedURL: feed, imageURL: (item.artworkUrl600 ?? item.artworkUrl100).flatMap(URL.init(string:)), episodeCount: item.trackCount, genre: item.primaryGenreName)
        }
    }
}

/// The Podcast Index (podcastindex.org), an open directory, searched with the listener's own
/// free API key: nothing goes there unless they added one.
public struct PodcastIndexSearch: Sendable {
    public let key: String
    private let secret: String
    private let session: URLSession
    private let now: @Sendable () -> Date

    public init(key: String, secret: String, session: URLSession = .shared, now: @escaping @Sendable () -> Date = Date.init) {
        self.key = key
        self.secret = secret
        self.session = session
        self.now = now
    }

    /// The index's signed headers: the key, the time in Unix seconds, and SHA-1 of key, secret
    /// and that time, in hex.
    static func headers(key: String, secret: String, date: Date) -> [String: String] {
        let time = String(Int(date.timeIntervalSince1970))
        let digest = Insecure.SHA1.hash(data: Data((key + secret + time).utf8))
        return [
            "X-Auth-Key": key,
            "X-Auth-Date": time,
            "Authorization": digest.map { String(format: "%02x", $0) }.joined(),
            "User-Agent": "own.audio Podcasts",
        ]
    }

    public func search(_ term: String, limit: Int = 30) async throws -> [ShowSearchResult] {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var components = URLComponents(string: "https://api.podcastindex.org/api/1.0/search/byterm")!
        components.queryItems = [URLQueryItem(name: "q", value: trimmed), URLQueryItem(name: "max", value: String(limit))]
        var request = URLRequest(url: components.url!)
        for (field, value) in Self.headers(key: key, secret: secret, date: now()) { request.setValue(value, forHTTPHeaderField: field) }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SourceError.network
        }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401, 403: throw SourceError.signInRejected
        default: throw SourceError.network
        }
        struct Answer: Decodable {
            struct Feed: Decodable {
                let title: String?
                let url: String?
                let author: String?
                let image: String?
                let artwork: String?
                let episodeCount: Int?
                let categories: [String: String]?
                let dead: Int?
            }
            let feeds: [Feed]?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw SourceError.server("unreadable search answer") }
        var seen = Set<String>()
        return (answer.feeds ?? []).compactMap { feed in
            guard feed.dead != 1, let url = feed.url.flatMap(URL.init(string:)), let title = feed.title, !title.isEmpty,
                  seen.insert(url.absoluteString).inserted else { return nil }
            let picture = [feed.artwork, feed.image].compactMap { $0 }.first { !$0.isEmpty }
            let genre = feed.categories?.sorted { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }.first?.value
            return ShowSearchResult(title: title, author: feed.author?.isEmpty == false ? feed.author : nil, feedURL: url,
                                    imageURL: picture.flatMap(URL.init(string:)), episodeCount: feed.episodeCount, genre: genre)
        }
    }
}

extension ShowSearchResult {
    /// Apple's results first, then the Podcast Index's shows Apple didn't find: the same feed
    /// counts once, whatever its scheme, `www.` or trailing slash.
    public static func merging(_ first: [ShowSearchResult], _ more: [ShowSearchResult]) -> [ShowSearchResult] {
        var seen = Set(first.map { OPMLParser.matchKey($0.feedURL) })
        return first + more.filter { seen.insert(OPMLParser.matchKey($0.feedURL)).inserted }
    }
}
