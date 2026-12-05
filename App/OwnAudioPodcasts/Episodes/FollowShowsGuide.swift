import PodcastLibrary
import SwiftUI

/// What to do with no shows followed: find one or add its feed, and, with an own.audio account,
/// that the web app does the same. Shown, lit up, where New Episodes would be, as the Music and
/// Books apps show how to add music and books to an empty library (2026-12).
struct FollowShowsGuide: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glowing = false
    @State private var sheet: Sheet?

    private enum Sheet: Identifiable {
        case search, feed
        var id: Self { self }
    }

    /// The web app of the first own.audio account: the hosted API's is on its own host, a
    /// server someone runs serves it at its own address.
    private var web: URL? {
        guard let host = model.serversInOrder.first(where: { $0.kind == .ownAudio })?.host else { return nil }
        switch host.host(percentEncoded: false)?.lowercased() {
        case "api.own.audio": return URL(string: "https://app.own.audio")
        case "api-canary.own.audio": return URL(string: "https://app-canary.own.audio")
        default: return host
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Label("Follow Your First Show", systemImage: "mic")
                .font(.headline)
                .foregroundStyle(Theme.Colors.accent)
            Text("New episodes of the shows you follow land here. Find a show by name, or add any podcast by its feed address.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Button { sheet = .search } label: {
                Label("Find a Show", systemImage: "magnifyingglass")
                    .bold()
                    .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.Colors.accent)
            .shadow(color: Theme.Colors.accent.opacity(glowing ? 0.6 : 0), radius: 12)
            .accessibilityIdentifier("followShows.search")
            Button { sheet = .feed } label: {
                Label("Add a Feed by Address", systemImage: "link")
                    .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("followShows.feed")
            if let web {
                let name = web.host(percentEncoded: false) ?? web.absoluteString
                Text("On \(name) in a browser, Podcasts → Follow does the same; shows followed there appear here.")
                    .font(.footnote)
                    .foregroundStyle(Theme.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Link(destination: web.appending(path: "podcasts/add")) {
                    Label("Open \(name)", systemImage: "safari")
                }
                .font(.footnote)
                .accessibilityIdentifier("followShows.open")
            }
        }
        .padding(Theme.Spacing.lg)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.miniPlayer)
                .fill(Theme.Colors.accent.opacity(0.08))
                .strokeBorder(Theme.Colors.accent.opacity(0.5), lineWidth: 1.5)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { glowing = true }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .search:
                NavigationStack {
                    SearchView()
                        .appDestinations()
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { self.sheet = nil } } }
                }
            case .feed: AddFeedView()
            }
        }
        .accessibilityElement(children: .contain)
        // On an iPad the card keeps a readable width, in the middle.
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }
}
