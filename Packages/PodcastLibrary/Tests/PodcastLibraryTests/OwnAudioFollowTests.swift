import Foundation
import OwnAudioKit
import Testing

@testable import PodcastLibrary

/// Following on an own.audio server: shared or private, unfollowing, and who may change a show.
@Suite("own.audio following")
struct OwnAudioFollowTests {
    private let host = URL(string: "https://podcasts.example.com")!

    private static func podcast(_ visibility: String) -> String {
        #"{"id":"p1","title":"Show","feed_url":"https://feeds.example.com/show.xml","visibility":"\#(visibility)","owner_id":"u1"}"#
    }

    private func source(_ handler: @escaping @Sendable (String, String) -> (Int, String)) async -> (OwnAudioPodcastSource, MockURLProtocol.StubbedSession) {
        let mock = await MockURLProtocol.makeStubbedSession { request in
            let (status, body) = handler(request.httpMethod ?? "GET", request.url?.path ?? "")
            let type = body.hasPrefix("{") || body.hasPrefix("[") ? "application/json" : "text/plain"
            return MockURLProtocol.StubbedResponse(statusCode: status, body: Data(body.utf8), headers: ["Content-Type": type])
        }
        let tokens = TokenSession(Tokens(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture, scope: ""))
        let client = OwnAudioClient(host: host, tokens: tokens, session: mock.urlSession)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return (OwnAudioPodcastSource(client: client, store: ListeningStore(directory: directory)), mock)
    }

    @Test("adding by address is offered")
    func capability() async {
        let (source, _) = await source { _, _ in (404, "") }
        #expect(source.capabilities.contains(.addByURL))
    }

    @Test("following shared asks for the family, and the show remembers it", arguments: [true, false])
    func follow(shared: Bool) async throws {
        let (source, mock) = await source { _, _ in (201, Self.podcast(shared ? "family" : "private")) }
        let show = try await source.follow(feedURL: URL(string: "https://feeds.example.com/show.xml")!, shared: shared)
        #expect(show.id == "p1")
        #expect(await source.isShared(showId: "p1") == shared)
        let request = try #require(await mock.requestLog().first)
        let body = try #require(request.httpBody ?? request.httpBodyStream.map(Self.read))
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(sent["visibility"] == (shared ? "family" : "private"))
    }

    @Test("an address that is no feed is told apart")
    func notAFeed() async {
        let (source, _) = await source { _, _ in (422, #"{"type":"x","title":"Unprocessable","status":422,"code":"feed_unreadable"}"#) }
        await #expect(throws: SourceError.notAFeed) {
            _ = try await source.follow(feedURL: URL(string: "https://example.com/page")!, shared: false)
        }
    }

    @Test("unfollowing forgets the show")
    func unfollow() async throws {
        let (source, mock) = await source { method, _ in method == "DELETE" ? (204, "") : (201, Self.podcast("family")) }
        _ = try await source.follow(feedURL: URL(string: "https://feeds.example.com/show.xml")!, shared: true)
        try await source.unfollow(showId: "p1")
        #expect(await source.isShared(showId: "p1") == nil)
        #expect(await mock.requestLog().last?.httpMethod == "DELETE")
    }

    @Test("sharing later reads the show back from the server")
    func share() async throws {
        let (source, mock) = await source { method, path in
            switch (method, path) {
            case ("PUT", "/api/v2/podcasts/p1/visibility"): (200, #"{"visibility":"family"}"#)
            case ("GET", "/api/v2/podcasts/p1"): (200, Self.podcast("family"))
            default: (201, Self.podcast("private"))
            }
        }
        _ = try await source.follow(feedURL: URL(string: "https://feeds.example.com/show.xml")!, shared: false)
        try await source.setShared(true, showId: "p1")
        #expect(await source.isShared(showId: "p1") == true)
        #expect(await mock.requestLog().map(\.httpMethod) == ["POST", "PUT", "GET"])
    }

    @Test("someone else's show can't be shared (404) or unfollowed (403)")
    func notAllowed() async {
        let (source, _) = await source { method, _ in
            method == "PUT"
                ? (404, #"{"type":"x","title":"Not Found","status":404,"code":"not_found"}"#)
                : (403, #"{"type":"x","title":"Forbidden","status":403,"code":"forbidden"}"#)
        }
        await #expect(throws: SourceError.notAllowed) { try await source.setShared(true, showId: "p1") }
        await #expect(throws: SourceError.notAllowed) { try await source.unfollow(showId: "p1") }
    }

    @Test("storing is offered for a fetched feed on a server that knows it, never for an upload", arguments: [
        (#","auto_store":false,"source":"rss""#, false as Bool?),
        (#","auto_store":true"#, true),
        (#","auto_store":false,"source":"upload""#, nil),
        ("", nil),
    ])
    func storing(fields: String, expected: Bool?) async throws {
        let podcast = #"{"id":"p1","title":"Show","visibility":"private"\#(fields)}"#
        let (source, _) = await source { _, _ in (201, podcast) }
        _ = try await source.follow(feedURL: URL(string: "https://feeds.example.com/show.xml")!, shared: false)
        #expect(await source.storesNewEpisodes(showId: "p1") == expected)
    }

    @Test("turning storing on keeps the server's answer")
    func storingOn() async throws {
        let (source, _) = await source { method, _ in
            (method == "PATCH" ? 200 : 201, #"{"id":"p1","title":"Show","visibility":"private","auto_store":\#(method == "PATCH"),"source":"rss"}"#)
        }
        _ = try await source.follow(feedURL: URL(string: "https://feeds.example.com/show.xml")!, shared: false)
        try await source.setStoresNewEpisodes(true, showId: "p1")
        #expect(await source.storesNewEpisodes(showId: "p1") == true)
    }

    @Test("live events: the library, a translation with its episode, anything else ignored")
    func liveChanges() {
        #expect(LiveChange(LiveEvent(type: "library", id: "1", data: "{}")) == .library)
        #expect(LiveChange(LiveEvent(type: "translation", id: "2", data: #"{"id":"t1","episode_id":"e1","status":"narrating"}"#)) == .translation(episodeId: "e1"))
        #expect(LiveChange(LiveEvent(type: "translation", id: "3", data: "not json")) == .translation(episodeId: nil))
        #expect(LiveChange(LiveEvent(type: "narration", id: "4", data: "{}")) == nil)
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
