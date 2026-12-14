import FeedKit
import PodcastLibrary
import SwiftUI

// Copied from own-audio/book-ios (`Library/WhoCanListen.swift`, itself from music-ios) and
// adapted to shows: one show at a time, its grants per show.

/// Whether the listener is the household's admin on a server, asked once per server and
/// remembered while the app runs. Only an admin can say who in the family hears what, so
/// "Who Can Listen" shows only for one. Only own.audio has a household; the phone's own shows,
/// Audiobookshelf and gPodder servers never show it.
@MainActor @Observable
final class FamilyAdmin {
    static let shared = FamilyAdmin()

    private var isAdmin: [UUID: Bool] = [:]
    @ObservationIgnored private var asking: Set<UUID> = []

    /// The server's source when the listener is its household's admin. The first call for a
    /// server asks it and returns nil; screens update once the answer is in.
    func source(_ model: AppModel, serverId: UUID) -> OwnAudioPodcastSource? {
        guard !model.isOffline, let source = model.source(.server(serverId)) as? OwnAudioPodcastSource else { return nil }
        guard let known = isAdmin[serverId] else {
            ask(serverId, source)
            return nil
        }
        return known ? source : nil
    }

    private func ask(_ id: UUID, _ source: OwnAudioPodcastSource) {
        guard !asking.contains(id) else { return }
        asking.insert(id)
        Task {
            // A failed ask is not remembered, so the next screen asks again.
            if let info = try? await source.household() { isAdmin[id] = info.isAdmin }
            asking.remove(id)
        }
    }
}

/// Which family members may hear a show and its episodes. Save writes each changed member's
/// exceptions for it — the same rules the web console's member settings show.
///
/// The admin's own show, when not shared yet, is shared first and the rules written in the same
/// step, so "only for one person" never passes through "everyone". Admins are not listed: the
/// server never keeps anything shared from them.
struct WhoCanListenSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let show: SourcedShow
    /// Shared with the family already (anyone's); otherwise the admin's own, which Save shares.
    let isShared: Bool
    /// Runs once Save has shared a show that wasn't.
    let onShared: () -> Void

    private let kind: AccessKind = .podcast
    private var title: String { Mojibake.repair(show.show.title) }
    private var sharedIds: [String] { isShared ? [show.show.id] : [] }
    private var privateIds: [String] { isShared ? [] : [show.show.id] }
    private var source: OwnAudioPodcastSource? { show.source.serverId.flatMap { FamilyAdmin.shared.source(model, serverId: $0) } }

    private struct Row: Identifiable {
        let member: HouseholdMember
        let initial: GroupState
        var id: String { member.id }
    }

    @State private var state: LoadState<[Row]> = .loading
    @State private var picked: [String: Bool] = [:]
    @State private var isSaving = false
    @State private var saveError: String?

    var body: some View {
        NavigationStack {
            LoadStateView(state: state, retry: { Task { await load() } }) { rows in
                List {
                    Section {
                        Text(title)
                            .font(.headline)
                            .listRowBackground(Color.clear)
                    }
                    if rows.isEmpty {
                        Text("There are no other members to set this for.")
                            .foregroundStyle(.secondary)
                    } else {
                        Section {
                            HStack(spacing: Theme.Spacing.sm) {
                                Button("Everyone") { setAll(rows, true) }
                                Button("Nobody") { setAll(rows, false) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(isSaving)
                            .listRowBackground(Color.clear)
                        }
                        Section {
                            ForEach(rows) { row in
                                Toggle(row.member.name, isOn: binding(row.id))
                                    .disabled(isSaving)
                                    .accessibilityIdentifier("listeners.member")
                            }
                        } footer: {
                            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                                Text("Other admins can always listen.")
                                if !privateIds.isEmpty {
                                    Text("Saving shares this show with the family, for the members switched on.")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Who Can Listen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { save() }
                            .disabled(!canSave)
                            .accessibilityIdentifier("listeners.save")
                    }
                }
            }
            .alert("Couldn't Save", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isSaving)
        .task { await load() }
    }

    private var canSave: Bool {
        guard case .loaded(let rows) = state else { return false }
        return !rows.isEmpty && !(sharedIds.isEmpty && privateIds.isEmpty)
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { picked[id] ?? false }, set: { picked[id] = $0 })
    }

    private func setAll(_ rows: [Row], _ on: Bool) {
        for row in rows { picked[row.id] = on }
    }

    private func load() async {
        state = .loading
        guard let source else {
            state = .failed(String(localized: "Only the family's admin can choose who can listen."))
            return
        }
        do {
            let members = try await source.household().members
                .filter { !$0.isMe && !$0.isAdmin && $0.isActive && !$0.isPending }
            var rows: [Row] = []
            for member in members {
                let access = try await source.memberAccess(memberId: member.id)
                // "All" only when what is shared is open to them and nothing is still private.
                var initial: GroupState = sharedIds.isEmpty ? .none : access.groupState(kind, sharedIds)
                if initial == .all, !privateIds.isEmpty { initial = .some }
                rows.append(Row(member: member, initial: initial))
            }
            picked = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.initial == .all) })
            state = .loaded(rows)
        } catch {
            state = .failed(AppModel.message(for: error))
        }
    }

    private func save() {
        guard case .loaded(let rows) = state, let source else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                if !privateIds.isEmpty {
                    try await model.setShared(true, show)
                    onShared()
                }
                let all = sharedIds + privateIds
                for row in rows {
                    let want = picked[row.id] ?? false
                    // Unchanged, with nothing newly shared to tell them about: leave it.
                    if privateIds.isEmpty, row.initial == (want ? .all : .none) { continue }
                    // Read just before writing: the server replaces the whole list, so an old
                    // copy would undo an exception someone set a moment ago.
                    let fresh = try await source.memberAccess(memberId: row.id)
                    let next = fresh.withGroup(kind, all, allow: want)
                    try await source.replaceGrants(memberId: row.id, kind: kind, allow: next.allow, deny: next.deny)
                }
                Haptics.impact(.light)
                dismiss()
            } catch {
                saveError = AppModel.message(for: error)
            }
        }
    }
}

