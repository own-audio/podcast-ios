import FeedKit
import Foundation

/// Moving shows in from another podcast app: which of an OPML file's shows are already
/// followed, then following the rest a few at a time. The app does this itself, on any source —
/// the phone's feeds or a server's add-by-feed — so no server needs to know OPML.
public enum OPMLImport {
    /// One show of the file, and whether the source already follows it.
    public struct Entry: Sendable, Identifiable, Equatable {
        public var feed: OPMLFeed
        public var isFollowed: Bool
        public var id: String { OPMLParser.matchKey(feed.feedURL) }
    }

    /// The file's shows in its order, those already followed marked (by feed address, however
    /// it is spelt).
    public static func entries(_ document: OPMLDocument, followedFeeds: [URL]) -> [Entry] {
        let followed = Set(followedFeeds.map(OPMLParser.matchKey))
        return document.feeds.map { Entry(feed: $0, isFollowed: followed.contains(OPMLParser.matchKey($0.feedURL))) }
    }

    public enum Outcome: Sendable {
        case added(Show)
        /// Followed before, or the same show as another line of the file (a feed that moved).
        case alreadyFollowed
        case failed(any Error)
    }

    public struct Result: Sendable {
        public var feed: OPMLFeed
        public var outcome: Outcome
    }

    /// Follows each feed with `follow`, `concurrency` at a time, and says how each went, in the
    /// file's order. A feed that fails is reported and the rest go on. A show the source hands
    /// back that was there before (`knownShowIds`), or that an earlier line already added,
    /// counts as already followed.
    public static func run(
        _ feeds: [OPMLFeed],
        knownShowIds: Set<String> = [],
        concurrency: Int = 4,
        follow: @escaping @Sendable (URL) async throws -> Show,
        progress: @escaping @Sendable (Int) async -> Void = { _ in }
    ) async -> [Result] {
        var outcomes = [Outcome?](repeating: nil, count: feeds.count)
        var seen = knownShowIds
        var done = 0
        await withTaskGroup(of: (Int, Swift.Result<Show, any Error>).self) { group in
            var next = 0
            func start() {
                guard next < feeds.count else { return }
                let index = next, url = feeds[index].feedURL
                next += 1
                group.addTask {
                    do { return (index, .success(try await follow(url))) } catch { return (index, .failure(error)) }
                }
            }
            for _ in 0..<max(1, concurrency) { start() }
            for await (index, result) in group {
                switch result {
                case .success(let show):
                    outcomes[index] = seen.insert(show.id).inserted ? .added(show) : .alreadyFollowed
                case .failure(let error):
                    outcomes[index] = .failed(error)
                }
                done += 1
                await progress(done)
                if !Task.isCancelled { start() }
            }
        }
        return zip(feeds, outcomes).map { Result(feed: $0, outcome: $1 ?? .failed(CancellationError())) }
    }
}
