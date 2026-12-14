import FeedKit
import PodcastLibrary
import SwiftUI

/// Every show followed, grouped by where it comes from.
struct ShowsView: View {
    @Environment(AppModel.self) private var model
    /// On a wide iPad, the split view's first column: a list whose choice opens beside it.
    var selection: Binding<SourcedShow?>?
    @State private var isAdding = false
    /// Remembered between launches.
    @AppStorage("shows.sort") private var sort: ShowSort = .title

    enum ShowSort: String, CaseIterable {
        case title, newEpisodes, recentlyFollowed
    }

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: Theme.Spacing.md)]

    var body: some View {
        Group {
            if let selection { list(selection) } else { grid }
        }
        .overlay {
            if model.visibleShows.isEmpty {
                ContentUnavailableView {
                    Label("No Shows", systemImage: "square.stack")
                } description: {
                    Text("Follow a show by searching for it or by its feed address.")
                } actions: {
                    Button("Add a Show") { isAdding = true }.buttonStyle(.borderedProminent)
                }
            }
        }
        .refreshable { await model.refresh() }
        .navigationTitle("Shows")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { isAdding = true } label: { Label("Add a Show", systemImage: "plus") }
                    .accessibilityIdentifier("shows.add")
            }
            ToolbarItem(placement: .secondaryAction) {
                Picker("Sort", selection: $sort) {
                    Text("Title").tag(ShowSort.title)
                    Text("New Episodes First").tag(ShowSort.newEpisodes)
                    Text("Recently Followed").tag(ShowSort.recentlyFollowed)
                }
                .accessibilityIdentifier("shows.sort")
            }
        }
        .sheet(isPresented: $isAdding) { AddFeedView() }
    }

    private func list(_ selection: Binding<SourcedShow?>) -> some View {
        List(selection: selection) {
            ForEach(groups, id: \.source) { group in
                Section {
                    ForEach(group.shows) { show in
                        HStack(spacing: Theme.Spacing.md) {
                            ArtworkView(url: show.show.imageURL, size: 44, radius: Theme.Radius.cover)
                            Text(Mojibake.repair(show.show.title))
                                .foregroundStyle(Theme.Colors.foreground)
                                .lineLimit(2)
                        }
                        .tag(show)
                        .accessibilityIdentifier("show.\(show.show.title)")
                    }
                } header: {
                    if groups.count > 1 || group.source != .phone {
                        SourceLabel(source: group.source)
                    }
                } footer: {
                    if model.unreachable.contains(group.source) {
                        Label("Can't be reached right now", systemImage: "exclamationmark.triangle")
                    }
                }
            }
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                ForEach(groups, id: \.source) { group in
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        if groups.count > 1 || group.source != .phone {
                            SourceLabel(source: group.source).font(.subheadline)
                        }
                        if model.unreachable.contains(group.source) {
                            Label("Can't be reached right now", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(Theme.Colors.muted)
                        }
                        LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Spacing.lg) {
                            ForEach(group.shows) { show in
                                NavigationLink(value: show) {
                                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                                        GeometryReader { geometry in
                                            ArtworkView(url: show.show.imageURL, size: geometry.size.width, radius: Theme.Radius.cover)
                                        }
                                        .aspectRatio(1, contentMode: .fit)
                                        Text(Mojibake.repair(show.show.title))
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(Theme.Colors.foreground)
                                            // Two lines always, so a row of tiles lines up at the top.
                                            .lineLimit(2, reservesSpace: true)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("show.\(show.show.title)")
                            }
                        }
                    }
                }
            }
            .padding(Theme.Spacing.screenEdge)
        }
    }

    private var groups: [(source: SourceRef, shows: [SourcedShow])] {
        var order: [SourceRef] = []
        var bySource: [SourceRef: [SourcedShow]] = [:]
        for show in model.visibleShows {
            if bySource[show.source] == nil { order.append(show.source) }
            bySource[show.source, default: []].append(show)
        }
        // In the switch's order: own.audio first, then this iPhone, then the other servers.
        let rank = Dictionary(uniqueKeysWithValues: model.switchableSources.enumerated().map { ($1, $0) })
        return order.sorted { (rank[$0] ?? .max) < (rank[$1] ?? .max) }.map { ($0, sorted(bySource[$0] ?? [])) }
    }

    private func sorted(_ shows: [SourcedShow]) -> [SourcedShow] {
        let byTitle = { (a: SourcedShow, b: SourcedShow) in a.show.title.localizedStandardCompare(b.show.title) == .orderedAscending }
        switch sort {
        case .title:
            return shows.sorted(by: byTitle)
        case .recentlyFollowed:
            return shows.sorted { $0.show.followedAt > $1.show.followedAt }
        case .newEpisodes:
            // The newest unplayed episode of each show, from New Episodes; the rest by title.
            var newest: [String: Date] = [:]
            for item in model.inbox {
                let key = item.source.id + "/" + item.episode.showId
                let date = item.episode.publishedAt ?? item.episode.firstSeenAt
                if date > newest[key] ?? .distantPast { newest[key] = date }
            }
            return shows.sorted { a, b in
                switch (newest[a.id], newest[b.id]) {
                case let (x?, y?): x > y
                case (_?, nil): true
                case (nil, _?): false
                default: byTitle(a, b)
                }
            }
        }
    }
}

/// One show: about it, its episodes, and what the listener chose for it.
struct ShowView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let show: SourcedShow
    @State private var episodes: [SourcedEpisode]?
    @State private var failed = false
    @State private var filter: EpisodeFilter = .all
    @State private var similar: [ShowSearchResult]?

    enum EpisodeFilter: Hashable { case all, unplayed, downloaded }

    private var shownEpisodes: [SourcedEpisode] {
        let all = episodes ?? []
        switch filter {
        case .all: return all
        case .unplayed: return all.filter { model.progress(of: $0)?.played != true }
        case .downloaded: return all.filter { model.downloadState($0) != nil }
        }
    }
    @State private var isShowingSettings = false
    @State private var confirmUnfollow = false
    /// own.audio only: whether the family sees the show, for "Who Can Listen"; nil elsewhere.
    @State private var isShared: Bool?
    @State private var isChoosingListeners = false
    /// Languages each episode is translated into, by episode id (own.audio).
    @State private var translatedLanguages: [String: [String]] = [:]
    /// Translations unfollowing deletes with the show, asked when Unfollow is chosen.
    @State private var translationCount = 0

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: Theme.Spacing.md) {
                    ArtworkView(url: show.show.imageURL, size: 112, radius: Theme.Radius.cover)
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text(Mojibake.repair(show.show.title)).font(.title3.bold()).accessibilityIdentifier("show.title")
                        if let author = show.show.author { Text(Mojibake.repair(author)).font(.subheadline).foregroundStyle(Theme.Colors.muted) }
                        SourceLabel(source: show.source)
                    }
                }
                if let about = show.show.description, !about.isEmpty {
                    Text(linkedText(Mojibake.repair(about))).font(.footnote).foregroundStyle(Theme.Colors.muted).lineLimit(6)
                }
            }
            .listRowSeparator(.hidden)
            Section {
                if episodes != nil {
                    Picker("Episodes", selection: $filter) {
                        Text("All").tag(EpisodeFilter.all)
                        Text("Unplayed").tag(EpisodeFilter.unplayed)
                        Text("Downloaded").tag(EpisodeFilter.downloaded)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("show.filter")
                    .listRowSeparator(.hidden)
                    ForEach(shownEpisodes) { item in
                        EpisodeRow(item: item, showsShowTitle: false, translatedLanguages: translatedLanguages[item.episode.id] ?? [])
                    }
                } else if failed {
                    Text("The episodes can't be loaded right now.").foregroundStyle(Theme.Colors.muted)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            SimilarShowsSection(similar: similar)
        }
        .listStyle(.plain)
        .task(id: show.show.feedURL) {
            if let feed = show.show.feedURL { similar = await model.similarShows(to: feed) }
        }
        .refreshable {
            await model.refresh(show)
            await load()
        }
        .task { await load() }
        .navigationTitle(Mojibake.repair(show.show.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { isShowingSettings = true } label: { Label("Show Settings", systemImage: "slider.horizontal.3") }
                        .accessibilityIdentifier("show.settings")
                    if let link = show.show.link {
                        Link(destination: link) { Label("Website", systemImage: "safari") }
                    }
                    if let feed = show.show.feedURL {
                        ShareLink(item: feed) { Label("Share Feed", systemImage: "square.and.arrow.up") }
                    }
                    if isShared != nil, let serverId = show.source.serverId, FamilyAdmin.shared.source(model, serverId: serverId) != nil {
                        Button { isChoosingListeners = true } label: { Label("Who Can Listen…", systemImage: "person.2.badge.gearshape") }
                            .accessibilityIdentifier("show.listeners")
                    }
                    if model.canUnfollow(show) {
                        Button(role: .destructive) {
                            Task {
                                translationCount = await model.translationCount(show)
                                confirmUnfollow = true
                            }
                        } label: { Label("Unfollow", systemImage: "minus.circle") }
                            .accessibilityIdentifier("show.unfollow")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .accessibilityIdentifier("show.menu")
            }
        }
        .sheet(isPresented: $isShowingSettings, onDismiss: { Task { isShared = await model.isShared(show) } }) { ShowSettingsView(show: show) }
        .sheet(isPresented: $isChoosingListeners) {
            WhoCanListenSheet(show: show, isShared: isShared == true) { isShared = true }
        }
        .task(id: show.id) {
            isShared = await model.isShared(show)
            if let serverId = show.source.serverId { _ = FamilyAdmin.shared.source(model, serverId: serverId) }
        }
        .confirmationDialog("Unfollow \(Mojibake.repair(show.show.title))?", isPresented: $confirmUnfollow, titleVisibility: .visible) {
            Button("Unfollow", role: .destructive) {
                Task {
                    await model.unfollow(show)
                    dismiss()
                }
            }
            .accessibilityIdentifier("show.unfollow.confirm")
        } message: {
            if translationCount > 0 {
                Text("The show and its episodes leave the library, and the family's translations of its episodes are deleted with them.")
            } else {
                Text("Its episodes and positions on this source are removed.")
            }
        }
    }

    private func load() async {
        do {
            episodes = try await model.episodes(of: show)
            failed = false
            translatedLanguages = await model.translatedLanguages(show)
        } catch {
            failed = episodes == nil
        }
    }
}

/// What the listener chose for one show: New Episodes, a start offset, a speed of its own.
struct ShowSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let show: SourcedShow
    @State private var settings: ShowSettings
    /// own.audio only: whether the family sees the show; nil until known, or elsewhere.
    @State private var shared: Bool?
    @State private var isChangingSharing = false
    @State private var sharingError: String?
    @State private var isChoosingListeners = false
    /// own.audio only: whether the server stores new episodes; nil where it can't.
    @State private var storesNew: Bool?
    @State private var isChangingStoring = false
    @State private var storingError: String?
    /// Earlier episodes not on the server yet, from a preview.
    @State private var notStored: (episodes: Int, bytes: Int64)?
    @State private var confirmsStoring = false
    @State private var queued: Int?

    init(show: SourcedShow) {
        self.show = show
        _settings = State(initialValue: show.show.settings)
    }

    var body: some View {
        NavigationStack {
            Form {
                Toggle("Show in New Episodes", isOn: $settings.inInbox).accessibilityIdentifier("showSettings.inbox")
                Toggle("Add New Episodes to Up Next", isOn: $settings.autoQueue).accessibilityIdentifier("showSettings.autoQueue")
                Picker("Skip the Intro", selection: $settings.skipIntroSecs) {
                    Text("Off").tag(0.0)
                    ForEach([10.0, 15, 20, 30, 45, 60, 90, 120], id: \.self) { secs in
                        Text("\(Int(secs)) s").tag(secs)
                    }
                }
                Picker("Speed", selection: Binding(get: { settings.speed ?? 0 }, set: { settings.speed = $0 == 0 ? nil : $0 })) {
                    Text("As in Settings").tag(Float(0))
                    ForEach([0.75, 1.0, 1.25, 1.5, 1.75, 2.0] as [Float], id: \.self) { rate in
                        Text(rate.speedText).tag(rate)
                    }
                }
                Section {
                    Picker("Download New Episodes", selection: $settings.autoDownload) {
                        ForEach(ShowSettings.autoDownloadChoices, id: \.self) { count in
                            if count == 0 { Text("Off").tag(0) } else { Text("Newest \(count)").tag(count) }
                        }
                    }
                    .accessibilityIdentifier("showSettings.autoDownload")
                    Toggle("Delete When Played", isOn: $settings.deleteWhenPlayed)
                        .accessibilityIdentifier("showSettings.deleteWhenPlayed")
                    Picker("Keep at Most", selection: $settings.keepAtMost) {
                        ForEach(ShowSettings.keepAtMostChoices, id: \.self) { limit in
                            if let limit { Text("\(limit) Episodes").tag(Int?.some(limit)) } else { Text("No Limit").tag(Int?.none) }
                        }
                    }
                    .accessibilityIdentifier("showSettings.keepAtMost")
                } header: {
                    Text("Downloads")
                } footer: {
                    Text(Platform.isMac ? LocalizedStringKey("New episodes download on their own, the newest first; unplayed ones only.") : "New episodes download on their own, the newest first; unplayed ones only. Settings decides whether this waits for Wi-Fi.")
                }
                if let shared {
                    Section {
                        // Changed at once on the server, like the web app's switch: it is not one
                        // of this phone's settings, so Cancel does not undo it.
                        Toggle("Share with the family", isOn: Binding(get: { shared }, set: { change(sharing: $0) }))
                            .disabled(isChangingSharing)
                            .accessibilityIdentifier("showSettings.shared")
                        if let sharingError {
                            Text(sharingError).foregroundStyle(Theme.Colors.error)
                        }
                    } footer: {
                        Text("Everyone in your family sees this show and its episodes.")
                    }
                }
                if let storesNew {
                    Section {
                        Toggle("Save new episodes", isOn: Binding(get: { storesNew }, set: { change(storing: $0) }))
                            .disabled(isChangingStoring)
                            .accessibilityIdentifier("showSettings.storesNew")
                        if let queued {
                            Text("Saving · \(queued)").foregroundStyle(.secondary)
                        } else if let notStored, notStored.episodes > 0 {
                            Button("Save Earlier Episodes…") { confirmsStoring = true }
                                .accessibilityIdentifier("showSettings.storeEarlier")
                        }
                        if let storingError {
                            Text(storingError).foregroundStyle(Theme.Colors.error)
                        }
                    } footer: {
                        Text("Store every new episode in own.audio as it is published, so it stays in your library even if the feed removes it.")
                    }
                }
            }
            .task {
                if let serverId = show.source.serverId { _ = FamilyAdmin.shared.source(model, serverId: serverId) }
                shared = await model.isShared(show)
                storesNew = await model.storesNewEpisodes(show)
                if storesNew != nil { notStored = try? await model.storeEpisodes(show, preview: true) }
            }
            .sheet(isPresented: $isChoosingListeners) {
                WhoCanListenSheet(show: show, isShared: false) { shared = true }
            }
            .confirmationDialog("Save Earlier Episodes", isPresented: $confirmsStoring, titleVisibility: .visible, presenting: notStored) { notStored in
                Button("Save All") { store(latest: nil) }
                if notStored.episodes > 10 {
                    Button("Save the Newest 10") { store(latest: 10) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { notStored in
                Text("Not saved yet: \(notStored.episodes) · about \(notStored.bytes.formatted(.byteCount(style: .file))). They are fetched from the feed and count towards your family's storage.")
            }
            .navigationTitle("Show Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Task {
                            await model.updateSettings(settings, for: show)
                            dismiss()
                        }
                    }
                    .accessibilityIdentifier("showSettings.done")
                }
            }
        }
    }

    private func change(storing: Bool) {
        let before = storesNew
        storesNew = storing
        isChangingStoring = true
        storingError = nil
        Task {
            defer { isChangingStoring = false }
            do {
                try await model.setStoresNewEpisodes(storing, show)
            } catch {
                storesNew = before
                storingError = Self.storingMessage(error)
            }
        }
    }

    private func store(latest: Int?) {
        storingError = nil
        Task {
            do {
                queued = try await model.storeEpisodes(show, latest: latest, preview: false).episodes
            } catch {
                storingError = Self.storingMessage(error)
            }
        }
    }

    private static func storingMessage(_ error: Error) -> String {
        error as? SourceError == .notAllowed
            ? AppModel.message(for: error)
            : String(localized: "Couldn't change that setting")
    }

    private func change(sharing: Bool) {
        // The family's admin chooses who in the family instead of sharing with all of it.
        if sharing, let serverId = show.source.serverId, FamilyAdmin.shared.source(model, serverId: serverId) != nil {
            isChoosingListeners = true
            return
        }
        let before = shared
        shared = sharing
        isChangingSharing = true
        sharingError = nil
        Task {
            defer { isChangingSharing = false }
            do {
                try await model.setShared(sharing, show)
            } catch {
                shared = before
                sharingError = error as? SourceError == .notAllowed
                    ? AppModel.message(for: error)
                    : String(localized: "Couldn't change who can see this show")
            }
        }
    }
}

/// Follow a show by its feed's address, on this iPhone or on a server that takes one.
struct AddFeedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address: String

    /// `address` filled in when a `feed://` or `podcast://` link opened the app.
    init(address: String = "") {
        _address = State(initialValue: address)
    }
    @State private var target: SourceRef = .phone
    @State private var shared = false
    @State private var isWorking = false
    @State private var error: String?
    @State private var isImporting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://example.com/feed.xml", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("addFeed.address")
                } header: {
                    Text("Feed Address")
                } footer: {
                    Text("The RSS address a show publishes. To find a show by name, use Discover.")
                }
                if model.followTargets.count > 1 {
                    Picker("Follow On", selection: $target) {
                        ForEach(model.followTargets, id: \.self) { ref in
                            Text(model.sourceName(ref)).tag(ref)
                        }
                    }
                }
                ShareWithFamilyToggle(target: target, shared: $shared)
                if let error {
                    Text(error).foregroundStyle(Theme.Colors.error).accessibilityIdentifier("addFeed.error")
                }
                // The first-run screen has its own button: an import from here would close
                // with that screen as soon as the first show is in.
                if !model.isEmpty {
                    Section {
                        Button { isImporting = true } label: { Label("Import from Another App", systemImage: "square.and.arrow.down") }
                            .accessibilityIdentifier("addFeed.importOPML")
                    } footer: {
                        Text("An OPML file exported from another podcast app: all its shows at once.")
                    }
                }
            }
            .opmlFilePicker(isPresented: $isImporting)
            .navigationTitle("Add a Show")
            // The source on the switch, when it takes new shows.
            .onAppear { if let active = model.activeSource, model.followTargets.contains(active) { target = active } }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking {
                        ProgressView()
                    } else {
                        Button("Follow") { Task { await follow() } }
                            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                            .accessibilityIdentifier("addFeed.follow")
                    }
                }
            }
        }
    }

    private func follow() async {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        // Links shared from other apps: feed://, podcast://, or no scheme at all.
        for scheme in ["feed://", "podcast://", "pcast://"] where text.lowercased().hasPrefix(scheme) {
            text = "https://" + text.dropFirst(scheme.count)
        }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.host() != nil else {
            error = String(localized: "That address is not a podcast feed.")
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.follow(url, into: target, shared: shared)
            dismiss()
        } catch {
            self.error = AppModel.message(for: error)
        }
    }
}

/// Under Follow On, for an own.audio server: the web app's checkbox, off as it is there. On the
/// phone and Audiobookshelf there is no such choice, so nothing is shown.
struct ShareWithFamilyToggle: View {
    @Environment(AppModel.self) private var model
    let target: SourceRef
    @Binding var shared: Bool

    var body: some View {
        if model.offersSharing(target) {
            Toggle(isOn: $shared) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share with the family")
                    Text("Everyone in your family sees this show and its episodes.")
                        .font(.caption)
                        .foregroundStyle(Theme.Colors.muted)
                }
            }
            .accessibilityIdentifier("follow.shareWithFamily")
        }
    }
}
