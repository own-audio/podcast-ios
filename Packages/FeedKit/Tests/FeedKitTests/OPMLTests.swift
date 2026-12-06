import Foundation
import Testing

@testable import FeedKit

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

@Suite("OPML")
struct OPMLTests {
    @Test("an Apple Podcasts shortcut's flat list, with a byte-order mark and blank lines first, one outline without a type")
    func appleShortcut() throws {
        let document = try OPMLParser.parse(try fixture("opml-apple-shortcut.opml"))
        #expect(document.title == "Apple Podcasts Subscriptions")
        #expect(document.feeds.map(\.title) == ["The Workshop Hour", "Radio Lab Notes", "Café Talk"])
        #expect(document.feeds.map(\.feedURL.absoluteString) == [
            "https://feeds.example.com/workshop", "http://example.org/radiolab/rss.xml", "https://cafe.example.net/feed?format=rss&lang=fr",
        ])
    }

    @Test("Overcast's extended export: shows only, not the playlists or the episodes listed inside each show")
    func overcast() throws {
        let document = try OPMLParser.parse(try fixture("opml-overcast.opml"))
        #expect(document.feeds.map(\.title) == ["Accidental Tech Podcast", "Hard & Fork"])
        #expect(document.feeds[0].feedURL == URL(string: "https://atp.example.fm/rss"))
        #expect(document.feeds[0].websiteURL == URL(string: "https://atp.example.fm"))
    }

    @Test("Pocket Casts: the shows inside a 'feeds' folder, single-quoted declaration")
    func pocketCasts() throws {
        let document = try OPMLParser.parse(try fixture("opml-pocketcasts.opml"))
        #expect(document.title == "Pocket Casts Feeds")
        #expect(document.feeds.map(\.title) == ["99% Invisible", "Song Exploder", "Pocket Casts private feed"])
    }

    @Test("AntennaPod OPML 2.0, non-ASCII titles and an address with a non-ASCII path")
    func antennaPod() throws {
        let document = try OPMLParser.parse(try fixture("opml-antennapod.opml"))
        #expect(document.feeds.map(\.title) == ["Podcast Ostrava", "Čeština pro cizince"])
        #expect(document.feeds[1].feedURL.host() == "example.cz")
    }

    @Test("a messy hand-made file: nested folders, HTML entities, bare ampersands, whitespace, feed: links, duplicates, links and broken addresses")
    func messy() throws {
        let document = try OPMLParser.parse(try fixture("opml-messy.opml"))
        #expect(document.title == "My Podcasts")
        #expect(document.feeds.map(\.title) == [
            "Le Monde édition", "Spaced Out", "Tom & Jerry Show", "gPodder Show", "Duplicate, http", "untitled.example.com",
        ])
        #expect(document.feeds.map(\.feedURL.absoluteString) == [
            "https://example.fr/podcast.xml?a=1&b=2", "https://spaced.example.com/feed", "https://tj.example.com/rss",
            "https://gpodder.example.net/feed.xml", "http://feeds.example.com/workshop/", "https://untitled.example.com/rss",
        ])
    }

    @Test("a UTF-16 file reads like a UTF-8 one")
    func utf16() throws {
        let text = """
        <?xml version="1.0" encoding="UTF-16"?>
        <opml version="1.0"><body><outline text="Žluťoučký kůň" type="rss" xmlUrl="https://example.com/kun.xml"/></body></opml>
        """
        var data = Data([0xFF, 0xFE])
        data.append(text.data(using: .utf16LittleEndian)!)
        let document = try OPMLParser.parse(data)
        #expect(document.feeds == [OPMLFeed(title: "Žluťoučký kůň", feedURL: URL(string: "https://example.com/kun.xml")!)])
    }

    @Test("not OPML: a feed, an HTML page; OPML with no feeds; garbage")
    func refusals() throws {
        #expect(throws: OPMLError.notOPML) { try OPMLParser.parse(try fixture("itunes.xml")) }
        #expect(throws: OPMLError.notOPML) { try OPMLParser.parse(try fixture("notafeed.html")) }
        #expect(throws: OPMLError.noFeeds) { try OPMLParser.parse(try fixture("opml-not-feed.xml")) }
        #expect(throws: OPMLError.malformed) { try OPMLParser.parse(Data("not xml at all".utf8)) }
        #expect(throws: OPMLError.malformed) { try OPMLParser.parse(Data()) }
    }

    @Test("a file cut off part way still gives the feeds before the break")
    func truncated() throws {
        let text = """
        <?xml version="1.0"?><opml version="2.0"><body>
        <outline text="One" type="rss" xmlUrl="https://one.example.com/rss"/>
        <outline text="Two" type="rss" xmlUrl="https://two.example.com/rss"/>
        <outline text="Thr
        """
        let document = try OPMLParser.parse(Data(text.utf8))
        #expect(document.feeds.map(\.title) == ["One", "Two"])
    }

    @Test("feed addresses as other apps write them")
    func addresses() {
        #expect(OPMLParser.feedURL("feed://example.com/rss")?.absoluteString == "https://example.com/rss")
        #expect(OPMLParser.feedURL("feed:https://example.com/rss")?.absoluteString == "https://example.com/rss")
        #expect(OPMLParser.feedURL("podcast://example.com/rss")?.absoluteString == "https://example.com/rss")
        #expect(OPMLParser.feedURL("itpc://example.com/rss")?.absoluteString == "https://example.com/rss")
        #expect(OPMLParser.feedURL("example.com/rss")?.absoluteString == "https://example.com/rss")
        #expect(OPMLParser.feedURL("  http://example.com/a b.xml\n")?.absoluteString == "http://example.com/a%20b.xml")
        #expect(OPMLParser.feedURL("ftp://example.com/rss") == nil)
        #expect(OPMLParser.feedURL("mailto:someone@example.com") == nil)
        #expect(OPMLParser.feedURL("javascript:alert(1)") == nil)
        #expect(OPMLParser.feedURL("example.com:8080/rss")?.absoluteString == "https://example.com:8080/rss")
        #expect(OPMLParser.feedURL("") == nil)
    }

    @Test("the same feed matches across http/https, host case, www and a trailing slash, but not across paths or queries")
    func matching() {
        let key = OPMLParser.matchKey(URL(string: "https://feeds.example.com/show")!)
        #expect(OPMLParser.matchKey(URL(string: "http://Feeds.Example.com/show/")!) == key)
        #expect(OPMLParser.matchKey(URL(string: "https://www.feeds.example.com/show")!) == key)
        #expect(OPMLParser.matchKey(URL(string: "https://feeds.example.com:443/show")!) == key)
        #expect(OPMLParser.matchKey(URL(string: "https://feeds.example.com/other")!) != key)
        #expect(OPMLParser.matchKey(URL(string: "https://feeds.example.com/show?id=2")!) != key)
    }

    @Test("what the writer writes, the parser reads back the same, special characters and all")
    func roundTrip() throws {
        let feeds = [
            OPMLFeed(title: "Tom & Jerry <Live> \"Quoted\" 'single'", feedURL: URL(string: "https://example.com/feed?a=1&b=2")!, websiteURL: URL(string: "https://example.com")),
            OPMLFeed(title: "Čeština\npro cizince", feedURL: URL(string: "http://example.cz/rss")!),
            OPMLFeed(title: "Bell\u{07}", feedURL: URL(string: "https://bell.example.com/rss")!),
        ]
        let data = OPMLWriter.write(title: "own.podcast & friends", feeds: feeds, created: Date(timeIntervalSince1970: 0))
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("<opml version=\"2.0\">"))
        #expect(text.contains("<dateCreated>Thu, 01 Jan 1970 00:00:00 GMT</dateCreated>"))
        let document = try OPMLParser.parse(data)
        #expect(document.title == "own.podcast & friends")
        #expect(document.feeds.map(\.feedURL) == feeds.map(\.feedURL))
        #expect(document.feeds.map(\.websiteURL) == feeds.map(\.websiteURL))
        // Titles come back with whitespace collapsed and characters XML can't carry dropped.
        #expect(document.feeds.map(\.title) == ["Tom & Jerry <Live> \"Quoted\" 'single'", "Čeština pro cizince", "Bell"])
    }

    @Test("an OPML file is still not a feed")
    func notAFeed() throws {
        #expect(throws: FeedError.notAFeed) { try FeedParser.parse(try fixture("opml-pocketcasts.opml")) }
    }
}
