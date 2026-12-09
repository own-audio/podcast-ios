import FeedKit
import PodcastLibrary
import SwiftUI
import UniformTypeIdentifiers

/// The shows of an OPML file from another podcast app: tick the ones to follow, pick where,
/// add them, then see how each went.
struct OPMLImportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let document: OPMLDocument

    @State private var target: SourceRef = .phone
    @State private var shared = false
    /// By `OPMLImport.Entry.id`.
    @State private var selected: Set<String> = []
    @State private var phase: Phase = .choosing

    private enum Phase {
        case choosing
        case importing(done: Int, total: Int)
        case finished([OPMLImport.Result])
    }

    private var entries: [OPMLImport.Entry] {
        OPMLImport.entries(document, followedFeeds: model.followedFeeds(in: target))
    }

    private var isImporting: Bool {
        if case .importing = phase { true } else { false }
    }

    var body: some View {
        NavigationStack {
            List {
                switch phase {
                case .choosing: choosing
                case .importing(let done, let total): importing(done: done, total: total)
                case .finished(let results): finished(results)
                }
            }
            .navigationTitle("Import Shows")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                switch phase {
                case .choosing:
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") { start() }
                            .disabled(selected.isEmpty)
                            .accessibilityIdentifier("opml.add")
                    }
                case .importing:
                    ToolbarItem(placement: .confirmationAction) { ProgressView() }
                case .finished:
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }.accessibilityIdentifier("opml.done")
                    }
                }
            }
            .onAppear {
                // The source on the switch, when it takes new shows.
                if let active = model.activeSource, model.followTargets.contains(active) { target = active }
                selectNew()
            }
            .onChange(of: target) { selectNew() }
        }
        .interactiveDismissDisabled(isImporting)
    }

    // MARK: - Choosing

    @ViewBuilder
    private var choosing: some View {
        if model.followTargets.count > 1 {
            Section {
                Picker("Follow On", selection: $target) {
                    ForEach(model.followTargets, id: \.self) { ref in Text(model.sourceName(ref)).tag(ref) }
                }
                .accessibilityIdentifier("opml.target")
                ShareWithFamilyToggle(target: target, shared: $shared)
            }
        }
        let entries = entries
        let open = entries.filter { !$0.isFollowed }
        Section {
            ForEach(entries) { entry in row(entry) }
        } header: {
            HStack {
                Text("\(entries.count) shows in this file")
                Spacer()
                if !open.isEmpty {
                    Button(selected.count == open.count ? "Select None" : "Select All") {
                        selected = selected.count == open.count ? [] : Set(open.map(\.id))
                    }
                    .font(.footnote)
                    .textCase(nil)
                    .accessibilityIdentifier("opml.selectAll")
                }
            }
        } footer: {
            if open.isEmpty {
                Text("You already follow every show in this file here.")
            } else {
                Text("Shows you already follow here are marked and left out. Each one is added the way Add a Show adds it: by its feed.")
            }
        }
    }

    private func row(_ entry: OPMLImport.Entry) -> some View {
        let isOn = selected.contains(entry.id)
        return Button {
            if isOn { selected.remove(entry.id) } else { selected.insert(entry.id) }
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                Image(systemName: entry.isFollowed ? "checkmark.circle" : isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(entry.isFollowed ? Theme.Colors.muted : isOn ? Color.accentColor : Theme.Colors.muted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.feed.title)
                        .foregroundStyle(entry.isFollowed ? Theme.Colors.muted : Theme.Colors.foreground)
                    Text(entry.feed.feedURL.absoluteString)
                        .font(.caption)
                        .foregroundStyle(Theme.Colors.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if entry.isFollowed {
                    Text("Following").font(.caption).foregroundStyle(Theme.Colors.muted)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(entry.isFollowed)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("opml.row.\(entry.feed.title)")
    }

    /// Everything not yet followed on the chosen source.
    private func selectNew() {
        selected = Set(entries.filter { !$0.isFollowed }.map(\.id))
    }

    // MARK: - Importing

    private func importing(done: Int, total: Int) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                Text("Adding \(done) of \(total)…")
                    .font(.subheadline)
                    .foregroundStyle(Theme.Colors.muted)
                    .monospacedDigit()
            }
            .padding(.vertical, Theme.Spacing.xs)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("opml.progress")
        } footer: {
            Text("A show that can't be added doesn't stop the others.")
        }
    }

    private func start() {
        let feeds = entries.filter { selected.contains($0.id) }.map(\.feed)
        let target = target
        phase = .importing(done: 0, total: feeds.count)
        // Not tied to the view: closing the app's other screens mustn't stop it half way.
        Task {
            let results = await model.importShows(feeds, into: target, shared: shared) { done in
                if case .importing = phase { phase = .importing(done: done, total: feeds.count) }
            }
            phase = .finished(results)
            Haptics.impact(.medium)
        }
    }

    // MARK: - Finished

    @ViewBuilder
    private func finished(_ results: [OPMLImport.Result]) -> some View {
        let added = results.filter { if case .added = $0.outcome { true } else { false } }
        let there = results.filter { if case .alreadyFollowed = $0.outcome { true } else { false } }
        let failed = results.compactMap { result -> (OPMLFeed, String)? in
            if case .failed(let error) = result.outcome { (result.feed, AppModel.importFailure(error)) } else { nil }
        }
        if !failed.isEmpty {
            Section {
                ForEach(failed, id: \.0.feedURL) { feed, reason in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feed.title)
                        Text(reason).font(.caption).foregroundStyle(Theme.Colors.error)
                        Text(feed.feedURL.absoluteString).font(.caption2).foregroundStyle(Theme.Colors.muted).lineLimit(1).truncationMode(.middle)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Couldn't Add · \(failed.count)")
            } footer: {
                Text("A feed that has moved or closed can't be followed from here. Try its show in Discover, or ask its publisher for the new address.")
            }
        }
        if !added.isEmpty {
            Section {
                ForEach(added, id: \.feed.feedURL) { result in
                    if case .added(let show) = result.outcome { Text(show.title) }
                }
            } header: {
                Text("Added · \(added.count)")
            }
            .accessibilityIdentifier("opml.added")
        }
        if !there.isEmpty {
            Section {
                ForEach(there, id: \.feed.feedURL) { Text($0.feed.title).foregroundStyle(Theme.Colors.muted) }
            } header: {
                Text("Already Following · \(there.count)")
            }
        }
    }
}

/// Picks an OPML file in Files and shows the import screen for it.
private struct OPMLFilePicker: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var isPresented: Bool
    /// The import screen opens from the app's root rather than here: for a screen that goes
    /// away as soon as the first show is followed (the first-run screen).
    let fromRoot: Bool
    @State private var pending: PendingOPML?
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.opml, .xml]) { result in
                do {
                    let document = try AppModel.readOPML(at: try result.get())
                    if fromRoot { model.pendingOPML = PendingOPML(document: document) } else { pending = PendingOPML(document: document) }
                } catch {
                    self.error = AppModel.opmlMessage(for: error)
                }
            }
            .sheet(item: $pending) { OPMLImportView(document: $0.document) }
            .alert("That Didn't Work", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
    }
}

extension View {
    func opmlFilePicker(isPresented: Binding<Bool>, fromRoot: Bool = false) -> some View {
        modifier(OPMLFilePicker(isPresented: isPresented, fromRoot: fromRoot))
    }
}
