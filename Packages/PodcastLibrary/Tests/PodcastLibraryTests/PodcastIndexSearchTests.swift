import Foundation
import Testing

@testable import PodcastLibrary

@Suite("Podcast Index search")
struct PodcastIndexSearchTests {
    @Test("requests are signed with SHA-1 of key, secret and the time")
    func headers() {
        let headers = PodcastIndexSearch.headers(key: "KEY", secret: "SECRET", date: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(headers["X-Auth-Key"] == "KEY")
        #expect(headers["X-Auth-Date"] == "1700000000")
        #expect(headers["Authorization"] == "5f8983664e541a83aaae7f3a47f1957fbca48aec")
        #expect(headers["User-Agent"]?.isEmpty == false)
    }

    @Test("an answer becomes shows; dead feeds and ones without an address are left out")
    func decodes() async throws {
        let mock = await MockURLProtocol.makeStubbedSession { request in
            #expect(request.url?.host() == "api.podcastindex.org")
            #expect(request.url?.path == "/api/1.0/search/byterm")
            #expect(request.url?.query?.contains("q=history") == true)
            #expect(request.value(forHTTPHeaderField: "X-Auth-Key") == "KEY")
            return .init(statusCode: 200, body: Data(#"""
            {"status":"true","feeds":[
              {"id":1,"title":"History Hour","url":"https://feeds.example.com/history.xml","author":"Ann","image":"https://img.example.com/a.jpg","artwork":"","episodeCount":120,"categories":{"9":"History","55":"News"},"dead":0},
              {"id":2,"title":"Gone","url":"https://feeds.example.com/gone.xml","dead":1},
              {"id":3,"title":"No address","url":null}
            ],"count":3}
            """#.utf8), headers: ["Content-Type": "application/json"])
        }
        let search = PodcastIndexSearch(key: "KEY", secret: "SECRET", session: mock.urlSession)
        let shows = try await search.search("history")
        #expect(shows.map(\.title) == ["History Hour"])
        #expect(shows[0].author == "Ann" && shows[0].episodeCount == 120 && shows[0].genre == "History")
        #expect(shows[0].imageURL?.lastPathComponent == "a.jpg")
    }

    @Test("a refused key is told apart from the network")
    func refused() async {
        let mock = await MockURLProtocol.makeStubbedSession { _ in .init(statusCode: 401, body: Data(), headers: [:]) }
        let search = PodcastIndexSearch(key: "KEY", secret: "wrong", session: mock.urlSession)
        await #expect(throws: SourceError.signInRejected) { _ = try await search.search("news") }
    }

    @Test("merging keeps Apple's order and adds only shows Apple didn't find")
    func merging() {
        let apple = [ShowSearchResult(title: "A", feedURL: URL(string: "https://feeds.example.com/a.xml")!)]
        let index = [
            ShowSearchResult(title: "A again", feedURL: URL(string: "http://www.feeds.example.com/a.xml/")!),
            ShowSearchResult(title: "B", feedURL: URL(string: "https://feeds.example.com/b.xml")!),
        ]
        #expect(ShowSearchResult.merging(apple, index).map(\.title) == ["A", "B"])
    }
}
