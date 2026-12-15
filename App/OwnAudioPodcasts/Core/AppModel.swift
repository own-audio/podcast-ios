import AudiobookshelfKit
import FeedKit
import Foundation
import GPodderKit
import Observation
import OSLog
import OwnAudioKit
import PlayerCore
import PodcastLibrary
import SpokenEngine
import UIKit

/// Where a show or an episode comes from: the phone's own feeds, or one of the servers.
enum SourceRef: Hashable, Sendable {
    case phone
    case server(UUID)
    /// One library of a server (Audiobookshelf), for the switch and for adding shows; items
    /// themselves always belong to `.server`.
    case library(UUID, String)

    var id: String {
        switch self {
        case .phone: "phone"
        case .server(let id): id.uuidString
        case .library(let id, let library): id.uuidString + "#" + library
        }
    }

    var serverId: UUID? {
        switch self {
        case .phone: nil
        case .server(let id), .library(let id, _): id
        }
    }

    init?(id: String) {
        if id == "phone" {
            self = .phone
        } else if let hash = id.firstIndex(of: "#"), let uuid = UUID(uuidString: String(id[..<hash])) {
            self = .library(uuid, String(id[id.index(after: hash)...]))
        } else if let uuid = UUID(uuidString: id) {
            self = .server(uuid)
        } else {
            return nil
        }
    }
}

struct SourcedShow: Identifiable, Hashable, Sendable {
    let source: SourceRef
    let show: Show
    var id: String { source.id + "/" + show.id }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.show == b.show }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct SourcedEpisode: Identifiable, Hashable, Sendable {
    let source: SourceRef
    let episode: Episode
    /// `<source>/<show>|<episode>`: unique across every source, and the player's id for it.
    var id: String { source.id + "/" + episode.key.description }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.episode == b.episode }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static func parse(_ id: String) -> (SourceRef, EpisodeKey)? {
        guard let slash = id.firstIndex(of: "/"), let source = SourceRef(id: String(id[..<slash])),
              let key = EpisodeKey(String(id[id.index(after: slash)...])) else { return nil }
        return (source, key)
    }
}

/// The whole app's state: the sources and their shows, New Episodes, positions, the player.
/// Screens read it and call it; nothing else talks to a source.
@Observable
@MainActor
final class AppModel {
    static let shared = AppModel()
    nonisolated static let upNextLog = Logger(subsystem: "audio.own.podcastplayer", category: "upNext")
    nonisolated static let refreshLog = Logger(subsystem: "audio.own.podcastplayer", category: "refresh")

    private(set) var hasLoaded = false
    private(set) var servers: [ServerRecord] = []
    private(set) var shows: [SourcedShow] = []
    private(set) var inbox: [SourcedEpisode] = []
    /// By `SourcedEpisode.id`.
    private(set) var progress: [String: ListeningProgress] = [:]
    private(set) var isRefreshing = false
    /// Sources that could not be read the last time; their shows are left out until they answer.
    private(set) var unreachable: Set<SourceRef> = []
    var actionError: String?

    private(set) var nowPlaying: SourcedEpisode?
    private(set) var nowPlayingShow: Show?

    let nowPlayingController = NowPlayingController()
    let engine: SpokenEngine
    let settings = PlaybackSettings()
    let network = NetworkMonitor()
    let phone: FeedLibrary
    let downloads = DownloadManager()
    /// What streams on Wi-Fi is kept here, so seeking back and listening again read the disk.
    @ObservationIgnored private var listeningCache: TrackFileCache!
    @ObservationIgnored private var listeningCacheTask: Task<Void, Never>?
    static let listeningCacheCapBytes: Int64 = 1 << 30
    nonisolated static let listeningCacheDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("listening-cache", isDirectory: true)
    /// The next minutes of a streamed episode, on disk (`StreamWindow`), on any network; shares
    /// the listening cache's cap.
    let streamWindow = StreamWindow(
        directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("listening-window", isDirectory: true),
        session: AppModel.session
    )
    /// Where own.audio storage is blocked on a network (a company firewall), its files come
    /// through the server's media proxy instead: for the player, the window, the listening
    /// cache and downloads alike. Kept per server and network.
    let storageRoute = ProxyMemory()
    /// Episodes with a whole copy in the listening cache: offline they play like downloads.
    private(set) var cachedEpisodeIds: Set<String> = []
    /// An episode is one file; the player knows it by this part id.
    nonisolated static let episodePartId = "audio"

    @ObservationIgnored private var sources: [UUID: any PodcastSource] = [:]
    /// One token session per server for as long as the app runs, whatever is rebuilt around it:
    /// a new one made from the record would refresh with a token the old one already rotated,
    /// and the server signs the device out for that.
    @ObservationIgnored private var tokenSessions: [UUID: TokenSessions] = [:]

    private struct TokenSessions {
        var ownAudio: OwnAudioKit.TokenSession?
        var audiobookshelf: AudiobookshelfKit.TokenSession?
    }
    @ObservationIgnored private var syncs: [UUID: GPodderSync] = [:]
    @ObservationIgnored private let store = ServerStore()
    @ObservationIgnored private let directory: URL
    /// Positions meant for a server, on disk until the server has them.
    @ObservationIgnored private let pending: PendingProgress
    /// The queue across every source; `upNextList` is what the screens show.
    @ObservationIgnored let upNext: UpNext
    private(set) var upNextList: [UpNext.Entry] = []
    @ObservationIgnored var liveUpdates: [UUID: Task<Void, Never>] = [:]
    /// Small JPEGs for the widget and CarPlay, by picture address.
    @ObservationIgnored var smallPictures: [URL: Data] = [:]
    @ObservationIgnored var widgetTask: Task<Void, Never>?
    /// The own.audio server whose podcast catalogue Discover uses; nil means Apple's directory.
    var catalogueServerId: UUID?
    /// "More like your shows", once asked; nil until then.
    var suggestions: [Suggestion]?
    /// A `feed://` or `podcast://` link opened the app: Add a Feed shows with it filled in.
    var pendingFeedAddress: String?
    /// An OPML file was opened into the app: the import screen shows with its shows.
    var pendingOPML: PendingOPML?
    @ObservationIgnored var reloadTask: Task<Void, Never>?
    /// False until a scene is on screen: a launch by CarPlay, a finished download or the
    /// background refresh opens no live-update streams.
    @ObservationIgnored var isInForeground = false
    @ObservationIgnored var openRefreshTask: Task<Void, Never>?
    /// How many times a server's live update read the lists again (for the UI tests).
    private(set) var liveReloads = 0
    private(set) var podcastIndexKey: PodcastIndexKey? = PodcastIndexKey.load()
    /// Counts `translation` events, with the episode of the last one: an episode's page reads
    /// its translations again when they move, instead of waiting for its next poll.
    private(set) var translationEvents = 0
    @ObservationIgnored private(set) var lastTranslatedEpisode: String?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    /// Stores positions past memory every minute while playing, and at once on pause, seek, stop.
    @ObservationIgnored private(set) var positionReporter: PositionReporter!
    /// When the last full refresh started, for `RefreshPolicy`'s interval.
    @ObservationIgnored private var lastRefreshAt: Date?

    /// The hosted service's edge refuses requests with no User-Agent.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpAdditionalHeaders = ["User-Agent": "own.audio Podcasts/\(appVersion) iOS"]
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    static var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    /// Made once per installation: the phone's device id on a gPodder account.
    static let installationId: String = {
        let key = "installationId"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let made = UUID().uuidString.lowercased()
        UserDefaults.standard.set(made, forKey: key)
        return made
    }()

    /// The public demo: a shared own.audio server with sample shows.
    static let demoHost = URL(string: "https://demopi.own.audio")!

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = support.appendingPathComponent("podcasts", isDirectory: true)
        if UITestFlags.isUITesting {
            try? FileManager.default.removeItem(at: directory)
        }
        phone = FeedLibrary(directory: directory.appendingPathComponent("phone", isDirectory: true), fetcher: FeedFetcher(session: Self.session))
        pending = PendingProgress(directory: directory)
        upNext = UpNext(directory: directory)
        upNextList = upNext.all
        engine = SpokenEngine(nowPlaying: nowPlayingController, resumeStore: nil)
        engine.skipForwardSecs = settings.skipForwardSecs
        engine.skipBackwardSecs = settings.skipBackwardSecs
        engine.smartRewind = SmartRewind(isEnabled: settings.smartRewind)
        engine.onPosition = { [weak self] position in self?.positionReported(position) }
        positionReporter = PositionReporter { [weak self] id, value in self?.storeProgress(value, for: id) }
        engine.artworkProvider = { [weak self] id in await self?.artwork(for: id) }
        downloads.wifiOnly = settings.wifiOnlyDownloads
        downloads.urlProvider = { [weak self] id in
            guard let self, let item = self.downloads.episodes[id]?.item, let source = self.source(item.source) else { throw SourceError.notFound }
            let playback = try await source.playback(item.episode.key)
            // A transcode made for one listen is no file to keep.
            guard !playback.isHLS else { throw DownloadError.streamOnly }
            return playback.url
        }
        let cacheDirectory = Self.listeningCacheDirectory
        if UITestFlags.isUITesting {
            try? FileManager.default.removeItem(at: cacheDirectory)
            streamWindow.clear()
        }
        listeningCache = TrackFileCache(remoteURL: { [weak self] id in
            guard let self, let item = await self.nowPlaying, item.id == id, let source = await self.source(item.source) else { throw SourceError.notFound }
            return try await source.playback(item.episode.key).url
        }, session: Self.session, cacheDirectory: cacheDirectory, storageRoute: storageRoute)
        engine.window = streamWindow
        engine.storageRoute = storageRoute
        downloads.storageRoute = storageRoute
        applyLookAhead()
        // The one locator, for play and for the player's own asking before it loads a file.
        engine.partLocator = { [weak self] id, _ in
            guard let self else { return nil }
            return await self.partLocator.locate(id).localURL
        }
        engine.partRefresher = { [weak self] id, _ in
            guard let self else { throw CancellationError() }
            return try await self.freshEpisodeURL(id)
        }
        downloads.onFileReady = { [weak self] id, url in
            guard let self, self.engine.book?.id == id else { return }
            self.engine.useLocalCopy(partId: Self.episodePartId, at: url)
        }
        network.onConnectivity = { [weak self] connected in
            guard let self, !connected else { return }
            // Lost: the player is told at once, so a stalled stream waits rather than fails.
            // Back: once it has settled (`onChange`).
            self.engine.networkChanged(isConnected: false)
            Task { await self.refreshCachedIds() }
        }
        Task { await refreshCachedIds() }
        network.onChange = { [weak self] connected in
            guard let self else { return }
            self.storageRoute.network = self.network.signature
            self.applyLookAhead()
            // An episode waiting for a signal plays on (with a fresh link if it needs one).
            self.engine.networkChanged(isConnected: connected)
            self.followLibraryChanges()
            let inBackground = UIApplication.shared.applicationState == .background
            if inBackground, connected { self.positionReporter.flush() }
            switch NetworkChangeResponse.decide(connected: connected, inBackground: inBackground, hasPendingPositions: self.pendingProgressCount > 0) {
            case .nothing, .sendPositions(chooseAddresses: false):
                break
            case .sendPositions(chooseAddresses: true):
                Task {
                    await self.chooseAddresses()
                    await self.sendPendingProgress()
                }
            case .full:
                Task {
                    await self.chooseAddresses()
                    await self.refreshIfDue()
                }
            }
        }
    }

    // MARK: - State

    var isOffline: Bool { settings.offlineMode || !network.isConnected }
    var isOfflineByChoice: Bool { settings.offlineMode }

    func setOfflineMode(_ on: Bool) {
        settings.offlineMode = on
        followLibraryChanges()
        Task {
            await reloadLists()
            if !on { await refresh() }
        }
    }

    /// Nothing followed and no server: the first-run screen.
    var isEmpty: Bool { shows.isEmpty && servers.isEmpty }

    func server(_ id: UUID) -> ServerRecord? { servers.first { $0.id == id } }

    // MARK: - The source switch

    /// The source New Episodes and Shows show; nil for all of them together.
    var activeSource: SourceRef? = SourceRef(id: UserDefaults.standard.string(forKey: "activeSource") ?? "") {
        didSet { UserDefaults.standard.set(activeSource?.id, forKey: "activeSource") }
    }

    /// The sources that have a library of their own, for the switch: this iPhone and every
    /// own.audio and Audiobookshelf server. A gPodder account syncs this iPhone's shows and is
    /// not one.
    var switchableSources: [SourceRef] {
        // own.audio first, always; then this iPhone, then the other servers and gPodder accounts.
        // A server with several libraries offers each one after itself.
        func entries(_ record: ServerRecord) -> [SourceRef] {
            let libraries = record.visibleLibraries
            return [.server(record.id)] + (libraries.count > 1 ? libraries.map { .library(record.id, $0.id) } : [])
        }
        return serversInOrder.filter { $0.kind == .ownAudio }.flatMap(entries) + [.phone]
            + serversInOrder.filter { $0.kind != .ownAudio }.flatMap(entries)
    }

    /// Each gPodder account's shows, as of its last sync: the phone's shows it holds.
    private(set) var gpodderFeeds: [UUID: Set<String>] = [:]

    private func noteAccountFeeds() async {
        for (id, sync) in syncs { gpodderFeeds[id] = await sync.accountFeeds() }
    }

    /// Whether an item of `source` belongs on the switch's `active` choice. A gPodder account
    /// holds no library of its own: its choice shows the phone's shows that are on the account.
    private func matches(_ source: SourceRef, showFeed: URL?, active: SourceRef) -> Bool {
        if case .server(let id) = active, server(id)?.kind == .gpodder {
            return source == .phone && showFeed.map { gpodderFeeds[id]?.contains($0.absoluteString) == true } == true
        }
        return source == active
    }

    private func matches(_ source: SourceRef, show: Show?, active: SourceRef) -> Bool {
        if case .library(let id, let library) = active {
            return source == .server(id) && show?.collection == library
        }
        return matches(source, showFeed: show?.feedURL, active: active)
    }

    /// Servers as every list shows them: own.audio first, then Audiobookshelf, then gPodder
    /// accounts, each by name.
    var serversInOrder: [ServerRecord] {
        func rank(_ kind: ServerKind) -> Int {
            switch kind {
            case .ownAudio: 0
            case .audiobookshelf: 1
            case .gpodder: 2
            }
        }
        return servers.sorted {
            rank($0.kind) != rank($1.kind) ? rank($0.kind) < rank($1.kind)
                : $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    var visibleInbox: [SourcedEpisode] {
        guard let activeSource else { return inbox }
        return inbox.filter { matches($0.source, show: show(for: $0), active: activeSource) }
    }

    var visibleShows: [SourcedShow] {
        guard let activeSource else { return shows }
        return shows.filter { matches($0.source, show: $0.show, active: activeSource) }
    }

    func brand(_ ref: SourceRef) -> ServerBrand {
        guard let id = ref.serverId else { return .phone }
        return server(id).map(ServerBrand.init) ?? .gpodder
    }

    func sourceName(_ ref: SourceRef) -> String {
        switch ref {
        case .phone: String(localized: "This Device")
        case .server(let id): server(id)?.displayName ?? String(localized: "Removed server")
        case .library(let id, let library):
            "\(server(id)?.displayName ?? String(localized: "Removed server")) · \(server(id)?.libraries.first { $0.id == library }?.name ?? library)"
        }
    }

    func capabilities(_ ref: SourceRef) -> Capabilities {
        source(ref)?.capabilities ?? []
    }

    /// Where shows can be followed: the phone always, and every server that takes a feed URL.
    var followTargets: [SourceRef] {
        [.phone] + serversInOrder.filter { $0.kind != .gpodder && sources[$0.id]?.capabilities.contains(.addByURL) == true }.flatMap { record -> [SourceRef] in
            // On a server with several libraries, the show goes into the one chosen.
            let libraries = record.visibleLibraries
            return libraries.count > 1 ? libraries.map { .library(record.id, $0.id) } : [.server(record.id)]
        }
    }

    func source(_ ref: SourceRef) -> (any PodcastSource)? {
        switch ref {
        case .phone: phone
        case .server(let id), .library(let id, _): sources[id]
        }
    }

    // MARK: - Loading

    func load() async {
        guard !hasLoaded else { return }
        if UITestFlags.isUITesting {
            await store.clear()
            activeSource = nil
        }
        servers = await store.loadAll()
        // A source remembered from before that is gone now would filter everything away.
        if let active = activeSource, !switchableSources.contains(active) { activeSource = nil }
        rebuildSources()
        await noteAccountFeeds()
        await addFromLaunchArguments()
        await reloadLists()
        hasLoaded = true
        await chooseAddresses()
        await loadServerIcons()
        await loadLibraries()
        downloads.resume()
        await restoreLastPlayed()
        await refreshIfDue()
        followLibraryChanges()
        await findCatalogue()
    }

    /// For UI tests and screenshots: `-debugFeedURL`, and `-debugServerKind` (ownAudio,
    /// audiobookshelf, gpodder) with `-debugServerHost`, `-debugServerUser`, `-debugServerPassword`,
    /// and `-debugServerName` for the name it is shown by.
    private func addFromLaunchArguments() async {
        let defaults = UserDefaults.standard
        for text in (defaults.string(forKey: "debugFeedURL") ?? "").split(separator: " ") {
            if let url = URL(string: String(text)) { _ = try? await phone.follow(feedURL: url) }
        }
        guard let kindName = defaults.string(forKey: "debugServerKind"),
              let host = defaults.string(forKey: "debugServerHost"),
              let user = defaults.string(forKey: "debugServerUser"),
              let password = defaults.string(forKey: "debugServerPassword") else { return }
        do {
            // "automatic" (or anything unknown) finds the kind the way the form does.
            try await addServer(kind: ServerKind(rawValue: kindName), address: host, username: user, password: password)
            if let name = defaults.string(forKey: "debugServerName"), let added = servers.last {
                await rename(id: added.id, to: name)
            }
        } catch {
            actionError = Self.message(for: error)
        }
    }

    private func rebuildSources() {
        sources = [:]
        syncs = [:]
        for record in servers {
            switch record.kind {
            case .ownAudio:
                let tokens = tokenSessions[record.id]?.ownAudio
                    ?? OwnAudioKit.TokenSession(record.ownAudioTokens, keeper: OwnAudioTokenKeeper(store: store, serverId: record.id))
                tokenSessions[record.id, default: TokenSessions()].ownAudio = tokens
                let client = OwnAudioClient(host: address(for: record), tokens: tokens, session: Self.session)
                sources[record.id] = OwnAudioPodcastSource(client: client, store: ListeningStore(directory: serverDirectory(record.id)))
            case .audiobookshelf:
                let tokens = tokenSessions[record.id]?.audiobookshelf
                    ?? AudiobookshelfKit.TokenSession(record.audiobookshelfTokens, keeper: AudiobookshelfTokenKeeper(store: store, serverId: record.id))
                tokenSessions[record.id, default: TokenSessions()].audiobookshelf = tokens
                let client = AudiobookshelfClient(host: address(for: record), tokens: tokens, session: Self.session)
                sources[record.id] = AudiobookshelfPodcastSource(client: client, store: ListeningStore(directory: serverDirectory(record.id)), fetcher: FeedFetcher(session: Self.session), canAddShows: record.canAddShows)
            case .gpodder:
                guard let password = record.password else { continue }
                let client = GPodderClient(host: address(for: record), username: record.username, password: password, session: Self.session)
                syncs[record.id] = GPodderSync(client: client, library: phone, device: Self.gpodderDevice, directory: serverDirectory(record.id))
            }
        }
        // The live streams and the catalogue hold the old sources' clients.
        if hasLoaded {
            followLibraryChanges()
            Task { await findCatalogue() }
        }
    }

    private static var gpodderDevice: String { "own-audio-podcasts-" + installationId.prefix(8) }

    private func serverDirectory(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// Every source's shows, New Episodes and positions, read again. Offline, only the phone's
    /// own feeds are read: they are on disk, and a server would only time out.
    func reloadLists() async {
        var allShows: [SourcedShow] = []
        var allInbox: [SourcedEpisode] = []
        var allProgress: [String: ListeningProgress] = [:]
        var failing = Set<SourceRef>()
        var refs: [SourceRef] = [.phone]
        if !isOffline { refs += servers.filter { $0.kind != .gpodder }.map { .server($0.id) } }
        for ref in refs {
            guard let source = source(ref) else { continue }
            do {
                let hidden = Set(ref.serverId.flatMap { server($0)?.hiddenLibraries } ?? [])
                let sourceShows = try await source.shows().filter { $0.collection.map { !hidden.contains($0) } ?? true }
                let kept = Set(sourceShows.map(\.id))
                allShows += sourceShows.map { SourcedShow(source: ref, show: $0) }
                allInbox += try await source.inbox(limit: 200).filter { hidden.isEmpty || kept.contains($0.showId) }.map { SourcedEpisode(source: ref, episode: $0) }
                for (key, value) in try await source.allProgress() {
                    allProgress[ref.id + "/" + key.description] = value
                }
            } catch {
                failing.insert(ref)
            }
        }
        shows = allShows.sorted { $0.show.title.localizedStandardCompare($1.show.title) == .orderedAscending }
        inbox = allInbox.sorted { ($0.episode.publishedAt ?? $0.episode.firstSeenAt) > ($1.episode.publishedAt ?? $1.episode.firstSeenAt) }
        progress = allProgress
        unreachable = failing
        scheduleWidgetUpdate()
    }

    /// Syncs gPodder accounts, asks every feed and server for new episodes, and reads the lists
    /// again: what a pull to refresh does. Offline it does nothing.
    func refresh() async {
        await refresh(.asked)
    }

    /// The same when the app does it by itself, if `RefreshPolicy` says it is due. When it is
    /// not, positions still waiting for a server are sent.
    func refreshIfDue() async {
        await refresh(.automatic)
    }

    private func refresh(_ trigger: RefreshPolicy.Trigger) async {
        guard !isOffline, !isRefreshing else { return }
        let inBackground = UIApplication.shared.applicationState == .background
        guard RefreshPolicy.shouldRun(trigger, lastRun: lastRefreshAt, now: Date(), inBackground: inBackground, isPlaying: engine.isPlaying) else {
            Self.refreshLog.debug("automatic refresh skipped")
            if pendingProgressCount > 0 { await sendPendingProgress() }
            return
        }
        lastRefreshAt = Date()
        isRefreshing = true
        defer { isRefreshing = false }
        await sendPendingProgress()
        for (id, sync) in syncs where (try? await sync.sync()) != nil { lastSyncs[id] = Date() }
        await noteAccountFeeds()
        _ = await phone.refresh(showId: nil)
        let force = RefreshPolicy.forcesFeeds(trigger)
        for source in sources.values { _ = try? await source.refresh(showId: nil, force: force) }
        await reloadLists()
        await applyDownloadRules()
        queueNewEpisodes()
    }

    /// After the phone's subscriptions or positions changed: one gPodder sync a few seconds later,
    /// however many changes come in between.
    func scheduleSync() {
        guard !syncs.isEmpty, !isOffline else { return }
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            for sync in self.syncs.values { _ = try? await sync.sync() }
        }
    }

    // MARK: - Shows

    /// `reload: false` leaves the lists and the gPodder sync to the caller: an import follows
    /// many shows and reads the lists once at the end.
    /// `shared`: on an own.audio server, everyone in the family sees the show.
    @discardableResult
    func follow(_ feedURL: URL, into ref: SourceRef = .phone, shared: Bool = false, reload: Bool = true) async throws -> SourcedShow {
        guard let source = source(ref) else { throw SourceError.notFound }
        let show: Show
        if case .library(_, let library) = ref, let abs = source as? AudiobookshelfPodcastSource {
            show = try await abs.follow(feedURL: feedURL, libraryId: library)
        } else if let ownAudio = source as? OwnAudioPodcastSource {
            show = try await ownAudio.follow(feedURL: feedURL, shared: shared)
        } else {
            show = try await source.follow(feedURL: feedURL)
        }
        if reload {
            await reloadLists()
            if ref == .phone { scheduleSync() }
        }
        return SourcedShow(source: ref.serverId.map { .server($0) } ?? .phone, show: show)
    }

    /// Where a show can be shared with the family when it is followed: an own.audio server.
    func offersSharing(_ ref: SourceRef) -> Bool {
        source(ref) is OwnAudioPodcastSource
    }

    /// The phone's own shows, and an own.audio server's (whose owner or a family admin may
    /// remove them). Audiobookshelf would delete the show and its files for everyone on the
    /// server, which is not a player's to do.
    func canUnfollow(_ show: SourcedShow) -> Bool {
        show.source == .phone || source(show.source) is OwnAudioPodcastSource
    }

    /// Whether the family sees an own.audio show; nil elsewhere or while unknown.
    func isShared(_ show: SourcedShow) async -> Bool? {
        guard let ownAudio = source(show.source) as? OwnAudioPodcastSource else { return nil }
        return await ownAudio.isShared(showId: show.show.id)
    }

    func setShared(_ shared: Bool, _ show: SourcedShow) async throws {
        guard let ownAudio = source(show.source) as? OwnAudioPodcastSource else { throw SourceError.unsupported }
        try await ownAudio.setShared(shared, showId: show.show.id)
    }

    func storesNewEpisodes(_ show: SourcedShow) async -> Bool? {
        guard let ownAudio = source(show.source) as? OwnAudioPodcastSource else { return nil }
        return await ownAudio.storesNewEpisodes(showId: show.show.id)
    }

    func setStoresNewEpisodes(_ on: Bool, _ show: SourcedShow) async throws {
        guard let ownAudio = source(show.source) as? OwnAudioPodcastSource else { throw SourceError.unsupported }
        try await ownAudio.setStoresNewEpisodes(on, showId: show.show.id)
    }

    func storeEpisodes(_ show: SourcedShow, latest: Int? = nil, preview: Bool) async throws -> (episodes: Int, bytes: Int64) {
        guard let ownAudio = source(show.source) as? OwnAudioPodcastSource else { throw SourceError.unsupported }
        let answer = try await ownAudio.storeEpisodes(showId: show.show.id, latest: latest, preview: preview)
        return (answer.episodes, answer.estimatedBytes)
    }

    func unfollow(_ show: SourcedShow) async {
        do {
            try await source(show.source)?.unfollow(showId: show.show.id)
            if nowPlaying?.source == show.source, nowPlaying?.episode.showId == show.show.id { stopPlayback() }
            downloads.removeAll { $0.source == show.source.id && $0.episode.showId == show.show.id }
            changeUpNext { $0.removeAll { $0.source == show.source.id && $0.episode.showId == show.show.id } }
            shows.removeAll { $0.id == show.id }
            inbox.removeAll { $0.source == show.source && $0.episode.showId == show.show.id }
            if show.source == .phone { scheduleSync() }
        } catch {
            actionError = Self.message(for: error)
        }
    }

    func episodes(of show: SourcedShow) async throws -> [SourcedEpisode] {
        guard let source = source(show.source) else { throw SourceError.notFound }
        return try await source.episodes(showId: show.show.id).map { SourcedEpisode(source: show.source, episode: $0) }
    }

    func refresh(_ show: SourcedShow) async {
        guard !isOffline else { return }
        _ = try? await source(show.source)?.refresh(showId: show.show.id)
        await reloadLists()
    }

    func updateSettings(_ settings: ShowSettings, for show: SourcedShow) async {
        do {
            try await source(show.source)?.updateSettings(settings, showId: show.show.id)
            await reloadLists()
            await applyDownloadRules()
        } catch {
            actionError = Self.message(for: error)
        }
    }

    func show(for episode: SourcedEpisode) -> Show? {
        shows.first { $0.source == episode.source && $0.show.id == episode.episode.showId }?.show
    }

    // MARK: - Episodes

    func progress(of episode: SourcedEpisode) -> ListeningProgress? { progress[episode.id] }

    func dismiss(_ episode: SourcedEpisode) async {
        inbox.removeAll { $0.id == episode.id }
        try? await source(episode.source)?.dismissFromInbox([episode.episode.key])
    }

    func markPlayed(_ episode: SourcedEpisode, _ played: Bool) async {
        do {
            let value = ListeningProgress(positionMs: played ? (progress[episode.id]?.positionMs ?? 0) : 0, played: played)
            if episode.source == .phone {
                try await source(episode.source)?.markPlayed(episode.episode.key, played)
            } else {
                // A server's copy goes through the queue, so marking works offline too.
                send(value, for: episode.id)
            }
            progress[episode.id] = value
            if played { inbox.removeAll { $0.id == episode.id } }
            if episode.source == .phone { scheduleSync() }
            if played { await applyDownloadRules() }
        } catch {
            actionError = Self.message(for: error)
        }
    }

    // MARK: - Playing

    struct PendingResume: Identifiable {
        let id = UUID()
        let episode: SourcedEpisode
        let localMs: Int64
        let otherMs: Int64
    }

    /// Another device got somewhere else in the episode; asked, never applied silently.
    var pendingResume: PendingResume?

    /// `autoplay` false loads it paused (the last episode, back after a relaunch); `quietly`
    /// shows no error when it can't load.
    func play(_ item: SourcedEpisode, startAt: Int64? = nil, autoplay: Bool = true, quietly: Bool = false) async {
        guard let source = source(item.source) else { return }
        let local = progress[item.id]
        var start: Int64
        if let startAt {
            start = startAt
        } else {
            // A server may know a newer position from another device.
            let remote = item.source == .phone || isOffline ? nil : try? await source.progress(item.episode.key)
            if let local, let remote, !local.played, !remote.played, abs(local.positionMs - remote.positionMs) > 30_000, local.positionMs > 0 {
                pendingResume = PendingResume(episode: item, localMs: local.positionMs, otherMs: remote.positionMs)
                return
            }
            let newest = [local, remote].compactMap { $0 }.max { $0.updatedAt < $1.updatedAt }
            start = newest.map { $0.played ? 0 : $0.positionMs } ?? 0
        }
        let show = show(for: item)
        // The show's intro length is the original's; a translation's runs to a different time.
        if start == 0, item.episode.key.translationId == nil, let skip = show?.settings.skipIntroSecs, skip > 0 { start = Int64(skip * 1000) }
        do {
            let part: SpokenPart
            let duration = item.episode.durationMs ?? 0
            switch await partLocator.locate(item.id) {
            case .downloaded(let local):
                // The file's extension says what it is.
                part = SpokenPart(id: Self.episodePartId, url: local, durationMs: duration)
                downloads.notePlayed(item.id)
            case .cached(let local):
                // Streamed before on Wi-Fi and kept: no request, and it plays offline too. The
                // cache names the file by what its bytes are.
                part = SpokenPart(id: Self.episodePartId, url: local, durationMs: duration)
            case .stream:
                if isOffline { throw DownloadError.notOnPhone }
                if settings.mobileData == .downloadedOnly, network.isExpensive { throw DownloadError.mobileData }
                let playback = try await source.playback(item.episode.key)
                part = PartLocator.streamedPart(playback, durationMs: duration, contentType: item.episode.audioType ?? Self.audioType(forExtension: item.episode.audioURL?.pathExtension))
            }
            let chapters = await chapters(for: item.episode, durationMs: duration, part: part)
            let spoken = SpokenBook(id: item.id, title: item.episode.title, author: show?.title, parts: [part], chapters: chapters)
            nowPlaying = item
            nowPlayingShow = show ?? downloads.episodes[item.id]?.show
            engine.load(spoken, at: start, autoplay: autoplay)
            engine.setRate(show?.settings.speed ?? settings.defaultRate)
            scheduleListeningCache(for: item, part: part)
            saveLastPlayed(item, positionMs: start)
            scheduleWidgetUpdate()
        } catch {
            if !quietly { actionError = Self.message(for: error) }
        }
    }

    /// Downloads first, then the listening cache, then the stream; asked every time.
    var partLocator: PartLocator {
        let downloads = downloads
        let cache = listeningCache!
        return PartLocator(
            downloaded: { id in downloads.fileURL(id) },
            cached: { id in await cache.existingLocalURL(trackId: id) }
        )
    }

    /// A new link for the episode playing, when the player's has run out or failed. Offline it
    /// says why instead: no network makes the player wait for one; Offline Mode is a message.
    private func freshEpisodeURL(_ id: String) async throws -> URL {
        if isOfflineByChoice { throw PartNotOnPhone() }
        if !network.isConnected { throw NoSignal() }
        guard let item = nowPlaying, item.id == id, let source = source(item.source) else { throw SourceError.notFound }
        do {
            return try await source.playback(item.episode.key).url
        } catch SourceError.network, OwnAudioError.network, AudiobookshelfError.network, GPodderError.network {
            throw NoSignal()
        }
    }

    /// The type of an episode whose source names none, from its original file's extension.
    static func audioType(forExtension ext: String?) -> String? {
        switch ext?.lowercased() {
        case "mp3": "audio/mpeg"
        case "m4a", "m4b", "mp4", "aac": "audio/mp4"
        case "ogg", "oga", "opus": "audio/ogg"
        case "flac": "audio/flac"
        case "wav": "audio/wav"
        default: nil
        }
    }

    /// Lets go of the episode everywhere: the engine, the mini player, the lock screen.
    func stopPlayback() {
        listeningCacheTask?.cancel()
        engine.stop()
        nowPlaying = nil
        nowPlayingShow = nil
        forgetLastPlayed()
        scheduleWidgetUpdate()
    }

    func setRate(_ rate: Float) {
        engine.setRate(min(max(rate, 0.5), 3.0))
    }

    func applyPlaybackSettings() {
        engine.skipForwardSecs = settings.skipForwardSecs
        engine.skipBackwardSecs = settings.skipBackwardSecs
        engine.smartRewind = SmartRewind(isEnabled: settings.smartRewind)
        applyLookAhead()
    }

    /// The window is the listener's choice, and the smallest with Low Data Mode on.
    func applyLookAhead() {
        let minutes = network.isConstrained ? PlaybackSettings.constrainedLookAheadMinutes : settings.lookAheadMinutes
        streamWindow.lookAheadSecs = Double(minutes) * 60
    }

    /// The feed's chapters: inline ones, else the linked JSON document. Times past the end are
    /// dropped; the last runs to the end of the episode.
    private func chapters(for episode: Episode, durationMs: Int64, part: SpokenPart) async -> [SpokenChapter] {
        var marks = episode.chapters.filter(\.isInTableOfContents).map { ($0.startMs, $0.endMs, $0.title) }
        if marks.isEmpty, let url = episode.chaptersURL, !isOffline,
           let (data, _) = try? await Self.session.data(from: url), let parsed = try? Chapters.parse(data) {
            marks = parsed.filter(\.isInTableOfContents).map { ($0.startMs, $0.endMs, $0.title) }
        }
        if marks.isEmpty, !part.isHLS, part.url.isFileURL || !isOffline {
            // The file's own marks (an MP3's ID3 CHAP frames, an M4A's chapter track), as the
            // books app reads them; from a stream it costs a request, so a few seconds at most.
            let embedded = await withTaskGroup(of: [SpokenChapter].self) { group -> [SpokenChapter] in
                group.addTask { await EmbeddedChapters.read([part]) }
                group.addTask { try? await Task.sleep(for: .seconds(6)); return [] }
                let first = await group.next() ?? []
                group.cancelAll()
                return first
            }
            marks = embedded.map { ($0.startMs, $0.endMs > $0.startMs ? $0.endMs : nil, $0.title) }
        }
        marks.sort { $0.0 < $1.0 }
        // Unknown length: an hour past the last start stands in until the file says.
        let end = durationMs > 0 ? durationMs : (marks.last?.0 ?? 0) + 3_600_000
        return marks.enumerated().compactMap { index, mark in
            guard durationMs == 0 || mark.0 < durationMs else { return nil }
            let next = index + 1 < marks.count ? marks[index + 1].0 : end
            return SpokenChapter(title: FeedKit.Mojibake.repair(mark.2), startMs: mark.0, endMs: min(mark.1 ?? next, next))
        }
    }

    private func positionReported(_ position: SpokenEngine.Position) {
        // Something is playing: today counts as a day of listening for the rating request.
        ReviewPromptStore.noteListening()
        guard let (ref, _) = SourcedEpisode.parse(position.bookId), source(ref) != nil else { return }
        let played = position.finished || ListeningProgress.reachedEnd(positionMs: position.positionMs, durationMs: engine.durationMs)
        let value = ListeningProgress(positionMs: position.positionMs, played: played, updatedAt: position.at)
        progress[position.bookId] = value
        if [.pause, .stop, .finished].contains(position.reason) { scheduleWidgetUpdate() }
        if position.reason == .finished {
            forgetLastPlayed()
            Task { await playOn(after: position.bookId) }
        } else if let item = nowPlaying, item.id == position.bookId {
            // The one write every tick: enough to come back here after a kill.
            saveLastPlayed(item, positionMs: position.positionMs, at: position.at)
        }
        if played { inbox.removeAll { $0.id == position.bookId } }
        positionReporter.report(value, for: position.bookId, reason: position.reason)
        if ref == .phone, [.pause, .stop, .finished].contains(position.reason) { scheduleSync() }
        if played, position.reason == .finished { Task { await applyDownloadRules() } }
    }

    /// Into the source's store: the phone's library file, or a server's queue and then the server.
    private func storeProgress(_ value: ListeningProgress, for id: String) {
        guard let (ref, key) = SourcedEpisode.parse(id), let source = source(ref) else { return }
        if ref == .phone {
            Task { _ = try? await source.saveProgress(value, for: key) }
        } else {
            send(value, for: id)
        }
    }

    /// The lock screen's picture, through the cached loader: a show's picture can be several
    /// megabytes, and is asked for again on every episode of that show.
    private func artwork(for id: String) async -> NowPlayingImage? {
        guard let item = nowPlaying, item.id == id,
              let url = item.episode.imageURL ?? nowPlayingShow?.imageURL else { return nil }
        return await ArtworkLoader.shared.image(url, pixels: Self.nowPlayingArtworkPixels)
    }

    /// Big enough for the lock screen's largest picture at 3×.
    static let nowPlayingArtworkPixels = 900

    // MARK: - Searching

    /// With the listener's own Podcast Index key, Apple's search is joined by the index's: the
    /// shows Apple doesn't know come after its own. An own.audio catalogue stays on its own, so
    /// nothing typed there leaves the server.
    func search(_ term: String) async throws -> [ShowSearchResult] {
        let catalogue = showCatalogue
        guard catalogue is AppleShowCatalogue, let podcastIndex else { return try await catalogue.search(term) }
        async let apple = catalogue.search(term)
        async let index = podcastIndex.search(term)
        // Either alone is still an answer; both failing is Apple's error.
        let fromIndex: [ShowSearchResult]? = try? await index
        do {
            return ShowSearchResult.merging(try await apple, fromIndex ?? [])
        } catch {
            guard let fromIndex else { throw error }
            return fromIndex
        }
    }

    /// Searches the Podcast Index, where the listener added a key.
    var podcastIndex: PodcastIndexSearch? {
        podcastIndexKey.map { PodcastIndexSearch(key: $0.key, secret: $0.secret, session: Self.session) }
    }

    /// Checks a key with one search before keeping it.
    func setPodcastIndexKey(_ key: PodcastIndexKey?) async throws {
        guard let key else {
            PodcastIndexKey.remove()
            podcastIndexKey = nil
            return
        }
        _ = try await PodcastIndexSearch(key: key.key, secret: key.secret, session: Self.session).search("news", limit: 1)
        try key.save()
        podcastIndexKey = key
    }

    // MARK: - Servers

    struct PendingTwoFactor: Identifiable {
        let id = UUID()
        let host: URL
        let mfaToken: String
        let email: String
        /// Signing in again to this server rather than adding one.
        var replacing: UUID?
    }

    var pendingTwoFactor: PendingTwoFactor?

    /// `kind` nil: whatever answers at the address, found out first (own.audio, podfetch and
    /// other gPodder servers, Audiobookshelf).
    func addServer(kind: ServerKind?, address: String, username: String, password: String) async throws {
        guard let kind else {
            switch await ServerDetector(session: Self.session).detect(address) {
            case .ownAudio(let host)?: try await addServer(kind: .ownAudio, address: host.absoluteString, username: username, password: password)
            case .audiobookshelf(let host)?: try await addServer(kind: .audiobookshelf, address: host.absoluteString, username: username, password: password)
            case .gpodder(let host)?: try await addServer(kind: .gpodder, address: host.absoluteString, username: username, password: password)
            case nil: throw AddServerError.notRecognised
            }
            return
        }
        var lastError: Error = SourceError.network
        for host in Self.candidates(for: address, kind: kind) {
            do {
                let record: ServerRecord
                switch kind {
                case .ownAudio:
                    let tokens: OwnAudioKit.Tokens
                    do {
                        tokens = try await OwnAudioClient.signIn(host: host, email: username, password: password, device: Self.ownAudioDevice, session: Self.session)
                    } catch OwnAudioError.twoFactorRequired(let mfaToken, _) {
                        pendingTwoFactor = PendingTwoFactor(host: host, mfaToken: mfaToken, email: username)
                        return
                    }
                    record = ServerRecord(displayName: Self.displayName(host), kind: .ownAudio, host: host, username: username, ownAudioTokens: tokens)
                case .audiobookshelf:
                    let signIn = try await AudiobookshelfClient.signIn(host: host, username: username, password: password, session: Self.session)
                    let client = AudiobookshelfClient(host: host, tokens: AudiobookshelfKit.TokenSession(signIn.tokens), session: Self.session)
                    guard try await !client.podcastLibraries().isEmpty else { throw AddServerError.noPodcastLibrary }
                    record = ServerRecord(displayName: Self.displayName(host), kind: .audiobookshelf, host: host, username: signIn.user.username, audiobookshelfTokens: signIn.tokens, canAddShows: signIn.user.permissions.upload)
                case .gpodder:
                    let client = GPodderClient(host: host, username: username, password: password, session: Self.session)
                    try await client.login()
                    try await client.registerDevice(id: Self.gpodderDevice, caption: Self.deviceName, type: Platform.isMac ? "laptop" : "mobile")
                    record = ServerRecord(displayName: Self.displayName(host), kind: .gpodder, host: host, username: username, password: password,
                                          software: await Self.isPodfetch(host) ? "podfetch" : nil)
                }
                try await save(record)
                return
            } catch let error where Self.isUnreachable(error) {
                lastError = error
            }
        }
        throw lastError
    }

    func finishTwoFactor(code: String) async throws {
        guard let pending = pendingTwoFactor else { return }
        let tokens = try await OwnAudioClient.finishTwoFactor(host: pending.host, mfaToken: pending.mfaToken, code: code, session: Self.session)
        pendingTwoFactor = nil
        // An Apple or Google sign-in typed no email: the server says which account it is.
        let email = pending.email.isEmpty ? await Self.accountEmail(host: pending.host, tokens: tokens) : pending.email
        if let id = pending.replacing, var record = server(id) {
            record.ownAudioTokens = tokens
            record.username = email
            try await update(record, signIn: true)
            return
        }
        try await save(ServerRecord(displayName: Self.displayName(pending.host), kind: .ownAudio, host: pending.host, username: email, ownAudioTokens: tokens))
    }

    // MARK: Summaries and questions (own.audio's hosted service)

    /// Per server, whether it offers summaries; asked once per launch.
    @ObservationIgnored private var summaryServers: [UUID: Bool] = [:]
    /// Per server, whether it translates episodes, and the languages and voices it reads in;
    /// asked once per launch (`Translations.swift`).
    @ObservationIgnored var translationServers: [UUID: Bool] = [:]
    @ObservationIgnored var translationChoicesByServer: [UUID: TranslationChoices] = [:]

    private func ownAudioClient(for item: SourcedEpisode) -> OwnAudioClient? {
        guard case .server(let id) = item.source else { return nil }
        return (sources[id] as? OwnAudioPodcastSource)?.client
    }

    /// An episode with a transcript on an own.audio server that summarizes.
    func offersSummaries(_ item: SourcedEpisode) async -> Bool {
        guard case .server(let id) = item.source, !item.episode.transcripts.isEmpty, let client = ownAudioClient(for: item) else { return false }
        if let known = summaryServers[id] { return known }
        let offered = await client.offersSummaries()
        summaryServers[id] = offered
        return offered
    }

    /// The language summaries are written in: the app's own.
    static var summaryLanguage: String { Bundle.main.preferredLocalizations.first.map { String($0.prefix(2)) } ?? "en" }

    func summary(_ item: SourcedEpisode, length: SummaryLength) async throws -> EpisodeSummary? {
        guard let client = ownAudioClient(for: item) else { return nil }
        return try await client.summary(episodeId: item.episode.key.episodeId, language: Self.summaryLanguage, length: length)
    }

    func summarize(_ item: SourcedEpisode, length: SummaryLength) async throws -> EpisodeSummary {
        guard let client = ownAudioClient(for: item) else { throw SourceError.unsupported }
        return try await client.summarize(episodeId: item.episode.key.episodeId, language: Self.summaryLanguage, length: length)
    }

    /// A price in the ledger's dollars; summaries cost fractions of a cent, so three decimals below 10 ¢.
    static func price(micro: Int64) -> String {
        let usd = Double(micro) / 1_000_000
        return usd.formatted(.currency(code: "USD").precision(.fractionLength(usd < 0.1 ? 3 : 2)))
    }

    func ask(_ item: SourcedEpisode, question: String) async throws -> EpisodeAnswer {
        guard let client = ownAudioClient(for: item) else { throw SourceError.unsupported }
        return try await client.ask(episodeId: item.episode.key.episodeId, question: question)
    }

    func questions(_ item: SourcedEpisode) async throws -> [EpisodeAnswer] {
        guard let client = ownAudioClient(for: item) else { return [] }
        return try await client.questions(episodeId: item.episode.key.episodeId)
    }

    func clearQuestions(_ item: SourcedEpisode) async throws {
        guard let client = ownAudioClient(for: item) else { return }
        try await client.clearQuestions(episodeId: item.episode.key.episodeId)
    }

    /// What the listener is told when a paid summary or answer is refused.
    static func summaryMessage(for error: Error) -> String {
        switch OwnAudioError.status(of: error) {
        case 402:
            String(localized: "There isn't enough credit in the family for this.")
        case 409:
            String(localized: "Today's limit for paid work is reached. Try again tomorrow.")
        case 400:
            String(localized: "This episode has no transcript to read.")
        default:
            message(for: error)
        }
    }

    // MARK: Sign in with Apple and Google

    enum OwnAudioSignIn {
        /// Sign in with Apple: the identity token, and the name Apple gives only the first time.
        case apple(identityToken: String, fullName: String?)
        /// Google: the ID token for this app's iOS client.
        case google(idToken: String)

        var provider: String {
            switch self {
            case .apple: "apple"
            case .google: "google"
            }
        }
    }

    /// An own.audio server added with Apple or Google: the server checks the provider's token
    /// and hands out its own. As with a password, a second factor leaves `pendingTwoFactor` set.
    func addOwnAudioServer(address: String, signIn: OwnAudioSignIn) async throws {
        let (idToken, fullName): (String, String?) = switch signIn {
        case .apple(let token, let name): (token, name)
        case .google(let token): (token, nil)
        }
        var lastError: Error = SourceError.network
        for host in Self.candidates(for: address, kind: .ownAudio) {
            do {
                let tokens: OwnAudioKit.Tokens
                do {
                    tokens = try await OwnAudioClient.signIn(host: host, provider: signIn.provider, idToken: idToken, fullName: fullName, device: Self.ownAudioDevice, session: Self.session)
                } catch OwnAudioError.twoFactorRequired(let mfaToken, _) {
                    pendingTwoFactor = PendingTwoFactor(host: host, mfaToken: mfaToken, email: "")
                    return
                }
                let email = await Self.accountEmail(host: host, tokens: tokens)
                try await save(ServerRecord(displayName: Self.displayName(host), kind: .ownAudio, host: host, username: email, ownAudioTokens: tokens))
                return
            } catch let error where Self.isUnreachable(error) {
                lastError = error
            }
        }
        throw lastError
    }

    /// A saved own.audio server signed in to again with Apple or Google (a refused refresh, a
    /// session ended elsewhere). It must be the account the server was saved with: another one
    /// would put this server's downloads and progress under someone else.
    func signInAgain(id: UUID, signIn: OwnAudioSignIn) async throws {
        guard var record = server(id), record.kind == .ownAudio else { return }
        let host = address(for: record)
        let (idToken, fullName): (String, String?) = switch signIn {
        case .apple(let token, let name): (token, name)
        case .google(let token): (token, nil)
        }
        let tokens: OwnAudioKit.Tokens
        do {
            tokens = try await OwnAudioClient.signIn(host: host, provider: signIn.provider, idToken: idToken, fullName: fullName, device: Self.ownAudioDevice, session: Self.session)
        } catch OwnAudioError.twoFactorRequired(let mfaToken, _) {
            pendingTwoFactor = PendingTwoFactor(host: host, mfaToken: mfaToken, email: "", replacing: id)
            return
        }
        let email = await Self.accountEmail(host: host, tokens: tokens)
        if !record.username.isEmpty, !email.isEmpty, email.caseInsensitiveCompare(record.username) != .orderedSame {
            throw SignInAgainError.anotherAccount(email)
        }
        record.ownAudioTokens = tokens
        if !email.isEmpty { record.username = email }
        try await update(record, signIn: true)
        connectionChecks[id] = nil
    }

    enum SignInAgainError: LocalizedError {
        case anotherAccount(String)
        var errorDescription: String? {
            switch self {
            case .anotherAccount(let email):
                String(localized: "That is \(email), not the account this server was added with. Sign in with the same account, or add the server again for another one.")
            }
        }
    }

    /// The account's email, which the server list shows.
    private static func accountEmail(host: URL, tokens: OwnAudioKit.Tokens) async -> String {
        let client = OwnAudioClient(host: host, tokens: OwnAudioKit.TokenSession(tokens), session: session)
        return (try? await client.me().email) ?? ""
    }

    /// Which of Apple and Google the own.audio server at `address` accepts, so only their
    /// buttons show; none for an address where no own.audio server answers.
    func ownAudioProviders(address: String) async -> Set<String> {
        for host in Self.candidates(for: address, kind: .ownAudio) {
            guard let (data, response) = try? await Self.session.data(from: host.appending(path: "api/v1/server")),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let auth = (body["features"] as? [String: Any])?["auth"] as? [String: Any]
            else { continue }
            return Set(["apple", "google"].filter { auth[$0] as? Bool == true })
        }
        return []
    }

    /// own.audio's hosted service, where someone without a server of their own can make an account.
    static let ownAudioService = URL(string: "https://api.own.audio")!

    /// A new account on own.audio's hosted service, then signed in to it as a server.
    func createOwnAudioAccount(name: String, email: String, password: String) async throws {
        let email = email.trimmingCharacters(in: .whitespaces)
        try await OwnAudioSignUp.register(
            host: Self.ownAudioService, email: email, password: password,
            displayName: name.trimmingCharacters(in: .whitespaces), urlSession: Self.session
        )
        try await addServer(kind: .ownAudio, address: Self.ownAudioService.absoluteString, username: email, password: password)
    }

    func addDemoServer() async throws {
        struct Body: Decodable {
            struct Demo: Decodable { let email: String; let password: String }
            let demo: Demo?
        }
        guard let (data, _) = try? await Self.session.data(from: Self.demoHost.appending(path: "api/v1/server")),
              let demo = try? JSONDecoder().decode(Body.self, from: data).demo else { throw SourceError.network }
        try await addServer(kind: .ownAudio, address: Self.demoHost.absoluteString, username: demo.email, password: demo.password)
        if let index = servers.firstIndex(where: { $0.host == Self.demoHost }) {
            servers[index].displayName = String(localized: "own.audio demo")
            try? await store.update(servers[index])
        }
    }

    /// The own.audio client of a server, while it is signed in.
    func ownAudioClient(serverId id: UUID) -> OwnAudioClient? {
        (sources[id] as? OwnAudioPodcastSource)?.client
    }

    /// Deletes the own.audio account on the server, then the server from this iPhone. The
    /// server's last admin can't: the server answers 400. Ported from own.audio Music.
    func deleteAccount(serverId id: UUID) async throws {
        guard let client = ownAudioClient(serverId: id) else { return }
        do {
            try await client.deleteAccount()
        } catch where OwnAudioError.status(of: error) == 400 {
            throw AccountDeletionError.lastAdmin
        } catch where OwnAudioError.status(of: error) == 403 {
            throw AccountDeletionError.refused
        }
        await removeServer(id)
    }

    enum AccountDeletionError: LocalizedError {
        case lastAdmin
        /// The public demo's shared account, which nobody may change.
        case refused
        var errorDescription: String? {
            switch self {
            case .lastAdmin: String(localized: "This is the server's only admin account. Make someone else an admin on the server first, or delete the account there.")
            case .refused: String(localized: "The server doesn't let this account be deleted. A shared demo account stays for everyone.")
            }
        }
    }

    func removeServer(_ id: UUID) async {
        if activeSource?.serverId == id { activeSource = nil }
        serverIcons[id] = nil
        if case .server(id)? = nowPlaying?.source { stopPlayback() }
        downloads.removeAll { $0.sourceRef?.serverId == id }
        pending.removeAll(prefix: id.uuidString)
        changeUpNext { $0.removeAll { SourceRef(id: $0.source)?.serverId == id } }
        try? await store.remove(id: id)
        servers.removeAll { $0.id == id }
        tokenSessions[id] = nil
        try? FileManager.default.removeItem(at: serverDirectory(id))
        rebuildSources()
        followLibraryChanges()
        await reloadLists()
    }

    private func save(_ record: ServerRecord) async throws {
        try await store.add(record)
        servers.append(record)
        rebuildSources()
        followLibraryChanges()
        Task {
            await loadServerIcons()
            await loadLibraries()
        }
        if record.kind == .gpodder, let sync = syncs[record.id] {
            _ = try? await sync.sync()
            await noteAccountFeeds()
        }
        await reloadLists()
    }

    // MARK: - Connections

    enum ConnectionState: Equatable { case checking, connected(URL), unreachable }

    struct ConnectionCheck {
        enum Status { case ok, rejected, unreachable }
        let status: Status
        let at: Date
    }

    private(set) var connectionStates: [UUID: ConnectionState] = [:]
    private(set) var connectionChecks: [UUID: ConnectionCheck] = [:]
    private(set) var checkingConnections: Set<UUID> = []
    /// What the server says it is: its version, for the server page.
    private(set) var serverVersions: [UUID: String] = [:]
    private(set) var lastSyncs: [UUID: Date] = [:]
    @ObservationIgnored private var chosenAddresses: [UUID: URL] = [:]

    /// Each server's own icon, as the server itself serves it (Audiobookshelf's, podfetch's…),
    /// loaded at run time and kept beside its data, so the app ships no one else's artwork.
    private(set) var serverIcons: [UUID: UIImage] = [:]

    func icon(_ ref: SourceRef) -> UIImage? {
        ref.serverId.flatMap { serverIcons[$0] }
    }

    /// Each Audiobookshelf server's podcast libraries, read again and kept on its record.
    func loadLibraries() async {
        guard !isOffline else { return }
        for record in servers where record.kind == .audiobookshelf {
            guard let abs = sources[record.id] as? AudiobookshelfPodcastSource,
                  let found = try? await abs.podcastLibraries() else { continue }
            let libraries = found.map { ServerLibrary(id: $0.id, name: $0.name) }
            if libraries != record.libraries {
                var updated = record
                updated.libraries = libraries
                try? await update(updated, rebuild: false)
            }
        }
    }

    func setLibrary(_ library: String, hidden: Bool, on id: UUID) async {
        guard var record = server(id) else { return }
        record.hiddenLibraries.removeAll { $0 == library }
        if hidden { record.hiddenLibraries.append(library) }
        if case .library(id, library)? = activeSource, hidden { activeSource = .server(id) }
        try? await update(record, rebuild: false)
        await reloadLists()
    }

    /// Where each kind of server keeps its icon, best first.
    private static func iconPaths(_ record: ServerRecord) -> [String] {
        switch record.kind {
        case .ownAudio: []
        case .audiobookshelf: ["icon192.png", "icon64.png", "favicon.ico"]
        case .gpodder: record.software == "podfetch" ? ["ui/logo.png", "ui/favicon.ico"] : ["apple-touch-icon.png", "favicon.ico"]
        }
    }

    /// From disk first; asked of the server when there is none yet (or `force`).
    func loadServerIcons(force: Bool = false) async {
        for record in servers where !Self.iconPaths(record).isEmpty {
            let file = serverDirectory(record.id).appendingPathComponent("icon.png")
            if !force, serverIcons[record.id] == nil, let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
                serverIcons[record.id] = image
            }
            guard force || serverIcons[record.id] == nil, !isOffline else { continue }
            let host = address(for: record)
            for path in Self.iconPaths(record) {
                guard let (data, response) = try? await Self.probeSession.data(from: host.appending(path: path)),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      (response.mimeType ?? "").hasPrefix("image/"),
                      let image = UIImage(data: data), image.size.width >= 16 else { continue }
                serverIcons[record.id] = image
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? image.pngData()?.write(to: file, options: .atomic)
                break
            }
        }
    }

    /// The address requests go to: the one chosen on this network, else the fixed one, else the
    /// one the server was added with.
    func address(for record: ServerRecord) -> URL {
        chosenAddresses[record.id] ?? record.fixedAddress ?? record.host
    }

    /// Short timeouts: an address on another network should fail fast, not hold the others up.
    private static let probeSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 4
        configuration.httpAdditionalHeaders = ["User-Agent": "own.audio Podcasts/\(appVersion) iOS"]
        return URLSession(configuration: configuration)
    }()

    /// For every server, the address that answers fastest on this network (or the fixed one, if
    /// it answers); the clients are rebuilt when one changes.
    func chooseAddresses() async {
        guard !settings.offlineMode else { return }
        var changed = false
        for record in servers {
            if connectionStates[record.id] == nil { connectionStates[record.id] = .checking }
            if let best = await bestAddress(record) {
                if chosenAddresses[record.id] != best { chosenAddresses[record.id] = best; changed = true }
                connectionStates[record.id] = .connected(best)
            } else {
                connectionStates[record.id] = .unreachable
            }
        }
        if changed { rebuildSources() }
    }

    private func bestAddress(_ record: ServerRecord) async -> URL? {
        if let fixed = record.fixedAddress { return await answers(record, at: fixed) ? fixed : nil }
        let candidates = record.candidateAddresses.map(\.url)
        return await withTaskGroup(of: URL?.self) { group in
            for url in candidates {
                group.addTask { await self.answers(record, at: url) ? url : nil }
            }
            for await found in group {
                if let found {
                    group.cancelAll()
                    return found
                }
            }
            return nil
        }
    }

    /// Whether `url` answers as this server: own.audio with its identity, Audiobookshelf with its
    /// status, a gPodder server with any answer from its API.
    nonisolated private func answers(_ record: ServerRecord, at url: URL) async -> Bool {
        switch record.kind {
        case .ownAudio:
            guard let (data, response) = try? await Self.probeSession.data(from: url.appending(path: "api/v1/server")),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
            if let identity = record.serverIdentity { return json["id"] as? String == identity }
            return true
        case .audiobookshelf:
            guard let (_, response) = try? await Self.probeSession.data(from: url.appending(path: "status")) else { return false }
            return (response as? HTTPURLResponse)?.statusCode == 200
        case .gpodder:
            guard let (_, response) = try? await Self.probeSession.data(from: url.appending(path: "api/2/devices/own-audio-probe.json")),
                  let status = (response as? HTTPURLResponse)?.statusCode else { return false }
            return status < 500 && status != 404
        }
    }

    /// The server page's button: the addresses again, then the sign-in, and what the server says
    /// about itself (own.audio names its other addresses, which are learned).
    func checkNow(id: UUID) async {
        guard let record = server(id) else { return }
        checkingConnections.insert(id)
        defer { checkingConnections.remove(id) }
        await chooseAddresses()
        guard case .connected(let url)? = connectionStates[id] else {
            connectionChecks[id] = ConnectionCheck(status: .unreachable, at: Date())
            return
        }
        await learnAboutServer(record, at: url)
        let status: ConnectionCheck.Status
        do {
            switch record.kind {
            case .gpodder:
                guard let password = record.password else { throw GPodderError.unauthorized }
                try await GPodderClient(host: url, username: record.username, password: password, session: Self.session).login()
            case .ownAudio, .audiobookshelf:
                _ = try await source(.server(id))?.shows()
            }
            status = .ok
        } catch let error where Self.isUnreachable(error) {
            status = .unreachable
        } catch {
            status = .rejected
        }
        connectionChecks[id] = ConnectionCheck(status: status, at: Date())
    }

    private func learnAboutServer(_ record: ServerRecord, at url: URL) async {
        switch record.kind {
        case .ownAudio:
            guard let (data, _) = try? await Self.probeSession.data(from: url.appending(path: "api/v1/server")),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            serverVersions[record.id] = json["version"] as? String
            var updated = record
            if updated.serverIdentity == nil { updated.serverIdentity = json["id"] as? String }
            let known = Set(updated.candidateAddresses.map { ServerAddress.normalized($0.url) })
            for entry in json["addresses"] as? [[String: Any]] ?? [] {
                guard let text = entry["url"] as? String, let named = URL(string: text), !known.contains(ServerAddress.normalized(named)) else { continue }
                updated.addresses.append(ServerAddress(url: named, origin: .server))
            }
            if updated != record { try? await update(updated, rebuild: false) }
        case .audiobookshelf:
            guard let (data, _) = try? await Self.probeSession.data(from: url.appending(path: "status")),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            serverVersions[record.id] = json["serverVersion"] as? String
        case .gpodder:
            if await Self.isPodfetch(url) {
                serverVersions[record.id] = "podfetch"
                if record.software != "podfetch" {
                    var updated = record
                    updated.software = "podfetch"
                    try? await update(updated, rebuild: false)
                }
            }
        }
    }

    /// podfetch answers its own configuration endpoint; other gPodder servers don't.
    nonisolated static func isPodfetch(_ host: URL) async -> Bool {
        guard let (data, _) = try? await probeSession.data(from: host.appending(path: "api/v1/sys/config")),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return json["rssFeed"] != nil && json["basicAuth"] != nil
    }

    /// Saves a changed record (a new name, address or sign-in) and rebuilds what uses it.
    func update(_ record: ServerRecord, rebuild: Bool = true, signIn: Bool = false) async throws {
        let record = try await store.update(record, signIn: signIn)
        if signIn { tokenSessions[record.id] = nil }
        if let index = servers.firstIndex(where: { $0.id == record.id }) { servers[index] = record }
        if rebuild {
            chosenAddresses[record.id] = nil
            rebuildSources()
            await chooseAddresses()
            await reloadLists()
        }
    }

    func rename(id: UUID, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var record = server(id), !trimmed.isEmpty else { return }
        record.displayName = trimmed
        try? await update(record, rebuild: false)
    }

    func addAddress(_ text: String, to id: UUID) async throws {
        guard var record = server(id) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let withScheme = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let url = URL(string: withScheme), url.host() != nil else { throw AddServerError.badAddress }
        guard !record.candidateAddresses.contains(where: { ServerAddress.normalized($0.url) == ServerAddress.normalized(url) }) else { return }
        record.addresses.append(ServerAddress(url: url, origin: .user))
        try await update(record)
    }

    func removeAddress(_ url: URL, from id: UUID) async {
        guard var record = server(id) else { return }
        record.addresses.removeAll { $0.url == url }
        if record.fixedAddress == url { record.fixedAddress = nil }
        try? await update(record)
    }

    func setFixedAddress(_ url: URL?, for id: UUID) async {
        guard var record = server(id) else { return }
        record.fixedAddress = url
        try? await update(record)
    }

    /// The same account, signed in again (a changed password, a refused refresh).
    func signInAgain(id: UUID, username: String, password: String) async throws {
        guard var record = server(id) else { return }
        let host = address(for: record)
        switch record.kind {
        case .ownAudio:
            do {
                record.ownAudioTokens = try await OwnAudioClient.signIn(host: host, email: username, password: password, device: Self.ownAudioDevice, session: Self.session)
            } catch OwnAudioError.twoFactorRequired(let mfaToken, _) {
                pendingTwoFactor = PendingTwoFactor(host: host, mfaToken: mfaToken, email: username, replacing: id)
                return
            }
        case .audiobookshelf:
            let signIn = try await AudiobookshelfClient.signIn(host: host, username: username, password: password, session: Self.session)
            record.audiobookshelfTokens = signIn.tokens
            record.canAddShows = signIn.user.permissions.upload
        case .gpodder:
            try await GPodderClient(host: host, username: username, password: password, session: Self.session).login()
            record.password = password
        }
        record.username = username
        try await update(record, signIn: true)
        connectionChecks[id] = nil
    }

    /// A gPodder account's sync, now.
    func syncNow(id: UUID) async throws {
        guard let sync = syncs[id] else { return }
        try await sync.sync()
        lastSyncs[id] = Date()
        await noteAccountFeeds()
        await reloadLists()
    }

    private static var ownAudioDevice: OwnAudioClient.Device {
        OwnAudioClient.Device(name: deviceName, kind: Platform.isMac ? "macos" : "ios")
    }

    /// The name servers list this device under. On a Mac the iPad app would otherwise be
    /// listed as an iPad.
    private static var deviceName: String { Platform.isMac ? "Mac" : UIDevice.current.name }

    private static func displayName(_ host: URL) -> String { host.host() ?? host.absoluteString }

    /// The addresses to try for what was typed. The hosted service's web addresses mean its API;
    /// with no scheme, HTTPS first and then plain HTTP (a home server on the LAN).
    static func candidates(for typed: String, kind: ServerKind) -> [URL] {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if kind == .ownAudio {
            let bare = text.lowercased().replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
            if ["own.audio", "www.own.audio", "app.own.audio"].contains(bare) { return [URL(string: "https://api.own.audio")!] }
            // The web console's address typed instead of the server's: app-canary.own.audio is
            // served by api-canary.own.audio. The console answers every path with its page, so
            // without this the app finds no server there and offers no sign-in.
            if bare.hasPrefix("app-"), bare.hasSuffix(".own.audio"), !bare.contains("/") {
                return [URL(string: "https://api-" + bare.dropFirst(4))!]
            }
        }
        guard !text.isEmpty else { return [] }
        if text.hasPrefix("http://") || text.hasPrefix("https://") { return URL(string: text).map { [$0] } ?? [] }
        return ["https://", "http://"].compactMap { URL(string: $0 + text) }.filter { $0.host() != nil }
    }

    private static func isUnreachable(_ error: Error) -> Bool {
        switch error {
        case SourceError.network, OwnAudioError.network, AudiobookshelfError.network, GPodderError.network: true
        case OwnAudioError.decoding, AudiobookshelfError.decoding, GPodderError.decoding: true
        case OwnAudioError.http(404), AudiobookshelfError.http(404, _), GPodderError.http(404): true
        default: false
        }
    }

    enum AddServerError: Error { case noPodcastLibrary, notRecognised, badAddress }

    /// What the listener is told when something fails.
    static func message(for error: Error) -> String {
        switch error {
        case let error as AccountDeletionError:
            error.errorDescription ?? ""
        case DownloadError.notOnPhone:
            String(localized: "This episode is not on this device. Download it, or turn Offline Mode off.")
        case DownloadError.mobileData:
            // A Mac has no mobile data and no such setting; it only meets this on a phone's hotspot.
            Platform.isMac
                ? String(localized: "On a metered network such as a phone's hotspot, only downloaded episodes play.")
                : String(localized: "On mobile data only downloaded episodes play. You can change this in Settings.")
        case DownloadError.streamOnly:
            String(localized: "This episode can't be downloaded: the server only streams it.")
        case SignUpError.invalidEmail:
            String(localized: "That doesn't look like an email address.")
        case SignUpError.weakPassword:
            String(localized: "The password needs at least 12 characters. A few words are fine.")
        case SignUpError.missingName:
            String(localized: "Enter your name.")
        case SignUpError.closed:
            String(localized: "own.audio isn't taking new accounts right now.")
        case SignUpError.emailTaken:
            String(localized: "There's already an account with this email. Sign in instead.")
        case SignUpError.refused(let message):
            message ?? String(localized: "own.audio didn't create the account.")
        case SourceError.notAFeed:
            String(localized: "That address is not a podcast feed.")
        case SourceError.notAllowed:
            String(localized: "Only whoever followed this show, or a family admin, can change it.")
        case SourceError.signInRejected, AudiobookshelfError.invalidCredentials, GPodderError.unauthorized, OwnAudioError.problem:
            String(localized: "The name or password is wrong.")
        case AudiobookshelfError.signedOut, OwnAudioError.signedOut:
            String(localized: "The server signed this device out. Remove the server and add it again.")
        case AddServerError.badAddress:
            String(localized: "That doesn't look like a server address.")
        case AddServerError.notRecognised:
            String(localized: "No own.audio, Audiobookshelf or gPodder server answers at that address.")
        case GPodderError.http(409):
            String(localized: "The server refuses this account for syncing. On podfetch the admin account can't sync: add a separate user there and sign in with it.")
        case AddServerError.noPodcastLibrary:
            String(localized: "This account has no podcast library on the server.")
        case _ where isUnreachable(error):
            String(localized: "The server can't be reached. Check the address and the network.")
        default:
            String(localized: "Something went wrong. Try again.")
        }
    }
}

/// Why an episode can't be downloaded or played from the phone.
enum DownloadError: Error {
    case notOnPhone, mobileData, streamOnly
}

// MARK: - Downloads

extension AppModel {
    func downloadState(_ item: SourcedEpisode) -> DownloadManager.State? { downloads.state(of: item.id) }

    func isDownloaded(_ item: SourcedEpisode) -> Bool { downloads.isDownloaded(item.id) }

    /// Offline, only what is on the phone plays — a download, or a whole copy in the listening
    /// cache, as `PartLocator` finds them; the rest is shown greyed out.
    func canPlay(_ item: SourcedEpisode) -> Bool { !isOffline || isDownloaded(item) || cachedEpisodeIds.contains(item.id) }

    func download(_ item: SourcedEpisode) {
        downloads.download(item, show: show(for: item))
        applyDownloadSettings()
    }

    func removeDownload(_ item: SourcedEpisode) {
        downloads.remove(item.id)
    }

    /// After Wi-Fi Only or the storage limit changed, and after each new download.
    func applyDownloadSettings() {
        downloads.wifiOnly = settings.wifiOnlyDownloads
        let protected = nowPlaying?.id
        downloads.enforce(capBytes: settings.storageCapBytes, protected: protected) { [progress] id in progress[id]?.played == true }
    }

    /// Each show's rules (download the newest, delete when played, keep at most) run against
    /// its episodes as they are now. Offline nothing is downloaded, but nothing is lost either.
    func applyDownloadRules() async {
        guard !isOffline else { return }
        for show in shows where show.show.settings.hasDownloadRules {
            guard let episodes = try? await episodes(of: show) else { continue }
            let items = episodes.map {
                DownloadRules.Item(id: $0.id, publishedAt: $0.episode.publishedAt ?? $0.episode.firstSeenAt, isPlayed: progress[$0.id]?.played == true, isDownloaded: downloads.episodes[$0.id] != nil)
            }
            let protected = nowPlaying.flatMap { progress[$0.id]?.played == true ? nil : $0.id }
            let plan = DownloadRules.plan(for: items, settings: show.show.settings, protected: protected)
            for id in plan.remove { downloads.remove(id) }
            for id in plan.download { if let item = episodes.first(where: { $0.id == id }) { downloads.download(item, show: show.show, automatic: true) } }
        }
        applyDownloadSettings()
    }

    /// Streaming on Wi-Fi, the episode is fetched into the listening cache a little after it
    /// starts — once the player has its own buffer, so the two never compete at the start. Not
    /// on mobile data or Low Data Mode, and never a transcode made for one listen.
    func scheduleListeningCache(for item: SourcedEpisode, part: SpokenPart) {
        listeningCacheTask?.cancel()
        listeningCacheTask = nil
        Task { await enforceListeningCap(protecting: item.id) }
        guard !part.url.isFileURL, !part.isHLS, !network.isExpensive, !network.isConstrained else { return }
        let cache = listeningCache!
        listeningCacheTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard let self, !Task.isCancelled, self.nowPlaying?.id == item.id else { return }
            // Its own task, so it finishes when this one is cancelled (another episode), as
            // before.
            let fetch = Task { try? await cache.localURL(trackId: item.id) }
            guard let url = await fetch.value else { return }
            self.cachedEpisodeIds.insert(item.id)
            // The whole file is on the phone now: the player switches to it at the next pause
            // or seek.
            if self.engine.book?.id == item.id { self.engine.useLocalCopy(partId: Self.episodePartId, at: url) }
        }
    }

    /// The listening cache and the look-ahead window share one cap. The window's stretches go
    /// first (a few minutes each, quick to fetch again), then the oldest whole files; the episode
    /// playing keeps its window.
    func enforceListeningCap(protecting id: String) async {
        let cap = Self.listeningCacheCapBytes
        let cache = listeningCache!
        let cacheBytes = await cache.totalBytes()
        let window = streamWindow
        let keys: Set<String> = [id + "#" + Self.episodePartId]
        let windowBytes = await Task.detached(priority: .utility) {
            window.enforce(capBytes: max(0, cap - cacheBytes), protecting: keys)
            return window.totalBytes()
        }.value
        await cache.enforce(capBytes: max(0, cap - windowBytes))
        await refreshCachedIds()
    }

    func refreshCachedIds() async {
        let directory = Self.listeningCacheDirectory
        let ids = await Task.detached(priority: .utility) { PartLocator.cachedIds(in: directory) }.value
        if ids != cachedEpisodeIds { cachedEpisodeIds = ids }
    }
}

// MARK: - Positions for servers

extension AppModel {
    /// Written to disk first, then sent; it stays on disk until the server has it.
    func send(_ value: ListeningProgress, for id: String) {
        let source = SourcedEpisode.parse(id).flatMap { ref, key in self.source(ref).map { ($0, key) } }
        Self.send(value, for: id, pending: pending, offline: isOffline || source == nil) { value in
            guard let (source, key) = source else { return }
            _ = try await source.saveProgress(value, for: key)
        }
    }

    /// On disk first; then, online, to the server, and off the disk once the server has it. A
    /// failure (no network, a dead server) leaves it for the next refresh.
    @discardableResult
    nonisolated static func send(_ value: ListeningProgress, for id: String, pending: PendingProgress, offline: Bool,
                                 save: @escaping @Sendable (ListeningProgress) async throws -> Void) -> Task<Void, Never>? {
        let entry = PendingProgress.Entry(id: id, progress: value)
        pending.record(entry)
        guard !offline else { return nil }
        return Task {
            do {
                try await save(value)
                pending.sent(entry)
            } catch {
                // Kept for the next refresh.
            }
        }
    }

    /// What a server didn't get, oldest first: at launch, when the network comes back, when
    /// Offline Mode is turned off, on every refresh. A source that fails is left for next time.
    func sendPendingProgress() async {
        var failing = Set<String>()
        for entry in pending.all() {
            guard let (ref, key) = SourcedEpisode.parse(entry.id) else { pending.sent(entry); continue }
            guard !failing.contains(ref.id), let source = source(ref) else { continue }
            do {
                _ = try await source.saveProgress(entry.progress, for: key)
                pending.sent(entry)
            } catch {
                failing.insert(ref.id)
            }
        }
    }

    var pendingProgressCount: Int { pending.all().count }
}

// MARK: - The last episode, back after a relaunch

/// What was in the player when the app went away: shown again in the mini player, paused where
/// it was, so a relaunch (or iOS ending the app in the background) doesn't lose it. Stop and
/// the end of an episode clear it.
private struct LastPlayed: Codable {
    let source: String
    let episode: Episode
    let show: Show?
    var positionMs: Int64
    /// When the position was reached; missing in files from older builds.
    var at: Date?
}

extension AppModel {
    private var lastPlayedURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("podcasts", isDirectory: true).appendingPathComponent("last-played.json")
    }

    func saveLastPlayed(_ item: SourcedEpisode, positionMs: Int64, at: Date = Date()) {
        let last = LastPlayed(source: item.source.id, episode: item.episode, show: nowPlayingShow ?? show(for: item), positionMs: positionMs, at: at)
        guard let data = try? JSONEncoder().encode(last) else { return }
        try? data.write(to: lastPlayedURL, options: .atomic)
    }

    func forgetLastPlayed() {
        try? FileManager.default.removeItem(at: lastPlayedURL)
    }

    /// Paused at its position; nothing at all if it can't load now (offline and not downloaded).
    func restoreLastPlayed() async {
        guard nowPlaying == nil, let data = try? Data(contentsOf: lastPlayedURL),
              let last = try? JSONDecoder().decode(LastPlayed.self, from: data), let ref = SourceRef(id: last.source) else { return }
        let item = SourcedEpisode(source: ref, episode: last.episode)
        // Positions are stored once a minute while playing; a kill in between left the newest
        // here only, so it is stored now (the newer one wins wherever it goes).
        if let at = last.at, progress[item.id].map({ $0.updatedAt < at && $0.positionMs != last.positionMs }) ?? true {
            let value = ListeningProgress(positionMs: last.positionMs, played: false, updatedAt: at)
            progress[item.id] = value
            storeProgress(value, for: item.id)
        }
        await play(item, startAt: last.positionMs, autoplay: false, quietly: true)
        if nowPlaying?.id == item.id, nowPlayingShow == nil { nowPlayingShow = last.show }
    }
}

// MARK: - Family, devices and live updates (own.audio)

extension AppModel {
    func householdSource(_ serverId: UUID) -> (any HouseholdSource)? {
        sources[serverId] as? any HouseholdSource
    }

    /// Runs `work`, and shows what went wrong if it fails.
    func perform(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { actionError = Self.message(for: error) }
        }
    }

    /// While the app is on screen and online, each own.audio server's `/events` stream is
    /// followed; a change there reads the lists again, a moment later so a burst of changes is
    /// read once. The stream ends with its connection, so it is reopened, waiting longer after
    /// each failure. In the background it stops.
    func followLibraryChanges() {
        for task in liveUpdates.values { task.cancel() }
        liveUpdates = [:]
        guard hasLoaded, isInForeground, !isOffline, !network.isConstrained else { return }
        for server in servers where server.kind == .ownAudio {
            guard let source = householdSource(server.id) else { continue }
            liveUpdates[server.id] = Task { [weak self] in
                var wait: Duration = .seconds(2)
                while !Task.isCancelled {
                    do {
                        for try await change in source.liveChanges() {
                            wait = .seconds(2)
                            switch change {
                            case .library: self?.scheduleReload()
                            case .translation(let episodeId): self?.translationMoved(episodeId)
                            }
                        }
                    } catch {}
                    try? await Task.sleep(for: wait)
                    wait = min(wait * 2, .seconds(120))
                }
            }
        }
    }

    private func translationMoved(_ episodeId: String?) {
        lastTranslatedEpisode = episodeId
        translationEvents += 1
    }

    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            await self.reloadLists()
            self.liveReloads += 1
        }
    }

    func setForeground(_ foreground: Bool) {
        guard foreground != isInForeground else { return }
        isInForeground = foreground
        followLibraryChanges()
        if !foreground {
            positionReporter.flush()
            BackgroundRefresh.schedule()
        }
        // The first time is at launch, while `load` is still running; it refreshes by itself.
        if foreground, hasLoaded { Task { await refreshIfDue() } }
        refreshWhileOpen(foreground)
    }

    /// New episodes while the app stays open. Coming to the front and the background task are
    /// the only other refreshes, and a Mac runs no background tasks for an iPad app, so a window
    /// left open all day would never refresh. `RefreshPolicy` still decides whether each one runs.
    private func refreshWhileOpen(_ foreground: Bool) {
        openRefreshTask?.cancel()
        openRefreshTask = nil
        guard foreground else { return }
        openRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(RefreshPolicy.minimumInterval))
                guard !Task.isCancelled, let self else { return }
                if self.hasLoaded { await self.refreshIfDue() }
            }
        }
    }
}

// MARK: - Up Next

extension AppModel {
    func isQueued(_ item: SourcedEpisode) -> Bool { upNextList.contains { $0.id == item.id } }

    func playNext(_ item: SourcedEpisode) {
        changeUpNext { $0.playNext(entry(item)) }
    }

    func playLater(_ item: SourcedEpisode) {
        changeUpNext { $0.playLater(entry(item)) }
    }

    func removeFromUpNext(_ id: String) {
        changeUpNext { $0.remove(id) }
    }

    func moveUpNext(from offsets: IndexSet, to destination: Int) {
        changeUpNext { $0.move(from: offsets, to: destination) }
    }

    func clearUpNext() {
        changeUpNext { $0.clear() }
    }

    func item(_ entry: UpNext.Entry) -> SourcedEpisode? {
        SourceRef(id: entry.source).map { SourcedEpisode(source: $0, episode: entry.episode) }
    }

    /// Plays a queued episode now; it leaves the queue.
    func play(_ entry: UpNext.Entry) async {
        guard let item = item(entry) else { return }
        removeFromUpNext(entry.id)
        await play(item)
        if nowPlaying?.id == item.id, nowPlayingShow == nil { nowPlayingShow = entry.show }
    }

    func changeUpNext(_ work: (UpNext) -> Void) {
        work(upNext)
        upNextList = upNext.all
    }

    private func entry(_ item: SourcedEpisode) -> UpNext.Entry {
        UpNext.Entry(id: item.id, source: item.source.id, episode: item.episode, show: show(for: item) ?? (nowPlaying?.id == item.id ? nowPlayingShow : nil))
    }

    /// When an episode ends: the next in Up Next, else (when the listener wants it) the newest
    /// new episode that can play now. Nobody is asked where to start: the newer position wins.
    func playOn(after finished: String) async {
        Self.upNextLog.info("finished \(finished, privacy: .public); \(self.upNext.all.count) queued")
        var next: SourcedEpisode?
        var show: Show?
        while next == nil, let queued = upNext.takeNext(after: finished) {
            if let candidate = item(queued), canPlay(candidate) { next = candidate; show = queued.show }
        }
        upNextList = upNext.all
        if next == nil, settings.continueWithNewEpisodes {
            next = inbox.first { $0.id != finished && canPlay($0) && progress[$0.id]?.played != true }
        }
        guard let next else {
            Self.upNextLog.info("nothing to play on")
            return
        }
        Self.upNextLog.info("playing on with \(next.id, privacy: .public)")
        await play(next)
        if let pending = pendingResume, pending.episode.id == next.id {
            pendingResume = nil
            await play(pending.episode, startAt: pending.otherMs)
        }
        if nowPlaying?.id == next.id, nowPlayingShow == nil { nowPlayingShow = show }
    }

    /// Shows set to add their new episodes to Up Next: what arrived since the last look goes
    /// to the end. The first look only notes the time, so the back catalogue never floods in.
    func queueNewEpisodes() {
        let key = "upNext.autoQueuedAt"
        let since = UserDefaults.standard.object(forKey: key) as? Date
        UserDefaults.standard.set(Date(), forKey: key)
        guard let since else { return }
        let auto = Set(shows.filter { $0.show.settings.autoQueue }.map { $0.source.id + "/" + $0.show.id })
        guard !auto.isEmpty else { return }
        let arrived = inbox.filter { auto.contains($0.source.id + "/" + $0.episode.showId) && $0.episode.firstSeenAt > since }
        for item in arrived.reversed() { playLater(item) }
    }
}
