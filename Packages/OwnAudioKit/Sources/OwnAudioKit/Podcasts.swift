import Foundation

// Podcasts in `/api/v2`: the shows a household follows and their episodes, as the server keeps
// them, and following and unfollowing by feed address.

public struct Podcast: Decodable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let credits: [Credit]?
    public let feedUrl: String?
    public let description: String?
    public let link: String?
    public let language: String?
    public let podcastGuid: String?
    public let categories: [String]?
    /// A link to the show's artwork.
    public let image: String?
    /// `private` or `family`.
    public let visibility: String?
    public let ownerId: String?
    public let lastRefreshedAt: Date?
    /// The server stores each new episode by itself. Absent on servers before it could.
    public let autoStore: Bool?
    /// `rss`, `upload` or `youtube`: only a fetched feed can be stored on the server.
    public let source: String?
}

/// What storing a show's earlier episodes queues, or would queue for a preview.
public struct StoreAnswer: Decodable, Sendable, Equatable {
    public let episodes: Int
    /// Rough: from the episodes' durations at 128 kbit/s.
    public let estimatedBytes: Int64
}

public struct PodcastEpisode: Decodable, Sendable, Equatable, Identifiable {
    public let id: String
    public let podcastId: String
    public let guid: String?
    public let title: String
    public let description: String?
    public let publishedAt: Date?
    /// Often missing: the server has not read the file yet.
    public let durationMs: Int64?
    public let episodeNumber: Int?
    public let seasonNumber: Int?
    /// The publisher's enclosure.
    public let audioUrl: String?
    /// The server keeps a copy of the file.
    public let stored: Bool?
    public let sizeBytes: Int64?
    public let contentType: String?
    public let image: String?
    public let transcriptUrl: String?
    public let transcriptType: String?
    public let createdAt: Date?
}

extension OwnAudioClient {
    public func podcasts(cursor: String? = nil, limit: Int = 100) async throws -> Page<Podcast> {
        try await get("podcasts", query: ["cursor": cursor, "limit": String(limit)])
    }

    public func podcast(id: String) async throws -> Podcast {
        try await get("podcasts/\(id)")
    }

    /// Newest first.
    public func episodes(podcastId: String, cursor: String? = nil, limit: Int = 100) async throws -> Page<PodcastEpisode> {
        try await get("podcasts/\(podcastId)/episodes", query: ["cursor": cursor, "limit": String(limit)])
    }

    /// Follows a feed for the household: `private` or `family`, always sent (the server takes a
    /// missing one as private). The same feed again answers the show already followed.
    public func follow(feedUrl: String, visibility: String, idempotencyKey: String = UUID().uuidString) async throws -> Podcast {
        struct Body: Encodable { let feedUrl: String; let visibility: String }
        return try await call("POST", "podcasts", body: Body(feedUrl: feedUrl, visibility: visibility), idempotencyKey: idempotencyKey)
    }

    /// Stops following: the show and its episodes leave the library, for everyone it was shared
    /// with. Its owner, or a family admin for a shared show.
    public func unfollow(podcastId: String) async throws {
        try await send("DELETE", "podcasts/\(podcastId)", body: Optional<Empty>.none)
    }

    /// Shares a show with the family, or makes it private again. Its owner only: anyone else's
    /// show answers 404, as if it weren't there.
    public func setVisibility(podcastId: String, visibility: String) async throws {
        struct Body: Encodable { let visibility: String }
        try await send("PUT", "podcasts/\(podcastId)/visibility", body: Body(visibility: visibility))
    }

    /// The server stores each episode published from now on by itself. The show's owner, or a
    /// family admin for a shared show, and only someone who may add to the library.
    public func setAutoStore(podcastId: String, on: Bool) async throws -> Podcast {
        struct Body: Encodable { let autoStore: Bool }
        return try await call("PATCH", "podcasts/\(podcastId)", body: Body(autoStore: on))
    }

    /// Stores the show's earlier episodes on the server: the newest `latest` not stored yet, or
    /// all of them. With `preview`, only counts them.
    public func storeEpisodes(podcastId: String, latest: Int? = nil, preview: Bool) async throws -> StoreAnswer {
        struct Body: Encodable { let latest: Int?; let preview: Bool }
        return try await call("POST", "podcasts/\(podcastId)/store", body: Body(latest: latest, preview: preview))
    }

    public func episode(id: String) async throws -> PodcastEpisode {
        try await get("episodes/\(id)")
    }

}
