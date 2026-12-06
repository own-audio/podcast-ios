import FeedKit
import Foundation
import Testing

@testable import PodcastLibrary

private func feed(_ name: String, _ address: String) -> OPMLFeed { OPMLFeed(title: name, feedURL: URL(string: address)!) }

private func rss(_ title: String, moved: String? = nil) -> Data {
    Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel><title>\(title)</title>
    \(moved.map { "<itunes:new-feed-url>\($0)</itunes:new-feed-url>" } ?? "")
    <item><title>One</title><guid>1</guid><enclosure url="https://cdn.example.com/1.mp3" type="audio/mpeg" length="1"/></item>
    </channel></rss>
    """.utf8)
}

/// Counts how many fetches run at once, to check the importer's limit.
private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var running = 0
    private(set) var most = 0
    func enter() { lock.withLock { running += 1; most = max(most, running) } }
    func leave() { lock.withLock { running -= 1 } }
}

@Suite("OPML import")
struct OPMLImportTests {
    @Test("shows already followed are marked, however their address is spelt")
    func marksFollowed() {
        let document = OPMLDocument(feeds: [
            feed("A", "https://a.example.com/rss"), feed("B", "http://www.b.example.com/rss/"), feed("C", "https://c.example.com/rss"),
        ])
        let entries = OPMLImport.entries(document, followedFeeds: [URL(string: "https://b.example.com/rss")!, URL(string: "https://elsewhere.example.com")!])
        #expect(entries.map(\.isFollowed) == [false, true, false])
        #expect(Set(entries.map(\.id)).count == 3)
    }

    @Test("into the phone's library: new shows added, a followed one and a moved duplicate counted as there, bad feeds failed, the rest unharmed")
    func intoFeedLibrary() async throws {
        let mock = await MockURLProtocol.makeStubbedSession { request in
            switch request.url?.path ?? "" {
            case "/old.xml": .init(statusCode: 200, body: rss("Old", moved: "https://feeds.example.com/new.xml"))
            case "/new.xml": .init(statusCode: 200, body: rss("Old"))
            case "/one.xml": .init(statusCode: 200, body: rss("One"))
            case "/two.xml": .init(statusCode: 200, body: rss("Two"))
            case "/page.html": .init(statusCode: 200, body: Data("<html><body>Hi</body></html>".utf8), headers: ["Content-Type": "text/html"])
            default: .init(statusCode: 404, body: Data())
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("opml-\(UUID().uuidString)", isDirectory: true)
        let library = FeedLibrary(directory: directory, fetcher: FeedFetcher(session: mock.urlSession))
        let before = try await library.follow(feedURL: URL(string: "https://feeds.example.com/new.xml")!)

        let feeds = [
            feed("One", "https://feeds.example.com/one.xml"),
            feed("Gone", "https://feeds.example.com/missing.xml"),
            feed("Old address", "https://feeds.example.com/old.xml"),
            feed("Web page", "https://feeds.example.com/page.html"),
            feed("Two", "https://feeds.example.com/two.xml"),
        ]
        let results = await OPMLImport.run(feeds, knownShowIds: [before.id], concurrency: 2) { url in
            try await library.follow(feedURL: url)
        }
        #expect(results.map(\.feed) == feeds, "in the file's order")
        let summary = results.map { result -> String in
            switch result.outcome {
            case .added(let show): "added \(show.title)"
            case .alreadyFollowed: "there"
            case .failed(let error as SourceError): "failed \(error)"
            case .failed: "failed"
            }
        }
        #expect(summary == ["added One", "failed network", "there", "failed notAFeed", "added Two"])
        let titles = await library.shows().map(\.title)
        #expect(titles == ["Old", "One", "Two"], "the moved feed did not become a second show")
    }

    @Test("two lines of the file that turn out to be the same show: one added, one already there")
    func sameShowTwice() async {
        let show = Show(id: "s1", title: "Same")
        let results = await OPMLImport.run([feed("A", "https://a.example.com"), feed("B", "https://b.example.com")], concurrency: 1) { _ in show }
        let added = results.filter { if case .added = $0.outcome { true } else { false } }.count
        let there = results.filter { if case .alreadyFollowed = $0.outcome { true } else { false } }.count
        #expect(added == 1 && there == 1)
    }

    @Test("never more fetches at once than asked for, and progress counts every feed")
    func concurrencyLimit() async {
        let gate = Gate()
        let feeds = (0..<12).map { feed("F\($0)", "https://f\($0).example.com/rss") }
        let counter = Gate()
        let results = await OPMLImport.run(feeds, concurrency: 3, follow: { url in
            gate.enter()
            defer { gate.leave() }
            try await Task.sleep(for: .milliseconds(20))
            if url.host() == "f5.example.com" { throw SourceError.network }
            return Show(id: url.absoluteString, title: url.host() ?? "")
        }, progress: { _ in counter.enter() })
        #expect(gate.most <= 3 && gate.most >= 2)
        #expect(counter.most == 12)
        #expect(results.count == 12)
        #expect(results.filter { if case .failed = $0.outcome { true } else { false } }.map(\.feed.title) == ["F5"])
    }

    @Test("export and import again: the same feeds come back, already followed")
    func exportRoundTrip() throws {
        let shows = [
            Show(id: "1", title: "Tom & Jerry", feedURL: URL(string: "https://example.com/tj.xml"), link: URL(string: "https://example.com")),
            Show(id: "2", title: "No feed (server only)"),
            Show(id: "3", title: "Čeština", feedURL: URL(string: "http://example.cz/rss?x=1&y=2")),
        ]
        let data = OPMLWriter.write(title: "Export", feeds: shows.compactMap { show in show.feedURL.map { OPMLFeed(title: show.title, feedURL: $0, websiteURL: show.link) } })
        let document = try OPMLParser.parse(data)
        #expect(document.feeds.map(\.title) == ["Tom & Jerry", "Čeština"])
        let entries = OPMLImport.entries(document, followedFeeds: shows.compactMap(\.feedURL))
        #expect(entries.allSatisfy { $0.isFollowed })
    }
}
