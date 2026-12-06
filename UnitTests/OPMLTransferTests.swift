import FeedKit
import Foundation
import PodcastLibrary
import Testing
@testable import OwnAudioPodcasts

/// Files handed to the app: read where they lie, refused with a reason that says why.
@Suite("OPML files")
struct OPMLTransferTests {
    private func file(_ text: String, ext: String = "opml") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("opml-\(UUID().uuidString).\(ext)")
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test("an OPML file is read, an .xml one too")
    func reads() throws {
        let text = #"<opml version="2.0"><body><outline text="One" type="rss" xmlUrl="https://one.example.com/rss"/></body></opml>"#
        for ext in ["opml", "xml"] {
            let document = try AppModel.readOPML(at: try file(text, ext: ext))
            #expect(document.feeds.map(\.title) == ["One"])
        }
    }

    @Test("a feed, an empty list and a missing file each get their own message")
    @MainActor
    func refusals() throws {
        let feed = try file(#"<rss version="2.0"><channel><title>x</title></channel></rss>"#)
        #expect(throws: OPMLError.notOPML) { try AppModel.readOPML(at: feed) }
        let empty = try file(#"<opml version="1.0"><body/></opml>"#)
        #expect(throws: OPMLError.noFeeds) { try AppModel.readOPML(at: empty) }
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("nothing-\(UUID().uuidString).opml")
        #expect(throws: OPMLError.malformed) { try AppModel.readOPML(at: missing) }
        let messages = Set([OPMLError.notOPML, .noFeeds, .malformed].map { AppModel.opmlMessage(for: $0) })
        #expect(messages.count == 3)
    }

    @Test("a failed show says whether it wasn't a feed or couldn't be reached")
    @MainActor
    func failureReasons() {
        #expect(AppModel.importFailure(SourceError.notAFeed) != AppModel.importFailure(SourceError.network))
        #expect(AppModel.importFailure(FeedError.http(404)) == AppModel.importFailure(SourceError.network))
    }
}
