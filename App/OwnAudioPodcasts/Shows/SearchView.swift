import FeedKit
import PodcastLibrary
import SwiftUI

/// Discover: before anything is typed, following by address, shows like the ones followed and
/// the categories to browse (`DiscoverHome`); once something is typed, what you already have —
/// your shows and their episodes, offline too — and new shows from the catalogue: an own.audio
/// server's where one has it, else Apple's podcast directory.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var term = ""
    @State private var results: [ShowSearchResult] = []
    @State private var state: SearchState = .idle

    private enum SearchState: Equatable { case idle, searching, done, failed }

    private var needle: String { term.trimmingCharacters(in: .whitespaces) }

    private var myShows: [SourcedShow] {
        guard !needle.isEmpty else { return [] }
        return model.shows.filter { $0.show.title.localizedCaseInsensitiveContains(needle) || ($0.show.author?.localizedCaseInsensitiveContains(needle) ?? false) }
    }

    /// New Episodes, the downloads and Up Next: what the phone has to hand without asking anyone.
    private var myEpisodes: [SourcedEpisode] {
        guard !needle.isEmpty else { return [] }
        var seen = Set<String>()
        let known = model.inbox + model.downloads.episodes.values.compactMap(\.item) + model.upNextList.compactMap(model.item)
        return known.filter { $0.episode.title.localizedCaseInsensitiveContains(needle) && seen.insert($0.id).inserted }.prefix(20).map { $0 }
    }

    private var hasLibraryMatches: Bool { !myShows.isEmpty || !myEpisodes.isEmpty }

    var body: some View {
        List {
            if needle.isEmpty {
                DiscoverHome()
            }
            if !myShows.isEmpty {
                Section("Your Shows") {
                    ForEach(myShows) { show in
                        NavigationLink(value: show) {
                            HStack(spacing: Theme.Spacing.md) {
                                ArtworkView(url: show.show.imageURL, size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Mojibake.repair(show.show.title)).font(.subheadline.weight(.semibold)).lineLimit(2)
                                    SourceLabel(source: show.source)
                                }
                            }
                        }
                        .accessibilityIdentifier("search.mine.\(show.show.title)")
                    }
                }
            }
            if !myEpisodes.isEmpty {
                Section("Your Episodes") {
                    ForEach(myEpisodes) { item in EpisodeRow(item: item) }
                }
            }
            if !needle.isEmpty, !results.isEmpty {
                Section {
                    ForEach(results) { result in ShowResultRow(result: result) }
                } header: {
                    Text("From \(model.catalogueName)")
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            model.suggestions = nil
            await model.loadSuggestions()
        }
        .overlay {
            switch state {
            case _ where hasLibraryMatches || needle.isEmpty:
                EmptyView()
            case .searching where results.isEmpty:
                ProgressView()
            case .done where results.isEmpty:
                ContentUnavailableView.search(text: term)
            case .failed:
                ContentUnavailableView("Search Isn't Available", systemImage: "wifi.slash", description: Text("Searching needs the network."))
            default:
                EmptyView()
            }
        }
        .navigationTitle("Discover")
        .searchable(text: $term, prompt: "Shows and Episodes")
        .onSubmit(of: .search) { Task { await search() } }
        .task(id: term) {
            // Results as the listener types, after a pause.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            await search()
        }
    }

    private func search() async {
        let query = term.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            results = []
            state = .idle
            return
        }
        guard !model.isOffline else {
            state = .failed
            return
        }
        state = .searching
        do {
            let found = try await model.search(query)
            guard query == term.trimmingCharacters(in: .whitespaces) else { return }
            results = found
            state = .done
        } catch {
            state = .failed
        }
    }
}

/// A show found by searching or browsing: about it, the button that follows it, and its latest
/// episodes read straight from its feed, so the listener sees what they would follow first.
struct SearchResultView: View {
    @Environment(AppModel.self) private var model
    let result: ShowSearchResult
    @State private var target: SourceRef = .phone
    @State private var shared = false
    @State private var isWorking = false
    @State private var followed: SourcedShow?
    @State private var error: String?
    @State private var preview: FeedDocument?
    @State private var previewFailed = false
    @State private var expanded: Set<String> = []
    @State private var similar: [ShowSearchResult]?

    /// The catalogue gives its own lowercase key ("sports"); Apple gives a name ("Sports").
    private var genre: String? {
        guard let genre = result.genre, !genre.isEmpty else { return nil }
        return genre == genre.lowercased() ? CategoryStyle.name(genre) : genre
    }

    /// As the show means to be heard: a serial from its first episode, any other newest first.
    private var previewEpisodes: [FeedEpisode] {
        guard let preview else { return [] }
        let dated = preview.episodes.sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
        return Array((preview.show.isSerial ? dated.reversed() : dated).prefix(30))
    }

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: Theme.Spacing.md) {
                    ArtworkView(url: result.imageURL, size: 112, radius: Theme.Radius.cover)
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text(result.title).font(.title3.bold())
                        if let author = result.author { Text(author).font(.subheadline).foregroundStyle(Theme.Colors.muted) }
                        if let genre { Text(genre).font(.caption).foregroundStyle(Theme.Colors.muted) }
                    }
                }
                if let about = preview?.show.description, !about.isEmpty {
                    Text(linkedText(Mojibake.repair(about))).font(.footnote).foregroundStyle(Theme.Colors.muted).lineLimit(6)
                        .accessibilityIdentifier("search.about")
                }
            }
            .listRowSeparator(.hidden)
            Section {
                if model.followTargets.count > 1 {
                    Picker("Follow On", selection: $target) {
                        ForEach(model.followTargets, id: \.self) { ref in Text(model.sourceName(ref)).tag(ref) }
                    }
                }
                if followed == nil, existing == nil {
                    ShareWithFamilyToggle(target: target, shared: $shared)
                }
                if let followed {
                    NavigationLink(value: followed) { Label("Following — Open the Show", systemImage: "checkmark.circle.fill") }
                        .accessibilityIdentifier("search.open")
                } else if let existing {
                    NavigationLink(value: existing) { Label("Following — Open the Show", systemImage: "checkmark.circle.fill") }
                        .accessibilityIdentifier("search.open")
                } else {
                    Button {
                        Task { await follow() }
                    } label: {
                        HStack {
                            Label("Follow", systemImage: "plus.circle.fill")
                            if isWorking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isWorking)
                    .accessibilityIdentifier("search.follow")
                }
                if let error { Text(error).foregroundStyle(Theme.Colors.error) }
            }
            Section {
                if preview != nil {
                    ForEach(previewEpisodes) { episode in previewRow(episode) }
                } else if previewFailed {
                    Text("The episodes can't be loaded right now.").foregroundStyle(Theme.Colors.muted)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } header: {
                Text("Episodes")
            }
            SimilarShowsSection(similar: similar)
        }
        .task(id: result.feedURL) { await loadPreview() }
        .task(id: result.feedURL) { similar = await model.similarShows(to: result.feedURL) }
        .navigationTitle(result.title)
            // The source on the switch, when it takes new shows.
            .onAppear { if let active = model.activeSource, model.followTargets.contains(active) { target = active } }
        .navigationBarTitleDisplayMode(.inline)
    }

    /// One episode before the show is followed: its title, date and length; a tap opens its notes.
    private func previewRow(_ episode: FeedEpisode) -> some View {
        let isOpen = expanded.contains(episode.id)
        var line: [String] = []
        if let date = episode.publishedAt { line.append(date.formatted(ProgressText.dateStyle(date))) }
        if let ms = episode.durationMs, ms > 0 { line.append(ProgressText.length(ms)) }
        return Button {
            if isOpen { expanded.remove(episode.id) } else { expanded.insert(episode.id) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(Mojibake.repair(episode.title)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.Colors.foreground).lineLimit(isOpen ? nil : 2)
                if !line.isEmpty { Text(line.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.Colors.muted) }
                if let notes = episode.description, !notes.isEmpty {
                    Text(Mojibake.repair(notes)).font(.footnote).foregroundStyle(Theme.Colors.muted).lineLimit(isOpen ? nil : 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("search.preview.episode")
    }

    private func loadPreview() async {
        guard preview == nil else { return }
        guard !model.isOffline else { previewFailed = true; return }
        previewFailed = false
        do {
            if case let .fetched(document, _, _) = try await FeedFetcher(session: AppModel.session).fetch(result.feedURL) {
                preview = document
            }
        } catch is CancellationError {
        } catch {
            previewFailed = true
        }
    }

    private var existing: SourcedShow? {
        model.shows.first { $0.show.feedURL == result.feedURL }
    }

    private func follow() async {
        isWorking = true
        defer { isWorking = false }
        do {
            followed = try await model.follow(result.feedURL, into: target, shared: shared)
        } catch {
            self.error = AppModel.message(for: error)
        }
    }
}
