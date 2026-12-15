import PodcastLibrary
import StoreKit
import SwiftUI

/// First run: find a show or add a server. After that four tabs — New Episodes, Shows,
/// Downloads, Search — with the mini player above the tab bar and the full player as a cover.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var isShowingPlayer = false
    @State private var tab: AppTab = .inbox
    @AppStorage(AccentChoice.storageKey) private var accent: AccentChoice = .app
    @Environment(\.requestReview) private var requestReview

    private enum AppTab: Hashable { case inbox, shows, downloads, search }

    var body: some View {
        Group {
            if !model.hasLoaded {
                ProgressView()
            } else if model.isEmpty {
                OnboardingView()
            } else {
                tabs.playbackShortcuts()
            }
        }
        .task { await model.load() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Inactive is Control Center, a notification, Face ID: the app is still on screen.
            switch phase {
            case .active: model.setForeground(true)
            case .background: model.setForeground(false)
            default: break
            }
        }
        .onOpenURL { url in
            Task {
                if !model.hasLoaded { await model.load() }
                await model.open(url)
            }
        }
        .sheet(isPresented: Binding(get: { model.pendingFeedAddress != nil && model.hasLoaded }, set: { if !$0 { model.pendingFeedAddress = nil } })) {
            AddFeedView(address: model.pendingFeedAddress ?? "")
        }
        .sheet(item: Binding(get: { model.hasLoaded ? model.pendingOPML : nil }, set: { model.pendingOPML = $0 })) { pending in
            OPMLImportView(document: pending.document)
        }
        .fullScreenCover(isPresented: $isShowingPlayer) {
            // On a Mac (an iPad app there) the cover is not given the window's environment: a view
            // in the player that reads the model ended the app. Passed in on purpose.
            PlayerView().environment(model)
        }
        .alert("That Didn't Work", isPresented: Binding(get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.actionError ?? "")
        }
        .confirmationDialog(
            "Continue from another device?",
            isPresented: Binding(get: { model.pendingResume != nil }, set: { if !$0 { model.pendingResume = nil } }),
            titleVisibility: .visible,
            presenting: model.pendingResume
        ) { pending in
            Button("Continue from \(ProgressText.clock(pending.otherMs))") {
                model.pendingResume = nil
                Task { await model.play(pending.episode, startAt: pending.otherMs) }
            }
            .accessibilityIdentifier("resume.other")
            Button("Keep this device's position (\(ProgressText.clock(pending.localMs)))") {
                model.pendingResume = nil
                Task { await model.play(pending.episode, startAt: pending.localMs) }
            }
            .accessibilityIdentifier("resume.local")
        } message: { pending in
            Text("Another device got to \(ProgressText.clock(pending.otherMs)); this device was at \(ProgressText.clock(pending.localMs)).")
        }
        .onChange(of: model.engine.errorMessage) { _, message in
            if let message, !isShowingPlayer { model.actionError = message }
        }
        // The rating request: a week after the first start, after three days of listening, at
        // most once per version, when the app comes to the screen rather than in the middle of
        // something. iOS decides whether the dialog really shows.
        // On a cold start the app is active before it has loaded, so both together.
        .onChange(of: scenePhase == .active && model.hasLoaded, initial: true) { _, ready in
            guard ready,
                  ReviewPromptStore.shouldAskNow(isOnboarding: model.isEmpty) else { return }
            Task {
                try? await Task.sleep(for: .seconds(2))
                requestReview()
            }
        }
        .tint(accent.color)
        // Alerts and menus are drawn by UIKit, which takes the window's tint.
        .onChange(of: accent, initial: true) { _, choice in
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                for window in scene.windows { window.tintColor = UIColor(choice.color) }
            }
        }
    }

    /// On iPad the tabs become a sidebar that can be shown or hidden; the iPhone keeps its tab bar.
    @ViewBuilder
    private var tabs: some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            tabView.tabViewStyle(.sidebarAdaptable)
        } else {
            tabView
        }
    }

    private var tabView: some View {
        TabView(selection: $tab) {
            Tab("New Episodes", systemImage: "tray", value: AppTab.inbox) {
                AppNavigationStack { InboxView() }
                    .miniPlayerInset { isShowingPlayer = true }
            }
            .accessibilityIdentifier("tab.inbox")
            Tab("Shows", systemImage: "square.grid.2x2", value: AppTab.shows) {
                Group {
                    // A wide iPad has room for the shows and the one chosen, side by side.
                    if UIDevice.current.userInterfaceIdiom == .pad, sizeClass == .regular {
                        ShowsSplitView()
                    } else {
                        AppNavigationStack { ShowsView() }
                    }
                }
                .miniPlayerInset { isShowingPlayer = true }
            }
            .accessibilityIdentifier("tab.shows")
            Tab("Downloads", systemImage: "arrow.down.circle", value: AppTab.downloads) {
                AppNavigationStack { DownloadsView() }
                    .miniPlayerInset { isShowingPlayer = true }
            }
            .accessibilityIdentifier("tab.downloads")
            Tab("Discover", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                AppNavigationStack { SearchView() }
                    .miniPlayerInset { isShowingPlayer = true }
            }
            .accessibilityIdentifier("tab.search")
        }
        .searchOpensWithItsTab()
    }
}

private extension View {
    /// iOS 27 no longer puts the search field into the Discover tab by itself: the tab opened
    /// with no field at all. Selecting the tab now opens the field, on iOS 26 as well.
    @ViewBuilder
    func searchOpensWithItsTab() -> some View {
        if #available(iOS 26, *) {
            tabViewSearchActivation(.searchTabSelection)
        } else {
            self
        }
    }
}

extension View {
    /// Where every list's rows lead: a show, an episode, a search result.
    func appDestinations() -> some View {
        navigationDestination(for: SourcedShow.self) { ShowView(show: $0) }
            .navigationDestination(for: SourcedEpisode.self) { EpisodeView(item: $0) }
            .navigationDestination(for: ShowSearchResult.self) { SearchResultView(result: $0) }
            .navigationDestination(for: CatalogueCategory.self) { CategoryView(category: $0) }
    }

    fileprivate func miniPlayerInset(onTap: @escaping () -> Void) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            MiniPlayerBar(onTap: onTap)
        }
    }
}

/// The Shows tab on a wide iPad: the shows in a column, the chosen one's page beside it.
struct ShowsSplitView: View {
    @Environment(AppModel.self) private var model
    @State private var selected: SourcedShow?

    var body: some View {
        NavigationSplitView {
            ShowsView(selection: $selected)
                .navigationSplitViewColumnWidth(min: 260, ideal: 320, max: 400)
        } detail: {
            AppNavigationStack {
                if let selected {
                    ShowView(show: selected)
                } else {
                    ContentUnavailableView("Choose a Show", systemImage: "square.grid.2x2", description: Text("Its episodes appear here."))
                }
            }
            // A new show starts its own stack, not on top of the last one's episodes.
            .id(selected?.id)
        }
        // An unfollowed show leaves the column, and its page with it.
        .onChange(of: model.shows.map(\.id)) { _, ids in
            if let id = selected?.id, !ids.contains(id) { selected = nil }
        }
    }
}
