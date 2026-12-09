import SwiftUI

/// Servers, downloads, playback, mobile data, and about.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isAddingServer = false
    @State private var removing: ServerRecord?
    @State private var isImporting = false

    /// Green when an address answers, orange when none does, grey while unknown.
    private func connectionDot(_ server: ServerRecord) -> some View {
        let color: Color = switch model.connectionStates[server.id] {
        case .connected?: Theme.Colors.success
        case .unreachable?: .orange
        default: Theme.Colors.muted
        }
        return Circle().fill(color).frame(width: 10, height: 10).overlay(Circle().stroke(Theme.Colors.background, lineWidth: 2)).accessibilityHidden(true)
    }

    var body: some View {
        @Bindable var settings = model.settings
        NavigationStack {
            Form {
                Section {
                    ForEach(model.serversInOrder) { server in
                        NavigationLink {
                            ServerDetailView(serverId: server.id)
                        } label: {
                            HStack(spacing: Theme.Spacing.md) {
                                ServerIcon(brand: ServerBrand(server), image: model.serverIcons[server.id], size: 32)
                                    .overlay(alignment: .bottomTrailing) { connectionDot(server).offset(x: 3, y: 3) }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(server.displayName).foregroundStyle(Theme.Colors.foreground)
                                    Text("\(server.kind.name) · \(server.username)").font(.caption).foregroundStyle(Theme.Colors.muted)
                                }
                            }
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) { removing = server }
                        }
                        .accessibilityIdentifier("settings.server.\(server.displayName)")
                    }
                    Button { isAddingServer = true } label: { Label("Add a Server", systemImage: "plus") }
                        .accessibilityIdentifier("settings.addServer")
                } header: {
                    Text("Servers")
                } footer: {
                    Text("Shows you follow on this device need no server. A server adds its own shows; a gPodder account keeps this device's in step with your other players.")
                }
                Section {
                    Button { isImporting = true } label: { Label("Import from Another App", systemImage: "square.and.arrow.down") }
                        .accessibilityIdentifier("settings.importOPML")
                    ForEach(model.exportSources, id: \.self) { ref in
                        let export = model.opmlExport(for: ref)
                        ShareLink(item: export, preview: SharePreview(export.fileName)) {
                            if model.exportSources.count > 1 {
                                Label("Export Shows from \(model.sourceName(ref))", systemImage: "square.and.arrow.up")
                            } else {
                                Label("Export Shows", systemImage: "square.and.arrow.up")
                            }
                        }
                        .accessibilityIdentifier("settings.exportOPML.\(ref.id)")
                    }
                } header: {
                    Text("Other Podcast Apps")
                } footer: {
                    Text("Bring your shows over from another podcast app with the OPML file it exports, or export yours as one to take them elsewhere.")
                }
                Section {
                    NavigationLink {
                        PodcastIndexView()
                    } label: {
                        LabeledContent("Podcast Index", value: model.podcastIndexKey == nil ? String(localized: "Off") : String(localized: "On"))
                    }
                    .accessibilityIdentifier("settings.podcastIndex")
                } header: {
                    Text("Search")
                } footer: {
                    Text("Discover searches Apple's podcast directory. With your own free Podcast Index key, it searches that open directory too.")
                }
                Section {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        LabeledContent("Downloads", value: ByteCountFormatter.string(fromByteCount: model.downloads.totalBytes, countStyle: .file))
                    }
                    .accessibilityIdentifier("settings.downloads")
                    Toggle("Offline Mode", isOn: Binding(get: { model.settings.offlineMode }, set: { model.setOfflineMode($0) }))
                        .accessibilityIdentifier("settings.offlineMode")
                    // A Mac has no mobile data; the setting still applies on a phone's hotspot.
                    if !Platform.isMac {
                        Toggle("Download on Wi-Fi Only", isOn: $settings.wifiOnlyDownloads)
                            .accessibilityIdentifier("settings.wifiOnly")
                    }
                    Picker("Keep at Most", selection: $settings.storageCapBytes) {
                        ForEach(PlaybackSettings.storageCapChoices, id: \.self) { cap in
                            Text(cap.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? String(localized: "No Limit")).tag(cap)
                        }
                    }
                    .accessibilityIdentifier("settings.storageCap")
                } footer: {
                    Text("Offline Mode shows and plays only what is on this device, as the app does on its own with no network. Over the limit, played episodes go first, then the ones not played for longest; never the one playing. A show can keep its own downloads in Show Settings.")
                }
                .onChange(of: settings.wifiOnlyDownloads) { model.applyDownloadSettings() }
                .onChange(of: settings.storageCapBytes) { model.applyDownloadSettings() }
                Section("Playback") {
                    Picker("Skip Back", selection: $settings.skipBackwardSecs) {
                        ForEach(PlaybackSettings.skipChoices, id: \.self) { Text("\(Int($0)) s").tag($0) }
                    }
                    Picker("Skip Forward", selection: $settings.skipForwardSecs) {
                        ForEach(PlaybackSettings.skipChoices, id: \.self) { Text("\(Int($0)) s").tag($0) }
                    }
                    Picker("Speed", selection: $settings.defaultRate) {
                        ForEach([0.75, 1.0, 1.25, 1.5, 1.75, 2.0] as [Float], id: \.self) { Text($0.speedText).tag($0) }
                    }
                    Toggle("Smart Rewind", isOn: $settings.smartRewind)
                    Toggle("Play New Episodes After Up Next", isOn: $settings.continueWithNewEpisodes)
                        .accessibilityIdentifier("settings.continueWithNew")
                }
                Section {
                    if !Platform.isMac {
                        Picker("On Mobile Data", selection: $settings.mobileData) {
                            Text("Stream").tag(PlaybackSettings.MobileData.stream)
                            Text("Downloaded Only").tag(PlaybackSettings.MobileData.downloadedOnly)
                        }
                        .accessibilityIdentifier("settings.mobileData")
                    }
                    Picker("Keep Ahead", selection: $settings.lookAheadMinutes) {
                        ForEach(PlaybackSettings.lookAheadChoices, id: \.self) { Text("\($0) min").tag($0) }
                    }
                    .accessibilityIdentifier("settings.lookAhead")
                } header: {
                    Text("Streaming")
                } footer: {
                    if Platform.isMac {
                        Text("While an episode streams, its next minutes are kept on this device, so a gap in the network goes unheard; with Low Data Mode, 5 minutes.")
                    } else {
                        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                            Text("Downloaded Only plays nothing that is not on this device while on mobile data.")
                            Text("While an episode streams, its next minutes are kept on this device, on mobile data too, so a tunnel or a gap in the signal goes unheard; with Low Data Mode, 5 minutes.")
                        }
                    }
                }
                .onChange(of: settings.lookAheadMinutes) { model.applyPlaybackSettings() }
                AccentColorPicker()
                Section {
                    LabeledContent("Version", value: AppModel.appVersion)
                    Link("Source Code and Licence", destination: URL(string: "https://github.com/own-audio/podcast-ios")!)
                    Link("Privacy", destination: URL(string: "https://github.com/own-audio/podcast-ios/blob/main/PRIVACY.md")!)
                    // Tinted like the links above it.
                    NavigationLink { LogsView() } label: { Text("Logs").foregroundStyle(.tint) }
                        .accessibilityIdentifier("settings.logs")
                } header: {
                    Text("About")
                } footer: {
                    Text("own.audio Podcasts is free and open source (MPL-2.0). It talks only to the feeds you follow, Apple's podcast directory, the servers you add and, with your own key, the Podcast Index.")
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("settings.done") } }
            .onChange(of: settings.skipForwardSecs) { model.applyPlaybackSettings() }
            .onChange(of: settings.skipBackwardSecs) { model.applyPlaybackSettings() }
            .onChange(of: settings.smartRewind) { model.applyPlaybackSettings() }
            .sheet(isPresented: $isAddingServer) { AddServerView() }
            .opmlFilePicker(isPresented: $isImporting)
            .confirmationDialog("Remove \(removing?.displayName ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { server in
                Button("Remove", role: .destructive) { Task { await model.removeServer(server.id) } }
            } message: { server in
                Text(server.kind == .gpodder ? "Shows on this device stay; they are no longer kept in step." : "Its shows leave this device. Nothing changes on the server.")
            }
        }
    }
}
