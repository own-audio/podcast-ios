import Foundation
import Testing

@testable import OwnAudioKit

@Suite("Following")
struct FollowTests {
    private let host = URL(string: "https://podcasts.example.com")!

    private func client(_ handler: @escaping @Sendable (URLRequest) -> MockURLProtocol.StubbedResponse) async -> (OwnAudioClient, MockURLProtocol.StubbedSession) {
        let mock = await MockURLProtocol.makeStubbedSession(handler)
        let tokens = TokenSession(Tokens(accessToken: "a", refreshToken: "r", expiresAt: Date().addingTimeInterval(3600), scope: ""))
        return (OwnAudioClient(host: host, tokens: tokens, session: mock.urlSession), mock)
    }

    private static func json(_ text: String, status: Int = 200) -> MockURLProtocol.StubbedResponse {
        .init(statusCode: status, body: Data(text.utf8), headers: ["Content-Type": "application/json"])
    }

    static let podcast = #"{"id":"p1","title":"Show","feed_url":"https://feeds.example.com/show.xml","visibility":"family","owner_id":"u1","auto_store":true,"source":"rss"}"#

    @Test("following posts the feed and who sees it, with an idempotency key")
    func follow() async throws {
        let (client, mock) = await client { _ in Self.json(Self.podcast, status: 201) }
        let podcast = try await client.follow(feedUrl: "https://feeds.example.com/show.xml", visibility: "family")
        let request = try #require(await mock.requestLog().first)
        #expect(request.httpMethod == "POST" && request.url?.path == "/api/v2/podcasts")
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key")?.isEmpty == false)
        let body = try #require(try JSONSerialization.jsonObject(with: Self.body(request)) as? [String: String])
        #expect(body == ["feed_url": "https://feeds.example.com/show.xml", "visibility": "family"])
        #expect(podcast.id == "p1" && podcast.visibility == "family" && podcast.autoStore == true)
    }

    @Test("unfollowing deletes the show")
    func unfollow() async throws {
        let (client, mock) = await client { _ in .init(statusCode: 204, body: Data(), headers: [:]) }
        try await client.unfollow(podcastId: "p1")
        let request = try #require(await mock.requestLog().first)
        #expect(request.httpMethod == "DELETE" && request.url?.path == "/api/v2/podcasts/p1")
    }

    @Test("changing who sees a show puts the new visibility")
    func visibility() async throws {
        let (client, mock) = await client { _ in Self.json(#"{"visibility":"private"}"#) }
        try await client.setVisibility(podcastId: "p1", visibility: "private")
        let request = try #require(await mock.requestLog().first)
        #expect(request.httpMethod == "PUT" && request.url?.path == "/api/v2/podcasts/p1/visibility")
        let body = try #require(try JSONSerialization.jsonObject(with: Self.body(request)) as? [String: String])
        #expect(body == ["visibility": "private"])
    }

    @Test("a show's translations and their count")
    func feedTranslations() async throws {
        let (client, mock) = await client { request in
            request.url?.path.hasSuffix("/count") == true ? Self.json(#"{"count":3}"#) : Self.json("[]")
        }
        #expect(try await client.translations(feedId: "p1").isEmpty)
        #expect(try await client.translationCount(feedId: "p1") == 3)
        let paths = await mock.requestLog().compactMap(\.url?.path)
        #expect(paths == ["/api/v2/translation/feeds/p1", "/api/v2/translation/feeds/p1/count"])
    }

    @Test("saving new episodes patches the show")
    func autoStore() async throws {
        let (client, mock) = await client { _ in Self.json(Self.podcast) }
        let podcast = try await client.setAutoStore(podcastId: "p1", on: true)
        let request = try #require(await mock.requestLog().first)
        #expect(request.httpMethod == "PATCH" && request.url?.path == "/api/v2/podcasts/p1")
        let body = try #require(try JSONSerialization.jsonObject(with: Self.body(request)) as? [String: Bool])
        #expect(body == ["auto_store": true])
        #expect(podcast.autoStore == true && podcast.source == "rss")
    }

    @Test("earlier episodes: a preview counts, the real one queues the newest few")
    func store() async throws {
        let (client, mock) = await client { _ in Self.json(#"{"episodes":12,"estimated_bytes":345000000}"#, status: 202) }
        let answer = try await client.storeEpisodes(podcastId: "p1", latest: 10, preview: false)
        #expect(answer == StoreAnswer(episodes: 12, estimatedBytes: 345_000_000))
        let request = try #require(await mock.requestLog().first)
        #expect(request.httpMethod == "POST" && request.url?.path == "/api/v2/podcasts/p1/store")
        let body = try #require(try JSONSerialization.jsonObject(with: Self.body(request)) as? [String: Any])
        #expect(body["latest"] as? Int == 10 && body["preview"] as? Bool == false)
    }

    private static func body(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
