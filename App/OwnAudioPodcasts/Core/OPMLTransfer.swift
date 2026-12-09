import CoreTransferable
import FeedKit
import Foundation
import PodcastLibrary
import UniformTypeIdentifiers

extension UTType {
    /// The subscription lists podcast apps import and export. Declared in Info.plist
    /// (`UTImportedTypeDeclarations`); the app opens plain `.xml` files too, as some apps name
    /// their exports that way.
    static let opml = UTType(importedAs: "org.opml.opml", conformingTo: .xml)
}

/// An OPML file waiting for the import screen.
struct PendingOPML: Identifiable {
    let id = UUID()
    let document: OPMLDocument
}

/// A source's shows as an OPML file, written when the share sheet asks for it.
struct OPMLExport: Transferable {
    let fileName: String
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .opml) { export in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opml-export", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(export.fileName)
            try export.data.write(to: file, options: .atomic)
            return SentTransferredFile(file)
        }
    }
}

// Moving shows in and out with OPML. The app does it all itself: importing follows each feed
// the way Add a Show does, on whichever source is chosen, so no server needs to read OPML.
extension AppModel {
    /// The source's own shows: on a server with several libraries, all of them, so a show is
    /// not followed twice on one server.
    private func ownShows(_ ref: SourceRef) -> [Show] {
        let owner: SourceRef = ref.serverId.map { .server($0) } ?? .phone
        return shows.filter { $0.source == owner }.map(\.show)
    }

    func followedFeeds(in ref: SourceRef) -> [URL] { ownShows(ref).compactMap(\.feedURL) }

    /// Follows the feeds on `ref`, a few at a time, and reads the lists once at the end.
    func importShows(_ feeds: [OPMLFeed], into ref: SourceRef, shared: Bool = false, progress: @escaping @MainActor @Sendable (Int) -> Void) async -> [OPMLImport.Result] {
        // A server fetches each feed itself: fewer at once there than from the phone.
        let results = await OPMLImport.run(
            feeds,
            knownShowIds: Set(ownShows(ref).map(\.id)),
            concurrency: ref == .phone ? 4 : 2,
            follow: { [weak self] url in
                guard let self else { throw CancellationError() }
                return try await self.follow(url, into: ref, shared: shared, reload: false).show
            },
            progress: { count in await progress(count) }
        )
        await reloadLists()
        if ref == .phone { scheduleSync() }
        return results
    }

    /// Why one show of an import could not be added, in a few words.
    static func importFailure(_ error: Error) -> String {
        switch error {
        case SourceError.notAFeed, FeedError.notAFeed:
            String(localized: "Not a podcast feed")
        case SourceError.network, FeedError.network, FeedError.http:
            String(localized: "The feed can't be reached")
        default:
            message(for: error)
        }
    }

    /// Reads an OPML file picked in Files or handed over by another app.
    nonisolated static func readOPML(at url: URL) throws -> OPMLDocument {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw OPMLError.malformed
        }
        return try OPMLParser.parse(data)
    }

    static func opmlMessage(for error: Error) -> String {
        switch error {
        case OPMLError.noFeeds:
            String(localized: "That file has no podcast feeds in it.")
        case OPMLError.notOPML:
            String(localized: "That file is not a list of podcasts (OPML).")
        default:
            String(localized: "That file can't be read.")
        }
    }

    /// A file opened into the app from Files, Mail or another app's share sheet.
    func openOPMLFile(_ url: URL) {
        do {
            pendingOPML = PendingOPML(document: try Self.readOPML(at: url))
        } catch {
            actionError = Self.opmlMessage(for: error)
        }
        // The system hands over a copy in Documents/Inbox; it is not needed once read.
        if let inbox = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("Inbox"),
           url.standardizedFileURL.path.hasPrefix(inbox.standardizedFileURL.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// The sources with shows that have a feed to export: this device and each server.
    var exportSources: [SourceRef] {
        let withFeeds = Set(shows.filter { $0.show.feedURL != nil }.map(\.source))
        return ([SourceRef.phone] + serversInOrder.map { .server($0.id) }).filter(withFeeds.contains)
    }

    func opmlExport(for ref: SourceRef) -> OPMLExport {
        let name = sourceName(ref)
        let feeds = ownShows(ref)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .compactMap { show in show.feedURL.map { OPMLFeed(title: show.title, feedURL: $0, websiteURL: show.link) } }
        let safeName = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        return OPMLExport(fileName: "own.podcast – \(safeName).opml", data: OPMLWriter.write(title: "own.podcast – \(name)", feeds: feeds))
    }
}
